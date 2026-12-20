# 后端路由、状态与 Core 抽取审计

> 阶段 0 只读审计（后端侧）。依据：实际阅读 `plan.md`、`backend/src/main.rs`、`backend/src/server/**`、`backend/src/web_auth/**`、`backend/src/notification/mod.rs`、`backend/src/transfer/temp_cleanup.rs`、`backend/src/cross_account/mod.rs`、`backend/src/core/**` 及被 handler 直接调用的引擎方法签名；未在本机执行构建/测试。
>
> **基线与并行改动说明**：审计过程中工作树已有并行 Core 改造落盘（未提交）：`backend/src/core/{mod,error,event_bus,runtime,accounts}.rs`、`main.rs` 已改为 `Core::start`、`handlers/accounts.rs` 仅剩适配器、`handlers/auth.rs::logout` 与 `add_account_and_activate` 已委托 Core、`server/helpers.rs` 变为 re-export、`AppState` 新增 `core_events` 并接入 `WebSocketManager`。本文引用的是**审计结束时工作树的行号**；`core/*` 与上述文件仍在并行修改中，实施时优先按「符号名 + 路径」定位。路径与平台生命周期详见同目录 [audit-paths-platform.md](audit-paths-platform.md)，本文聚焦路由、handler 业务、状态与事件耦合。

## 0. 结论摘要

1. **路由规模**：`main.rs` 的 `/api/v1` 业务路由共 **153 条 `.route` 注册、155 个 HTTP 方法端点**（含 `/cross-account/jobs` 与 `/system/open-folder` 两条链式多方法路由）；另有 `/api/v1/web-auth` **11 个端点**、`/health` 1 个端点及静态资源 fallback（`backend/src/main.rs:230-646, 654-685`）。按 1.2 表归为 **16 个 `/api/v1` 功能域**（其中加密密钥与加密导出合并为一域；附录为便于排期拆为两组）+ 独立的 **Web 访问认证域**。
2. **最重的耦合不在路由数量，而在三类“跨域编排”**：
   - **认证登录**：`qrcode_status` 一个 handler 内完成会话保存、预热、构造下载/上传/转存 Manager、`ScanManager`、注册 per-uid 池、启动 WS/内存监控、初始化自动备份/分享同步/离线下载并激活账号（`backend/src/server/handlers/auth.rs:99-524`，关键点 `:161, :275, :407, :472-503`）；`cookie_login` 再走另一条 `add_account_and_activate + load_initial_session` 路径（`:620-738`）。这与 `AppState::load_initial_session`（`backend/src/server/state.rs:680` 起）长期形成**两套初始化实现**。
   - **配置更新**：`update_config` 一次请求内校验、保留服务端字段、落盘、通知热更新，并把代理/线程/上传/转存/离线下载/自动备份/客户端池全部热替换（`backend/src/server/handlers/config.rs:193-643`，代理级联在 `:392-633`）。
   - **任务事件与通知**：引擎直接持有 `Arc<WebSocketManager>` 并调用 `send_if_subscribed`（全仓约 80+ 处），事件节流、WebSocket 订阅匹配、通知旁路都发生在该调用内；`AppState` 已有 `core_events` 旁路，但发布在节流之前且不覆盖预算事件。
3. **状态是“上帝对象 + 进程级副作用”**：`AppState` 现有 **31 个 `pub` 字段**（含新增 `core_events`），覆盖认证、客户端池、4 类 per-uid manager 池、下载/上传/转存/自动备份/分享同步/离线监控、预算、加密、通知、只读开关、跨账号任务表（`backend/src/server/state.rs:271-389`）。并伴随进程级 `static`/`OnceLock`/`LazyLock`（通知器、临时目录实例 ID、后台循环 STARTED、`APP_CONFIG_PATH` 等）与无句柄后台循环。
4. **传输层依赖可控，但错误/响应形状高度碎片化**：后端 **没有 Multipart** 提取器；handler 主要依赖 `State/Path/Query/Json`。真正绑定 Axum 的只有：`ConnectInfo`（仅 `system.rs`）、`WebSocketUpgrade/Message`（仅 WS handler）、`Response/Body`（仅加密导出）。相反，响应至少有 **7 种形状**（`code/message/data` HTTP 200 业务错误、`ApiError` 非 200、裸 `StatusCode`、`TransferApiResponse` 业务码、`success/data/error(/warnings)`、FS 错误体、419 认证错误），是旧 API 兼容的核心难点。
5. **中间件只覆盖 HTTP**：只读模式只在 Axum 中间件按 HTTP 方法拦截（`server/middleware/readonly.rs:30-57`），Web 认证也只在 HTTP 路由层（`web_auth/middleware.rs:132-183`）。FFI 直接调 Core 时这两层都不会经过，因此只读不变式必须下沉到 Core 用例入口；Web 认证保留为 HTTP 部署能力，不应进入 Core。
6. **当前并行落地的工作树**：`Core`/账号用例骨架已存在（`core/runtime.rs:29-295`、`core/accounts.rs:45-521`），`main.rs:207-208` 已改为 `Core::start` 后取 `AppState`。但它仍是**过渡形态**：`core` 依赖 `server::AppState`/`server::events::TaskEvent`，`Core::state()` 暴露 `AppState`（`core/runtime.rs:291-295`），`home_dir` 通过进程级 `set_current_dir + static ACTIVE` 实现（`:25, 79-95, 298-316`）。这些应在事件/状态改造时收口。
7. **建议首批垂直切片**（与已启动的账号/runtime 骨架衔接）：**① 系统与配置域**（`Core` 状态/只读状态、配置读取/推荐/重置/更新热应用管线、通知/代理/系统能力）；**② 文件与网盘域**（列表、搜索、下载链接、建目录、删除、复制、移动、重命名）。账号域已有并行基础，但登录编排作为紧随其后的必做项；任务类（下载/上传/转存/备份/同步）待核心事件中心具备节流、序号快照与终态保证后再迁移。

---

## 1. 路由全景与按域审计

### 1.1 计数与装配事实

- `/api/v1` 路由在 `main.rs:230-641` 注册；每条 `.route` 计 1 条“注册条目”，`/cross-account/jobs`（`main.rs:251-260`）与 `/system/open-folder`（`:625-629`）各含 2 个方法，故 **153 条注册 / 155 个方法端点**。
- Web 访问认证路由独立构建于 `backend/src/web_auth/routes.rs:24-41`，挂在 `/api/v1/web-auth`（`main.rs:681-683`）：公开 4 条（login/refresh/logout/status）+ 受保护 7 条（config、password/set、totp/setup、totp/verify、totp/disable、recovery-codes/regenerate、config GET）。
- `/health` 返回 `{status,service}`（`main.rs:672-677, 683`）；其余 GET fallback 到 `ServeDir` + `index.html`（`main.rs:656-662, 684`）。
- 整个 `/api/v1` 先过 `readonly_middleware`，再过 `web_auth_middleware`（`main.rs:641-651`）；`/api/v1/web-auth` 仅其 protected 子路由挂 Web 认证（`web_auth/routes.rs:31-38`）；`/health` 与静态资源不挂这两个中间件。
- 外层 `TraceLayer` + 全放开 CORS（allow origin/method/header = Any，`main.rs:220-227`）。

### 1.2 按域总览（路由 → handler → 调用对象 → 混入逻辑/副作用）

