# 前端（Vue）审计：业务规则归属与双端迁移清单

> 范围：`frontend/src`（Vue 3 + Element Plus + Pinia + axios，12 个路由视图，另含 `views/settings/BudgetPanel.vue`）。只读审计，未改源码；行号以当前工作树为准（2026-12-15）。
> 配套：`plan.md` §3（Core-first、FFI+Stream、单一事实来源）、§5 阶段 0.2、§6。
> 归属标签：
> - **↑Core**：规则必须上移 Rust Core，成为 FFI 与 HTTP/WS 的唯一实现；Flutter 只展示/调用。
> - **UI**：属于界面状态、交互或展示，保留并在 Flutter 重现；Core 只需给稳定 DTO/错误码。
> - **✂ 退役**：浏览器 Web 管理壳特有（Docker/NAS 的 Vue 版继续保留），Flutter 不移植。

---

## 0. 结论摘要

1. 前端远不只是展示层：分页/排序、冲突策略、批量分片、下载/上传/文件夹/分享同步的事件合并、自动备份状态归并、自动下载、跨账号任务、配额硬校验、表单归一化都写在 Vue/Pinia/工具模块里。**这些规则必须进 Core**，否则 Flutter 重写一遍后必然与 Web 行为漂移。
2. 现有前端大量使用“**定时轮询兜底 WS**”补偿事件流语义不足：WS 断线/未连上时各视图以 1–2s 轮询（自适应退避或固定间隔），且**没有事件序号对齐/补发**（`event_id` 只打日志，`requestSnapshot()` 从未被调用）。Flutter 不能照抄，应由 Core 提供“快照 + 单调 seq + 重连补齐”。
3. WS 客户端是单例 + 扁平订阅 `Set`、**无引用计数**；任何视图卸载都会 `unsubscribe`，会误伤同主题的其他订阅方（任务摘要 store 的注释已承认）。Core/FFI 应改为按订阅者分发，UI 不管理主题。
4. 多处“兜底/校验”只在前端：复制/移动禁选、文件名与 Windows 保留名、下载/上传默认策略、分享同步目标数量与轮询下限、配额硬上限、自动备份只提交改动字段等。Core 必须**再次且权威地**校验，不能信任 UI。
5. 多账号是横切语义：多数列表按 `owner_uid` 聚合/筛选，切换账号后通过 `multi-account:active-changed` 窗口事件触发 5+ 个视图强制重拉；离线下载却是 active-only 并按 `owner_uid === activeUid` 丢弃旧事件；跨账号任务用“临时私密分享/转存/撤销”编排。FFI 下应统一为 Core 账号域事件，不复制浏览器事件总线。
6. 现有前端存在若干**行为不一致/隐患**，迁移时不要原样照搬：上传/转存刷新是整表替换（仅下载做了 WS 合并）、转存刷新失败会清空列表、文件夹详情 2s 轮询在 WS 已连接时仍会启动（见 R47）、账号切换事件依赖 `window`、创建文件夹的校验比重命名为弱、设置页提示“自动备份需先配密钥”但自动备份创建表单并不强制（见 R75）。
7. Web 访问认证（密码/TOTP/恢复码、419 刷新轮转、localStorage、`/web-login`）与浏览器版 WS 只有在 Vue Web 形态下有意义；**Flutter FFI 版本应退役**，桌面/移动若需要锁屏/生物识别应在平台层另做，不沿用 Web token 体系。
8. 无国际化框架：全部文案为硬编码简体中文，日期用 `zh-CN`；仅少量控件有 `aria-label` / `title`。Flutter 需从第一天用 l10n + 无障碍语义，而不是后补。

---

## 1. 模块地图

### 1.1 路由与 12 个视图

| # | 路由 | 视图（行数） | 主要 API / 事件 | 核心用户流程 |
|---|---|---|---|---|
| 1 | `/login` | `views/LoginView.vue`（1221） | `/auth/qrcode/generate`、`/auth/qrcode/status`、`/auth/cookie/login`、`/accounts/list` | 扫码登录（默认 Tab，120s 倒计时、已扫码/过期重试）、Cookie 粘贴登录；`?mode=add` 为已登录账号添加新账号 |
| 2 | `/web-login` | `views/WebLoginView.vue`（712） | `/web-auth/status`、`/login`、`/refresh`（`api/webAuth.ts`） | 浏览器访问认证：密码 →（可选）TOTP → 恢复码；锁定倒计时。**仅 Web** |
| 3 | `/files` | `views/FilesView.vue`（2842） | `/files`、`/files/search`、`/files/folder`、`/files/delete`、`/files/copy\|move\|rename`、`/downloads*`、`/uploads*`、`/config`、`/encryption/status`、`/system/open-folder`（经组件） | 网盘浏览（面包屑/排序/无限滚动/搜索）、新建文件夹、上传（文件/文件夹/多选、加密、冲突、跳过秒传）、下载（单/批量/文件夹、目录询问、冲突）、复制/移动（含同名冲突逐项重试）、重命名、删除、分享/转存/分享直下/跨账号入口、右键菜单、定位高亮 |
| 4 | `/local` | `views/LocalFilesView.vue`（626） | `/local-files` 等（`api/localFiles.ts`）列表/删除 | 浏览本机允许访问的根目录；分页排序；批量删除本地文件（不可恢复确认） |
| 5 | `/downloads` | `views/DownloadsView.vue`（2371） | `/downloads/all`、`/downloads/batch/pause\|resume\|delete`、`/downloads/{id}/pause\|resume`、`DELETE /downloads/{id}?delete_file=`、`/downloads/clear/{completed\|failed}?uid=`、`/downloads/folder/{id}/skipped`、`/downloads/folder/{id}`、`/system/open-folder`；WS `download:file`、`folder`、`download:{folderId}` | 文件+文件夹混合任务列表（多账号/状态筛选、6 字段排序）、暂停/继续/删除（询问是否删本地文件）、全部暂停/继续、清除已完成/失败（按归属账号逐个清）、文件夹详情弹窗（子任务、跳过项、统计）、打开本地文件夹/复制路径、跳转关联转存任务、`highlight` 高亮 |
| 6 | `/uploads` | `views/UploadsView.vue`（1015） | `/uploads`、`/uploads/{id}/pause\|resume`、`DELETE /uploads/{id}`、`/uploads/clear/{completed\|failed}?uid=`、批量 pause/resume/delete；WS `upload:*`；定位复用 `/files` 列表（`locateNetdiskFile`） | 上传任务列表（秒传/加密/上传中/暂停/失败/完成）、暂停/继续/删除/清除、按归属账号过滤、**定位到网盘**（校验归属账号、必要时切换账号并跳转） |
| 7 | `/transfers` | `views/TransfersView.vue`（961） | `/transfers`、`POST /transfers`（由对话框）、`cancel/delete`；WS `transfer:*` | 转存/分享直下/转存并下载任务；状态/进度；取消、删除、清除已完成/失败（逐条 DELETE）；跳转其下载任务 `highlight` |
| 8 | `/autobackup` | `views/AutoBackupView.vue`（2103）+ `components/BackupTaskDetail.vue`（1008） | `/autobackup/configs*`、`/autobackup/configs/{id}/trigger`、`/autobackup/tasks/{id}/{pause\|resume\|cancel}`、`/autobackup/tasks/{id}/files?page&page_size`、`/autobackup/tasks/{id}/files/{fid}/retry`、`/autobackup/status`、`/encryption/status`、`/config/autobackup/trigger`；WS `backup:*` | 三种方向（上传备份/下载备份/双向同步）配置的增删改查/启用停用/手动触发；配置卡片上的活跃任务与前 5 个文件进度；历史任务详情（文件级分页、跳过原因、单文件重试<3 次、暂停/继续/取消）；归属账号筛选/创建时选择归属 |
| 9 | `/share-sync` | `views/ShareSyncView.vue`（3184）+ `ShareIncludeExcludeEditor.vue`（1288）、`ShareFileSelector.vue`（1558）、`CronExprEditor.vue`（166） | `/share-sync/subscriptions*`、`trigger`、`resume`、`pause`/`cancel-scan`、`/subscriptions/{id}/runs`、`/runs/{id}/items`、`/subtasks`、`cancel-scan`、`/preview/*`、`/cron/preview`、`/exclude-rules/capabilities\|validate`、`/config/recent-dir`；WS `share_sync` | 订阅列表/启用停用/立即触发/恢复轮询/删除；新建/编辑（分享链接+提取码、文件树多选包含/排除路径、通配符/正则包含与排除、阈值规则；冲突策略；网盘/本地/跨账号多目标；轮询模式 interval/scheduled/cron/disabled；删除缺失）；运行历史与明细（筛选/关键字/分页）；进行中子任务实时进度；取消扫描 |
| 10 | `/cloud-dl` | `views/CloudDlView.vue`（1866）+ `composables/useCloudDlWebSocket.ts` | `/cloud-dl/tasks`、`/cloud-dl/tasks/{id}`、`cancel`、`DELETE`、`clear`、`refresh`；WS `cloud_dl` | 离线下载任务列表/详情/取消/删除/刷新；新增任务（URL、保存路径、完成后自动下载、下载目录、每次询问目录）；完成后自动下载联动 |
| 11 | `/shares` | `views/SharesView.vue`（1169）；`api/share.ts` | `GET /shares?page=`、`GET /shares/{id}`、`POST /shares/cancel`、`POST /shares/expire`、`POST /shares`（由 ShareDialog） | 我的分享列表（分页 20、批量取消、批量/单条改有效期、详情提取码复制链接）；失效分享识别/高亮/操作限制 |
| 12 | `/settings` | `views/SettingsView.vue`（2610）+ `views/settings/BudgetPanel.vue`（1333）+ `components/settings/{AccountManagementSection,AuthSettingsSection,NotificationSettingsSection}.vue` | `/config`（GET/PUT）、`/config/recommended`、`/config/reset`、`/config/recent-dir`、`/config/default-download-dir`、`/config/default-download-account`、`/config/transfer`、`/config/autobackup/trigger`、`/config/notification*`、`/proxy/status\|test`、`/budget`、`/config/multi_account_budget`、`/config/vip_recommended`、`/accounts/{uid}/custom_config`、`/accounts/*`、`/encryption/*`、`/system/watch-capability`、`/transfers/cleanup`、`/web-auth/*` | 15 个锚点分区：账号管理、资源配额、服务器、界面偏好、访问认证、下载、上传、冲突策略、转存、分享同步（排除常用词表）、加密、自动备份触发、网络代理、消息通知、关于。桌面左侧锚点滚动定位 + IntersectionObserver；移动端无锚点、单列滚动；`?tab=<id>` 可直达分区；顶部保存按钮一次 PUT 全量配置，再分别保存转存/触发/通知 |

路由守卫与启动：`frontend/src/router/index.ts:122-240`（先 Web 认证、再百度账号；`fetchAccountList` 失败回退 `fetchUserInfo`）；`main.ts:24-27` 在挂载前 `webAuthStore.initialize()`；`App.vue:77-110` 全局订阅 `account:*` 与 snapshot、渲染只读横幅。

### 1.2 关键组件

| 组件 | 职责 / 承载的隐含规则 |
|---|---|
| `layouts/MainLayout.vue` | 顶栏 + 左侧可折叠菜单（10 项）+ 移动端抽屉（10 项全量）+ 移动端吸底 5 Tab（文件/下载/上传/备份/设置）；菜单/角标上的下载上传进度来自 `taskSummary` 轮询；账号快捷切换条仅在桌面且 `ui.account_quick_bar` 且多账号时显示 |
| `components/FilePicker/*` | 目录/文件/下载目录选择器：windows 驱动器根（空路径=`getRoots`）、服务端默认路径、面包屑+路径直达、单选/多选、加密开关、跳过秒传、上传冲突策略、下载冲突策略与“设为默认目录”；权限信息展示 |
| `components/NetdiskFolderPickerModal.vue` / `NetdiskPathSelector.vue` | 复制/移动目标选择（`blockedPaths` 子树禁选 + `blockedExactPaths` 精确禁选）、新建文件夹（`validateFilename`）、浏览指定账号 `uid` |
| `components/FileContextMenu.vue` | 右键菜单（视口边缘翻转、点外/滚动/Esc/失焦关闭）；菜单项组成在 FilesView |
| `components/ConflictStrategySelector.vue` / `FileConflictDialog.vue` | 上传/下载策略选项与文案；复制/移动同名冲突（跳过/覆盖/保留两者；含文件夹时禁用覆盖；关闭=跳过） |
| `components/TransferDialog.vue` / `ShareDirectDownloadDialog.vue` | 转存 / 分享直下：分享链接校验、提取码 4 位、粘贴自动识别提取码、预览文件树选择、保存目录默认策略、保持同步（创建订阅）、自动下载与每次询问目录、跨账号保存、错误码→文案 |
| `components/ShareDialog.vue` | 创建分享：有效期、随机提取码、批量路径、结果复制 |
| `components/ShareFileSelector.vue` + `utils/shareSelection.ts` | 分享内路径选择（`sharelink{n}-{shareId}` 命名空间、根目录别名、三态、父子覆盖、取消被祖先覆盖的后代时的事务展开、整分享哨兵）、fs_id 选择折叠规则 |
| `components/ShareIncludeExcludeEditor.vue` + `utils/excludeRules.ts` + `ExcludeRuleHelp.vue` | 包含/排除路径、包含/排除通配符与正则；换行才是分隔符；正则须后端校验；试跑规则；常用词表；命中规则说明 |
| `components/CrossAccountTransferDialog.vue` | 跨账号复制/移动/下载：三步进度、临时分享编排、1s 轮询作业、10 次失败放弃但任务继续、关闭对话框后仍通知、默认下载账号预选与保存 |
| `components/BackupTaskDetail.vue` | 历史任务切换、文件任务分页 20、WS 文件进度/状态、重试 `<3` 次、跳过/过滤原因汉化、状态可暂停/恢复判断 |
| `components/NetdiskPathSelector.vue`、`CronExprEditor.vue` | 远程目录选择（仅目录、分页、新建）；Cron 预设/预览/时区提示、`invalidReason` 供保存前拦截 |
| `components/AccountSwitcher.vue`、`AccountFilter.vue`、`AccountQuickBar.vue`、`AccountSelect.vue`、`AccountBadge.vue`、`VipAvatar.vue`、`UserProfileDialog.vue` | 账号切换/添加/管理/退出；列表页按 `owner_uid` 过滤（全部账号哨兵）；`__all__` 占位解决 null 不匹配；创建/编辑对话框中选归属账号；会员等级标签（0/1/2 → 普通/VIP/SVIP） |
| `components/settings/AccountManagementSection.vue` | 账号列表、切换、强制删除（force=true，最后一个删除后跳 /login）、只读提示、添加账号入口 |
| `components/settings/AuthSettingsSection.vue` | Web 认证模式（none/password/totp/password_totp）、改密、TOTP 绑定三步、恢复码生成/下载、禁用/重生成；**Web 专用** |
| `components/settings/NotificationSettingsSection.vue` | 通知总开关、事件开关（9 个）、Gotify/Webhook 配置与模板占位符、请求头、超时 1–60s、发送测试；保存时去掉空名称请求头 |
| `views/settings/BudgetPanel.vue` | 机器总上限（自动/手动、权重）、VIP 推荐表、每账号自定义配置（自动/自定义）、三段配额条、只读拦截、草稿保护 |
| `MenuTransferProgress.vue` | 菜单/抽屉里的进度条、暂停/失败角标、`remaining>99 → 99+`、failed>0 变红 |