| 域（路由数） | `main.rs` 路由区 | Handler 文件 | 直接调用的引擎/管理器/状态 | handler 内混入的业务规则与副作用（证据） |
|---|---|---|---|---|
| 认证与账号（8） | `:232-240` | `handlers/auth.rs`、`handlers/accounts.rs` | `qrcode_auth`、`session_manager`、`CookieLoginAuth`、`AccountManager`、`client_pool`、`active_uid`、`BudgetScheduler`、`ws_manager`、`NetdiskClient`、`DownloadManager/UploadManager/TransferManager/ScanManager/FolderDownloadManager`（登录初始化） | `auth.rs` 仍保留：二维码状态短路的 BDUSS 校验与客户端懒初始化（`:99-150`）、登录成功后的整链资源构造/预热/落盘/注册/事件（`:152-511, :620-738`）；`add_account_and_activate` 已移到 `core/accounts.rs:225-281`。账号 CRUD 已是薄适配器（`handlers/accounts.rs:70-108` → `core/accounts.rs:45-345`）：切换含校验/客户端懒加载/会话体检/manager 池部分缺失拒切（`core/accounts.rs:54-161`）；删除含 5 类运行中任务扫描与 409 冲突（`:167-219, :439-521`）。 |
| 文件与网盘（8） | `:242-249` | `handlers/file.rs` | `NetdiskClient`（`get_file_list_ordered/search_files/get_download_url/create_folder/delete_files_chunked/copy_files/move_files/rename_file`）、`AppState::{active_client,client_for_or_active,warmup_for_or_active,trigger_warmup}`、`EncryptionService`、`snapshot_manager`、`backup_record_manager` | 目录/搜索响应叠加加密文件/文件夹映射（`file.rs:160-224, 262-318, 385-417`）；`-6` 预热并重试一次（`:131-153, 549-572, 658-695, 1005-1039, 1100-1133, 1203-1235`）；路径归一化/文件名/加密命名保护/copy-move 专项守卫（`:795-950, 970-984, 1069-1079, 1152-1175`）；删除成功后 `sleep(1s)` 等百度异步生效（`:574-577`）；业务 errno 透传（删除 132、`-6` 中文提示，`:582-589`）。 |
| 分享管理（5） | `:615-619` | `handlers/share.rs` | `NetdiskClient::{share_set,share_cancel,share_mexpire,share_list,share_surl_info}`；`ShareMexpireResponse`、`share_expire` 常量 | 有效期/提取码校验与随机提取码生成（`share.rs:221-265, 292-311`）；创建分享失败 errno=-6 时预热重试（`:340-396`）；批量改期去重/上限/逐项结果/过期时间换算（`:122-157, 475-595`）；列表/详情错误码直接透传；响应统一 HTTP 200 `ApiResponse`。 |
| 离线下载（7） | `:592-613` | `handlers/cloud_dl.rs` | `NetdiskClient::{cloud_dl_add_task,cloud_dl_list_task,cloud_dl_query_task,cloud_dl_cancel_task,cloud_dl_delete_task,cloud_dl_clear_task,...}`、`CloudDlMonitor`（`cloud_dl_monitor_for/init_cloud_dl_monitor_for/register_auto_download`） | 只有活跃账号可创建离线任务，显式 `uid != active_uid` 拒绝（`cloud_dl.rs:63-97`）；创建时懒加载 client、auto_download 时懒初始化 monitor 并在 monitor 不可用时返回“任务已创建但监控失败”的半成功错误（`:99-170`）；列表/查询盖 `owner_uid=active`（`:229-238, :299-303`）。取消/删除/清空/刷新只用 `active_client`。 |
| 跨账号搬运（2 注册/3 端点） | `:251-260` | `handlers/cross_account.rs` | `cross_account::{CrossAccountJob,CrossAccountMode,spawn_job,parent_dir}`、`AppState::cross_account_jobs`、`client_for_or_active`、`transfer_manager_for` | 入口校验/路径归一化、去重、同父目录约束（`cross_account.rs:34-88`）；同账号拒绝、源/目标账号在线校验、目标 TransferManager 存在校验（`:93-135`）；`spawn_job` 在内部 `tokio::spawn` 后台执行（`cross_account/mod.rs:292-306`）。 |
| 下载与文件夹下载（21） | `:261-312` | `handlers/download.rs`、`handlers/folder_download.rs` | `DownloadManager`（per-uid：`create_task_with_owner/create_task_with_dir_and_owner/start_task/pause_task/resume_task/delete_task/clear_*_for_uid/batch_*`）、`FolderDownloadManager`（单例：`create_folder_download_with_dir*`、`pause_folder/resume_folder/cancel_folder/delete_folder`）、`helpers::resolve_batch_owner_uid` | 创建时 uid 解析与默认冲突策略（`download.rs:106-128, 453-475`）；批量下载自建目标目录（`std::fs::create_dir_all`，`:441-450`）、按文件/文件夹分流并聚合每项失败（`:485-561`）；批量控制逐条校验 owner（`all=true` 取可操作集合，否则 `validate_task_ids_for_uid`，`:569-662`）；暂停/恢复以 `has_task_in_memory` 与错误类型决定 404/409（`:278-341`）；`get_all_downloads_mixed` 内联计算文件夹聚合速度/已完成数/去重后的已下载字节（`folder_download.rs:219-292`）；`create_folder_download` 使用 `blocking_read()`（`:80-83`）；取消文件夹后 handler 再删记录（`:354-366`）。 |
| 上传与扫描（15） | `:314-341` | `handlers/upload.rs` | `UploadManager`（per-uid：`create_task_with_owner/create_batch_tasks_with_owner/start_task/...`）、`ScanManager`（单例：`start_scan_with_owner/get_scan_status/cancel_scan`）、`PathGuard`/`FilesystemConfig` | uid 解析与默认冲突策略（`upload.rs:188-212, 262-335, 373-402`）；`PathGuard::normalize` + `is_file/is_dir` 校验并 canonicalize 符号链接白名单（`:95-123, 308-335`）；创建后循环 `start_task`（`:237-241, 425-430`）；暂停/恢复的 409 判定（`:499-557`）；扫描状态字段映射（`:641-670`）；批量 owner 校验（`:700-825` 起）。本地文件只传路径字符串，无 multipart。 |
| 转存与分享预览（8） | `:343-353` | `handlers/transfer.rs` | `TransferManager`（per-uid：`create_task/preview_share/preview_share_dir/get_task/remove_task/cancel_task/cleanup_orphaned_temp_dirs_with`）、`TransferStatus`、`ShareKind` | uid 存在性与 manager 路由（`transfer.rs:145-187`）；把 manager 的错误文本按 `contains("提取码错误"/"已失效"/"不存在"/"空间不足")` 映射为 1001–1009 业务码（`:222-268, :535-551`）；`remember_recent_dir = active_uid == effective_uid`（`:210-211`）；列表跨账号聚合去重（先 live 后 all 防历史副本覆盖真实进度）、过滤、按创建时间倒序（`:280-325`）；按 id 查/删/取消找不到归属时回退 active manager（`:341-352, :372-383, :406-417`）。 |
| 任务摘要（1） | `:312` | `handlers/task_summary.rs` | 各 per-uid `DownloadManager::visit_tasks`、`UploadManager::visit_tasks`、`FolderDownloadManager::visit_folders`、`PersistenceManager::history_db` | **整个摘要口径都在 handler**：状态分类、文件夹算 1 个任务、子任务速度回填、已完成/失败/进行中/暂停/扫描判定、字节 clamp、历史库去重与只读查询（`task_summary.rs:26-287`）。 |
| 配置、通知、代理与全局触发（16） | `:366-411`（config/proxy 14） + `:631-638`（autobackup trigger 2） | `handlers/config.rs`、`handlers/autobackup.rs:896-1084` | `AppConfig::{save_to_file,APP_CONFIG_PATH}`、全部 Download/Upload/Transfer/FolderDownload Manager、`notification::{apply_config,send_test}`、`ProxyFallbackManager`、`QRCodeAuth`、`NetdiskClient`、`client_pool`、`CloudDlMonitor`、`AutoBackupManager::update_trigger_config`、`probe_proxy` | 配置写接口都是“改→落盘→回写内存”（`config.rs:96-109, 255-291` 等）；`update_config` 保留服务端 `web_auth`/缺省 notification/缺省正则预设后再校验落盘（`:255-291`）；随后按账号 effective 配置热更所有 manager 的线程/并发/重试/下载目录（`:293-390`）；代理变更执行 7 步级联重建并探测/回退（`:392-633`）；`reset_to_recommended` 复制一遍 manager 热更新（`:111-185`）；`get_transfer_config` 读配置时联网校验最近目录，失败则**在 GET 内写配置清空**（`:823-885`）；通知配置校验/热应用、测试通知（`:989-1078`）；代理状态/测试（`:973-985, 1083-1115`）；`get_recommended_config` 用 legacy `current_user` 取 VIP（`:47-49, :91-93`），与多账号真源不一致。自动备份触发配置校验后落盘并推给 manager（`autobackup.rs:955-1084`）。 |
| 配额与账号自定义配置（4） | `:396-408` | `handlers/budget.rs` | `BudgetScheduler`（`snapshot/update_budget_config/update_recommended/update_account_request`）、`AccountManager::{get_user,update_user_custom_config}`、per-uid Download/Upload Manager `update_max_*`、`ws_manager.broadcast` | 配额上限/权重/VIP 推荐表校验与落盘（`budget.rs:130-178, 185-224`）；VIP 推荐表变更后遍历所有 `auto_apply_recommended` 账号同步 per-uid manager 本地闸门（`:225-283`）；账号配置部分更新做 merge、拒绝 0 值、字段 diff 决定只热更本地 manager 还是同时触发 `BudgetScheduler` 重算（`:345-626`）；`broadcast_budget_recomputed`/`broadcast_usage_snapshot` 直接 `ws_manager.broadcast(Budget)`（`:76-108`）。 |
| 自动备份（21） | `:413-496` | `handlers/autobackup.rs` | `AutoBackupManager`（进程级单例，经 `autobackup_manager_for_active`/池回退获取）：配置/任务/子任务/加密密钥/统计/清理/同步状态/tombstone、`EncryptionConfigStore` | 创建备份配置时解析并校验 owner_uid、Sync+Watch 警告（`autobackup.rs:81-123, :1161-1187`）；任务响应清空大字段（`:206-247`）；同步状态重置前检查方向为 Sync 且无 active/incomplete 任务（`:1090-1133`）；enable/disable 构造完整 Update 请求（`:140-187`）；加密算法字符串→枚举映射（`:369-373, :386-389`）；默认 30 天清理参数、统计字段重命名（`:435-483`）。另有未注册 route 的 `get_file_state`（`:684-721`）与 `get_health_check`（`:724-744`）。 |
| 加密密钥与加密导出（9） | 密钥 `:498-521`；导出 `:588-590` | `handlers/autobackup.rs:350-430`、`handlers/encryption_export.rs` | `AutoBackupManager::{get_encryption_status_nonblocking,generate_encryption_key,configure_encryption,export_encryption_key,delete_encryption_key,force_delete_encryption_key}`、`EncryptionConfigStore::{load,...}`、`DecryptBundleExporter`、`MappingGenerator`、`backup_record_manager` | 算法字符串映射（`autobackup.rs:369-373, 386-389`）；ZIP 导出在 handler 内构造 `Response`/`Body`、文件名和响应头（`encryption_export.rs:78-111`）；映射/密钥 JSON 变换（`:116-164`）；导出通过 `autobackup_manager_for_active` 间接取 store（`:169-174`）。导出接口本身返回明文密钥/映射，属高敏能力。 |
| 分享同步（19） | `:523-586` | `handlers/share_sync.rs` | `ShareSyncManager`（订阅 CRUD、set_enabled、resume_link_invalid、trigger_one、cancel_scan、subtasks、persistence 查询/快照）、`NetdiskClient`（`preview_tree` 内直接调用）、`ClientPool`、`share_sync::exclusion` | 自定义 `ApiResponse{success,data,error}` 与 `ShareSyncError → ApiError` 映射（`share_sync.rs:24-94`）；手动 patch 合并、目标账号可用性校验（`:170-252`）；trigger outcome 映射、cancel-scan 必须带 run_id（`:308-369`）；run/items 分页筛选与 facets 组装（`:425-520`）；**`preview_tree` 整段分享解析/提取码验证/列根/递归展开在 handler 内直接调 NetdiskClient**（`:601-769`）；cron 预览含时区/最小间隔（`:801-846`）；排除规则校验/试匹配（`:927-977`）。 |
| 本地文件系统与本地文件（6） | `:355-364` | `handlers/filesystem.rs`、`handlers/local_files.rs` | `FilesystemService`（每次请求按 `config.filesystem` 新建）、`FilesystemConfig`、`PathGuard` 规则（`dest` 检查在 upload handler） | `FsError → 状态码 + {code,message,path?}` 映射写在 handler（`filesystem.rs:29-52`）；`local_files` 用下载目录构造独立 allowlist，列表/删除都自己做路径 canonicalize 与范围判断，删除为**同步 `std::fs::remove_dir_all/remove_file`**（`local_files.rs:33-128`）；列表/删除错误又回到 HTTP 200 `ApiResponse::error`。 |
| 系统能力与 WebSocket（3 注册/4 端点 + watch 附带） | `:621-629, :640` | `handlers/system.rs`、`handlers/autobackup.rs:767-847`、`websocket/handler.rs` | `EnvDetector::is_docker`、`std::process::Command(explorer/open/xdg-open)`、`notify::recommended_watcher`、`WebSocketManager`、active managers、`CloudDlMonitor` 订阅计数 | `open-folder` 的 loopback 判定依赖 `ConnectInfo<SocketAddr>` + `X-Forwarded-For/X-Real-IP`（`system.rs:70-101, 105-150`）并在 handler 内起子进程与回收线程（`:154-162`）；`watch-capability` 在 handler 内探测平台/读 `/proc/sys/fs/inotify/max_user_watches`/创建临时 watcher（`autobackup.rs:767-847`）；WS handler 管连接生命周期、文本协议、cloud_dl 订阅引用计数（懒初始化 monitor）、实时间订阅与 `get_snapshot`（`websocket/handler.rs:28-130, 133-272, 275-338`）。 |
| Web 访问认证（独立路由 11） | `web_auth/routes.rs:24-41` | `web_auth/handlers.rs`、`web_auth/middleware.rs` | `WebAuthState`（独立 `TokenService`/`RateLimiter`/`AuthStore`/`WebAuthConfig`）、`with_app_config` 共享主配置锁 | 登录分支（仅密码/仅 TOTP/密码+TOTP/恢复码）与失败计数、锁定（`web_auth/handlers.rs:361-740`）；refresh/logout/status、改配置前校验模式所需凭据、`persist_and_apply_config` 持主配置写锁写 `app.toml` 再切换运行时（`web_auth/state.rs:84-100`；`handlers.rs:884-953`）；set_password/TOTP setup/verify/disable/恢复码重生成（`:956-1248`）；认证中间件提取 token 顺序 Header→Cookie→(仅 WS Upgrade) query、失败 419、成功注入 `AuthenticatedUser`（`web_auth/middleware.rs:71-183`）。 |

> 两个 handler 存在但未注册到 `main.rs`：`autobackup::get_file_state`（`handlers/autobackup.rs:684-721`）与 `get_health_check`（`:724-744`）。迁移时不要误将其当公开契约；可作为内部诊断能力决定保留或删除。

### 1.3 最值得优先抽离的 handler 内规则（按改造价值排序）

1. **登录与初始化编排**（`auth.rs:152-511, 620-738`）：资源构造顺序、预热、owner 归属、per-uid 池注册、运行时依赖 wire、各后台服务启动与事件顺序均埋在 handler。`cookie_login` 已经能复用 `AppState::load_initial_session`（`:704`），而 `qrcode_status` 仍是复制实现；两条路径长期漂移，是账号域最大风险。
2. **配置更新应用管线**（`config.rs:193-643`）：业务上“哪些配置变更要同步到哪些运行组件”完全在 handler；Core 若只存配置不负责热应用，FFI 修改配置将不会影响正在运行的任务。
3. **文件域业务校验与自愈**（`file.rs`）：`-6` 预热重试、加密映射叠加、copy/move/rename 的加密保护与路径规则是纯业务，不能留在 FFI/HTTP 任一适配器。
4. **文件夹/下载列表聚合口径**（`folder_download.rs:219-292`、`task_summary.rs:26-287`）：同一套进度口径在列表、摘要、WS 快照中多处重复实现，应统一到 Core 查询模型，避免 Flutter 与 Web 展示不一致。
5. **分享同步 `preview_tree`**（`share_sync.rs:601-769`）：直接绕过 `TransferManager`/`ShareSyncManager` 操作 `NetdiskClient`，是分享同步域内唯一的大段 handler 业务，建议移入 Core 分享解析用例。
6. **转存错误码文本匹配**（`transfer.rs:222-268, 535-551`）：依赖中文错误串 `contains` 分类，属于领域错误建模缺失；Core 化时应改为类型化错误，再由 HTTP 适配器映射回 1001–1009，FFI 直接消费类型化错误。

---

## 2. Core 抽取的最大耦合点

### 2.1 `AppState` 字段与初始化依赖

**字段分组（`backend/src/server/state.rs:271-389`，共 31 个 `pub` 字段）**

| 分组 | 字段 | 使用面/说明 |
|---|---|---|
| 身份与会话 | `qrcode_auth`, `account_manager`, `client_pool`, `active_uid`, `session_manager`, `current_user`, `netdisk_client` | 多账号真源是 `active_uid → account_manager → client_pool`；legacy `current_user`/`netdisk_client` 仍被部分路径读取并在切换/登出时同步（`core/accounts.rs:357-400`）。`session_manager` 仅 legacy 清理；`qrcode_auth` 同时承载二维码与 BDUSS 校验。 |
| 配置与只读 | `config`, `readonly_mode`, `readonly_reason` | `config` 为 `Arc<RwLock<AppConfig>>`，与 `WebAuthState` 共享同一实例（`web_auth/state.rs:33-40`）；`readonly_mode` 迁移失败时置位（`state.rs:585`），HTTP 中间件读它，Core 用例目前不检查。 |
| 持久化、备份与加密 | `persistence_manager`, `snapshot_manager`, `backup_record_manager`, `encryption_config_store` | 持久化、加密映射、备份记录三套存储与管理器生命周期互相依赖；`encryption_config_store` 要等 `init_autobackup_manager` 之后才填入。 |
| 任务管理器 | `folder_download_manager`（机器单例）, `download_managers`, `upload_managers`, `transfer_managers`, `autobackup_managers`（后四者为 `DashMap<Uid, Arc<...>>`） | per-uid 独立实例 + 自动备份进程级单例复用；`transfer`/`upload`/`download` 还各自持有持久化、WS、备份/快照、budget 等注入依赖。 |
| 配额与并发闸门 | `budget_scheduler`, `decrypt_semaphore` | 机器级单例，跨账号共享；`budget_scheduler` 在 `AppState::new` 内按配置构造并按账号 seed。 |
| 后台服务 | `cloud_dl_monitors`, `cloud_dl_ws_subscribers`, `cloud_dl_init_locks`, `scan_manager`, `share_sync_manager`, `memory_monitor`, `fallback_mgr` | 每账号离线监控、WS 订阅计数与初始化锁、共享扫描器、可选分享同步管理器、内存监控、代理回退；多处在 `AppState::new`/`load_initial_session` 或登录 handler 中启动。 |
| 事件与传输 | `ws_manager`, `core_events` | 引擎仍依赖 `Arc<WebSocketManager>`；`core_events` 是并行加入的旁路总线。 |
| 其他 | `cross_account_jobs` | 进程内跨账号任务表 + 磁盘台账（`cross_account/mod.rs:47, :199`）。 |

**启动/运行初始化链（工作树现状）**

1. `main`：`load_log_config()` 直接读 `APP_CONFIG_PATH` → `logging::init_logging` → `Core::start(CoreInitOptions::default())`（`main.rs:91-104, 195-207`）。
2. `Core::start`（`core/runtime.rs:79-199`）：进程级 `ACTIVE` 守卫 →（可选）`prepare_home_dir` 建目录并 `set_current_dir`（`:298-316`）→ `AppState::new()` → 下载目录可读写检查 → 注入 `ProxyHotUpdater` → 启动代理探测/回退 → `load_initial_session()` → 预热非活跃账号 client → spawn 6 小时 VIP 刷新循环（无句柄，`:171-181`）→ 持有 `AppState` 返回 `Core`。
3. `AppState::new`（`state.rs:393-677`）：清 `config/` 临时文件 → 加载 `APP_CONFIG_PATH` → `temp_cleanup::init_instance_id("config")` → 迁移前备份 → 构造 `FolderDownloadManager` 并启动补任务循环 → `PersistenceManager::start` → `core_events` + `WebSocketManager` → `BackupRecordManager`/`SnapshotManager`/`MemoryMonitor`/`ProxyFallbackManager` → `AccountManager::migrate_from_session("config/session.json","config/accounts.json")`（`:504-505`）→ 无条件迁移矩阵（失败置 `readonly_mode=true` + reason，`:553-596`）→ `BudgetScheduler` 构造并 seed → `decrypt_semaphore` → `notification::apply_config` → 实例化 `AppState` → 注册全局 `TaskEventInspector`（`:630, :669` 附近）。
4. `load_initial_session`（`state.rs:680-1144`）：对活跃账号做 client 构造、预热 Cookie（24h 过期）与写回（`:740-800` 附近）→ `DownloadManager::new_for_account` + 注入持久化/WS → 配置 `FolderDownloadManager` 多项依赖 → `UploadManager/ScanManager/TransferManager` 构造与注入 → 注册 per-uid 池 → 为其余已持久化账号 `build_and_register_managers_for_account`（`:2641`）→ 初始化离线监控 → `recover_tasks`（`:1302`；按 owner_uid 恢复下载/上传/转存/文件夹）→ 清理孤儿临时目录/启动周期清理与回收循环 → `ws_manager.start_batch_sender` + `memory_monitor.start` → `init_autobackup_manager`（`:1640`）→ 对全部账号 `wire_manager_runtime_deps_for_uid`（`:2811`）→ `init_share_sync_manager`（`:1904`）。
5. 仍需在认证 handler 中补做的路径：`current_user`/`client` 缺失时 `load_initial_session()` 会被再次调用（`auth.rs:125, :564`）；二维码登录成功手工走 `DownloadManager::new_for_account ... init_autobackup_manager ... init_share_sync_manager ... init_cloud_dl_monitor ... add_account_and_activate`（`auth.rs:275, :407, :472-503`）；`cookie_login` 则 `add_account_and_activate` 后调用 `load_initial_session`（`auth.rs:694-704`）。
6. 关闭：`Core::shutdown` 幂等持锁 → `AppState::shutdown`（`state.rs:3404`：停 cloud_dl、清锁表、停 memory_monitor、shutdown share_sync、flush folder 快照、shutdown persistence）→ 释放 `ACTIVE`。**未停**：VIP 循环、WS 批发送器、download/upload/transfer managers、autobackup（与 `audit-paths-platform.md` 的结论一致）。

**耦合影响**

- 任何 Core 用例都要拿到整坨 `AppState`（账号域的 `list_accounts(state: &AppState)` 已如此，`core/accounts.rs:45`）。Core 目前反向依赖 `server` 层类型，尚未做到“传输无关 crate/模块边界”；FFI 桥会连带依赖 Axum 相关代码。
- 初始化顺序隐含大量不变式（先迁移前备份再任何写库；`readonly_mode` 在迁移失败即冻结；`Init Autobackup` 之后才有 `encryption_config_store`；所有 manager 必须 `wire_manager_runtime_deps_for_uid` 后才能正常运行）。抽取用例时若只拿 manager 而不带这些不变量，很容易在 FFI 冷启动路径上复刻漏注入。
- 多个入口重复初始化（`qrcode_status` vs `load_initial_session`；Core::start vs main 旧流程已合并但仍留 `Core::state()` 逃逸口）。改造必须以“单一初始化/依赖注入图”收口，而不是继续复制。

### 2.2 handler 对 Axum/传输类型的依赖

| Axum/HTTP 类型或模式 | 出现位置（证据） | 抽取处理 |
|---|---|---|
| `State<AppState>` | 几乎全部 handler（如 `handlers/file.rs:99-102`、`handlers/config.rs:193-196`） | 过渡期可保持；新 Core 用例不应接收 `AppState`。建议统一为 `HttpState { core: Core, web_auth: Arc<WebAuthState> }` 或 `Extension<Core>`；未迁移路由再逐步切。 |
| `Path<T>` / `Query<T>` / `Json<T>` + serde 请求/响应 DTO | handler 模块约 169 个 `async fn`（含 helper）；DTO 定义在各 handler 文件内（如 `download.rs:15-90`、`upload.rs:18-159`、`transfer.rs:67-133`、`share_sync.rs:113-117`） | DTO 拆为两层：`core::<domain>::dto`（传输无关、可被 FRB 使用）与 HTTP 线缆兼容 DTO（保留 alias/默认值/字段名）。不要让 Core 直接返回 `Json<T>` 或依赖 `Query` 反序列化错误文案。 |
| `StatusCode` 直接返回 | `handlers/download.rs:105-164, 278-341, 351-373, 431-471, 569-662`；`folder_download.rs:70-121, 126-178, 302-371`；`upload.rs:482-557, 641-691` 等 | Core 返回 `CoreResult`/领域结果；适配器按路由选择 HTTP 状态与 body，不可让 `StatusCode` 进入 Core 签名。 |
| `Json<ApiResponse<...>>` 等响应包装 | 所有域；多种包装见 2.4 | 见 2.4 的“每路由 legacy 映射”，由适配器组装。 |
| `ConnectInfo<SocketAddr>` + `HeaderMap` | **仅** `handlers/system.rs:105-150`（`get_open_folder_capability`/`open_local_folder`）；`server.rs` 靠 `into_make_service_with_connect_info`（`main.rs:699-702`）注入 | loopback/代理头判断是 HTTP 传输策略，留在适配器；Core 只暴露 `SystemService::open_folder(path)` 与宿主能力，FFI 桌面直接调用平台端口，Android 返回不支持/走系统能力。 |
| `WebSocketUpgrade`、`axum::extract::ws::{Message,WebSocket}` | **仅** `websocket/handler.rs:5-11, 20-28`；客户端/服务端消息 DTO 在 `websocket/message.rs:10-118` | WS handler 改造为：订阅 `CoreEventBus` → 按旧订阅规则/节流/序列化成 `WsServerMessage` 下发；客户端消息转为 Core 控制调用（如 `RequestSnapshot` → Core 快照）。JSON 线缆协议保持。 |
| `axum::body::Body` / `Response` 构造 | **仅** `handlers/encryption_export.rs:8-13, 98-110` | Core 返回 `(filename, Vec<u8>)` 或流式 handle；HTTP 适配器加 `Content-Type/Disposition/Length`，FFI 侧保存/分享文件。 |
| `Multipart` | **未使用**（`grep` 仅命中 `netdisk/client.rs` 内部 reqwest multipart 上传百度） | 当前上传入口都是路径字符串 + 服务端本地文件访问（`upload.rs:18-41, 188-248`）。Windows 可沿用；Android 不能假设服务端可见任意路径，后续需为移动端设计“字节流/平台文件句柄/SAF URI”适配（属新能力，不是现状）。 |
| `Extensions`/`AuthenticatedUser` | `web_auth/middleware.rs:169-172, 236-272` | 目前没有业务 handler 直接消费它（由中间件整体保护）；继续留在 HTTP 适配层。 |
| `blocking_read`/同步 IO 在 async handler 中 | `folder_download.rs:80-83`；`local_files.rs:99-128`；`download.rs:445`；`system.rs:158` | 不应带入 Core 异步 API；改为异步或 `spawn_blocking`/同步端口由适配器包。 |

### 2.3 事件广播、节流与快照现状

**事件模型与发布链路**

- 事件类型集中在 `server/events/types.rs`：`TaskEvent`（`#[serde(tag="category", content="event")]`）包含 9 个类别：`Download/Folder/Upload/Transfer/Backup/CloudDl/Scan/Account/ShareSync`（`types.rs:1059-1090`）；`TimestampedEvent{event_id,timestamp,event}`（`:1254-1274`）；`BudgetEvent` 独立（`:1337-1348`）。`ShareSyncEvent` 另有 13 种事件（`share_sync/events.rs:10-267`）。WS 消息模型 `WsServerMessage::{Event,EventBatch,Snapshot,Budget,...}` 在 `websocket/message.rs:43-118`。
- 生产者不是 Core，而是各引擎/管理器/状态 helper 直接调用 `ws_manager.send_if_subscribed(event, group_id)`：下载（`downloader/manager.rs:587`）、文件夹（`downloader/folder_manager.rs:156, 578`）、上传（`uploader/manager.rs:504`）、扫描（`uploader/scan_manager.rs:267`）、转存（`transfer/manager.rs:247`）、自动备份（`autobackup/manager.rs:7879`）、离线监控（`netdisk/cloud_dl_monitor.rs:515`）、分享同步（`state.rs:1918-1930` 的 `WsPublisher`）、账号事件（`core/accounts.rs:391-414`）。
- `AppState.core_events` 与 `WebSocketManager::with_core_event_bus` 已落地（`state.rs:297, :476-479`）；`send_if_subscribed` 第一步就 `bus.publish(event.clone())`，**早于**通知旁路和“是否有 WS 连接”的判断（`websocket/manager.rs:510-523`）。因此纯 FFI 订阅者能收到事件，但目前收到的是**未经节流的原始事件流**。
- 节流/批量/订阅匹配完全在 `WebSocketManager`：
  - 订阅规范化与反向索引（`manager.rs:134-293`），`should_send_event` 含备份隔离（`is_backup` 只发给订阅 backup 的连接）、`group_id` 子任务只按组订阅、普通精确/通配匹配（`:309-379`）。
  - 节流键 `event_type:task_id[:subkey]`（`:391-400`）；`MIN_PUSH_INTERVAL_MS=200`、`BATCH_INTERVAL_MS=100`、`MAX_PENDING_EVENTS_PER_CONNECTION=100`（`:21-30`）。
  - 高优先级事件直接发送并做半间隔检查（`:541-583`）；低/中优先级进入每连接 `pending_events` map（同 key 后到覆盖），由 100ms 批处理器按 200ms/键 限频、动态批大小 10/20/40 发出（`:391-400, :621-760` 附近）。`Completed` 事件显式携带终值字节，以弥补被节流掉的最后一帧进度（`events/types.rs:87-105`）。
- `BudgetEvent` 走 `ws_manager.broadcast(WsServerMessage::budget(event))`（`state.rs:3161-3184`），**绕过 `send_if_subscribed`，不会进入 `core_events`**；`Config`/只读状态变化目前没有任何事件。`broadcast()` 只负责遍历连接发送（`websocket/manager.rs:486-510`），不发布总线。
- 通知旁路嵌在 WS 发布里：`notification::observe_task_event(&event)` 在 `send_if_subscribed` 内同步抓取任务上下文并后台发送（`websocket/manager.rs:517-519`；`notification/mod.rs:590-629`），配置与 inspector 为进程级 `LazyLock`（`:229-258`，inspector 在 `state.rs:669` 注册）。也就是说**没有 WS 连接时通知仍工作**，但事件生产者必须持有 ws_manager 才会触发通知/总线。
- `TimestampedEvent.event_id` 由 WS manager 内部 `AtomicU64` 在“有连接后”生成（`websocket/manager.rs:92, :109, :521-525`），与 `CoreEventEnvelope.seq`（`core/event_bus.rs:33-75`，从 1 开始、AtomicU64、broadcast 2048）是两套序号，不能互相替换。
- 快照：WS `RequestSnapshot` 时现查各 manager（`websocket/handler.rs:275-338`）：downloads/uploads/transfers 只取 **active_uid 的 manager**，folders 取全量单例（含其它账号），accounts/active_uid/readonly_mode 来自 AccountManager/原子量。`Snapshot` 无 `seq`、无历史任务分页、无 config revision、无后台备份/分享同步任务；与“先拉快照、再按 seq 补事件”的目标不兼容。

**目标与必须补的缺口（结论）**

1. 建立 `core::events`：把 `TaskEvent/TimestampedEvent/BudgetEvent/AccountEvent` 等事件类型与 Core 事件信封移到/重导出到 Core 层；引擎发布目标从 `Arc<WebSocketManager>` 改为 `Arc<dyn CoreEventSink>`（或 `EventHub`），由 Core 统一分发到：WS 适配器、FFI 订阅流、通知器、审计/日志。这样没有 HTTP/WS 时通知与 FFI 仍完整，引擎不再依赖 `server`。
2. **节流上移**：在 Core 事件中心完成按 `(category, task_id, subkey)` 的合并限频（目标 ≤10 次/秒/任务类型）后，WS 适配器只做自己的连接级订阅与批量发送（可保留现有 200ms 兜底，但不再作为唯一节流）；终态/高优先级事件永不被合并丢弃，`Completed` 等保留终值字段。
3. 统一事件信封并把 `Budget`、`Config`、`Readonly`、`FilesChanged` 等非任务事件纳入；`CoreEventBus` 容量与慢消费者策略（`Lagged(n)` → 重订阅 + 重拉快照，`event_bus.rs:1-75` 已定义）。
4. 快照与序号对齐：`Snapshot` 必须携带 `seq`（与事件总线同源），覆盖范围与列表查询一致（所有账号或按 owner 过滤），并在发布闸门/读模型版本下保证“快照 seq 之后的事件不重不漏”。当前 `get_snapshot` 不能直接复用作 FFI 快照。