### 1.3 Store / Composable / API / 工具

| 模块 | 说明 |
|---|---|
| `stores/auth.ts` | 多账号 auth：`user`（兼容）+ `accounts/activeUid/readonlyMode/accountsLoaded`；`activeProfile` 合并摘要；二维码轮询；切换/删除账号主动派发窗口事件；`applySnapshot`/`applyAccountEvent` |
| `stores/webAuth.ts` | Web 认证会话：令牌 localStorage 读写、5 分钟提前刷新、单飞刷新、登录步骤 password/totp/complete、锁定剩余时间。**Web 专用** |
| `stores/uiPrefs.ts` | 后端配置 `[ui]` 的只读投影 + 默认值（保留网盘目录 true、账号快捷条 false、高亮失效分享 true、失效分享只取消 false）；按账号的内存最近目录 Map（`uid ?? 0`） |
| `stores/config.ts` | 配置读取/保存（保存后深拷贝快照，避免表单未保存编辑提前生效） |
| `stores/budget.ts` | 预算快照 + WS 事件合并（budget/usage 两份切片 join by uid） |
| `stores/taskSummary.ts` | 顶栏/底栏上传下载汇总：`/tasks/summary` 3s/6s 轮询（有 active 3s，空闲 6s，页面 hidden 暂停），`toIndicator` 派生 |
| `stores/filepicker.ts` | 目录选择器全局状态：分页 100、排序默认 name asc、前进/后退历史、`jumpToPath`（文件→父目录并选中）、多选按 id、搜索 |
| `composables/useCloudDlWebSocket.ts` | 离线下载 WS 订阅封装 + `refresh()` 手动刷新（防重入） |
| `composables/useOwnerName.ts` | uid → 昵称/用户名/`UID:x`，缺失返回空或回退 `UID:x` |
| `api/client.ts` | 3 类 axios 客户端：标准（解包 `{code,message,data}` + 统一 toast）、带错误码（转存）、raw（自动备份/分享同步，`{success,data,error}` 由调用方处理）；419 刷新重试；统一错误文案与断连节流 |
| `api/*.ts` | 约 24 个 API 模块（auth/accounts/webAuth/file/filesystem/localFiles/download/upload/transfer/share/shareSync/cloudDl/autobackup/config/budget/crossAccount/autobackup/system/taskSummary/share…），均为薄封装，但部分带超时/兜底/版本转换逻辑（见 §2） |
| `utils/websocket.ts` | WS 单例：连接、心跳、重连、订阅集合、事件分发（含 `share_sync` 走 DOM CustomEvent） |
| `utils/backendHealth.ts` | 全局健康监测 + 自适应轮询器（连续失败退避、断开/恢复提示去重） |
| `utils/updateThrottle.ts` | 100ms 事件合并节流与 `applyTaskUpdates`（**当前视图未引用，属遗留工具**，仅测试/潜在复用） |
| `utils/responsive.ts` | 断点 768/1024 + UA 检测；`isMobile = 宽<768 或移动 UA`（iPad/Android 平板 UA 单独判 tablet）；`isDesktop = 宽≥1024 且非移动/平板 UA` |
| `utils/fileUtils.ts` | 加密文件识别 `BPR_BKUP_*.bkup`、图标/颜色映射、大小格式化、跨设备解密错误文案（`NO_MAPPING/KEY_MISMATCH/NO_KEY/DECRYPT_FAILED`） |
| `utils/shareSelection.ts`、`utils/excludeRules.ts` | 分享路径选择纯逻辑；规则输入解析/归一/错误文案（见 R78–R82） |
| `utils/backupStatus.ts` | 备份任务/子阶段状态→文案/颜色/图标/loading、进度/速度/ETA、可暂停/恢复/取消判定（部分与视图内重复） |
| `utils/vip.ts`、`utils/version.ts`、`api/utils.ts` | 会员标签 `VIPn/SVIPn`；版本号来自 package.json；大小/速度/ETA/时间格式化（`formatETA(null)='计算中'`、`0='即将完成'`） |

---

## 2. 隐含业务规则清单（证据 + 归属）

> 说明：行号均指仓库当前文件。`↑Core` 表示“必须上移”，`UI` 表示“留在/重现在新 UI”，`✂` 表示 Web 专用退役。部分规则写为 `↑Core + UI`（业务在 Core、交互在 UI）。

### 2.1 认证、会话与多账号

| ID | 规则（现状） | 证据 | 归属 | 迁移要求 |
|---|---|---|---|---|
| R01 | 扫码登录状态机：`waiting/scanned/success/expired/failed`；`success` 后先拉用户信息（失败也保留 `status.user`），再回调；`expired/failed` 停轮询；轮询请求异常**不停止**，下轮继续；`addMode` 透传 `add` 以跳过“已有活跃账号即成功”短路 | `stores/auth.ts:108-171`、`LoginView.vue:348-378`、`api/auth.ts:63-80` | ↑Core | Core 暴露 `beginQrLogin(addMode)` + 状态流/事件；轮询节奏与过期判定放 Core；UI 只渲染二维码与状态 |
| R02 | 二维码 120s 倒计时（UI 自减，到 0 标过期并 `stopPolling`）；切到 Cookie Tab 停轮询/倒计时，切回自动重新生成 | `LoginView.vue:292,311-335,397-409` | UI | 保留倒计时展示；过期以服务端状态为准；切 Tab 生命周期由 Flutter 状态层管理 |
| R03 | 添加账号模式：`/login?mode=add` 即使已登录也可进入；成功去 `/settings?tab=accounts`，普通登录去 `/files`；守卫对 `mode=add` 直接放行 | `router/index.ts:164-167`、`LoginView.vue:277-281,359-365,435-439` | UI + ↑Core（`addMode` 语义） | Core 登录用例带 `add_account` 参数；Flutter 用独立“添加账号”路由/页面而非 query |
| R04 | Cookie 登录：先 `trim()`；返回 `message` 且**不含**“预热完成”时用 8s 警告提示，否则成功提示；随后刷新 `accounts/list`；空输入不提交 | `LoginView.vue:411-445` | ↑Core（登录结果/预热语义） | 预热/警告信息由 Core 结构化返回，不由 UI 判字符串“预热完成” |
| R05 | 路由双层守卫：先 Web 认证（只检查一次；失败不阻塞导航，下次重试），Web 认证启用且未登录 → `/web-login`；再百度账号：`fetchAccountList` 决定 `activeUid`，失败回退 `fetchUserInfo`；未登录 → `/login`；受保护页未加载账号列表时后台拉取不阻塞 | `router/index.ts:122-240` | ✂（Flutter 不需要 Web 层；账号引导逻辑 ↑Core） | Flutter 启动：Core `bootstrap` 返回会话/账号快照；不用中间件/路由守卫模拟 |
| R06 | `isLoggedIn = user != null \|\| activeUid != null`；`activeProfile` 以账号摘要为准，仅在同 uid 时用旧 `user` 补齐登录时间/空间等缺失字段 | `stores/auth.ts:49-52,76-92`、`stores/__tests__/auth.test.ts` | UI（派生） | Core 直接提供完整 `ActiveProfile`；UI 不做字段合并 |
| R07 | 切换账号：HTTP 成功后**本地立即**更新 `activeUid` 与 `accounts[].is_active`，并派发 `multi-account:active-changed`（WS 兜底）；WS `switched` 时用 `lastBroadcastedActiveUid` 去重后再广播；各视图收到事件强制重拉 | `stores/auth.ts:260-276`、`App.vue:46-101`、`FilesView.vue:1734-1743` 等 | ↑Core | Core 切换账号为单一用例并发 `AccountChanged` 事件；UI 只订阅/刷新；不能在 Flutter 复刻 `window` 自定义事件与去重表 |
| R08 | 删除账号固定 `force=true`；删除后以响应 `new_active_uid` 更新 `activeUid` 并从账号列表移除；删除的是当前兼容字段 `user` 则清空；仅当 `previousActive !== new_active_uid` 时派发切换事件；最后一个删除后 `new_active_uid=null`，调用方跳 `/login` | `stores/auth.ts:283-301`、`AccountManagementSection.vue:171-201` | ↑Core（删除与活跃账号转移）+ UI（确认/跳转） | Core 负责“删除后谁是活跃账号”；返回 `new_active_uid` 与是否已登出；UI 给确认与登录页跳转 |
| R09 | `readonly_mode` 来自 WS snapshot（可选字段，缺失保持原值），全局显示只读横幅；BudgetPanel 在保存前主动拦截并 toast；其余视图依赖后端拒绝 | `App.vue:3-11,91-94`、`stores/auth.ts:309-324`、`BudgetPanel.vue:104-108,172-176,469-473` | ↑Core（权威只读态与写拒绝）+ UI（横幅/禁用） | Core 所有写用例统一返回 `ReadOnly` 错误；UI 置灰写操作并保留横幅 |
| R10 | 登出仅在 API 成功后清空 `user/qrcode/accounts/activeUid/readonlyMode/accountsLoaded` 并停轮询；失败抛出保留状态 | `stores/auth.ts:204-220` | ↑Core（会话清理）+ UI | 登出后 Flutter 清本地状态、断开登录相关订阅；Core 保证服务端令牌/索引清理 |
| R11 | 账号摘要：`username = nickname \|\| username`；`hasMultipleAccounts = accounts.length>1`；WS `list_changed` 整表替换，`switched` 只同步 active 标志；`applySnapshot` 对缺省字段不清空 | `stores/auth.ts:57-67,94,309-347` | UI（展示）+ ↑Core（事件完整快照） | Core 事件带完整快照，避免 UI 维护字段合并规则 |
| R12 | Web 访问认证整套：令牌 localStorage 4 键、access 到期前 5 分钟刷新、refresh token 轮换仅一次有效（单飞）、419 重试一次、仍 419 跳 `/web-login`、密码/TOTP/恢复码/锁定倒计时；改认证模式会清 localStorage token | `stores/webAuth.ts:17-25,97-129,210-232,240-249,390-425`、`api/client.ts:42-161`、`AuthSettingsSection.vue:307-335`、`WebLoginView.vue:322-396` | ✂ 退役 | Flutter 不移植 Web 登录/令牌/419；若桌面 Web 服务仍启用访问认证，由用户浏览器处理；App 内 FFI 不存在此层 |

### 2.2 传输层：错误、超时、轮询退避、WebSocket

| ID | 规则（现状） | 证据 | 归属 | 迁移要求 |
|---|---|---|---|---|
| R13 | 业务信封 `{code,message,data}`：`code!==0` 时弹 `message \|\| '请求失败'` 并 reject `Error(message)`；HTTP 错误优先 `response.data.message`，再 `error`，再 `请求失败 (status)`，无响应为 `网络错误` | `api/client.ts:179-214,235-264` | ↑Core（结构化错误：code/message/retryable/details）+ UI（文案/toast） | FFI 返回 `CoreError{code,message,retryable,details}`；UI 不解析字符串；现有 toast 只在 UI 层做一次 |
| R14 | 不同调用超时差异大：标准 30s；长轮询 copy/move/rename 360s（后端 taskquery 最坏 ~310s）；分享改期 `30s+5s×条数`；转存预览 15s / 子目录 10s；清理孤立临时目录 600s；通知测试 70s；代理测试 15s；`/files` 列表客户端 10s | `api/file.ts:10-11,221-234`、`api/share.ts:184-193`、`api/transfer.ts:216-226,265-270`、`api/config.ts:441,598`、`api/autobackup.ts:490` | ↑Core | 超时/取消/异步作业策略归 Core；UI 不设置 HTTP 超时，只展示阶段与可取消 |
| R15 | 419 统一处理：所有客户端共享单飞刷新；`webAuthStore.initialize()` 先于刷新（避免未初始化时清 localStorage）；刷新 token 一次作废，绝不能并发刷新；刷新成功重试一次，仍 419 则清 token 跳 Web 登录；重试必须用裸 axios 以免解包两次 | `api/client.ts:42-161`、`stores/webAuth.ts:390-425`、`api/client.test.ts` | ✂ 退役 | 不移植；保留于 Vue Web |
| R16 | 断连判定：无 `response`（网络/超时）或 HTTP ≥500 视为后端不可达；**连续 3 次**才进入 down；进入时（notify 开启）只提示一次“无法连接后端服务，正在尝试重连…”，恢复时提示一次“后端服务已恢复连接”；4xx 不影响健康态 | `utils/backendHealth.ts:31-40,50,80-101`、`api/client.ts:6-38` | ↑Core（Core 连接/恢复状态）+ UI（一次性提示） | Core 暴露连接状态与恢复原因；Flutter 用 SnackBar/横幅，避免轮询 toast 风暴 |
| R17 | 自适应轮询：启动立即执行一次；每次 `fn` 后按健康度取 `min(base×2^(失败数-1), max)`；`fn` 抛错不断链；默认 base=1000ms/max=30000ms；各视图：下载/上传 1000/30000，备份 2000/30000，分享同步子任务 2000/30000 | `utils/backendHealth.ts:94-101,137-188`、`DownloadsView.vue:645`、`UploadsView.vue:301`、`AutoBackupView.vue:577-584`、`ShareSyncView.vue:2500-2507` | ✂ 轮询器（被 Core 事件流取代）；退避/重连语义 ↑Core | Flutter 不从 UI 轮询 `/all`；Core 持续运行任务并发事件；仅兜底“拉快照”按 seq 对齐 |
| R18 | WS 连接：URL 由 `location` 推导（dev `/ws/api/v1/ws` 走 Vite 代理，prod `/api/v1/ws`）；token 放 query（每次连接/重连重新读）；重连退避 `[1,2,4,8,16,30]s`（仅非 1000 关闭）；心跳 30s、60s 无 pong 主动 close(4000) 触发重连；每次 open 重置重试计数并重发当前订阅 | `utils/websocket.ts:38-40,87-98,156-181,319-362` | ✂ 浏览器 WS；可靠性要求 ↑Core/FFI | FFI 事件流由 Core 负责重连、心跳、订阅恢复、断线补齐；Dart 只做“快照+按 seq 补事件” |
| R19 | 订阅集合是单例上的扁平 `Set`，无引用计数；各视图 `unsubscribe` 自己主题，后卸载者可能取消其他订阅方；`taskSummary` store 因此**故意不走 WS**而轮询 | `utils/websocket.ts:500-523`、`stores/taskSummary.ts:1-10`、`DownloadsView.vue:1911-1915`、`UploadsView.vue:737-741` | ↑Core（按订阅者/按域分发） | Core 事件总线按类别/域自动推送，UI 不手工订阅主题；修复该缺陷而不是复刻 |
| R20 | 无事件序号对齐：`event_id` 只用于日志；`requestSnapshot()` 已实现但**全仓从未调用**；各视图重连后以全量刷新补偿（下载/上传/转存/备份/分享同步），离线下载仅靠事件与手动刷新 | `utils/websocket.ts:257-268,466-486`、`types/events.ts:721-735`、`DownloadsView.vue:1898-1901`、`grep requestSnapshot` 仅定义 | ↑Core（强制） | 按 `plan.md` §3.2：先订阅、再拉快照、按 seq 补齐丢弃过期；Core 事件必须单调 seq、终态不丢 |
| R21 | 服务端消息：`connected/pong/event/event_batch/snapshot/error/subscribe_success/unsubscribe_success`；`event_batch` 逐条分发；事件按 `category` 分发到 download/folder/upload/transfer/backup/cloud_dl/account/budget，`share_sync` 走 `document` CustomEvent `baidu-netdisk:share-sync` | `utils/websocket.ts:196-304`、`types/events.ts:669-823` | ↑Core（事件联合类型/DTO）+ UI（消费） | FFI 以 Dart sealed/union 类型暴露事件；移除 DOM CustomEvent |
| R22 | 后端不可达时 `rawApiClient` 不弹 toast（由调用方处理）；`createApiClientWithErrorCode` 对 `code!==0` reject `{code,message,data}`（调用方按码处理），HTTP 层仍统一 toast；`showErrorMessage:false` 的客户端（文件长轮询、taskSummary、system）不弹错 | `api/client.ts:223-268,280-321` | UI/适配细节 | Core 统一错误；UI 按调用场景决定 toast/silent（例如后台轮询静默、用户主动操作必提示） |