### 2.4 错误与响应形状（兼容性硬约束）

| 形状 | 典型 JSON / HTTP | 代表位置 | 使用域 |
|---|---|---|---|
| A. `ApiError` → 非 200 | 状态码 400/401/404/409/500/503；`{code:<HTTP码>, message, details?}`（`details` 仅 Internal）；`AccountNotAvailable`→`{code:400,message:"account_not_available"}`，`ReadonlyMode`→503 `{code:503,message:"readonly_mode"}`；`From<CoreError>` 已映射（`error.rs:151-168`） | `server/error.rs:13-138, 151-168` | accounts、budget、config（大部分）、upload、autobackup、share_sync、encryption_export、web 认证配置 |
| B. `ApiResponse<T>` → HTTP 200 | `{code:0,message:"Success"|"success",data?}`；错误也返回 HTTP 200，如 `{code:401,message:"未登录或客户端未初始化"}`, `{code:500,...}`，删除遇到 errno=132 时 `code:132`，`-6` 给中文重登提示（`file.rs:44-45, 236-245, 582-589`） | `handlers/auth.rs:22-56`；`file.rs:113-117, 240-245`；`share.rs:402-405`；`cloud_dl.rs:72-75`；`cross_account.rs:101-107`；`task_summary.rs:286`；`system.rs:110-113, 123`；`config.rs` 部分写接口 | auth（二维码/当前用户/登出/Cookie 登录）、file、share、cloud_dl、cross_account、部分 config/fs/system、下载/文件夹下载/上传中仍返回 `Json<ApiResponse>` 的成功路径 |
| C. 裸 `StatusCode` 错误 | 401/400/500/404/409，空 body 或框架文本 | `download.rs:112, 119, 164, 292, 306, 338, 371, 404, 447, 470, 475, 576`；`folder_download.rs:94, 107, 119, 153, 176, 316, 337, 369`；`upload.rs:489-493, 506-525, 542-556, 578, 650, 670, 691` | downloads、folders、uploads（部分）、share_sync 已改用 ApiError |
| D. `TransferApiResponse<T>` | `{code,message,data?}`，HTTP 通常 200；业务码常量 `NEED_PASSWORD=1001, INVALID_PASSWORD=1002, SHARE_EXPIRED=1003, SHARE_NOT_FOUND=1004, MANAGER_NOT_READY=1005, TASK_NOT_FOUND=1006, INSUFFICIENT_SPACE=1007, TRANSFER_FAILED=1008, DOWNLOAD_FAILED=1009` | `transfer.rs:13-60, 152-269, 341-429, 497-551` | transfers |
| E. `{success,data,error[,warnings]}` HTTP 200 | 自动备份：`{success,data,error,warnings?}`（`autobackup.rs:488-525`）；加密导出：`{success,data,error}`（`encryption_export.rs:22-46`） | `autobackup.rs`、`encryption_export.rs`（成功时用 `ApiError`/`ApiOk` 混合） | autobackup、encryption export |
| F. `{success,data,error?}` | `share_sync.rs:24-41`；失败经 `ApiError` 返回非 200（`map_share_err` `:66-94`） | 分享同步 |
| G. `FsError` → `{code,message,path?}` + 状态码 | 错码映射：Forbidden/NotFound/BadRequest/Internal，见 `filesystem.rs:29-52` | `/fs/*` |
| H. 只读中间件拒绝 | HTTP 503 `{code:503, message:"readonly_mode"}`（无 details） | `server/middleware/readonly.rs:41-54` | 所有经 `/api/v1` 的 POST/PUT/DELETE/PATCH |
| I. Web 认证失败 | HTTP 419 `{code:419, error:"web_auth_expired", message}` | `web_auth/middleware.rs:41-59, 154-180` | 所有挂 Web 认证的 `/api/v1` 与 web-auth protected 路由 |
| J. 其他 | `/health` `{status:"ok",service:"baidu-netdisk-rust"}`（`main.rs:664-677`）；WS 错误 `{type:"error",code,message}`（`websocket/message.rs:90-96`）；静态资源 fallback | — | — |

**对 Core/适配器设计的含义**

- `CoreError` 只表达传输无关的类别/消息/是否可重试/诊断 details（`core/error.rs:14-152`）。它**不能**直接决定 HTTP 状态或 body 形状：同一个 `InvalidArgument` 在 accounts 返回 400 `ApiError`，在 files 的很多接口却应返回 HTTP 200 `{code:400,...}`，在 transfer 还要变成业务码 `1001/1002/...`。因此每个迁移域需要一个**legacy 响应映射器**（见 3.5），并优先用契约测试锁住现有路由的“HTTP 状态 + JSON 字段 + 文案/code”。
- `From<CoreError> for ApiError`（`error.rs:151-168`）适合 A 类路由；B/C/D/E/F/G 类路由不可直接 `?`，否则状态码/字段/业务码会变化。`AccountUnavailable` 现有 A 类映射丢掉原 message（`error.rs:160`），若账号域测试要求原中文提示需显式核对。
- 现有 `ApiResponse::error` 的 `code` 有时是 HTTP 类似码（400/401/500），有时是百度 errno（132）或转存业务码（1001–1009），需要保留“域内数字码”而不是统一塞进 `CoreErrorCode`。建议 Core 领域返回类型化业务结果/错误（如 `TransferError::NeedPassword`），由适配器转数字码；过渡期可让 `CoreError` 带可选 `legacy_code` 或在 DTO 结果中携带。
- 多处 `ApiResponse` 的 message 大小写不同（auth 成功 `"Success"`、transfer 成功 `"success"`），响应字段有 `skip_serializing_if` 与 rename（如 share 的 camelCase、transfer 的 data 可省略），这些都属于线缆契约，不能因为“统一”而顺手改。

### 2.5 中间件、只读与跨域不变式

- **只读模式**：`readonly_middleware` 只在 `readonly_mode.load(Relaxed)==true` 且方法为 POST/PUT/DELETE/PATCH 时返回 503，GET/HEAD/OPTIONS 放行（`readonly.rs:30-57`）；置位点在启动迁移矩阵失败（`state.rs:585`）。由于 FFI 不经过该中间件，迁移到 Core 的每个写用例必须显式调用 `ensure_writable()`（或由 Core 写入口统一拦截）返回 `CoreError::readonly_mode()`，HTTP 中间件保留只做快速拒绝；同时新增 `ReadonlyChanged` 事件让 Flutter UI 能进入只读告警态。只读原因 `readonly_reason` 现有 `ReadonlyReason{failed_step,last_error,suggestion}`（`state.rs:43-51`）。
- **Web 认证**：`AuthMode::None` 全放行；否则从 `Authorization: Bearer` → Cookie `web_auth_access_token` →（仅 `Upgrade: websocket` 请求）query `access_token` 提取，失败一律 419（`web_auth/middleware.rs:71-183`）。`WebAuthState` 与 `AppState.config` 共享主配置锁，`persist_and_apply_config` 持写锁写 `app.toml`（`web_auth/state.rs:33-40, 84-100`）；`PUT /config` 强制保留服务端 `web_auth` 值，只允许 `/web-auth/config` 修改（`config.rs:261-264`）。结论：WebAuth 属于 HTTP 部署策略，**不迁入 Core 用例**；Core 的 `ConfigService::update` 不应接受修改 `web_auth` 段（或在 Core 层用独立 `WebAuthAdmin` 端口），HTTP 适配器继续在调用前/后保持该字段不变，并把 web-auth 路由保留为独立适配器模块。
- **`active_uid` 唯一写入口与 owner 解析**：切换必须是 `core::accounts::set_active_uid`（`core/accounts.rs:357-401`；`server/helpers.rs:9` re-export）：先持久化 `accounts.json` → 翻 `active_uid` → 同步 legacy 字段 → `rebind_cloud_dl_ws_subscribers` → 广播 `Switched`。创建资源的 owner 解析规则在 `server/extractors.rs:79-105`（`body.uid` → active → 400 `account_not_available`；资源存在性校验）；批量操作 owner 回退在 `server/helpers.rs:25-30`。这些规则目前仍散落在 server helper；Core 迁移应形成 `AccountContext`/`OwnerScope` 统一解析器，避免每域各写一份导致跨账号漏隔离。
- **多账号路由语义并不统一**（必须逐域保留而非“统一修正”）：files 的 list/create_folder 接受显式 uid，但 search/delete/copy/move/rename/下载链接只走 active；share/cloud-dl 只走 active（cloud_dl 显式拒绝非 active uid）；downloads/uploads/transfers/autobackup 支持显式 uid 与跨账号聚合；share-sync 列表默认全部、执行按订阅 `owner_uid`；任务摘要跨全部账号。抽取时把“允许的 owner 模式”写成每域契约与测试。
- **业务口径一致性风险**：`get_all_downloads_mixed` 与 `task_summary` 各自实现文件夹/子任务统计；`qrcode_status` 与 `load_initial_session` 各自初始化。Core 抽取时应先统一口径/依赖注入，再让两个适配入口共享同一用例，否则双 UI（Flutter/Web）会展示不同结果。

### 2.6 全局 static / OnceLock / 进程级单例

| 项 | 位置 | 影响 / Core 化要求 |
|---|---|---|
| `APP_CONFIG_PATH = "config/app.toml"` 等 | `config/mod.rs:24`；使用处包括 `state.rs:399`、`main.rs:94,216`、`config.rs` 多处、`autobackup.rs:1045`、`budget.rs:149,205`、`transfer/manager.rs:1646`、`core/accounts.rs:429` | 单数据根假设；Core 需 `DataPaths`（见 `audit-paths-platform.md`），`ConfigService`/账户清理等不得直连全局常量。 |
| 相对路径硬编码 | `state.rs:396,402,504-505`（`"config"`、`session.json`、`accounts.json`）；`web_auth/store.rs:11`（`config/auth.json`）；`cross_account/mod.rs:47`（`config/cross_account_shares.json`）；`uploader/manager.rs:704`（`config/temp`）；`config/mod.rs:478,482,1044`（默认 temp/autobackup/db 路径） | 依赖进程 cwd；桌面/移动宿主不可依赖 cwd；在 `DataPaths` 完成前 `core/runtime.rs:298-316` 以 `set_current_dir` 过渡，导致同进程只允许一个 Core（`ACTIVE`，`:25, 79-95`）。 |
| `notification::NOTIFIER: LazyLock<Notifier>` | `notification/mod.rs:229-258`；inspector 在 `state.rs:669` 注册；`remember_context` 进程级待登记表（`:287-311`） | 通知配置/去重/待登记上下文/inspector 全局共享；重复 init/Core 重启后会指向旧 `AppState` 或泄漏上一次状态。目标：NotificationService 归 Core 持有，去掉 `LazyLock` 或允许重置。 |
| `transfer::temp_cleanup::{INSTANCE_ID: OnceLock<String>, RECOVERY_DONE: AtomicBool}` | `transfer/temp_cleanup.rs:43-44`；`state.rs:402` 初始化；`mark_recovery_done` 在恢复任务后调用 | 进程生命周期内不可重置；多 Core/测试/嵌入式热重启会沿用第一次实例 ID 与恢复标志。应归 Core 实例持有并支持注入。 |
| `static STARTED: AtomicBool` × 2 | `state.rs:1153`（孤儿临目录清扫循环）、`:1224`（已结束任务回收循环） | 进程内只启动一次且无取消句柄；Core shutdown 后不能重新启动这些循环，测试互相污染。改用 Core 持有的 `JoinHandle`+`CancellationToken`。 |
| 无句柄后台任务 | VIP 6h 刷新循环（`core/runtime.rs:171-181`）、孤儿清扫/回收循环（`state.rs:1151,1220` 起）、`spawn_job`（`cross_account/mod.rs:306`）、WS `start_batch_sender`（`websocket/manager.rs:621`，`running` 标志可停）、`memory_monitor.start`、`FolderDownloadManager::start_pending_refill_loop` 等 | 无统一取消/回收，shutdown 不完整；嵌入式宿主需要可停止并幂等重启的 Core 生命周期。 |
| 进程级“单例”管理器 | `AutoBackupManager` 进程级单例通过 `autobackup_managers` 池回退任意实例（`state.rs:2907` 注释/`force_delete_account` 处理）；`FolderDownloadManager` 机器单例（`state.rs:289`） | 多账号共享依赖与 sender 绑定；抽取时不要改成“每账号一个自动备份管理器”而破坏现有配置/任务归属。Core 应显式建模机器级单例与 per-uid 实例。 |
| 平台/环境探测 | `EnvDetector::is_docker`、linux `DISPLAY/WAYLAND_DISPLAY`、`/proc/sys/fs/inotify/max_user_watches`（`system.rs:49-66`；`autobackup.rs:767-847`）；`current_exe()` 探测前端（`main.rs:35-87`） | 平台行为需通过适配端口注入；Core 不直接读进程环境/cwd。 |
| HTTP 中间件/状态无关的全局配置 | `WebAuthState` 每次 `init_web_auth_state` 新建，但它用 `DEFAULT_AUTH_STORE_PATH` 与共享 `AppConfig`（`main.rs:112-166`）；JWT secret 自动生成/内存中 | 仅 HTTP 部署层持有；Core 不应依赖 `WebAuthState`。 |

---

## 3. 推荐首批垂直切片与 Core 用例 API 草案

### 3.1 切片选型

**现状衔接**：工作树中已有并行完成的 `core/runtime.rs`、`core/accounts.rs`（列表/切换/删除/登出/登录后激活的半成品），以及 `CoreError`/`CoreEventBus`。它们是本审计的“第 0 片骨架”，但仍带 `&AppState` 与 `Core::state()` 逃逸口。下面推荐在其上继续：

| 候选域 | 业务价值 | 耦合度/风险 | 建议 |
|---|---|---|---|
| **系统与配置域**（`config.rs` 14 路由，含 `/proxy/*`；`system.rs`/watch 能力与只读状态；`/config/autobackup/trigger` 归自动备份域） | 所有设置页、代理、通知、窗口初始化都依赖；配置是 `AppState::new` 的第一个输入 | 中：`update_config` 热应用面广，但无任务事件/历史迁移问题，容易用 golden 测试锁定；适合作为第一个切片验证“handler 变薄 + Core 状态/端口 + 适配器错误映射”全链路 | **首批切片 1**（先做读/推荐/重置/最近目录/默认目录/通知/代理状态与测试；`update_config` 管线作为同域核心同步完成） |
| **文件与网盘域**（`file.rs` 8 路由） | Flutter 首屏必需（浏览/搜索/下载链接/建目录/删/复制/移动/重命名） | 中低：逻辑大多是对 `NetdiskClient` 的调用 + 自愈重试/加密映射/路径校验；不涉及 per-uid 任务池与后台循环；可同时验证 `AccountContext`、错误映射、DTO 复用 | **首批切片 2** |
| 认证与账号域（登录/二维码/Cookie） | 必需 | 高：`qrcode_status` 内含整套 Manager 构造/注册/事件；与 per-uid 池、自动备份/分享同步/离线初始化强耦合；账号 CRUD 已有骨架但登录编排未收口 | 紧随首批（第 3 片），先完成登录编排与 `load_initial_session` 合并；不要将其作为第一个切片 |
| 任务域（下载/上传/转存/文件夹） | 核心功能 | 高：依赖事件流、进度口径、持久化/WAL 恢复、槽位/预算、通知；需要事件中心与快照协议先稳定 | 放到事件/快照协议完成后的波次；先迁只读列表/查询，再迁控制命令 |
| 自动备份/分享同步 | 高级功能 | 很高：大型状态机、进程级单例、调度器/监听器、启动恢复 | 最后一批；先只迁配置 CRUD/只读查询，保留管理器为 Core 领域服务 |

### 3.2 公共契约（在现有 `core` 骨架上补齐）

现有可用类型（并行改动已落地）：`CoreError{code,message,retryable,details}`、`CoreErrorCode`（`InvalidArgument/NotAuthenticated/SessionExpired/NotFound/Conflict/AccountUnavailable/ReadonlyMode/Internal`，`core/error.rs:14-152`）、`CoreEventBus/CoreEventEnvelope{seq,event}`（`core/event_bus.rs:21-75`）、`Core::{start,shutdown,status,subscribe_events,latest_event_seq,list_accounts,switch_account,delete_account,logout}`（`core/runtime.rs:79-295`）。建议新增/演进：

```rust
// 运行时（签名示意；前 4 个已在 core/runtime.rs 中存在）
impl Core {
    pub async fn start(options: CoreInitOptions) -> CoreResult<Self>;
    pub async fn shutdown(&self) -> CoreResult<()>;
    pub async fn status(&self) -> CoreResult<CoreStatus>;
    pub fn subscribe_events(&self) -> broadcast::Receiver<CoreEventEnvelope>;

    // 新增：先订阅、再取带序号快照（详见 3.6）
    pub async fn subscribe_with_snapshot(&self, req: SnapshotRequest)
        -> CoreResult<(EventSubscription, CoreSnapshot)>;
    pub async fn snapshot(&self, req: SnapshotRequest) -> CoreResult<CoreSnapshot>;

    // 新增域服务访问器（Core 内部持有 Arc<...Service>，不把 AppState 暴露给 FFI）
    pub fn system(&self) -> &SystemService;
    pub fn config(&self) -> &ConfigService;
    pub fn files(&self) -> &FilesService;
}

// 事件从“只装 TaskEvent 的旁路”演进为可承载非任务事件（保留 TaskEvent 序列化形状）
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "category", content = "event", rename_all = "snake_case")]
pub enum CoreEvent {
    Task(crate::server::events::TaskEvent), // 过渡期复用，最终 TaskEvent 移到 core::events 并 re-export
    Budget(crate::server::events::BudgetEvent),
    Config(ConfigEvent),
    Readonly(ReadonlyEvent),
    // 后续：Files(FilesEvent) / Session(SessionEvent) ...
}
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CoreEventEnvelope { pub seq: u64, pub event: CoreEvent } // seq 从 1 单调递增
```

> 说明：当前 `core/event_bus.rs` 的 `CoreEventEnvelope.event` 类型是 `TaskEvent`；在 FFI 类型冻结前改为 `CoreEvent`（或给总线加第二个泛型通道）是低成本的，否则 `Budget/Config/Readonly` 只能继续绕开 Core 总线。`Task` 的 JSON 主体保持现有 `{"category":"download","event":{"event_type":...}}` 不变。

### 3.3 切片 1：系统与配置域 API 草案

**职责边界**：`ConfigService` 拥有配置校验、持久化、版本化与热应用编排；`SystemService` 拥有应用状态/系统能力（打开文件夹、watch 能力）。HTTP 适配器只做 `Json/Query` 提取、loopback 策略、与旧响应包装/错误码映射；Web 认证配置不属于本切片。

```rust
// ---------- 公共 DTO ----------
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ReadonlyReasonDto { pub failed_step: String, pub last_error: String, pub suggestion: String }
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ReadonlyStatus { pub readonly: bool, pub reason: Option<ReadonlyReasonDto> }
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ConfigRevision(pub u64);

// ---------- SystemService ----------
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SystemCapabilities {
    pub open_folder: OpenFolderCapability, // { supported, reason? }
    pub watch: WatchCapability,            // 现 autobackup::get_watch_capability 的 DTO
}

#[derive(Debug, Clone)]
pub struct SystemService { /* core state handles + FileManagerOpener 端口 */ }
impl SystemService {
    /// 启动/健康/只读/活动账号/事件序号的产品化状态（Core::status 已有一版，可复用）
    pub async fn status(&self) -> CoreResult<CoreStatus>;
    pub async fn capabilities(&self) -> CoreResult<SystemCapabilities>;
    /// 仅做宿主能力与路径校验后调用注入的系统端口；不判断 HTTP peer（由 HTTP 适配器先做 loopback 校验）
    pub async fn open_folder(&self, path: &str) -> CoreResult<()>;
    /// 只读状态诊断（HTTP/FFI 均可用）
    pub async fn readonly_status(&self) -> CoreResult<ReadonlyStatus>;
}

// ---------- ConfigService ----------
#[derive(Debug, Clone)]
pub struct ConfigService { /* config lock/store + ConfigApplier + runtime handles */ }

/// 兼容现有 PUT /config：请求是完整/部分 JSON，必须保留“缺省字段 vs 显式空值”的语义
#[derive(Debug, Clone)]
pub struct UpdateConfigRequest { pub raw: serde_json::Value }
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ConfigUpdateResult { pub revision: u64, pub path_validation: PathValidationResult }
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RecommendedConfigView {
    pub vip_type: u32, pub vip_name: String,
    pub recommended: VipRecommendedConfig, pub warnings: Vec<String>,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RecentDirRequest { pub dir_type: RecentDirKind, pub path: String }
#[derive(Debug, Clone, Serialize, Deserialize)]
pub enum RecentDirKind { Download, Upload }
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SetDefaultDownloadDirRequest { pub path: String }
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SetDefaultDownloadAccountRequest { pub uid: Option<u64> }
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TransferConfigView {
    pub default_behavior: String,
    pub recent_save_fs_id: Option<u64>,
    pub recent_save_path: Option<String>,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UpdateTransferConfigRequest {
    pub default_behavior: Option<String>,
    pub recent_save_fs_id: Option<u64>,
    pub recent_save_path: Option<String>,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NotificationTestResult { pub success: bool, pub results: Vec<ChannelSendResult> }
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ProxyStatusView { pub status: ProxyRuntimeStatus, pub flap_count: u32, pub next_probe_in_secs: Option<u64> }
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ProxyTestResult { pub success: bool, pub latency_ms: Option<u64>, pub error: Option<String> }

impl ConfigService {
    pub async fn get(&self) -> CoreResult<AppConfig>; // 现状 HTTP GET /config 返回完整 AppConfig，兼容优先
    pub async fn update(&self, req: UpdateConfigRequest) -> CoreResult<ConfigUpdateResult>;
    pub async fn recommended(&self) -> CoreResult<RecommendedConfigView>;
    pub async fn reset_to_recommended(&self) -> CoreResult<()>;
    pub async fn update_recent_dir(&self, req: RecentDirRequest) -> CoreResult<()>;
    pub async fn set_default_download_dir(&self, req: SetDefaultDownloadDirRequest) -> CoreResult<()>;
    pub async fn set_default_download_account(&self, req: SetDefaultDownloadAccountRequest) -> CoreResult<()>;
    pub async fn get_transfer_config(&self) -> CoreResult<TransferConfigView>;
    pub async fn update_transfer_config(&self, req: UpdateTransferConfigRequest) -> CoreResult<()>;
    pub async fn get_notification(&self) -> CoreResult<NotificationConfig>;
    pub async fn update_notification(&self, cfg: NotificationConfig) -> CoreResult<NotificationConfig>;
    pub async fn test_notification(&self, draft: Option<NotificationConfig>) -> CoreResult<NotificationTestResult>;
    pub async fn proxy_status(&self) -> CoreResult<ProxyStatusView>;
    pub async fn test_proxy(&self, proxy: ProxyConfig) -> CoreResult<ProxyTestResult>;
}
```

**`ConfigService::update` 内部必须保持的现网语义**（全部由现有 handler 行为反推）：

1. 解析 `AppConfig`（格式不合法 → `InvalidArgument`，对应旧 HTTP 400）。
2. 校验 download/upload 的 `max_global_threads/chunk_size_mb/max_concurrent_tasks > 0`；代理 `validate()`；通知 `validate()`；share_sync `validate()`；VIP 推荐越权只告警不拒绝（`config.rs:199-279`）。
3. 在写锁内保留服务端 `web_auth`；保留请求未包含的 `notification` 段和正则预设字段（`:255-291, 1139-1151`）；原子落盘成功后才更新内存（`:281-289`）。
4. 保存后按账号 effective 配置更新所有 per-uid Download/Upload manager（`:293-390`）、`FolderDownloadManager.download_dir`（`:341-349`）；`update_transfer_config` 另行更新 TransferManager 配置（`:943-951`）。
5. 代理发生变更时执行级联热更新（`config.rs:392-633`）：通知 `fallback_mgr.on_user_config_change` → 重建 `QRCodeAuth`、active `NetdiskClient` → 更新所有 DownloadEngine/UploadManager/TransferManager/ClientPool/CloudDlMonitor/FolderDownloadManager → `probe_proxy` 失败则按 `allow_fallback` 执行回退或标状态。
6. 通知配置更新即 `notification::apply_config`（`:289, :1020`）；测试通知不修改已保存配置（`test_notification` `:1045-1078`）。
7. 只读模式下所有写用例（更新、重置、最近目录、默认目录、通知保存、代理/通知测试? 注意只读中间件按 HTTP 方法拦截 POST/PUT/PATCH/DELETE，连“测试通知/测试代理”这类纯无副作用 POST 也被挡；Core 侧若要求完全相同，必须在用例入口按同样规则判定是否“写请求”，或把该策略留给 HTTP 适配器；推荐 Core 区分 `ensure_writable` 只在持久化写用例调用，测试类不拦，HTTP 中间件保留旧行为）——此差异需与产品确认并在契约测试中固定。
8. 更新成功后发布 `ConfigEvent::Changed{revision, sections}`；只读状态变化发布 `ReadonlyEvent`。

**HTTP 委托示意**：`PUT /config` handler 仍接收 `Json<serde_json::Value>`，构造 `UpdateConfigRequest{raw}` → `core.config().update(req).await` → 成功映射回 `ApiResponse{code:0,message:"Success",data:ConfigUpdateResponse{message:"配置已更新",path_validation}}`；失败若旧行为是 `ApiError`（400/500）则用 `ApiError::from(CoreError)`，若旧行为是 HTTP 200 `ApiResponse::error` 的路由（如 `get_recommended_config` 本身不返回业务错）按域映射。对 `get_transfer_config` 保持“GET 内校验最近路径并写回清空”的副作用（移入 Core 用例，适配器无感）。

### 3.4 切片 2：文件与网盘域 API 草案

**请求/响应 DTO（核心部分）**