### 2.3 文件浏览、搜索、上传、下载与文件操作

| ID | 规则（现状） | 证据 | 归属 | 迁移要求 |
|---|---|---|---|---|
| R23 | 网盘列表：每页 **50**，服务端排序 `name/time/size` + `desc`；默认 `name asc`；取消排序回退 `name asc`；搜索模式（`isSearchMode`）排序控件不生效；搜索结果每页 **100**；搜索分页有单独 `searchPage` | `FilesView.vue:210,666-667,805-808,846-858,1507,1532` | ↑Core（查询参数与结果 DTO）+ UI（排序控件） | Core `list_dir(query)` 明确分页/排序合同；UI 只发排序字段；搜索结果不混入目录排序 |
| R24 | 列表请求状态机：`fileRequestVersion` 丢弃过期请求；切换目录/刷新时重置 `loadingMore/currentPage/hasMore`；`pendingDir` 防同目录连点；追加请求校验响应仍属当前目录（路径归一化去尾斜杠）；失败时 `hasMore=false` 防死循环；页码只在成功后推进；切换账号/搜索/错误均走该版本号 | `FilesView.vue:751-843,861-906,1501-1550,1702-1709` | UI（请求态；若列表状态放 Core 则一并上移） | Core 分页返回 `page/has_more`；Flutter 用代次/取消令牌保护“滚动追加不污染新目录” |
| R25 | “不存在”语义靠错误字符串：`/API error -9\b\|errno=-9\b/` 判目录不存在；`-90` 等不算；记忆目录不存在时**逐级上探到最近存在的上级**并提示（区分“已不存在”/“无法打开”），非 not_found 错误直接回根；上传定位最多翻 **20 页×50**（name asc）找文件；`?path=&highlight=` 来自上传管理，处理后清 query，高亮直到切目录/刷新 | `api/file.ts:98-130`、`FilesView.vue:1651-1732`、`UploadsView.vue:423-496` | ↑Core（Typed error + `resolve_nearest_dir` + `locate_file`） | Core 返回错误码 `NotFound`；目录回退、定位翻页、账号归属校验都在 Core；UI 只提示与滚动高亮 |
| R26 | “保留网盘目录”偏好（`ui.remember_netdisk_path`，默认 **true**）开启时按账号回到上次目录，否则根目录；最近目录仅存内存 Map（uid→dir，`uid ?? 0`），刷新页面即丢；切换账号清搜索/选区、按新账号重新决定初始目录并重载下载配置 | `stores/uiPrefs.ts:9-15,41-50`、`FilesView.vue:1645-1649,1734-1743`、`SettingsView.vue:117-123` | UI（当前行为）/ ↑Core（如需跨重启保留） | Flutter 若要“重启后记住目录”需 Core 持久化 `recent_dir per uid`（新需求）；否则明确只做会话级 |
| R27 | 滚动加载：距底 `<100px` 触发下一页；搜索模式调用搜索分页 | `FilesView.vue:869-880` | UI | Flutter 用虚拟列表预取阈值；Core 提供游标/页码 |
| R28 | 选区语义：任何非追加加载（切目录/刷新/排序/搜索）清空选中；桌面表格多选、移动端卡片复选框；移动端点文件夹卡片进入目录且不选中；全选=当前已加载项；切目录清空；移动端底部固定批量条只提供已定义操作 | `FilesView.vue:816-822,1233-1256,1441-1442`、`FilesView.vue:194-197`、`FilesView.mobileSelect.test.ts` | UI | 桌面：右键/复选/框选；移动：勾选+底部操作栏，长按可在 Flutter 增补（现有 Web 无长按） |
| R29 | 右键菜单：行的右键若该行已在选区则作用于**整个选区**，否则先只选中该行；空白处右键给目录级菜单（新建文件夹/上传/刷新），搜索模式下不拦截原生菜单；移动端“更多”按钮在按钮右下弹出同一菜单；加密文件/文件夹禁用复制、移动、重命名、跨账号；跨账号项仅多账号显示；批量项仅在选区非空可用 | `FilesView.vue:2167-2316`、`FileContextMenu.vue:60-142` | UI（菜单）+ ↑Core（加密/权限必须后端再拒） | Flutter 桌面用右键/键盘菜单，移动用长按/更多；禁用理由由 Core 能力位或错误返回，避免仅 UI 置灰 |
| R30 | 下载目录解析优先级：`download.ask_each_time=true` → 弹目录选择；否则 `default_directory \|\| download_dir \|\| 'downloads'`；选择目录可同时“设为默认”（POST default-download-dir）；最近目录 1s 防抖更新（`updateRecentDirDebounced`）；单文件带目录选择时走**批量下载 API 单条**（以支持自定义目录）；文件夹下载直接调用时按 path 防重复点击；加密文件/文件夹用 `original_name` | `FilesView.vue:932-1003,1207-1230,1267-1360,1453-1485`、`api/config.ts:304-338` | ↑Core（目录解析/默认与最近目录管理/加密原名/冲突默认策略） | Core 提供 `resolve_download_target` 或创建任务时带 `target_dir`/`ask`；最近/默认目录写入 Core；UI 只弹目录选择器 |
| R31 | 批量下载按 **10 项/批**顺序调用，累计 `task_ids/folder_task_ids/failed`；整批请求失败则把批内每项记失败；最终按“全成功/部分/全失败”给 3 种提示；清空选区 | `FilesView.vue:1361-1450` | ↑Core（批量创建与部分失败结果应一次返回） | Core 提供批量用例，逐项结果；UI 不控批大小/循环；返回失败项原因 |
| R32 | 上传：远端路径=`当前目录 + '/' + 名称`；默认上传策略 `smart_dedup`、下载 `overwrite`，列表首次加载配置时以 `config.conflict_strategy.default_*` 覆盖并记住用户本次选择；多选逐项顺序提交，统计成功/失败，成功后仅以**第一个**条目的父目录作为最近上传目录；加密开关仅在 `hasEncryptionKey` 时显示；跳过秒传默认取 `upload.skip_rapid_upload`（缺省 false）可单次覆盖 | `FilesView.vue:1006-1130,1207-1229`、`FilePickerModal.vue:269-277,340-369,413-460`、`SettingsView.vue:340-351` | ↑Core（默认策略/路径拼接/加密可用性/队列）；UI（开关/目录选择/汇总） | Core 的任务创建接受 `encrypt`、`conflict_strategy`、`skip_rapid_upload`；默认值由 Core 合并，UI 不缓存策略状态 |
| R33 | 文件名校验（与后端 `validate_filename` 对齐）：空、UTF-16 长度 >255、`.`/`..`、非法字符 `/\\:*?"<>\|`、ASCII 控制字符、首尾空格、尾随 `.`、Windows 保留名（CON/PRN/AUX/NUL/COM1-9/LPT1-9，取**第一个点前**的 stem、忽略大小写）；重命名与目标文件夹选择器均用它。**但** FilesView 新建文件夹只校验空 + `/[<>:"/\\\|?*]/`（未校验长度/首尾空格/尾随点/保留名/控制字符）——迁移时统一 | `api/file.ts:349-391`、`FilesView.vue:724,2118-2161,1157-1173`、`NetdiskFolderPickerModal.vue:278-284` | ↑Core | Core `validate_filename` 唯一实现并返回可翻译错误；创建/重命名/新建文件夹/上传远端名全部走它；UI 即时提示 |
| R34 | 删除：确认文案单条带文件名、多条带数量（提示可回收站找回）；返回 `deleted_count/failed_paths` 部分成功提示；百度风控 `errno=132`（code）或 message 含“安全验证”时弹引导（去 pan.baidu.com 验证）；`deleteFiles` 在 `code!==0` 时把 `code` 挂回 Error 供上层识别 | `FilesView.vue:1805-1857`、`api/file.ts:172-184` | ↑Core（Typed 风控错误 code=132）+ UI（确认/引导） | Core 返回 `RiskControl{errno,message,url?}`；Flutter 引导打开浏览器或内置 WebView；不要在 UI 解析中文错误 |
| R35 | 复制/移动目标限制：加密项禁止；**复制**禁选“目标==源父目录”（否则同名复制报 -8），允许进入源文件夹自身（甚至子目录）；**移动**禁选源文件夹自身及整个子树（`ensure_not_move_into_self`）+ 源父目录精确禁选（`ensure_move_not_same_parent`）；文件夹项仅允许进入非子树目录；跨账号操作禁止加密项、必须全部同父目录（搜索跨目录结果分批） | `FilesView.vue:1880-1977`、`NetdiskFolderPickerModal.vue:196-233`、`FilesView.vue:2036-2040` | ↑Core（权威校验）+ UI（禁用/提示） | Core validate copy/move 返回原因；UI 目录树置灰同规则 |
| R36 | 复制/移动结果模型：HTTP 始终 200，业务成败看 `kind`；默认不传 `ondup`，百度逐项处理：不冲突项已完成，同名项在 `failed_items` 以 `error_code=-8` 返回；随后**只对冲突项**让用户选 `newcopy`（保留两者，自动 `x(1)`）/`overwrite`/`skip` 并重提；同名文件夹**禁止覆盖**（整目录替换不是合并），对话框含文件夹时禁用覆盖；关闭/遮罩/Esc 视为 skip；`still_running` 提示后台处理；另有 `task_errno/errno==132` 或 `authwidget` 非空 → 风控拦截引导；其余失败按项计数；部分已完成先刷新 | `api/file.ts:260-320,331-347`、`FilesView.vue:1992-2115`、`FileConflictDialog.vue:26-41,57,74-85` | ↑Core（逐项结果 + ondup 语义 + 风控）；UI（冲突对话框） | Core 的 copy/move 用例返回逐项结果/冲突项；可提供 `resolve_conflicts(items, ondup)`；Flutter 只渲染冲突列表与选择 |
| R37 | copy/move/rename 是后端长轮询（share→taskquery），前端超时 360s；60 次轮询仍未完成返回 `still_running=true`，按“仍在后台处理，请稍后刷新查看”提示而非报错 | `api/file.ts:221-234,316-320`、`FilesView.vue:1998-2001` | ↑Core | Core 应把这类操作做成异步作业/事件（见 `CoreEvent`），UI 不阻塞 6 分钟；至少保持“未完成不等于失败”的语义 |
| R38 | 重命名：加密项禁止；名称未变直接关闭并提示“名称未变化”；提交 `{path, newname, id: fs_id}`（数字）；校验失败/进行中不可重复提交；成功后刷新 | `FilesView.vue:2118-2161`、`api/file.ts:247-252,343-347` | ↑Core（校验与执行）+ UI（对话框） | 同 R33；Core 返回 no-op/成功/失败 |
| R39 | 新建文件夹：表单回车提交（阻止原生刷新）、空名/特殊字符校验、提交中禁用重复提交、成功后刷新；名称 `trim()` | `FilesView.vue:1157-1200`、`FilesView.test.ts`“回车提交/不重复提交” | UI（表单）+ ↑Core（校验 R33） | Flutter 表单回车提交 + `isSubmitting` 锁；目录名用 Core 校验 |
| R40 | 跨账号复制/移动/下载是后端编排作业（源账号临时私密分享→目标账号转存/下载→撤销分享；移动成功才删源）；前端提交后每 **1s** 轮询 `GET /cross-account/jobs/{id}`；连续失败 **10 次**停止跟踪并提示“任务仍在后台执行”；作业结束若对话框已收起则弹可点击通知（成功/告警/失败，下载模式可跳下载管理）；移动完成后仅当 `source_deleted` 才刷新源列表；下载模式默认目标账号：已保存的默认下载账号 > 第一个 SVIP 账号 > 唯一候选；修改目标账号时 `targetDir` 重置为 `/`；下载模式未选本地目录不能提交；同时可勾选“设为默认下载账号”写回配置 | `components/CrossAccountTransferDialog.vue:218-222,282-289,340-376,403-416,434-544`、`FilesView.vue:1951-1984`、`__tests__/CrossAccountTransferDialog.test.ts` | ↑Core（作业状态机与事件、默认账号选择/保存）+ UI（进度/通知） | Core 把跨账号作业做成事件（阶段/告警/失败阶段）；“设为默认下载账号”是配置写入；Flutter 通知点击可路由到下载页 |

### 2.4 任务状态合并、事件与排序