```rust
#[derive(Debug, Clone, Deserialize)]
pub struct FileListRequest {
    pub owner: Option<u64>,   // None = active；保留现有 list 的显式 uid 路由语义
    pub dir: String, pub page: u32, pub page_size: u32,
    pub order: String, pub desc: bool,
}
#[derive(Debug, Clone, Serialize)]
pub struct FileEntryView {
    #[serde(flatten)] pub file: crate::netdisk::FileItem,
    pub is_encrypted: bool,
    pub is_encrypted_folder: bool,
    #[serde(skip_serializing_if = "Option::is_none")] pub original_name: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")] pub original_size: Option<u64>,
}
#[derive(Debug, Clone, Serialize)]
pub struct FileListResponse {
    pub list: Vec<FileEntryView>, pub dir: String, pub page: u32,
    pub total: usize, pub has_more: bool,
}
#[derive(Debug, Clone, Deserialize)]
pub struct SearchFilesRequest { pub key: String, pub page: u32, pub num: u32, pub recursion: i32 }
#[derive(Debug, Clone, Serialize)]
pub struct SearchFilesResponse { pub list: Vec<FileEntryView>, pub has_more: bool }
#[derive(Debug, Clone, Deserialize)]
pub struct GetDownloadUrlRequest { pub fs_id: u64, pub path: String }
#[derive(Debug, Clone, Serialize)]
pub struct DownloadUrlResponse { pub fs_id: u64, pub url: String }
#[derive(Debug, Clone, Deserialize)]
pub struct CreateFolderRequest { pub owner: Option<u64>, pub path: String }
#[derive(Debug, Clone, Serialize)]
pub struct FolderInfo { pub fs_id: u64, pub path: String, pub isdir: i32 }
#[derive(Debug, Clone, Deserialize)]
pub struct DeleteFilesRequest { pub paths: Vec<String> }
#[derive(Debug, Clone, Serialize)]
pub struct DeleteFilesResponse { pub deleted_count: usize, pub failed_paths: Vec<String> }
#[derive(Debug, Clone, Deserialize)]
pub struct FileOperationRequest { pub items: Vec<crate::netdisk::FileOperationItem>, pub ondup: Option<crate::netdisk::OnDup> }
#[derive(Debug, Clone, Deserialize)]
pub struct RenameFileRequest { pub item: crate::netdisk::RenameItem }
```

**服务签名与契约**

```rust
#[derive(Debug, Clone)]
pub struct FilesService { /* AccountContext + NetdiskClient 端口 + 加密索引端口 + 配置端口 */ }

impl FilesService {
    /// 目录列表：显式 owner 优先，否则 active；叠加加密文件/文件夹映射。
    /// - errno=-6：对目标账号执行一次 warmup 后重试；仍失败 → SessionExpired（message 取旧 ERRNO_MINUS6_HINT）
    /// - 未登录/无 client → NotAuthenticated；目录参数由旧 handler 的默认值补齐在适配器或 DTO 默认中
    pub async fn list(&self, req: FileListRequest) -> CoreResult<FileListResponse>;

    /// 搜索：现状只走 active 账号、仅做加密文件映射（不解析加密文件夹 original_name）
    pub async fn search(&self, req: SearchFilesRequest) -> CoreResult<SearchFilesResponse>;

    /// 取下载链接：active 账号，返回 url；未登录 → NotAuthenticated
    pub async fn download_url(&self, req: GetDownloadUrlRequest) -> CoreResult<DownloadUrlResponse>;

    /// 建目录：owner 可选（默认 active）；路径必须以 `/` 开头；-6 预热重试一次
    pub async fn create_folder(&self, req: CreateFolderRequest) -> CoreResult<FolderInfo>;

    /// 删除：路径非空且均以 `/` 开头；-6 预热重试一次；成功后保持旧行为等待异步删除生效（移入用例）
    /// 业务 errno=132 等由适配器/领域错误保留原 code 与 message。
    pub async fn delete(&self, req: DeleteFilesRequest) -> CoreResult<DeleteFilesResponse>;

    /// copy/move/rename：路径/文件名/根目录/加密命名/同父目录等校验在 Core；
    /// 业务失败仍作为 Ok(FileOperationOutcome::Failed{..})，不转成 CoreError（保持旧 200+success 响应）。
    pub async fn copy(&self, req: FileOperationRequest) -> CoreResult<FileOperationOutcome>;
    pub async fn move_items(&self, req: FileOperationRequest) -> CoreResult<FileOperationOutcome>;
    pub async fn rename(&self, req: RenameFileRequest) -> CoreResult<FileOperationOutcome>;
}

/// 文件域新增事件（只进 Core/FFI，不要求旧 WS 广播，避免改变旧契约）
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "event_type", rename_all = "snake_case")]
pub enum FilesEvent {
    Changed { owner_uid: Option<u64>, paths: Vec<String>, operation: FilesOperation },
}
```

**错误/事件约定**：`InvalidArgument` 保留旧中文校验消息（如“路径必须以 / 开头”“加密文件/文件夹禁止移动或复制”）；`NotAuthenticated`、`SessionExpired`、`Internal` 按 2.4 B/C 类由适配器映射；`copy/move/rename` 的逐项 `Failed` 内部含 `errno/task_errno/authwidget/failed_items` 等继续使用 `FileOperationOutcome`；`-6/111` 仅触发一次 warmup 重试，132 不重试（`file.rs:941-950`）。文件变更目前没有 WS 事件，新增 `FilesEvent` 可让 Flutter 列表在删除/移动后失效重拉，而 HTTP/WS 适配器默认不下发，保持兼容。

### 3.5 让旧 handler 委托 Core 且保持 HTTP 兼容

1. **路由与提取器不动**：路径、方法、`Path/Query/Json` 提取与 `State<Core>`/`HttpState` 保持；旧 handler 的 DTO 改名/移入适配器，字段名、serde alias（如 `uid`/`owner_uid`）、默认值、校验先后与文案保持不变。
2. **handler 只做四步**：提取参数 → 转换为 Core DTO → 调 Core 用例 → 把结果/错误映射成旧响应。示例（B/C 类混合接口的典型写法）：

```rust
pub async fn create_folder(
    State(core): State<Core>, Json(req): Json<CreateFolderRequest>,
) -> Result<Json<ApiResponse<FolderInfo>>, StatusCode> {
    match core.files().create_folder(req.into()).await {
        Ok(info) => Ok(Json(ApiResponse::success(info))),
        Err(e) if e.code == CoreErrorCode::NotAuthenticated => {
            Ok(Json(ApiResponse::error(401, "未登录或客户端未初始化".to_string())))
        }
        Err(e) if e.code == CoreErrorCode::SessionExpired => {
            Ok(Json(ApiResponse::error(500, e.message))) // 旧 ERRNO_MINUS6_HINT
        }
        Err(e) if e.code == CoreErrorCode::InvalidArgument => {
            Ok(Json(ApiResponse::error(400, e.message)))
        }
        Err(e) => Ok(Json(ApiResponse::error(500, e.message))),
    }
}
```

   - A 类路由（accounts/budget/config 主路径等）可直接 `core.xxx().await.map_err(ApiError::from)?`，保留非 200 `{code,message,details?}`。
   - B 类（`ApiResponse` HTTP 200 业务错）必须逐一映射为原有 `code/message`；不要用 `ApiError` 导致 HTTP 状态变化。
   - C 类裸 `StatusCode`（downloads/folders 等）保留原 `Result<..., StatusCode>` 与 404/409 分支语义；把“任务存在性/状态冲突”作为 `CoreErrorCode::NotFound/Conflict`，由适配器决定映射为 404/409。
   - D 类 `TransferApiResponse` 业务码 1001–1009/E 类/F 类/G 类/I 类分别使用独立映射函数/`IntoResponse`，不要共享一个“万能错误映射”。
   - Web 认证/只读中间件仍保留在 Axum 层；Core 写用例内部另有 `ensure_writable()` 兜底（FFI 不走中间件）。Web 认证失败 419 与只读 503 的 JSON 均保持原样。
3. **过渡期状态注入**：未迁移 router 仍需要 `State<AppState>`。过渡可采用 `HttpState { core: Core, app_state: AppState, web_auth: Arc<WebAuthState> }` 或同时挂 `Extension<Core>`；迁移完成一个域后立即删该域的旧 handler 逻辑与旧 helper 调用，避免双实现。账号域现有“`core/accounts.rs` 接收 `&AppState` + handler `State<AppState>`”是过渡样板，下一步应换成 Core 自有状态或 `Core::accounts()` 服务句柄。
4. **契约测试先于重构**：对每个迁移路由建立 golden 测试（方法+路径+请求体 → 期望 HTTP 状态、响应 JSON 精确字段/错误 code/message；使用 WireMock/本地 HTTP mock 百度接口或抽 `NetdiskClient` trait 以便 Core 单测）。至少覆盖：未登录、无 client、errno=-6 重试成功/失败、参数非法、正常分页、跨账号 uid、只读模式、批量/部分失败。当前仓库已有 inline 单测和 `backend/tests/core_runtime.rs` 的 Core 生命周期测试，但尚缺全路由 HTTP 契约套件，需要补。

### 3.6 事件与快照对齐协议（首批必须实现的公共能力）

```rust
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SnapshotRequest {
    pub include_accounts: bool,
    pub include_config: bool,
    pub include_tasks: bool, // 首期可仅支持 false/空任务；后续接入时扩展
}
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CoreSnapshot {
    pub seq: u64, // 与 CoreEventEnvelope.seq 同源：快照包含此序号及之前的所有事件效果
    pub status: CoreStatus,
    pub accounts: Option<AccountList>,
    pub config_revision: Option<u64>,
    pub downloads: Vec<DownloadTask>, pub folders: Vec<FolderDownload>,
    pub uploads: Vec<UploadTask>, pub transfers: Vec<TransferTask>,
    // 后续：备份/分享同步/离线任务...
}
pub struct EventSubscription { /* 包装 broadcast::Receiver<CoreEventEnvelope> */ }
impl EventSubscription {
    pub async fn recv(&mut self) -> CoreResult<CoreEventEnvelope>; // Lagged(n) → retryable Err，由上层重拉快照
}
```

- 客户端协议：先 `subscribe_with_snapshot`（内部先订阅再取快照，返回 `(sub, snapshot)`）→ 应用快照并记住 `snapshot.seq` → 循环收事件，丢弃 `seq <= snapshot.seq`，应用 `seq > snapshot.seq`；若收到 `Lagged` 或 `seq` 不连续，重新调用 `subscribe_with_snapshot` 全量对齐。服务端须保证快照与事件发布在同一读模型版本/发布闸门下线性化，不能简单“先取 seq 再随便读 managers”。如果首期暂时做不到任务快照线性化，至少对 `Config`/`Account`/`Readonly` 这些低频状态实现该协议，并在文档/FFI 中把任务快照标为后续交付，避免把现有 `get_snapshot` 当正式契约。
- 事件限频：Core 事件中心按 `(category, task_id, subkey)` 合并进度事件（参考现 `get_throttle_key` `websocket/manager.rs:391-400`），目标 ≤10 次/秒/任务类型；高优先级/终态不丢弃；完成事件保留 `downloaded_size/total_size`（`events/types.rs:87-105`）；WS 适配器可保留连接级 pending/批量逻辑作为第二道闸门（并把其 `should_send_event` 订阅过滤逻辑迁到 WS 适配器，不进入 Core 业务）。

---

## 4. 全量迁移顺序与每域验收要点

### 4.1 通用验收门禁（每个域都必须满足）

- 路由路径/方法/请求字段（含 alias、默认值）与响应 HTTP 状态、JSON 字段名/省略规则、成功与错误 `code`/文案保持一致；旧前端关键流程回归通过。
- handler 中不再出现业务分支/直接引擎编排/直接文件 IO/锁；只允许 DTO 转换、调用 Core、错误/响应映射、传输层鉴权。
- Core 用例有独立测试（不启动 Axum、不绑端口，临时数据目录与 mock 网盘客户端）；至少覆盖 happy path、未登录、参数非法、业务冲突、`-6` 重试、只读拦截、跨账号隔离。
- 多账号：显式 owner/缺省 active/聚合列表的既有语义逐路由对齐；不引入新的串号/漏过滤。
- 事件契约：该域产生的事件进入 Core 事件中心；若有状态变化，FFI 订阅能收到且序号单调；若该域影响快照，快照口径与列表查询一致。
- `cargo check`/`cargo test` 通过（当前工作树并行改动完成后执行）；FFI 暴露该域用例前做一次桥接冒烟（事件/错误类型可编解码）。

### 4.2 域顺序与每域验收要点

| 顺序 | 域 | 迁移时点/前置 | 验收要点 |
|---:|---|---|---|
| 0 | **基础（非业务域）**：事件中心、快照/seq、Core 自有状态与依赖端口、DataPaths、错误/响应映射规范、只读守卫 | 立即；在任务域之前必须完成；并行已启动 runtime/event_bus 骨架 | 事件类型/发布 API 不再依赖 `WebSocketManager`；无 WS 连接时 FFI 仍收事件并触发通知；预算/配置/只读事件上总线；原始进度事件在 Core 合并限频；`subscribe_with_snapshot` 有乱序/滞后/重连测试；`AppState` 不再作为 Core 用例入参或 `Core::state()` 不再被新用例使用；`STARTED`/`NOTIFIER`/`INSTANCE_ID`/`ACTIVE` 可随 Core 实例创建销毁；Core 启停可重复（至少 shutdown 后新实例在测试可用）。 |
| 1 | **系统与配置（首批 1）**：`/config*`（不含 `/config/autobackup/trigger`）、`/proxy/*`、`/system/watch-capability`、`/system/open-folder`、只读状态 | 基础 0 的最低限度（`CoreStatus`、ConfigService 端口）；无需任务事件 | `ConfigService::update` 的 4 类保留字段/校验/落盘/热应用全链路一致；代理变更 7 步级联与失败回退有测试；通知配置热应用/测试无副作用；最近目录/默认目录/默认下载账号/转存配置行为与边角错误一致；`GET /config/transfer` 清理陈旧最近目录副作用保留；只读状态读写与 `ReadonlyMode` 在 Core/FFI 同样生效；`open-folder` loopback 策略只在 HTTP 层、Core 有平台端口模拟；`watch-capability` 不再硬编码于 handler；事件 `ConfigChanged{revision}`/`ReadonlyChanged` 可收；HTTP 失败形状（A/B/C 类各自）无变化。 |
| 2 | **文件与网盘（首批 2）**：`/files`、`/files/search`、`/files/download`、`/files/folder`、`/files/delete`、`/files/copy`、`/files/move`、`/files/rename` | 基础 0 的 AccountContext + 会话预热端口；切片 1 的 ConfigService（若 delete 等无需 config 可并行） | 目录/搜索响应加密映射一致（含加密文件夹 original_name 仅目录列表解析的现状）；复制/移动/重命名全部路径/文件名/加密保护/同父目录规则单测全覆盖（保留现有 `filemanager_validation_tests` 并迁到 Core）；`-6/111` 只重试一次、132 不重试且业务码透传；删除 1s 异步等待只保留一次；`copy/move/rename` 业务失败仍是 200+success+Failed 而非 `CoreError`；uid 路由语义逐接口与现状一致（search/delete/copy/move/rename 仍 active-only，list/create_folder 才接受显式 uid）；未登录/无 client/非法参数映射回原 `ApiResponse` code 或 `StatusCode`；`-6` 中文提示与删除 132 code 的契约测试通过。 |
| 3 | **认证与账号收口**：`/auth/qrcode/generate`、`/auth/qrcode/status`、`/auth/cookie/login`、`/auth/user`、`/auth/logout` + `/accounts/*`（并行已完成列表/切换/删除/登出主体） | 基础 0 的 Core 状态/服务句柄；Manager 构造工厂（`AccountRuntimeFactory`）从 `AppState`/Core runtime 抽出；与切片 1 无硬依赖 | `qrcode_status` 的“已有活跃账号短路/BDUSS 校验/未登录初始化”与 `add:true` 语义不变；二维码登录与 Cookie 登录都调用同一个 `activate/login_session` Core 用例（不再在 handler 构造管理器）；预热失败但会话保留、Cookie 登录返回 message 逻辑（`auth.rs:743-763`）保持；`add_account_and_activate` 的持久化→预算→切换→广播→VIP 刷新顺序保持；`current_user` 仍脱敏（PublicUserInfo）不泄漏凭据；logout 清 legacy + 删除当前账号；账号用例不再接收 `&AppState`/`Core::state()`；账号事件 `Switched/ListChanged` 仍通过 Core 总线+WS 到达；`core/accounts` 与 handler 既有测试/新契约测试通过。 |
| 4 | **配额与账号自定义配置**：`/budget`、`/config/multi_account_budget`、`/config/vip_recommended`、`/accounts/:uid/custom_config` | 账号域（3）与配置热应用管线（1）；BudgetScheduler/Manager 句柄归 Core | snapshot→DTO 不变；0 值拒绝、部分更新 merge、`auto_apply_recommended` 切换触发本地线程/并发热更新与预算重算的 diff 规则逐条测试；VIP 推荐更新批量热更 auto 账号 manager；`BudgetRecomputed`/`UsageSnapshot` 进入 Core 事件总线（`Budget` 事件被 FFI 收到且旧 WS `Budget` 消息不变）；只读模式拦截；账号不存在 404 `ApiError` 不变。 |
| 5 | **分享管理**：`/shares*` 5 路由 | 基础 0（AccountContext）；无需任务事件 | 有效期/提取码校验、随机 pwd、`-6` 重试一次、批量改期去重/上限/逐条结果/过期时间换算与原 `ApiResponse` 形状全部对齐；错误 errno 原样透传；只读账号/活跃账号语义仅 active（在迁移说明中固定，不扩权）；分享操作无遗留隐藏副作用。 |
| 6 | **离线下载**：`/cloud-dl/*` 7 路由 | 基础 0 + 账户域（3）；CloudDlMonitor 端口归 Core | active-only 创建拒绝跨 uid 的 400 文案保留；auto_download 注册 monitor 的懒初始化及“任务已创建但监控失败”的半成功错误保留；列表/查询 stamp `owner_uid`；取消/删除/清空/刷新仅 active client；监控订阅计数在切号/删号时行为不变（`rebind_cloud_dl_ws_subscribers`）；HTTP 200 `ApiResponse` 业务错形状不变。 |
| 7 | **跨账号搬运**：`/cross-account/jobs*` | 账户域 + 转存/下载/上传 manager 尚未 Core 化也可先封装为端口 | 路径归一化/同父目录/拒绝同账号/账号在线与目标 TransferManager 检查逐条测试；后台 job 生命周期、进程内任务表与台账文件路径（DataPaths）纳入 Core；任务查询/列表返回结构不变；任务事件若新增仅走 FFI/Core，不改旧 WS。 |
| 8 | **转存与分享预览**：`/transfers*` 8 路由 | 账号域、分享解析抽取（见 9 的 share_sync preview_tree 可复用）；TransferManager 作为 Core 领域服务 | 提取码/过期/空间不足等错误由类型化领域错误映射回 1001–1009（不再靠文本 contains；保留现行文案）；`remember_recent_dir` 仅在 effective==active 时生效；列表 live-first 去重排序与 `is_share_direct_download` 过滤不变；`get/delete/cancel` 找不到归属时的回退行为明确并有测试；孤儿清理选项 `include_foreign` 与部分成功结果形状不变；`TransferApiResponse` 形状/HTTP 状态不变。 |
| 9 | **下载与文件夹下载**：`/downloads*`（含 folders 与 mixed/active）21 条注册 | 基础 0 已稳定（事件/快照/终态、tasks 恢复），账号域，ConfigService 默认冲突策略/目录 | 创建单/批量（文件+文件夹混合）语义、跳过 `"skipped"` 返回、默认策略来源、目标目录创建、每项失败聚合；控制命令 404/409 判定与批量 owner 过滤/逐条失败结果不变；混合列表聚合口径移入 Core 并与列表/摘要统一；文件夹取消后删除记录顺序、`blocking_read` 移除；任务事件（Created/Progress/Completed/Failed/Paused/Resumed/Deleted/Skipped…）经 Core 事件中心节流后仍满足旧 WS 所有字段与订阅过滤；FFI 快照含跨账号一致口吻；恢复/持久化 WAL、槽位/预算释放、切号/删号清理回归通过。 |
| 10 | **上传与扫描**：`/uploads*` 15 路由 | 切片 2 的 Filesystem/PathGuard 能力、基础 0、账号域、Config | 单文件/文件夹扫描/批量上传创建与 uid 路由（含显式 uid 不存在 400）；PathGuard 校验、白名单符号链接策略、`skip_rapid_upload`/默认冲突策略；pause/resume 409；扫描状态与取消；批量 owner 校验；事件（Scan/Upload Created/Progress/Completed/Failed/Paused/Resumed/…）节流与终态；路径/大文件后续移动端适配明确列为端口扩展而非改 Core 规则。 |
| 11 | **任务摘要**：`/tasks/summary` | 下载/文件夹/上传域（9、10）与历史库只读端口 | 摘要所有口径（文件夹算 1 项、取消文件夹不计、跳过字节计入、历史库去重、备份/内部文件夹排除、速度聚合）与列表页一致；单测从 handler 移到 Core 后仍覆盖全部现有断言；只读/只查不写，性能（不克隆整任务行）要求保持；响应字段名/默认 0 值不变。 |
| 12 | **自动备份**：`/autobackup/*` 21 路由 + `/config/autobackup/trigger` 2 路由 | 基础 0（含全局单例生命周期）、账号域、配置/转存/下载/上传域（后台转存/下载/上传回调路径） | 进程级单例注册位/回退/删除账号时 rebind 语义不变；配置 CRUD owner_uid 校验、默认值、Sync+Watch 警告字段保留；任务/子任务/重试/取消/暂停/恢复/删除；同步状态重置前置条件与 tombstone；加密状态/密钥 CRUD 委托到独立 EncryptionService；触发配置校验/落盘/热更 manager；自动备份事件（BackupEvent 全套）经事件中心节流；健康/文件状态两未注册 handler 决定去留；关闭时显式 shutdown 自动备份/调度器。 |
| 13 | **加密密钥与数据导出**：`/encryption/status`、`/encryption/key*`、`/encryption/export-*` 9 路由 | 自动备份域的 EncryptionConfigStore 先独立成 Core 服务（不依赖 AutoBackupManager 可取）；基础 0 | 密钥状态/生成/导入/导出/删除/强制删除的算法映射/错误映射不变；导出 ZIP/JSON 的字节、文件名、Content-Type/Disposition 保持（HTTP adapter 负责头）；master_key 输出是现行能力，Core/FFI 层需标明高敏并在 UI 侧确认；只读模式与 Web 认证保护维持。 |
| 14 | **分享同步**：`/share-sync/*` 19 路由 | 基础 0、账号域、转存/下载域（内部任务）；`preview_tree` 的 NetdiskClient 分享解析先抽成共享 Core 用例 | 订阅 CRUD/patch/目标账号校验、enable/disable/resume/trigger/cancel-scan(run_id 409)、runs/items 分页筛选/facets、最新快照、subtasks、tombstones；`preview_tree` 递归树/depth clamp/缺账号错误措辞（显式 owner vs active）保持一致；cron 预览时区/最小间隔、排除规则 capabilities/validate 与错误结构保持；`success/data/error` 与 `ApiError` 混合形状不变；分享同步事件经事件中心保留 `throttle_subkey` 细粒度（防止子任务进度互相覆盖）；进程级 resolver/发布器依赖改为 Core 端口，账号切换后按订阅 owner 路由不变。 |
| 15 | **本地文件系统与本地文件**：`/fs/*`、`/local-files*` 6 路由 | 平台适配端口（本地 FS/打开文件管理器）与 DataPaths；最后一批因为涉及宿主能力与移动端 SAF 差异 | `FilesystemService` 纯逻辑保留并迁 Core；`/local-files` 允许目录仅下载目录的边界与同步删除改异步/平台端口；`FsError` 状态码/JSON 形状不变；`open-folder` 的 loopback/环境判断留在 HTTP；Windows 路径行为有测试，Android 返回明确的未支持/走平台适配而非 panic；不把本机绝对路径假设带入移动端 Core 用例。 |
| 16 | **Web 访问认证**：`/api/v1/web-auth/*` 11 端点 | 不进 Core；仅在 HTTP 部署适配层收尾（可保持现状） | 保持公开/受保护分组：公开 4 条、protected 7 条挂认证中间件；419 响应 JSON 不变；认证开关只能经 `/web-auth/config`、`PUT /config` 保留服务端 `web_auth`；密码/TOTP/恢复码/限流/锁定/凭证持久化与 `app.toml` 共享写锁语义回归通过；Core/FFI 服务不依赖 `WebAuthState`，但 `ConfigService::update` 仍保证不越权修改 web_auth。 |

> 迁移顺序原则：先只读/查询、后控制命令；先单账号主路径、后跨账号聚合/切换；先无后台任务的状态与配置，后任务与进程级单例域。每个域完成即删除该域 handler 内旧逻辑，避免双份真相。

---

## 5. 风险清单