| ID | 规则（现状） | 证据 | 归属 | 迁移要求 |
|---|---|---|---|---|
| R41 | 下载列表是 `/downloads/all` 混合文件+文件夹（后端已排序）；WS 连接时停主轮询，未连上且（有活跃任务或初次加载未成功）以 **1s→30s 自适应**轮询；没有活跃任务且已成功加载后停轮询；WS 重连成功立即全量刷新；初始失败不清空列表以保持轮询 | `DownloadsView.vue:644-673,858-937,1881-1902` | ↑Core（任务集合/事件）+ UI（只渲染） | Core 持有任务注册表；UI 订阅快照+增量；不再有“是否连上 WS 决定是否轮询”的分支 |
| R42 | 下载刷新合并：记录请求发出时间；若 WS 在请求之后修改过该 id（`mainListWsTime`）则保留现有项；若 WS 在请求之后删除（`mainListDeletedAt` 墓碑）则跳过；补充仅在 WS 新增且不在 API 结果中的项；错误时保留旧列表 | `DownloadsView.vue:858-910,651-657` | ↑Core | 由 Core 做快照/事件定序；UI 不要用本机 `Date.now()` 与 HTTP 响应赛跑 |
| R43 | 下载状态筛选分组：`active = downloading/scanning/decrypting`，`waiting = pending/paused`，`completed = completed`，`failed = failed`，其他只进 `all`；计数基于账号过滤后的列表；账号过滤默认全部（`null`），按 `owner_uid===filter` 精确匹配，缺 owner 的项不出现在账号计数；清除已完成/失败按列表中实际出现的 owner_uid 逐个调用（缺失/0 传 undefined 由后端按活跃账号兜底） | `DownloadsView.vue:586-613,725-781,1050-1074` | UI（筛选/计数）+ ↑Core（清除接口按账号语义） | Core 的 clear 用例支持 `owner_uid`，或直接由 Core 对全部归属账号一次清；Flutter 不循环 N 个账号发请求 |
| R44 | 下载排序：字段 `created_at/name/size/progress/status/speed`，默认 `created_at desc`；字符串 `localeCompare('zh-Hans-CN')`；文件夹名称取 `name \|\| 路径末段`，进度取 `completed_files/total_files`，文件取 `downloaded_size/total_size`；状态优先级 `downloading0 scanning1 decrypting2 pending3 paused4 failed5 completed6`（未知 99）；主值相等且字段非 created_at 时用 `created_at` 倒序 × 方向 | `DownloadsView.vue:557-584,675-769` | UI（排序派生）；状态排序可共享枚举 | Flutter 本地排序即可，但中文排序规则/状态优先级需保持或产品重新定义；Core 不依赖该排序 |
| R45 | 下载事件应用规则：`created` 不带 group_id 才插入主列表（unshift，pending，owner_uid，有 original_filename 则 `is_encrypted=true`）；`progress` 只更新大小/速度并自纠错 `owner_uid`，**不更新状态**；`decrypt_progress` 若已 completed 则忽略，否则置 decrypting/is_encrypted；`decrypt_completed` 设 decrypt_progress=100 与 local_path；`status_changed` 非 downloading 清零速度，pending+error 写回 error，其他清 error；`completed` 用 `downloaded_size ?? total_size` 推终值，清速度，加密项解密进度 100，文件夹 `completed_files+1`；`failed` 写 error 清速度；`paused` 清速度；`resumed` 直接置 downloading；`deleted` 记墓碑并删除；`skipped`（带 group_id）乐观给文件夹 `skipped_count+1`，若详情打开同步调整 skipped/pending | `DownloadsView.vue:1424-1685` | ↑Core（任务状态机/合并）+ UI（渲染） | 这些“迟到/乱序事件不得回退终态”“终态用事件终值”“乐观+1 由权威值校正”的规则必须由 Core 统一输出正确快照；Flutter 不应重写事件 if/else |
| R46 | 文件夹事件：`progress` 若当前为 paused/completed/failed/cancelled 则忽略；更新大小/速度/`total_files`；`completed_files`、`skipped_count`、`skipped_size` **只增不减**（`Math.max`）防旧进度回退乐观 +1；`scan_completed` 写 total_files/total_size 并置 downloading；`completed` 把 `completed_files=total_files`；`resumed` 不覆盖状态（等 status_changed）；`status_changed` 非 downloading 清速度；`deleted` 墓碑删除 | `DownloadsView.vue:1744-1865` | ↑Core | 同上；Core 的文件夹聚合进度/计数应是权威且单调 |
| R47 | 文件夹详情：打开时订阅 `download:{folderId}`；`showFolderDetail` **无条件启动 2s 定时器**（即使 WS 已连；只有连接状态变化为 connected 时才停）；WS 断开时再启；合并子任务同 R42（独立请求序号 + WS 时间戳 + 删除墓碑，丢弃乱序旧响应）；跳过文件单独从 `/downloads/folder/{id}/skipped` 取并合成 `skipped-{folderId}-{relative_path}` 行（无操作）；统计：总文件数/已完成/跳过取**文件夹行**上的后端累计值（不数内存子任务），`pending = 内存 pending + max(0, total - folderCompleted - folderSkipped - 非终态子任务数)`；主进度 `completed_files` 仍按子任务 completion 乐观 +1；弹窗搜索只按 `relative_path/filename` 子串过滤 | `DownloadsView.vue:1207-1422,1687-1742`、`DownloadsView.vue` 模板 259-285 | ↑Core（文件夹详情 DTO/聚合）+ UI（弹窗） | Core 应直接给 `FolderDetail{task, files, skipped, stats}`；避免 Flutter 重算“待处理”公式与翻页取全量再过滤（当前 `/downloads/all` 拉全量后按 group_id 过滤，成本高） |
| R48 | 上传：WS `upload:*` 连接时停轮询，否则活跃/初始未成功时 **1s→30s** 自适应轮询；刷新是**整表替换**（无下载那种 WS 合并）；事件：`created/completed/failed` 触发刷新；`progress` 更新 uploaded/total/speed/chunks，若状态为 encrypting 则改 uploading；`encrypt_progress` 设 encrypting；`encrypt_completed` 设 100/original_size 并直接 uploading；`status_changed` 只改状态；`paused` 清速度；`resumed` 置 uploading；`deleted` 过滤；状态含 `pending/checking_rapid/encrypting/uploading/paused/completed/rapid_upload_success/failed` | `UploadsView.vue:300-399,621-752`、`api/upload.ts:8` | ↑Core（状态机）+ UI | 与下载统一为 Core 任务模型；Flutter 不需刷新整表；保留“续传直接显示速度/剩余时间”的体验（resumed→uploading） |
| R49 | 转存：WS `transfer:*` 连接时停轮询；未连上且 `hasActiveTasks` 时用**固定 2s** `setInterval`（非自适应）；刷新失败会把 `tasks` **清空**（与下载/上传保留旧列表不同，迁移时不要照搬）；活跃状态 `queued/checking_share/transferring/downloading/cleaning`；完成组 `completed/transferred`，失败组 `transfer_failed/download_failed`；清除已完成/失败是逐条 `deleteTransfer` 循环；`created/completed/failed` 事件刷新整表，`status_changed` 只改状态，`deleted` 过滤；`highlight` 3s 后清 query；任务名取 `file_name → 单文件 name → “等 N 个文件” → 分享链接短码截 8 位` | `TransfersView.vue:320-429,486-557,573-671`、`TransfersView.vue:325-348` | ↑Core（转存状态机/批量清除）+ UI（列表/跳转） | Core 提供转存任务列表与事件；清除用批量接口；Flutter 重连/重进靠快照，不靠固定 2s 轮询；不要清空列表 |
| R50 | 自动备份：WS `backup:*` + 轮询兜底（仅“WS 未连且存在活跃任务”时，2s→30s）；每个配置的活跃任务=`listBackupTasks(configId,1,1)` 第一条中非 `completed/cancelled/failed/partially_completed` 的任务；活跃时取前 5 个文件任务；`loadData` 并行拉配置/加密状态/管理器状态；事件：`progress` 直接改活跃任务与 `selectedTasks` 中同 id 项；`file_progress` 只改进度并失联时重拉前 5 文件，若状态为 encrypting/decrypting 则改 transferring；`file_status_changed` 改状态，completed 时 `transferred_bytes=file_size`；`file_encrypting/encrypted` → encrypting/waiting_transfer；`file_decrypting/decrypted` → decrypting/completed；`file_encrypt_progress/decrypt_progress` 改进度并置对应状态；`created/status_changed/paused/resumed/cancelled` 重新加载该配置活跃任务（并刷新详情）；`completed/failed` 重新 `loadData` 整体；事件无 `config_id` 时先从内存活跃任务/选中任务反查 | `AutoBackupView.vue:136-172,562-696,714-945,968-986` | ↑Core（备份任务状态机 + 事件带 config_id）+ UI | Core 事件应自带 config_id 且统一文件/任务状态；Flutter 按配置分组渲染；不要复制事件里重复重拉逻辑 |
| R51 | 备份详情：历史任务取前 50 条（按最新）；切换任务重置文件页/概览；文件任务分页 **20**，`total` 来自接口；单文件重试仅 `status==='failed' && retry_count<3`；暂停允许 `queued/preparing/transferring`，恢复仅 `paused`，取消含 `paused`；跳过原因（已存在/未变化/用户取消/配置禁用/过滤：隐藏/系统/临时、扩展名不在包含/被排除、目录被排除、过大/过小）与过滤动作的汉化；文件事件 `file_progress/file_status_changed` 只更新当前任务；主任务 `status_changed/completed/failed` 重拉文件列表 | `BackupTaskDetail.vue:44-49,66-108,133-159,174-183,218-260,280-301,304-320,351-417` | UI（展示/分页）+ ↑Core（重试次数上限、状态机、跳过原因枚举） | 原因用枚举/结构化字段，不让 Flutter 解析字符串；重试上限/可操作状态由 Core 返回能力位 |
| R52 | 顶栏/底栏任务摘要：`/tasks/summary`；有 active（download/upload 的 `active>0`）时每 **3s**，否则 **6s**；页面 hidden 跳过请求，重新可见立即刷新并重置计时；`remaining<=0` 不显示；`paused = active<=0`；`percent` 仅在 `scanning && !paused` 时为 `null`（不确定），否则 `total_bytes>0 ? min(100, floor(done_bytes/total_bytes*100)) : 0`；未完成数>99 显示 `99+`，`failed>0` 角标变红；折叠侧栏只在图标上显示数量，展开侧栏显示进度条 | `stores/taskSummary.ts:16-114`、`MainLayout.vue:31-51,240-262,311-325`、`stores/__tests__/taskSummary.test.ts` | UI（展示派生）/ ↑Core（如提供 summary 计算） | Core 直接以事件推 summary（或 Flutter 从任务流派生）；Flutter 在后台时降低通知刷新；菜单/底栏/托盘/通知共用同一 Indicator |
| R53 | 离线下载是 **active-only**：列表/新建/取消都只用当前活跃账号，不显示账号维度；但 WS 订阅是通用 `cloud_dl` 主题，事件必须按 `owner_uid === activeUid` 过滤（`owner_uid` 非 number 直接丢弃，宁失勿误）；切换账号清空列表/详情/自动下载待处理并递增 list/detail 请求版本，旧回包丢弃；`task_completed` 后仅当本页内存 `autoDownloadConfigs` 中该任务 `askEachTime=true` 时弹目录选择并 `triggerAutoDownload`（batch download，`fs_id=0`，路径 `save_path/file_name`）；`askEachTime=false` 时后端已自动下载，前端**不得**重复触发；添加任务拒绝空 URL，`save_path` 默认 `/`，把 `save_path`（非 `/`）写回转存配置 `recent_save_path/recent_save_fs_id`，本地目录变更写最近下载目录 | `CloudDlView.vue:342-398,460-528,663-760,810-888`、`composables/useCloudDlWebSocket.ts:21-34,267-316` | ↑Core（新账号绑定事件、自动下载/询问流程、列表） | “完成后自动下载”需要 Core 在不知 UI 是否存活时也能执行：建议 Core 保存 auto_download 策略；需要询问目录时通过 Core 事件请求 UI 并等待选择；Flutter 不能依赖内存 Map |

### 2.5 分享、分享同步、配额