| ID | 风险 | 证据 | 影响 | 应对/验收 |
|---|---|---|---|---|
| R1 | **HTTP 契约回归**：响应形状 7+ 种，HTTP 200 业务错误与非 200 `ApiError` 混用；具体 code/文案是前端分支条件（`-6` 提示、132 安全验证、transfer 1001–1009） | 2.4 全表；`error.rs:151-168` 只覆盖 A 类；`file.rs:44-45, 582-589`；`transfer.rs:222-268` | Flutter 重写/旧 Web 同时受影响，最难定位 | 每域先写 golden HTTP 契约测试（状态+完整 JSON）；按域单独写 legacy mapper；禁止一次性“统一错误格式”；对 code/文案做快照。 |
| R2 | **事件契约与背压**：现总线先于节流发布，FFI 会收到原始事件风暴；`Budget` 不进总线；`TimestampedEvent.event_id` 与 `CoreEventEnvelope.seq` 两套；无 WS 连接时 WS 帧不生成但通知/总线仍执行；`Lagged` 需重拉快照但快照无 seq/口径不全 | `websocket/manager.rs:510-525, 621-760`；`state.rs:3161-3184`；`core/event_bus.rs:1-75`；`websocket/handler.rs:275-338` | FFI UI 卡顿/丢终态/状态错乱；双 UI 行为不一致 | 基础 0：事件中心统一发布、Core 侧节流/合并（保留终态与高优）、预算/配置/只读事件上总线、统一 `CoreEvent`+`seq`；补齐 `subscribe_with_snapshot` 与 lag/断线重连/乱序验收；旧 WS 帧形状回归。 |
| R3 | **进程级状态与生命周期**：`AppState` 31 字段、`LazyLock` 通知器、`OnceLock INSTANCE_ID`/`RECOVERY_DONE`、`STARTED`×2、VIP 无句柄循环、`Core::ACTIVE`+`set_current_dir`、shutdown 不完整 | 2.6 表；`core/runtime.rs:25, 171-181, 298-316`；`state.rs:3404` | 无法同进程测试/重启/嵌入；`Core::shutdown` 后重起泄漏或状态残留；移动端 cwd 不允许 | 把生命周期资源归 Core 实例持有，改 `CancellationToken/JoinHandle`；去除/可重置全局 LazyLock/OnceLock；`home_dir` 过渡方案在 DataPaths 落地后移除 cwd 切换；增加“start→shutdown→start”和并发 shutdown 测试；确保所有后台任务/管理器显式停止。 |
| R4 | **状态锁与并发**：多层 `RwLock/Mutex/DashMap`（config、account、client_pool、manager 池、budget、persistence、encryption store）交叉获取；部分代码跨 `await` 持有锁；`blocking_read` 出现在 async handler；FFI 线程/多请求并发 | `state.rs:271-389`；`folder_download.rs:80-83`；`config.rs:96-109, 255-291`；`core/accounts.rs:357-394` | 死锁/长尾阻塞/竞态下状态半切换 | 定义 Core 锁顺序与“锁内不做 IO/await（除持锁落盘惯例需评估）”规则；消除 `blocking_read`；写用例串行化（如 per-runtime `config_write_lock`/账号操作锁）；对切换/删除/配置更新/登录并发做集成压测；`cargo clippy`/异步锁检查纳入 CI。 |
| R5 | **只读/认证绕过 Core**：中间件只拦截 HTTP 方法；FFI 写用例、Core 测试/定时任务不受拦截；`update_config` 保留 web_auth 逻辑只在 handler | `readonly.rs:30-57`；`config.rs:261-264`；`web_auth/state.rs:84-100` | 迁移失败后 FFI 仍写数据扩大损坏；Web 认证被误带入 Core 或 FFI 误改认证配置 | 所有 Core 写用例入口统一 `ensure_writable()` → `CoreErrorCode::ReadonlyMode`；HTTP 中间件保留快速拦截；`ConfigService::update` 不接受改 `web_auth`；WebAuth 留在 HTTP 模块并以集成测试验证 protected/public 分组与 419/503 响应。 |
| R6 | **路径与平台假设**：相对 `config/*`、`APP_CONFIG_PATH` 常量、`current_exe`、Docker/desktop 探测、本地路径文件访问/删除/打开文件夹；上传没有 multipart；移动端 SAF 不能直接用路径 | `audit-paths-platform.md`；`config/mod.rs:24`；`system.rs:49-66, 154-212`；`local_files.rs:93-128`；`upload.rs:18-41` | Core 嵌入后找不到配置/写错目录；Android 功能受阻或崩溃 | 按 `audit-paths-platform.md` 引入 `DataPaths`/显式绝对路径，不依赖 cwd；系统能力/文件系统通过端口注入；本审计的首批切片仅覆盖桌面/Windows 可复用范围，移动端 SAF/流式上传作为后续端口扩展并在 UI 层标明限制。 |
| R7 | **多账号与 owner 语义漂移**：各域 owner 支持不一致；legacy `current_user`/`netdisk_client` 仍存在；有些 handler 用 legacy `current_user`（VIP 推荐）或 active-only；delete/switch 与后台 job/manager 池交织 | 2.5；`config.rs:47-49`；`download.rs`/`upload.rs`/`transfer.rs` 列表聚合；`core/accounts.rs:45-345`；`state.rs:2907` | 串号、列表漏任务/重复、切换后旧任务不可控、删除账号遗留任务 | 统一 `AccountContext`/`OwnerScope` 并逐域写“允许的 owner 模式”测试矩阵；迁移时先保持各域现有语义，不顺手放宽；对聚合列表用多账号 fixture（每类任务跨 uid + 历史库）验证去重与归属；删除账号后清理检查预算/任务/监控/订阅/WS 映射。 |
| R8 | **重复实现/双真相**：`qrcode_status` 登录编排 vs `load_initial_session`；`main.rs` 旧启动逻辑与 `core/runtime.rs`（已合并但 `Core::state()` 逃逸仍在）；文件夹/摘要聚合口径重复；迁移中若保留旧函数容易漂移 | 2.1；`auth.rs:99-524, 620-738`；`task_summary.rs`；`folder_download.rs:219-292` | 修一处漏一处，Web/Flutter 不一致 | 一个用例只保留一份实现；handler/适配器不复制条件；旧 helper 迁移后删除或仅保留薄 re-export（如 `server/helpers.rs`）；以调用图/`grep AppState` 门禁检查新 `core` 代码不再依赖 `server::AppState`（完成基础 0 后）。 |
| R9 | **DTO/FFI 类型演化**：handlers DTO 与引擎类型耦合（`FileOperationItem`、`DownloadTask` 等直接 serde），字段有 rename/alias/默认值；FRB 生成类型限制与跨语言错误/枚举变化 | `download.rs:15-90`；`file.rs:710-793`；`transfer.rs:67-133`；`share.rs:160-204` | 改 DTO 破坏旧 HTTP；FFI 生成失败或版本漂移 | 核心 DTO 与 HTTP 线缆 DTO 分离但用 `From` 显式转换；保持旧 serde 属性并加字段兼容测试；FRB 类型/枚举变更纳入版本与生成漂移检查；错误码枚举新增视为契约变更。 |
| R10 | **高敏数据暴露面**：`GET /config` 返回完整配置（含 `web_auth`/`notification` 段）；`/encryption/key/export`、`/encryption/export-*` 返回明文/密钥/映射；`accounts.json`/Cookie 落盘 | `config.rs:34-39`；`encryption_export.rs:78-164`；`autobackup.rs:398-406`；`audit-paths-platform.md` 凭据说明 | 本地 HTTP/FFI 读取敏感配置；Flutter 日志/崩溃日志泄漏 | 首批切片保持 HTTP 兼容的同时，为 FFI 定义最小权限 DTO（如 `ConfigView` 脱敏、密钥导出仅显式高敏 UI 流程/重新鉴权）；日志禁止输出 token/key（现部分日志已避开通知配置，需扩展到 config/加密）；核心文件权限/Keychain/Keystore 留作平台适配阶段。 |
| R11 | **并行修改冲突与测试缺口**：审计期间 `core/*`、`main.rs`、`auth.rs`、`state.rs`、`websocket/manager.rs` 等持续改动；当前只是 inline 测试 + 一个 Core 生命周期测试，没有 HTTP 契约套件；全仓 `cargo test` 基线本次未执行 | `git status` 观察；`backend/tests/core_runtime.rs`；`backend/src/server/handlers/*` 的 `#[cfg(test)]` | 行号/结论快速过期；重构引入回归无法早发现；多人同文件冲突 | 把审计结论与并行实现对照更新（本文基线说明）；每个切片先补测试再改 handler；在开始任务域/事件改造前跑通 `cargo test` 并记录基线；按文件/域划分写入范围（`core/<domain>` + 对应 handler + 测试）避免并发写同一文件；最终集成前由主 Agent 审 diff 并重跑相关测试。 |

---

## 附录 A：`/api/v1` 路由分组清单（153 条注册，`main.rs:230-641`）

> 记法：`METHOD /path`；`+` 表示同一 `.route` 链式多方法；行号范围见 1.2 表。Web 认证路由见 `web_auth/routes.rs:24-41`（11 端点），不在本表 153 条内。

1. **认证与账号（8）**：`POST /auth/qrcode/generate`、`GET /auth/qrcode/status`、`POST /auth/cookie/login`、`GET /auth/user`、`POST /auth/logout`、`GET /accounts/list`、`POST /accounts/switch`、`DELETE /accounts/:uid`
2. **文件与网盘（8）**：`GET /files`、`GET /files/search`、`GET /files/download`、`POST /files/folder`、`POST /files/delete`、`POST /files/copy`、`POST /files/move`、`POST /files/rename`
3. **分享管理（5）**：`POST /shares`、`GET /shares`、`POST /shares/cancel`、`POST /shares/expire`、`GET /shares/:id`
4. **离线下载（7）**：`POST /cloud-dl/tasks`、`GET /cloud-dl/tasks`、`DELETE /cloud-dl/tasks/clear`、`POST /cloud-dl/tasks/refresh`、`GET /cloud-dl/tasks/:task_id`、`DELETE /cloud-dl/tasks/:task_id`、`POST /cloud-dl/tasks/:task_id/cancel`
5. **跨账号搬运（2 注册/3 端点）**：`POST+GET /cross-account/jobs`、`GET /cross-account/jobs/:id`
6. **下载与文件夹下载（21）**：
   - 下载（14）：`POST /downloads`、`GET /downloads`、`GET /downloads/all`、`GET /downloads/active`、`POST /downloads/batch`、`GET /downloads/:id`、`POST /downloads/:id/pause`、`POST /downloads/:id/resume`、`DELETE /downloads/:id`、`DELETE /downloads/clear/completed`、`DELETE /downloads/clear/failed`、`POST /downloads/batch/pause`、`POST /downloads/batch/resume`、`POST /downloads/batch/delete`
   - 文件夹（7）：`POST /downloads/folder`、`GET /downloads/folders`、`GET /downloads/folder/:id`、`GET /downloads/folder/:id/skipped`、`POST /downloads/folder/:id/pause`、`POST /downloads/folder/:id/resume`、`DELETE /downloads/folder/:id`
7. **上传与扫描（15）**：`POST /uploads`、`GET /uploads`、`GET /uploads/:id`、`POST /uploads/:id/pause`、`POST /uploads/:id/resume`、`DELETE /uploads/:id`、`POST /uploads/folder`、`POST /uploads/batch`、`GET /uploads/scan/:id`、`POST /uploads/scan/:id/cancel`、`POST /uploads/clear/completed`、`POST /uploads/clear/failed`、`POST /uploads/batch/pause`、`POST /uploads/batch/resume`、`POST /uploads/batch/delete`
8. **转存与分享预览（8）**：`POST /transfers`、`GET /transfers`、`POST /transfers/preview`、`POST /transfers/preview/dir`、`POST /transfers/cleanup`、`GET /transfers/:id`、`DELETE /transfers/:id`、`POST /transfers/:id/cancel`
9. **任务摘要（1）**：`GET /tasks/summary`
10. **配置、通知、代理与全局触发（16）**：`GET /config`、`PUT /config`、`GET /config/recommended`、`POST /config/reset`、`POST /config/recent-dir`、`POST /config/default-download-dir`、`POST /config/default-download-account`、`GET /config/transfer`、`PUT /config/transfer`、`GET /config/notification`、`PUT /config/notification`、`POST /config/notification/test`、`GET /proxy/status`、`POST /proxy/test`、`GET /config/autobackup/trigger`、`PUT /config/autobackup/trigger`
11. **配额与账号配置（4）**：`GET /budget`、`PUT /config/multi_account_budget`、`PUT /config/vip_recommended`、`PUT /accounts/:uid/custom_config`
12. **自动备份（21）**：`GET /autobackup/configs`、`POST /autobackup/configs`、`GET/PUT/DELETE /autobackup/configs/:id`、`POST /autobackup/configs/:id/enable`、`POST /autobackup/configs/:id/disable`、`POST /autobackup/configs/:id/trigger`、`GET /autobackup/configs/:id/tasks`、`GET /autobackup/tasks/:id`、`POST /autobackup/tasks/:id/cancel`、`POST /autobackup/tasks/:id/pause`、`POST /autobackup/tasks/:id/resume`、`DELETE /autobackup/tasks/:id`、`GET /autobackup/tasks/:id/files`、`POST /autobackup/tasks/:task_id/files/:file_task_id/retry`、`POST /autobackup/configs/:id/sync-state/reset`、`GET /autobackup/configs/:id/sync-state/tombstones`、`GET /autobackup/status`、`GET /autobackup/stats`、`POST /autobackup/cleanup`
13. **加密密钥与状态（6）**：`GET /encryption/status`、`POST /encryption/key/generate`、`POST /encryption/key/import`、`GET /encryption/key/export`、`DELETE /encryption/key`、`DELETE /encryption/key/force`
14. **加密数据导出（3）**：`POST /encryption/export-bundle`、`GET /encryption/export-mapping`、`GET /encryption/export-keys`
15. **分享同步（19）**：`GET/POST /share-sync/subscriptions`、`GET/PUT/DELETE /share-sync/subscriptions/:id`、`POST /share-sync/subscriptions/:id/enable`、`POST /share-sync/subscriptions/:id/disable`、`POST /share-sync/subscriptions/:id/trigger`、`POST /share-sync/subscriptions/:id/resume`、`POST /share-sync/subscriptions/:id/cancel-scan`、`GET /share-sync/subscriptions/:id/runs`、`GET /share-sync/subscriptions/:id/subtasks`、`GET /share-sync/runs/:id`、`GET /share-sync/runs/:id/items`、`GET /share-sync/subscriptions/:id/snapshots/latest`、`POST /share-sync/preview-tree`、`POST /share-sync/cron/preview`、`GET /share-sync/exclude-rules/capabilities`、`POST /share-sync/exclude-rules/validate`
16. **本地文件系统与本地文件（6）**：`GET /fs/list`、`GET /fs/goto`、`GET /fs/validate`、`GET /fs/roots`、`GET /local-files`、`POST /local-files/delete`
17. **系统能力与 WebSocket（3 注册/4 端点）**：`GET /system/watch-capability`、`GET+POST /system/open-folder`、`GET /ws`

合计：8+8+5+7+2+21+15+8+1+16+4+21+6+3+19+6+3 = **153 条注册**；加两条链式多方法路由各 +1 方法 → **155 个方法端点**。