| ID | 规则（现状） | 证据 | 归属 | 迁移要求 |
|---|---|---|---|---|
| R54 | 分享失效判定只看百度字段：`typicalPath.trim()==='分享的文件已被删除'` → deleted；`expiredType===-1` 或 `typicalPath==='分享已过期'` → expired；其余正常；`status` 映射 0 正常、1 已失效、3 审核中、其他未知，但**失效优先于 status**；`expiredTime` 0=永久（或已过期），>1e10 视为毫秒；已过期不可改有效期 | `api/share.ts:81-99,124-130`、`SharesView.vue:427-531` | ↑Core（失效分类/过期时间规整为时间点 DTO）+ UI | Core 直接给 `dead_kind`、`expires_at`（UTC 毫秒或 0）与 `status_label`；Flutter 不按中文 marker 判断 |
| R55 | 我的分享分页：每页 **20**；百度 `/share/record` 的 `total` 恒为 0，不能用于分页；页面条数=`count ?? list.length`，`has_more` 决定翻页；顶部计数 total>0 用 total，否则本页数（多页注明“第 n 页 · 本页 N 条”）；下载/保存次数仅当任意行非 null 才显示该列（不臆造 0） | `SharesView.vue:381-386,397,416-423,654-677`、`api/share.ts:63-79` | UI（展示）+ ↑Core（分页 DTO 给 has_more/next） | Core 统一分页模型（`items,total?,has_more`）；Flutter 分页不要用 total 判空 |
| R56 | 修改有效期：选项 1/3/7/30 天、-1 永久；单条/批量成功后按返回逐条就地在列表更新（不整表刷新）；批量先跳过已过期项与（按偏好锁定的）失效项并提示；接口超时值 `30s+5s×条数`；失败时刷新列表兜底；已过期/正在更新/批量更新中锁定；切账号后丢弃旧回包（accountEpoch）；`?` 详情提取码复制文案：`链接: {shortlink}?pwd={pwd}\n提取码: {pwd}` | `SharesView.vue:533-651,718-756`、`api/share.ts:119-155,184-193` | ↑Core（改期用例/逐条结果、过期不可改）+ UI | Core 提供逐条结果与时间；Flutter 本地更新或重拉快照；剪贴板用平台通道 |
| R57 | 创建分享：默认有效期 **7 天**；提取码可空→自动生成 4 位小写字母/数字；非空必须 4 位字母数字；文件列表为空拒绝；返回 `{link,pwd,shareid}`；复制文案 `链接: {link}?pwd={pwd}\n提取码: {pwd}` | `ShareDialog.vue:206-275,283-310`、`api/share.ts:166-168,224-232` | ↑Core（校验/默认/生成）+ UI（表单/复制） | Core 生成提取码并返回完整分享；Flutter 不自行 random |
| R58 | 分享同步订阅默认值：`conflict_strategy='overwrite'`、`delete_missing=false`、`share_url` 必须包含 `pan.baidu.com`、名称必填；`poll_config.enabled=true, mode='interval', interval_secs=1800`；间隔最小 **600s**、最大 86400（UI 步进 300）；scheduled 缺省 03:00 且小时/分夹取 0–23/0–59；cron 提交前 trim，保存前用本地预览的 `invalidReason` 拦截已知无效表达式（预览尚未返回则放行，由后端兜底）；存在正则规则时保存前必须经后端 `validateExcludeRules` 通过；`disabled` 时保存为 `enabled:false, mode:'disabled'`，其余模式清空无关字段（schedule/cron） | `ShareSyncView.vue:1461-1566,1568-1574,1688-1704,1735-1802,1804-1827,1856-1911` | ↑Core（规范化/校验/默认）+ UI（表单） | Core DTO 做同一固定点；Flutter 可做即时提示，但不得自行决定默认与裁剪 |
| R59 | 同步目标模型：至少 1 个目标；每个账号最多 1 个网盘目标（主目标可指定 `account_uid`，其余为归集目标）+ 最多 1 个本地目标；网盘路径提交前 trim + 合并 `/` + 补前导 `/`，根为 `/`；本地路径**只 trim 不做 `/` 归一**（保留 `D:\` 等平台格式），绝对/存在/可写由后端校验；本地 `mode` 不由用户选，按“该下载账号是否有网盘目标”推导：有→`transfer_and_download`，无→`share_direct` | `ShareSyncView.vue:1199-1277,1735-1783,1829-1854,1914-1954` | ↑Core（目标模型推导与校验）+ UI（开关/账号选择） | Core 接收统一 `SyncTarget`，自己推导 mode 并校验；Flutter 只呈现“转存到网盘/下载到本地”开关与账号选择 |
| R60 | 跨账号目标语义：`account_uid` 缺省/0/等于订阅所属账号都视为“所属账号”；`download_uid` 同理；本地目标可选“跟随所属 / 跟随全局默认下载账号（未设置回退所属）/指定账号”；**订阅所属账号**（`owner_uid`）决定“谁在轮询分享”，网盘目标账号只决定转存去向，不改变订阅归属；额外归集目标仅在“转存到网盘”开启时生效/提交（关闭时保留本次会话草稿）；每个账号只允许 1 个网盘目标（含所属账号）；保存时只提交开启目标及非默认账号字段；`owner` 账号掉登录时提示“所属账号未登录”（`ownerLoggedIn`） | `ShareSyncView.vue:1278-1352,1397-1425,1461-1566,1723-1733,1914-1954,818-822`、`ShareSyncView.vue:454-506` | ↑Core（按账号分腿执行、目标校验）+ UI（账号选择/草稿） | Core 按账号分别执行并汇总状态；Flutter 保存草稿仅为交互，不参与业务判定 |
| R61 | 排除/包含规则语义（帮助文案即产品约定）：规则匹配相对分享根目录的**完整路径**、区分大小写；`*` 跨目录层级、`?` 单字符；目录路径命中→整棵子树；包含规则命中后仍再应用排除规则；添加任意包含规则后文件必须至少命中一条；目录不因名称未命中而跳过扫描；工具栏“排除内容”（`exclude_paths`）是精确路径，选目录含其内容；通配符/正则/精确路径三者互不转换；Rust regex 不支持 lookaround/反向引用 | `ExcludeRuleHelp.vue:4-71`、`ShareIncludeExcludeEditor.vue`、`SettingsView.vue` 说明 | ↑Core（匹配引擎）+ UI（帮助文案/编辑） | 匹配语义只能由 Core 实现；Flutter 复制帮助文案时跟随 Core 能力（例如后端不支持正则时禁用正则选项：`regexSupported/regexReady`，失败保持 glob 可编辑） |
| R62 | 规则输入解析：**只有换行**是批量分隔符；逗号/分号/顿号/空格都是合法文件名字符；每行 trim 后去空；合并去重保序；错误信息 `kind/index/message` 转“正则第 N 条：…/本次新增第 N 条”并区分新增（`describeRuleErrorFrom`）；常用规则词表存后端配置 `share_sync.exclude_preset_rules/exclude_regex_preset_rules`，订阅编辑器与设置页共用同一解析/归一逻辑 | `utils/excludeRules.ts:1-87`、`ShareIncludeExcludeEditor.vue:456-575,740-793`、`SettingsView.vue:1217-1324`、`ShareSyncView.vue:1695-1700` | ↑Core（规则校验/归一/词表持久化）+ UI（输入/标签） | Flutter 不按逗号拆；规则校验接口返回结构化 `kind,index,message`；词表写入配置 |
| R63 | 同步路径保真：选中的 `include_paths/exclude_paths` 只规整分隔符与前导斜杠，**保留文件名全部空白（含尾随空格）**；手工输入的目标路径才 trim；正则/通配符列表只 trim + 去重。根别名：分享根列表以真实 `rawPath→logicalName` 建表，任何多对一/一对多/祖先重叠冲突都整体失败并阻止确认（不按后缀猜、不全局剥 `/apps/bypy`）；合成 `sharelink\d+-\d+` 命名空间段只剥离首段；仅展示时剥命名空间不改模型值 | `ShareSyncView.vue:1829-1854,1856-1911`、`utils/shareSelection.ts:56-204`、`ShareFileSelector.vue:247-261,331-345,380-387` | ↑Core（路径规范化/别名冲突规则）+ UI | 迁移时若在 Flutter 重写字符串裁剪会破坏尾随空格文件名；建议 Core 直接返回规范化 key 与接受路径 |
| R64 | 分享文件树选择（路径模式）：`include_paths` 为空 = 整个分享（哨兵 `wholeShare`）；显式选中目录=整棵子树，并覆盖其所有后代；取消一个被祖先/整分享覆盖的项时，必须沿链路逐级加载**全部直接子项**，把覆盖者替换为“其余兄弟”，失败则整体回滚；目录只有在完整子项全选中时才显示 checked（仅加载一页不能推断全选），有后代选中为 indeterminate；输出时去掉被祖先覆盖的冗余项，未改动时**原样回显初始数组**；被展开的目录后续新增内容不再自动跟随（`followLostDirs` 提示）；`pathSelection` 模式 vs fs_id 模式分开 | `utils/shareSelection.ts:206-503`、`ShareFileSelector.vue:315-345,390-427,648-760,1338-1391` | ↑Core（选择语义/路径归一）或 Flutter 纯逻辑逐条移植 + 测试 | 这是最容易做错的交互逻辑；建议 Core 提供纯函数等价物或共享测试向量；Flutter 不应简化成简单集合勾选 |
| R65 | 分享树导航/请求：个人版根目录进入子目录需拼 `/sharelink{uk}-{shareid}/{名称}`，子目录返回 path 已带 sharelink；企业版接口只认原始 path（带 sharelink 会被拒）；路径模式一律用逻辑 key 拼命名空间，不把根物理路径塞进 sharelink；根列表分页晚到只补别名不重置用户已改选择；目录分页/滚动加载与缓存（`childrenCache`，complete 标记）；选中 fs_id 折叠规则：文件夹只发显式勾选的目录 id（`folderOnly` 不把子级全选提升为父级，避免排除范围放大）；普通模式：进入过的文件夹子项全选→发父 fs_id、部分选中→只发子项、未进入过的文件夹→发文件夹 id | `ShareFileSelector.vue:515-620,1002-1030,1329-1391` | ↑Core（preview/share_dir API 的租户差异、路径别名）+ UI（树选择） | Core 应屏蔽企业版/个人版路径差异；Flutter 树选择注意“只发显式勾选的目录”不能折叠放大 |
| R66 | 配额读模型：`/budget` 快照的 `per_account` 被拆成 budget 切片（vip_cap/base）与 usage 切片（used）；WS `budget:*`：`budget_recomputed` **只全量替换** machineBudget+perAccountBudget（不动 usage）；`usage_snapshot` **只替换** perAccountUsage（不动配额）；视图 join by uid，缺 usage 默认 0；多账号 = perAccountBudget.length>1；首屏拉快照+订阅，卸载取消订阅 | `stores/budget.ts:36-82,96-174`、`views/settings/BudgetPanel.vue:606-647`、`types/events.ts:637-665` | ↑Core（快照/事件）+ UI | Core 统一推送完整 Budget 快照或带版本的增量；Flutter 避免自己维护两份切片与 join 规则 |
| R67 | 配额策略与默认（前端值）：权重默认 normal=1/vip=3/svip=5，机器总上限 auto 默认 32；代码推荐表 normal(1 线程,4MB,1 并发)、vip(10,4,3)、svip(15,5,5)；**仅 threads 超过代码默认值只黄字警告不拦截**；自定义模式 threads 超过账号 `vip_cap_download/upload` 则前端即时拦截（`vip_cap==0` 不判）；`auto_apply_recommended=true` 时跳过该硬校验；机器/VIP 表单首屏必须用 `/config` 的真实值覆盖内置默认值（否则显示与生效脱节）；保存账号配置时**剥离 `chunk_size_mb`**（运行时按文件大小+VIP 自适应，不由账号配置驱动）；`readonly` 时拒绝保存 | `BudgetPanel.vue:88-96,104-129,135-170,193-232,448-550`、`SettingsView.vue:243-276,258-276,353-370` | ↑Core（配额计算、硬上限校验、默认值、推荐值、自适应分片说明来源）+ UI（告警/表单） | Core 返回配额/上限与 `threads_allowed`；Flutter 的“超推荐警告”阈值取 Core 配置而非硬编码；默认值不要在 Flutter 重复一份 |
| R68 | 设置页表单与保存：`formData` 深拷贝配置；缺省补 `conflict_strategy`（smart_dedup/overwrite）、`share_sync` 空词表、`notification` 默认、`ui` 四项默认；下载目录必填且校验绝对路径（Windows 盘符/UNC 或 `/` 开头）；`server.port` 1–65535；`max_global_threads` 1–20、`max_concurrent_tasks` 1–10、`max_retries` 0–10（这些全局线程/并发字段仍在表单校验里但 UI 已提示由配额面板接管）；代理启用时主机/端口必填；通知保存前过滤空 name 请求头；保存时一次 `PUT /config`，随后另存转存默认行为、自动备份触发配置（**各自 try/catch 仅 console.warn，部分失败仍提示“配置已保存”**）；任何保存后重载推荐配置；保存后同步更新代理轮询 | `SettingsView.vue:1401-1457,1460-1544,1619-1711`、`SettingsView.vue:243-256,302-315` | ↑Core（配置 schema/校验/默认/原子保存）+ UI（表单） | Core 提供统一 `SettingsService.update(patch)`（分域保存、部分失败明确返回）；Flutter 不再一次 PUT 全量并用“部分失败只 warn” |
| R69 | 界面偏好：4 个开关存后端 `[ui]`，前端只读取并兜底默认：`remember_netdisk_path=true`、`account_quick_bar=false`、`highlight_dead_shares=true`、`disable_dead_share_actions=false`；快捷条仅桌面多账号显示；`disable_dead_share_actions=true` 时失效分享只保留取消（提取码/详情/复制/改期/查看均被锁） | `stores/uiPrefs.ts:14-23`、`SettingsView.vue:117-143,1491-1496`、`MainLayout.vue:330-332`、`SharesView.vue:427-452` | ↑Core（配置项）+ UI（行为） | 默认值/键名归 Core 配置 schema；Flutter 绑定配置流并响应变化 |
| R70 | 通知配置默认与归一：总开关 `enabled=false`，事件 9 项全 true，webhook 默认 POST、`application/json`、超时 10s、默认 body 模板；`share_sync_file_list_limit` 默认 5、最大 50；`normalizeNotificationConfig` 合并默认值；保存与“发送测试”都会过滤空 name 请求头；测试接口超时 70s；测试草稿深拷贝不影响表单 | `api/config.ts:477-564,590-599`、`NotificationSettingsSection.vue:177-258` | ↑Core（配置 schema/归一/测试）+ UI（表单/测试结果） | Core 保存默认值与校验（超时 1–60、limit 0–50）；Flutter 测试按钮调 Core 用例并展示各渠道结果 |
| R71 | 代理配置：类型 none/http/socks5；启用时 host 必填、port >0；切回 none 清空 host/port/用户名/密码；`allow_fallback` 默认 true；保存后立即生效无需重启；非 none 时每 **5s** 轮询 `/proxy/status`（状态 normal/fallen_back_to_direct/probing/未配置，抖动次数、下次探测倒计时）；“测试连接”用当前表单值（不要求先保存）；关闭自动回退时代理故障将无法访问页面（需改 toml） | `SettingsView.vue:854-984,1499-1537,1727-1790,1650-1684`、`api/config.ts:409-441` | ↑Core（代理运行状态/测试/热更新）+ UI（表单/状态展示） | Core 暴露代理状态事件/轮询内部化；Flutter 不每 5s 拉 HTTP |
| R72 | 自动备份触发配置：上传触发支持文件监听（`watch_enabled`，受加密密钥与系统监听能力门控）+ 间隔兜底（默认开，10–1440 分钟，步进 10）+ 每日全量扫描（默认开，02:00）；下载触发仅轮询：`scheduled`（默认 02:00）或 `interval`（10–1440 分钟）；**双向同步复用上传触发设置**；下载不支持监听（百度无通知）；每次勾选/时间变更**立即** `PUT /config/autobackup/trigger`（不随“保存设置”按钮），失败只 toast；密钥未配置时相关控件禁用；文件监听可用性来自 `/system/watch-capability`（含 platform/backend/reason/suggestion/warnings） | `SettingsView.vue:1378-1399,1801-1858,740-851`、`api/autobackup.ts:617-689` | ↑Core（触发策略持久化/能力探测/校验）+ UI（表单） | Flutter 需显示平台能力差异（Android 无桌面文件监听）；触发配置保存与主配置解耦，但要有明确的逐项保存反馈 |
| R73 | 自动备份配置创建：默认 `direction='upload'`、`watch_config {enabled:true, debounce_ms:3000, recursive:true}`、`poll_config {enabled:true, mode:'interval', interval_minutes:60}`、`filter_config {include:[], exclude:['.*','*.tmp','~$*']}`、`encrypt_enabled=false`；上传策略默认取全局配置（缺省 smart_dedup），下载取全局默认（overwrite）；同步默认 `newer_wins` + `auto_detect`；切到 download 自动关 `watch_config.enabled`；切到 sync 强制关 `encrypt_enabled`；仅 upload 显示加密；加密开关在未配置密钥时禁用；**加密选项创建后不可更改**；创建后只能改名与冲突策略，目录/方向/加密/归属账号不可改；编辑保存只提交**相对生效值**改动过的字段（`upload/download/sync_conflict_strategy ?? 默认`），空 payload 不发请求（避免备份进行中时仅改名被策略修改拦截） | `AutoBackupView.vue:74-109,174-229,260-353,1249-1454` | ↑Core（配置模型/不可变字段/局部更新）+ UI（表单） | Core `update_backup_config` 只更新提供字段并拒绝不可变字段；默认值不抄到 Flutter；移动端需要隐藏/标注不支持的监听与加密限制 |
| R74 | 自动备份冲突策略语义（选项说明）：上传 smart_dedup 内容相同秒传/不同自动重命名、auto_rename、overwrite（危险）；下载 overwrite/skip/auto_rename；同步 newer_wins（比较双端 mtime）/local_wins/remote_wins/skip；首次同步 auto_detect（比对 MD5，不同按冲突策略）或 adopt_both_sides（双端现状直接作基线不传输）。**配置未显式设置时，后端生效兜底值固定为 smart_dedup/overwrite/newer_wins，并不跟随系统设置**（与创建表单的“默认使用系统设置”文案不同）；警示：父目录配置覆盖子目录会重复上传；同本地/云端路径同时建上传+下载会循环同步——仅提示不拦截 | `AutoBackupView.vue:284-294,1288-1407,1435-1449` | ↑Core（策略枚举与执行）+ UI（选项文案/风险提示） | 合并两类默认：Core 明确“配置缺省值”和“新建默认值”；Flutter 显示时不要写“跟随系统设置”造成误导；重叠/循环检测建议上移 Core 校验 |
| R75 | 自动备份入口前置：自动备份设置页在未配置加密密钥时显示“需要先配置加密密钥才能使用自动备份功能”并禁用触发相关控件；但自动备份页创建配置与触发并不要求 `has_key`（`encrypt_enabled` 可选），两处门控不一致；密钥生成返回明文 key 仅弹窗展示一次，导入/导出/删除需确认与安全提示；自动备份详情/列表按 `owner_uid` 过滤，新建时默认归属 `activeUid` 可改 | `SettingsView.vue:706-714,600-693,1860-1917`、`AutoBackupView.vue:65-83,224-229,1290-1317`、`AutoBackupView.vue:44-60,1249-1257` | ↑Core 决策（是否需要密钥为业务前置）+ UI | 迁移前由产品/Core 明确：备份是否强制加密；Flutter 两端门控一致；密钥材料走 Core 安全存储/DPAPI/Keystore，不经 UI 日志 |
| R76 | 加密上传/备份与解密：加密文件命名 `BPR_BKUP_<uuid>.bkup`；百度下载加密文件由引擎自动解密（列表提示“加密文件 - 下载时自动解密”）；解密跨设备错误映射：缺映射/密钥版本不匹配/未配置密钥/解密失败四种文案；上传/下载/备份事件里有 encrypting/decrypting 进度态；删除密钥后已加密文件不可恢复；导出解密数据包含 `encryption.json`（密钥配置）与 `mapping.json`（映射）可离线 decrypt-cli | `utils/fileUtils.ts:6-48,277-284`、`SettingsView.vue:645-692`、`DownloadsView.vue:1528-1561`、`UploadsView.vue:650-668`、`AutoBackupView.vue:666-694` | ↑Core（加密/解密/映射/密钥）+ UI（提示/确认） | Core 返回解密错误枚举；Flutter 不自行判断文件名以外的加密状态；导出走保存文件对话框（移动端 SAF） |
| R77 | 分享同步轮询展示/操作：间隔显示“每 N 分钟”（N=floor(secs/60)）；scheduled 显示“每日 HH:MM”；cron 显示 `Cron <expr>`；disabled 显示“已禁用”；`mode` 为空/未知时 UI 归一为 interval，`enabled=false` 归一为 disabled；`interval_secs` 非法或 <600 抬到 600，缺省 1800；scheduled 的 hour/minute 仅在该模式保留（缺省 3:00）；cron 模式清 schedule，interval 清 cron/schedule；订阅卡片“已暂停（链接失效）”显示 reason 并提示更新链接后点恢复；链接失效暂停轮询 | `ShareSyncView.vue:1501-1566,2138-2158`、`ShareSyncView.vue:55-60`、`api/shareSync.ts`（订阅类型） | ↑Core（规范化/调度）+ UI（显示） | 调度与恢复由 Core 负责；Flutter 只格式化展示；轮询间隔下限 600s 在 Core 再校验 |
| R78 | 分享同步运行记录：列表取第 1 页 30 条；运行详情先 `GET /runs/{id}`，明细 `GET /runs/{id}/items` 用服务端 `item_page_size`、带 status/action/q 过滤、**关键字防抖 300ms**、筛选变更回第 1 页；换 run 时清筛选并递增请求版本丢弃旧回包；运行条目状态有 已排除 等，原因可说明命中的规则；排除明细有上限（`excluded_truncated` 时提示只记录前 N 条；旧 run 可能已清理明细 `excluded_details_pruned`）；所有动作/目标/状态/原因中文映射 | `ShareSyncView.vue:834-960,2063-2080,591-760`、`ShareSyncView.test.ts` | UI（筛选/分页）+ ↑Core（run 记录/分面计数/排除明细截断） | Core 返回 run 摘要+分面计数+明细分页；Flutter 只做 300ms 防抖与展示；不要从内存推算总页数 |
| R79 | 分享同步实时：WS `share_sync` 事件 `item_progress`（含 parent_task_id 的子任务）/`scan_progress`/`run_started`/`diff_detected`/`run_completed\|failed\|cancelled`/`subscription_*`/`status_changed`；`item_progress` 终态（`completed/failed/cancelled/skipped` 等由 `SUBTASK_TERMINAL` 定义）从活动表删除并连带删其子行；非终态 upsert；`scan_progress` 只展示计数摘要（BFS 计数会增长故**刻意不给百分比**），>20s 无新帧剔除僵尸卡片，断线清空；`run_started` 清旧进度并加载子任务；按 run_id 身份保护，旧 run 的完成/取消/diff 不得清掉新 run 状态；扫描中提供“取消扫描”（带观察到的 run_id，只停扫描不取消已开始转存/下载）；子任务渲染上限 200、子级 50；子任务列表默认折叠；WS 断开且存在活跃子任务时 2s→30s 轮询 `/subtasks`；重连后刷新并清空扫描进度；`run_failed` 当前选中时 toast 错误 | `ShareSyncView.vue:963-1169,1688-1702,2043-2061,2440-2638`、`api/shareSync.ts`（cancelScan） | ↑Core（状态机/事件 seq/run 身份/任务终态）+ UI | Core 事件必须携带 subscription_id/run_id/task_id 与 seq；Flutter 只渲染“扫描计数/等待槽位/子任务”视图；不要重造基于 `received_at` 的僵尸清理 |
| R80 | 分享同步其他动作：`trigger` 特殊返回 `pending_resume`（先提示正在恢复重启前未完成同步）或 `resumed_existing`（唤醒下载任务、无空位则排队）；`resume` = 恢复轮询并立即重试一次；删除订阅同时清历史快照/运行记录；启用/停用直接 toggle；删除/触发/恢复/取消等错误文案带接口 message；`loader` 列表 ownerUid 过滤后若当前选中被过滤掉则清空选中与 runs；`?ownerFilter` 切换仅重选 | `ShareSyncView.vue:1608-1615,1956-2034`、`ShareSyncView.vue:1995-2024` | ↑Core（动作结果/幂等）+ UI | Core 返回 `{resumed_existing,pending_resume}` 语义；Flutter 按状态显示提示，不靠猜测 |
| R81 | 云端离线自动下载的创建请求不带 conflict_strategy（由后端默认），且列表/详情/取消可能携带 `owner_uid` 做归属校验；详情独立请求版本；刷新接口返回任务列表即覆盖当前 `tasks` | `CloudDlView.vue:554-575,630-660,718-725,831-862`、`api/cloudDl.ts` | ↑Core（离线任务 API/事件）；UI（详情弹窗） | 与 R53 合并：离线下载核心状态机在 Core；Flutter 只做列表/详情/表单 |
| R82 | 通用列表性能/请求约定：多个列表使用 `ownerFilter=null` 显示全部账号；`ownerFilterCounts` 只统计有数字 `owner_uid` 的项；多账号 chip 名称解析 `nickname \|\| username \|\| UID:x`（找不到也回退 UID）；`AccountSelect` 支持 `excludeUids`；`AccountFilter` 在 `accounts.length<=1` 时整体不渲染 | `AccountFilter.vue:93-166`、`components/AccountSelect.vue`、`composables/useOwnerName.ts` | UI | Flutter 统一一个 `AccountFilterBar` + `AccountChip` 组件；规则实现一次 |

### 2.6 移动端与展示规则

| ID | 规则（现状） | 证据 | 归属 | 迁移要求 |
|---|---|---|---|---|
| R83 | 移动端判定 = 视口宽度 `<768px` **或** UA 匹配移动设备；平板 UA/宽度另有 tablet；桌面 = 宽≥1024 且非移动/平板 UA；此判定用于布局（表格↔卡片、抽屉↔侧栏、吸底栏）、登录提示折叠、对话框尺寸等大量模板 `v-if` | `utils/responsive.ts:6-20,89-121,155-173`、`MainLayout.vue:1-4,327-346`、`FilesView.vue:199-211` | UI（Flutter 用窗口宽度/平台能力，不用 UA；Android 用 Material 自适应） | Flutter 以 `LayoutBuilder` 断点 + 平台能力替代 UA；不要把“窗口窄”误当“移动端”影响业务权限 |
| R84 | 移动端导航：抽屉含 10 个入口（含本地文件/转存/分享同步/离线下载/分享管理）；吸底栏仅 5 个（文件/下载/上传/备份/设置）；吸底栏固定 56px + 安全区，主内容高度 = `100dvh - 60 - 56 - safeArea`；下载/上传图标角标剩余数（>99→99+，failed>0 红），桌面折叠侧栏也显示角标；抽屉底部用户/退出；路由切换自动关抽屉 | `MainLayout.vue:93-262,339-346,689-790`、`layouts/__tests__/mobileLayoutCss.test.ts` | UI | Flutter：桌面侧栏 10 项可折叠，移动底部 4–5 个主导航 + 其他入口；任务角标/进度在导航始终可见（含托盘/通知）；注意安全区与底部操作栏不遮挡列表 |
| R85 | 移动端文件交互：网盘/本地文件均为卡片列表（非表格），每张卡片带勾选框 + 名称点击/文件夹进入；“更多”按钮打开右键同款菜单；选中后在吸底栏（桌面 `taskbar` 之上）出现批量操作（下载/分享/复制/移动/跨账号/删除等按视图不同）；桌面不渲染卡片勾选与吸底栏；工具栏在移动端变为圆形图标（搜索展开为浮层、点外/Esc 收起） | `FilesView.vue:270-330,340-460`、`FilesView.mobileSelect.test.ts`、`LocalFilesView.vue:110-161`、`styles/mobile.scss` | UI | Flutter 桌面：DataTable/列表 + 右键 + 复选框 + Shift/Ctrl 多选 + 快捷键（新增）；Android：长按/勾选进入多选 + 底部操作栏 + 下拉刷新；状态清空时机同 R28 |
| R86 | 移动端吸底栏/弹窗约定：对话框宽度 `92%`（大弹窗 `95%`；移动全屏用于 CloudDl 添加、登录小贴士默认折叠等）；表单 label 在移动端改上下布局；共享样式 `_mobile-toolbar.scss` 统一各任务页工具栏（账号筛选独占一行）；`.main-content` 统一扣高度，各页面不得写 `100vh`；大多表格/对话框在移动端有专门卡片/简化模板 | `styles/mobile.scss:1-105`、`styles/_mobile-toolbar.scss:1-60`、`MainLayout.vue:780-790`、`CloudDlView.vue:208-214`、`View` 模板中的 `isMobile` 分支 | UI | Flutter 用 Material 3 自适应：桌面 Dialog、移动全屏 BottomSheet/Page；工具栏/列表/安全区统一设计 token |
| R87 | 展示层格式约定：文件大小 `B/KB/MB/GB/TB` 两位小数（0→`0 B`）；速度 `xx/s`；ETA：`null`→“计算中”、0→“即将完成”、否则 `x小时y分钟`/`x分钟y秒`/`y秒`；时间戳 0/空→`-`，`zh-CN` 本地化；备份状态/子阶段专用文案与颜色；任务状态 → 文案/颜色分散在各视图（下载/上传/转存/备份/离线/分享同步/分享各自维护映射）；`getProgressStatus`：completed/rapid_upload_success→success，failed/transfer_failed/download_failed→exception，paused/decrypting/encrypting→warning | `utils/fileUtils.ts:204-220`、`api/utils.ts:9-78`、`utils/backupStatus.ts:29-146`、`api/download.ts`/`api/upload.ts` 的 `getStatusText/Color` | UI | Flutter 统一 `Formatter`/`StatusPresentation` 层，枚举→(label,color,icon,loading,可操作位)；文案不散落各页；备份状态以 Core 枚举为准 |
| R88 | 错误态/空态/加载态：通用 toast 由 axios 拦截器统一弹（含后端断连节流）；业务代码大量自定义 `ElMessageBox.confirm/alert`（删除、退出、覆盖、风控）；ElMessageBox 确认中带 loading 并调用 `beforeClose`（删除文件在弹窗内执行）；FilePicker 有独立 `EmptyState/ErrorState` 组件，但列表页多数只是 `el-empty` 或空 div 文案；部分视图刷新失败保留旧数据（下载/上传/备份），部分清空（转存/分享请求失败不清但初始空）；`ElNotification` 仅用于跨账号后台完成 | `FilesView.vue:1805-1857`、`DownloadsView.vue:902-909`、`TransfersView.vue:393-396`、`components/FilePicker/EmptyState.vue`/`ErrorState.vue`、`CrossAccountTransferDialog.vue:526-544` | UI + ↑Core（错误分类是否可重试） | Flutter 设计统一 `AsyncState<T>`：loading/skeleton、empty、error(retry,diagnostic)、stale；删除/风控/不可恢复动作统一确认组件；后台任务完成通知/系统通知 |
| R89 | 图标/文件展示：按扩展名映射图标与颜色（文档/表格/演示/图片/视频/音频/压缩/代码，未知 Document 灰色）；加密文件特殊展示（实际显示名优先 `original_name`，未解密前隐藏 UUID 名），列表详情标题用原名；加密项在网盘管理有“加密”标签，跨账号/复制/移动/重命名禁用 | `utils/fileUtils.ts:51-202`、`FilesView.vue:216-225,924-930`、`DownloadsView.vue:826-833` | UI（图标/标签）+ ↑Core（`original_name` 映射/加密能力位） | Flutter 图标映射可保留为展示常量；`original_name` 与可操作能力来自 Core；下载完成名优先 `original_filename` |
| R90 | 用户/会员展示：`vip_type` 0 普通、1 VIP、2 SVIP；标签 `VIP{level}`/`SVIP{level}`，等级缺省只显示 `VIP/SVIP`；头像 URL 缺失回退默认；`activeUid` 从账号摘要解析当前账号；多账号 chip 前缀“所属：”（任务/配置卡片） | `utils/vip.ts:1-12`、`components/VipAvatar.vue`、`AccountBadge.vue`、`ShareSyncView.vue:55` | UI | Flutter 统一 `VipBadge`/`AccountBadge`；uid→名称统一走 Core 账号快照 |
| R91 | 国际化/文案：无 i18n；硬编码中文；日期时间使用 `toLocaleString('zh-CN')`；部分错误直接显示后端中文 `message`；`aria-label`/`title` 仅在少数新控件补齐（搜索、账号选择、菜单等）；键盘：`Enter` 提交/搜索、`Esc` 关闭搜索/菜单、无全局快捷键（如 F2/Delete/Ctrl+F 等目前不存在） | 全局 `grep`；`FileContextMenu.vue:98-100`、`FilesView.vue:43-44`、`SettingsView.vue:543-553` | UI（Flutter 新建 l10n）+ ↑Core（错误结构化，不返回待展示中文） | Flutter 首日建立 `l10n`（中/英预留）+ 语义标签 + 文本缩放；CoreError 提供 code/details，UI 自己翻译；补全桌面快捷键（新能力） |

### 2.7 设置项与配置文件映射（摘要）

- 设置页直接编辑 `AppConfig`（`server/ui/download/upload/conflict_strategy/network/notification/...`），另有独立接口：转存默认行为（`transferBehavior`：`transfer_only`/`transfer_and_download`）、自动备份触发配置、通知配置、多账号预算/VIP 推荐/账号自定义配置、Web 认证配置、加密密钥。证据：`SettingsView.vue:1460-1544,1619-1671`、`api/config.ts:220-238,389-405`。
- 默认值兜底只在 UI：`conflict_strategy` 缺省、`share_sync` 空词表、`notification` 归一、`ui` 四项（`SettingsView.vue:1466-1497`、`api/config.ts:520-564`）；Core 必须产出完整默认，Flutter 不再兜底。
- 推荐配置 `/config/recommended` 返回 `{vip_name, recommended{threads,chunk_size,max_tasks}, warnings[]}`，仅作提示与警告展示；实际配额由预算面板按账号分配（`SettingsView.vue:163-201,243-276`）。
- 配置保存后的本地缓存：`stores/config.ts:25-30` 用深拷贝快照；`uiPrefs` 的 computed 依赖 `configStore.config`，因此设置保存成功后各页界面偏好立即生效；但设置页编辑中未保存的值不影响其他页面（同一 store 的快照语义）。Flutter 应使用 Core 配置流，不要让编辑草稿污染全局。

---

## 3. 双端体验迁移清单

### 3.1 登录与账号

- **登录方式**：扫描二维码（默认）/ Cookie 粘贴；`?mode=add` 添加账号（已有账号时仍可用）。二维码状态 `waiting/scanned/success/expired/failed`，过期/失败可刷新重试，120s 倒计时；成功后刷新账号列表。
- 账号切换入口：顶栏 `AccountSwitcher`（账号列表、添加账号、账号管理、个人信息、退出百度、退出 Web 认证）；`ui.account_quick_bar` 开启且多账号时桌面顶栏横排快捷条（移动端不显示）；账号管理设置区可切换/强制删除/添加。
- 账号过滤：任务/备份/分享同步/网盘管理切账号行为不同——任务列表默认“全部账号”（后端聚合 + 前端过滤），离线下载/我的分享/云盘管理为“仅活跃账号”；切换活跃账号后任务/备份/分享同步/我的分享/离线/网盘都会自动重载。Flutter 必须明确每个页面的“多账号维度”。
- 个人信息弹窗：头像/昵称/UID/会员/空间/登录时间（`activeProfile`）；移动端在抽屉底部点击用户进入。
- **不上 Flutter**：Web 认证登录页、Web 密码/TOTP/恢复码管理、419 刷新、localStorage token、退出 Web 认证按钮（仅当 Web 服务启用时在 Web 版保留）。

### 3.2 对话框 / 表单（Flutter 需重建的界面清单）

| 场景 | 现状组件 | 要点 |
|---|---|---|
| 新建文件夹 | FilesView 内 `el-dialog` | 名称校验（统一 R33）、回车提交、防重 |
| 重命名 | FilesView 内 | 原名预填、名称未变/非法/加密项处理 |
| 上传选择器 | `FilePickerModal`（上传模式） | 文件/文件夹/多选；加密开关；跳过秒传；上传冲突策略；最近目录/服务端默认路径；双击文件直接确认、双击目录进入 |
| 下载目录选择器 | `FilePickerModal`（download 模式） | 只选目录；当前目录可确认；设为默认；使用默认目录；冲突策略；加密文件解密说明 |
| 复制/移动到… | `NetdiskFolderPickerModal` | 仅文件夹；子树/精确禁选；新建文件夹；按目标账号浏览 |
| 同名冲突 | `FileConflictDialog` | 仅冲突项；含文件夹禁覆盖；关闭=跳过；其余已完成计数 |
| 分享 | `ShareDialog` | 有效期 1/3/7/30/永久（创建默认 7 天）、提取码随机/手填 4 位、结果链接/提取码复制 |
| 转存 | `TransferDialog` | 分享链接+提取码+粘贴识别；预览文件树与选择（fs_id 折叠规则）；保存目录/跨账号目标账号；自动下载 + 每次询问目录；保持同步（名称、范围、轮询、目标）；转存错误码文案 |
| 分享直下 | `ShareDirectDownloadDialog` | 分享链接+提取码+文件选择/全部；本地目录；`is_share_direct_download=true, auto_download=true` |
| 跨账号 | `CrossAccountTransferDialog` | 模式（复制/移动/下载）、目标账号（排除源账号）、设为默认下载账号、目标目录/本地目录、三步进度、轮询失败提示、结束通知 |
| 离线下载新增 | CloudDlView 内 | URL 多行、保存路径、自动下载开关、下载目录、每次询问；移动全屏对话框 |
| 新建/编辑备份 | AutoBackupView 内 | 见 R73/R74；编辑只改名称/冲突策略且只提改动；创建后不可变项只读 |
| 备份任务详情 | `BackupTaskDetail` | 历史任务切换、任务进度/字节进度、文件列表分页、重试/暂停/继续/取消、跳过原因 |
| 分享同步订阅编辑 | ShareSyncView 内 | 名称/链接/提取码/范围编辑器/冲突策略/目标开关+账号/轮询/删除缺失（见 R58–R61、R64–R65） |
| 分享同步运行详情/历史 | ShareSyncView 内 | run 文件动作统计、已排除明细、筛选/搜索/分页；子任务/父子行折叠 |
| 目录选择（远程目标） | `NetdiskPathSelector` | 仅目录、创建文件夹、分页滚动、选择根时 fsId=0 |
| 设置型对话框 | AuthSettingsSection（TOTP/密码/恢复码）、加密密钥展示/导入/导出/删除确认、清理临时目录（含“同时清理其他实例目录”勾选）、代理测试结果、通知测试结果、账号删除确认、重置推荐配置确认 | Flutter 用 BottomSheet/Dialog；风险操作二次确认；TOTP/WebAuth 专属的不迁移 |

### 3.3 文件列表交互对比（现状 → Flutter 要求）

| 能力 | 桌面（Vue 现状） | 移动（Vue 现状） | Flutter 建议 |
|---|---|---|---|
| 布局 | 表格（名称/大小/修改时间/选中列），列头自定义排序 `name/size/time` | 卡片列表（图标、名称、标签、大小、时间、勾选框、更多按钮） | 桌面 DataTable/自定义行 + 多列排序；Android 列表/卡片 + 滑动/长按操作，触控目标 ≥44dp |
| 打开目录 | 单击行即可进入文件夹；双击无特殊；右键“打开” | 点击卡片主体进入文件夹；勾选框只改选中 | 桌面单击/双击可配置（默认与 Web 一致：单击目录进入、文件单击选中/双击预览可延后）；移动点击进入、勾选/长按多选 |
| 多选 | 行首复选框；右键未选中行→只选该行，右键已选行→作用于整个选区 | 卡片勾选 + 吸底栏（下载/分享/复制/移动/跨账号/删除等），全选=当前已加载项，取消清空 | 桌面 Shift/Ctrl 多选 + 右键菜单；移动勾选 + 底部操作栏 + 可加长按；换目录/搜索/刷新清空选区，滚动追加不清空 |
| 右键/菜单 | 行右键、空白处目录级菜单（搜索模式不拦截原生）、Esc/点外/滚动关闭 | “更多”按钮弹出同一菜单 | 桌面右键/键盘菜单键，移动长按或“更多”；菜单项禁用及理由取自 Core 能力（加密项不可复制/移动/重命名/跨账号） |
| 搜索 | 工具栏展开搜索框（Enter 搜索/Esc 收起或清空/点外收起）；搜索模式结果跨目录，排序禁用；滚动加载 100/页；可“打开所在目录” | 同逻辑，移动端搜索为浮层；空输入点外收起 | 桌面 Ctrl+F 聚焦；移动搜索栏/页面；结果与目录模式状态明确切换；搜索中不提供目录级右键菜单 |
| 上传/下载/转存入口 | 工具栏图标 + 右键 + 空白处右键；下载/上传按策略与目录询问；转存/分享/直下入口在工具栏与菜单 | 圆形图标工具栏；能力相同 | 桌面可增加拖拽上传/拖入下载；移动用系统文件选择器/分享入口；保留冲突策略与目录询问语义 |
| 定位高亮 | 从上传管理跳 `/files?path=&highlight=`；最多翻 20 页×50，滚动到高亮行，切目录清高亮 | 同 | Core 提供 `locate(path, owner_uid)`；Flutter 滚动定位后高亮，高亮状态随目录切换清除 |
| 键盘快捷键 | **现状无**全局快捷键（仅输入框 Enter/Esc、新建文件夹回车） | 不适用 | 新建：Ctrl+F、F2、Delete、F5、Ctrl+A、Shift+方向、Esc、Enter、右键菜单键；不能把 Web 的“没有”当规范 |

### 3.4 任务进度来源（逐页）

| 页面 | 主数据源 | 兜底/轮询 | 说明 |
|---|---|---|---|
| 下载管理 | `/downloads/all` 首屏 + WS `download:file`/`folder` + 详情 `download:{id}` | WS 未连且活跃/初始失败：1s→30s 自适应；详情弹窗打开即 2s 定时（连接状态变 connected 才停，见 R47） | 事件合并保护 WS 更新与删除墓碑；文件夹子任务另有 `/downloads/folder/{id}/skipped` 与 `/downloads/all` 过滤 |
| 上传管理 | `/uploads` + WS `upload:*` | WS 未连且活跃/初始失败：1s→30s | 整表刷新，无增量合并 |
| 转存管理 | `/transfers` + WS `transfer:*` | WS 未连且活跃：固定 2s | 失败清空列表（待修） |
| 自动备份 | `/autobackup/configs` + `/autobackup/tasks/{id}?page=1&size=1` + `/files?page=1&size=5` + `/autobackup/status` + WS `backup:*` | WS 未连且存在活跃任务：2s→30s | 详情弹窗再分页拉文件；WS 事件驱动文件级进度 |
| 分享同步 | `/share-sync/subscriptions` + `/subtasks` + `/runs` + WS `share_sync`（含 `scan_progress`、`item_progress`） | WS 未连且存在活跃子任务：2s→30s；扫描卡片 20s 无帧即剔除 | run 详情页按需加载 items，与 WS 分工明确 |
| 离线下载 | `/cloud-dl/tasks` + WS `cloud_dl`（按 owner_uid 过滤） | 无自动轮询；手动刷新 `POST /cloud-dl/tasks/refresh` | 完成后前端可能触发一次自动下载；`task_list_refreshed` 整表覆盖 |
| 我的分享 | `GET /shares?page=`（无 WS） | 操作后刷新/就地更新 | 分页 20；改期就地更新行 |
| 顶栏/底栏摘要 | `GET /tasks/summary` | 固定节奏 3s（有 active）/6s（空闲），页面不可见暂停 | 与 WS 独立，因订阅集合无引用计数；Flutter 改由 Core 事件/快照直接给 summary |
| 网盘/本地文件 | `GET /files`（页 50）/搜索（页 100）/本地列表（页 100） | 无自动轮询；手动刷新/滚动加载 | 请求版本号丢弃过期响应 |

### 3.5 设置项分组（现有 → 建议）

- 现有桌面锚点 15 组顺序：账号管理 → 资源配额 → 服务器 → 界面偏好 → 访问认证 → 下载 → 上传 → 冲突策略 → 转存 → 分享同步 → 加密 → 自动备份 → 网络代理 → 消息通知 → 关于（`SettingsView.vue:1332-1348`）。
- Flutter 建议按用户心智重组，但保留 `?tab` 语义的替代（命名路由）：
  1. **通用**：界面偏好、下载、上传、冲突策略、转存默认行为、语言/主题（新增）、快捷键。
  2. **自动化**：分享同步词表、自动备份触发配置、通知（事件开关/渠道/模板）。
  3. **网络与安全**：网络代理、加密密钥与导出解密数据、Web 访问认证（仅当仍运行 Web 服务时只读/跳转浏览器配置）。
  4. **账号与配额**：账号管理、资源配额（机器上限/VIP 推荐/每账号自定义/三段配额）。
  5. **系统/高级**：服务器监听（桌面 headless 场景可折叠/只读）、数据目录/迁移（新增）、清理临时目录、文件监听能力、关于/版本/许可证。
- 移动端设置页：单列分组卡片 + 二级页面；Web 专属项（服务器监听、Web 访问认证）隐藏或仅说明；配额/账号页适配小屏（当前为复杂表格/自定义表单，建议移动端只读摘要 + 编辑 BottomSheet）。桌面保留左侧分组导航；手机不用超长单页锚点。
- 保存模型建议：分域保存（立即生效的开关/触发表单项与“保存”按钮分离要明确标识）；每个域显示保存结果与失败原因；不再一次 PUT 全量后静默忽略部分失败。

### 3.6 空态/错误态/可恢复性

- 现状：统一 toast（axios 拦截器）+ `ElMessageBox` 确认/告警；列表空态文案简单（“暂无下载任务”/“当前过滤条件下暂无下载任务”）；FilePicker 有独立 EmptyState/ErrorState；无全局离线横幅（只有后端 down 时的 toast 与恢复 toast）；错误提示依赖后端中文 message；风控删除/复制/移动有专门弹窗引导去 pan.baidu.com；请求失败时不同视图保留/清空策略不一致（见 R88、R49）。
- Flutter 要求：每个异步页面统一 `loading/empty/error(retry)/stale`；区分“可重试错误（网络/超时/5xx）”与“不可重试业务错误（风控/权限/只读/无密钥）”；只读横幅全局常驻；Core 掉线/恢复状态由 Core 事件驱动；删除/覆盖/清空等不可逆操作确认或撤销；任务失败显示原因与重试入口；风控引导用外部浏览器；诊断导出（日志）入口。

### 3.7 国际化与文案

- 现状无 i18n：硬编码中文 + `zh-CN` 日期；错误文案大量来自后端；枚举→中文分散在 7 个视图/工具（下载/上传/转存/备份/离线/分享同步/分享 / 备份子阶段/跳过原因/通知渠道等）。
- Flutter：从第一天引入 `flutter_localizations`/ARB，中文为默认、英文预留；Core 返回枚举与结构化参数，UI 负责翻译；日期/大小/速度/ETA 统一格式器；可访问性语义、文本缩放 200%、RTL 预留；关键操作补 `Semantics`/tooltip/FocusTraversal（桌面键盘可达）。

---

## 4. Flutter 信息架构建议

### 4.1 顶层导航归并

现状 10 个业务入口并列（桌面侧栏 10 项、移动抽屉 10 项、移动底部 5 项），信息层级扁平但移动端抽屉里塞 10 项+账号/退出，任务类页面分散。建议按“对象/任务”两级归并，**保留深链映射**便于用户迁移与 Flutter 路由：

| 建议一级（桌面侧栏 / 移动底部） | 二级/内容 | 吸收的现有视图 |
|---|---|---|
| **文件**（桌面首个，移动第 1 Tab） | 网盘文件、本地文件（桌面左侧树/分段，移动顶部 Segmented） | `/files`、`/local` |
| **任务**（移动第 2 Tab，带剩余数/失败角标） | 下载、上传、转存、离线下载（Tab/分段，移动可用顶部 Tab + 徽标） | `/downloads`、`/uploads`、`/transfers`、`/cloud-dl` |
| **自动化 / 备份**（移动第 3 Tab） | 自动备份、分享同步（前者为定时备份，后者为持续追踪分享；可合并为“自动化”内两页） | `/autobackup`、`/share-sync` |
| **分享**（桌面侧栏；移动可放“任务”或“我的”二级） | 我的分享、分享同步（若未放自动化）、分享直下入口（也可放文件页工具栏） | `/shares`、（`/share-sync`） |
| **设置 / 我的**（移动最后 Tab） | 账号与配额、通用、自动化触发、网络与安全、通知、关于、清理/诊断 | `/settings` |

补充：

- 桌面侧栏可折叠；顶栏保留账号切换器 + 账号快捷条 + 全局“新任务/自动备份运行中”进度摘要；系统托盘/任务栏进度/系统通知承载后台任务入口（`plan.md` 阶段 4）。
- 移动底部 4–5 个即可：**文件 / 任务 / 自动化 / 设置**（“分享”可放任务内分段或设置上方；若强调分享同步可把“自动化”改名“备份同步”）。抽屉不再复制 10 个入口，只放账号切换/添加、个人信息、帮助、日志、关于。
- 跨页面上下文：从上传管理“定位”到文件并高亮；从转存/下载互跳（`highlight` 参数）；从分享同步/备份卡片通知跳到对应详情；从跨账号通知跳下载。Flutter 用命名路由 + 参数对象，Core 负责定位/校验（R25、R40）。

### 4.2 建议的 Flutter 页面骨架

- **App Shell**：`NavigationRail`（桌面）/ `NavigationBar`（移动）+ `go_router` StatefulShellRoute；每 Tab 保留独立导航栈；全局账号条/只读横幅/任务活动条。
- **文件页**：桌面 = 侧栏（本地/网盘或收藏）+ 面包屑工具栏 + 虚拟表格 + 详情/多选抽屉 + 右键；移动 = 顶部账号/路径 + 搜索 + 虚拟列表 + FAB（上传/新建）+ 多选底栏。右键/长按菜单复用同一 `FileActionSheet`，可用动作由 Core 能力位决定。
- **任务中心**：一个 `TaskCenter` 聚合下载/上传/转存/离线（可按类型 Tab + 状态筛选）；行内进度/速度/ETA/暂停/继续/取消/删除；顶部全局暂停/继续/清除；点击文件夹下载进详情；离线下载保留自动下载询问流程。数据来自 Core 任务流，UI 仅持有视图筛选/排序偏好。
- **自动化**：自动备份卡片（活跃任务进度、配置编辑/启停/触发/历史详情）；分享同步卡片（订阅状态、扫描进度/取消、活动子任务、运行历史、编辑抽屉/页面）。大量折叠层级在移动端改为二级页而非嵌套弹窗。
- **设置/我的**：账号与配额置顶（多账号用户高频），通用/自动化/网络与安全/通知/关于分组；移动端二级页；Web 专属项仅在连接 Web 服务时有意义，可置于“高级”。

---

## 5. 重写时最容易漏掉的 10 个规则/行为

1. **逐项冲突与“只重提冲突项”**：复制/移动默认提交后，只有 `error_code=-8` 的项需要重提；不冲突项已经完成；含文件夹时不能覆盖（整目录替换不是合并）；关闭弹窗=跳过。只做“全量重试”会重复处理或误删目录。证据：`api/file.ts:260-320`、`FilesView.vue:2031-2115`、`FileConflictDialog.vue:26-41`。
2. **事件乱序/迟到的终态保护**：`progress` 不得改状态、终态后忽略进度/解密事件、文件夹 `completed_files/skipped_count` 单调不减、`completed` 用事件终值补进度条、删除写墓碑防旧轮询带回。Flutter 若自己累事件必错；应由 Core 输出权威快照+seq。证据：`DownloadsView.vue:1493-1684,1773-1800,858-900`。
3. **分享选择器的覆盖/取消语义与文件名尾随空格**：“整分享=空数组哨兵”“选目录=整子树”“取消被祖先覆盖的项要逐级展开成全量兄弟并事务回滚”“未改动原样回显”；路径只规整分隔符，**绝不能 trim 文件名**（`报告. ` ≠ `报告.`）。证据：`utils/shareSelection.ts:84-97,214-237,362-377,406-492`、`ShareSyncView.vue:1837-1850`。
4. **账号归属（owner_uid）与账号切换语义**：任务列表默认跨账号聚合但离线/我的分享/网盘仅活跃账号；清除已完成/失败必须按实际 owner 逐个清；上传定位先按 owner 校验、必要时确认后切换账号；离线 WS 事件按 `owner_uid===activeUid` 丢弃旧事件；切账号后各视图重载，部分视图清空 pending/详情/Why。证据：`DownloadsView.vue:1050-1074`、`UploadsView.vue:423-496`、`CloudDlView.vue:342-398,877-888`。
5. **默认策略与前置条件的“两层默认”**：下载目录 `default_directory || download_dir || 'downloads'`；上传/下载策略默认来自系统设置但随单次操作覆盖；自动备份配置缺省策略固定为 `smart_dedup/overwrite/newer_wins` 而非跟随系统设置；跳过秒传默认取上传设置、可单次覆盖、缺失密钥不能加密；自动备份“需先配密钥”在设置页与自动备份页不一致，迁移前必须定论。证据：`AutoBackupView.vue:284-294,1288-1407`、`SettingsView.vue:706-714`、`FilesView.vue:1207-1217,1273-1283`。
6. **轮询节奏与 WS 降级矩阵（不能照抄，也不能丢行为）**：下载/上传 1s→30s 自适应且仅活跃/初始失败；转存固定 2s 仅活跃；备份 2s→30s 仅活跃；分享同步子任务 2s→30s；文件夹详情 2s；任务摘要 3s/6s 且 hidden 暂停；代理状态 5s；跨账号作业 1s、10 次失败后放弃跟踪但任务继续；WS 重连退避 1/2/4/8/16/30s、30s 心跳/60s 超时；任务摘要有意不走 WS。FFI 版应把这些迁到 Core 流；但**重连后的全量刷新、终态通知、后台仍执行**这些体验必须保留并升级为 seq 补齐。证据：`utils/websocket.ts:38-40,319-362`、`utils/backendHealth.ts:94-101`、`TransfersView.vue:403-429`、`AutoBackupView.vue:577-584`、`ShareSyncView.vue:2500-2517`、`stores/taskSummary.ts:16-17`、`CrossAccountTransferDialog.vue:218-222,501-524`。
7. **自动下载的“谁执行”分支**：离线下完成时若 `ask_download_path=true`，后端不自动下载，必须由前端弹目录并创建批量下载；为 false 时后端已自动下载，前端重复触发会双下载；该配置现仅存前端内存 Map，页面重载即丢。自动备份/离线下载完成后又可能创建下载任务，需在 Core 统一成可恢复的作业。证据：`CloudDlView.vue:492-506,742-749,831-862`。
8. **跳过/过滤/失败原因的细粒度语义**：备份跳过原因（已存在/未变化/用户取消/配置禁用/隐藏/系统/临时文件/扩展名不在包含/被排除/目录被排除/过大/过小）与分享同步“已排除/命中规则/截断/明细已清理”是展示与排障核心，不能统一成“失败”；备份单文件重试上限 `<3`，未上传完成与已上传的“目录不存在”文案不同。证据：`BackupTaskDetail.vue:351-392,414-417`、`UploadsView.vue:456-479`、`ShareSyncView.vue:591-640`。
9. **表单规范化与“不可变字段/只提改动”**：分享同步默认值/区间/模式互斥字段清空、`owner_uid` vs `account_uid`/`download_uid` 归属规则、最多 1 本地+每账号 1 网盘、本地 mode 推导；自动备份编辑只提交相对生效值的改动（否则执行中被策略修改拦截）、不可变字段；设置保存的目录必须绝对路径、空名请求头过滤、部分保存失败不静默。证据：`ShareSyncView.vue:1501-1566,1735-1802,1856-1954`、`AutoBackupView.vue:307-353`、`SettingsView.vue:1620-1677`。
10. **文件名/账号/失效分享的判定不能靠 UI 文案**：文件名 Windows 保留名/UTF-16 255/尾随点/首尾空格规则前后端各一份且新建文件夹校验更弱；`not_found` 靠 `-9` 字符串匹配；分享失效靠百度典型 `typicalPath` 中文 marker 或 `expiredType=-1`；风控靠 `errno=132`/中文“安全验证”/`authwidget`；上传/下载/备份/同步的错误码（转存 1001–1009）直接决定文案与可重试性。Core 必须把这些变成枚举/结构化错误，Flutter 不解析字符串。证据：`api/file.ts:98-102,349-391`、`api/share.ts:81-99`、`FilesView.vue:1836-1847,2002-2012`、`api/transfer.ts:9-28`、`TransferDialog.vue:605-638`。

---

## 6. 迁移顺序与验收建议（前端视角）

1. **先定 Core 事件/DTO 契约**：任务（下载/上传/转存/离线/备份/分享同步）统一 `task_id, owner_uid, status, progress, error?, seq`，事件带 seq、终态不丢；提供快照+增量；替代所有前端事件 if/else 与轮询补偿。
2. **把规则表 §2 中标记 ↑Core 的项按域落成 Core 用例与测试**：文件操作/冲突、文件名与路径、下载/上传默认策略与目录、分享选择与规则匹配、同步目标推导与校验、配额/配置默认、自动下载与跨账号作业、失效分享/风控错误映射；每个用例附“原型证据”中的输入/输出作为回归向量（尤其 `shareSelection.test.ts`、`ShareSyncView.test.ts`、`TransferDialog.test.ts`、`CrossAccountTransferDialog.test.ts` 已覆盖大量边界，可直接搬为 Core/Flutter 共享测试向量）。
3. **Flutter 先搭壳与任务流**：设计 token/自适应导航/账号与只读横幅/统一 AsyncState/确认与错误组件/本地化；随后按文件→任务中心→自动化→设置实现；桌面快捷键/右键/多选/拖拽与移动端 SAF/前台服务/通知在对应阶段补。
4. **需在 Core 设计阶段明确的产品决策**（前端审计发现的不一致，避免把 bug 带进新架构）：自动备份是否强制加密密钥；全局线程/并发字段与配额面板的权威关系（设置页仍保留校验但隐藏控件）；`chunk_size_mb` 是否还持久化（BudgetPanel 保存时已剥离）；删除/清空/批量清除是否由 Core 统一按全部账号执行；备份/同步通知列出的文件数上限（默认 5，最大 50）是否保留；任务中心是否保留“全部账号/仅活跃账号”的差异。
5. **验收基线**：Flutter 双端逐项对照本文件 §2 的规则与 §3 清单；Core 单测覆盖每条 ↑Core 规则；现有 Vue 测试继续作为 Web 兼容回归（`frontend/src` 共 27 个 `*.test.ts`），重点保留 `shareSelection`、`ShareIncludeExcludeEditor`、`ShareFileSelector`、`ShareSyncView`、`TransferDialog`、`FilesView(.mobileSelect)`、`client` 等行为向量。

---

## 7. 审计边界与未决项

- 仅审计 `frontend/src`；未验证后端实现是否已与前端“不一致处”相同（例如自动备份密钥门控、转存清空列表、文件夹详情轮询）；后端 handler/引擎归属见 `docs/architecture/01-audit.md`（另一项审计）。
- 未运行应用/未做视觉验收；移动端 UA/高度/吸底栏行为来自代码与单测（`mobileLayoutCss.test.ts`、`FilesView.mobileSelect.test.ts`），真机手感（长按、滚动性能、键盘遮挡）需 Flutter 阶段验证。
- `utils/updateThrottle.ts` 当前无视图导入，属遗留；迁移不必带走，但其“100ms 按 key 合并、终态事件不节流”的思路可参考用于 Core 事件节流（终态必须单独放行）。
- 行号基于 2026-12-15 工作树；后续 Vue 冻结维护若改动行号，请以函数名/测试名定位。
