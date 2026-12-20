# 阶段 0 审计总览与基线记录

> 日期：2026-12-15
> 范围：改造前工作树（提交 `745b74e`，v2.4.2）与阶段 1 首批落地后的现状。
> 明细文档：
> - [后端路由 / handler / Core 边界](audit-backend.md)
> - [前端业务规则与体验清单](audit-frontend.md)
> - [路径、启动生命周期与平台耦合](audit-paths-platform.md)

## 1. 工具链与基线（本机实测）

| 项目 | 结果 |
|---|---|
| Rust | `rustc 1.98.1`、`cargo 1.98.1`（项目 MSRV 1.87）；已安装 Android targets：aarch64 / armv7 / x86_64-linux-android、x86_64-pc-windows-msvc |
| 后端编译 | `cargo check --manifest-path backend/Cargo.toml --all-targets`：通过（1m38s，首次） |
| 后端测试 | `cargo test --manifest-path backend/Cargo.toml --lib`：**1527 passed; 0 failed**（31.39s） |
| 前端 | Node 24.19 / npm 11.17；`npm ci` 成功；`npm test`：**27 test files / 391 tests passed**（17.88s）；测试输出中的 `ECONNREFUSED 127.0.0.1:3000` 是组件测试在 fetch 未 mock 时的噪声日志，不影响通过 |
| Flutter | Flutter 3.44.6 stable / Dart 3.12.2；`flutter doctor`：Windows 桌面工具链（VS 2022 生成工具）正常；Android SDK 36 已装，部分 Android 许可尚未接受（构建 APK 前需 `flutter doctor --android-licenses`）；本机无 Android 真机连接 |
| FRB | `flutter_rust_bridge_codegen 2.13.0` 已安装；`flutter_rust_bridge` Dart/Rust 包版本锁定 2.13.0 |
| 平台构建 | Windows：`flutter build windows`（debug）成功；Flutter 集成测试在真实 Windows 宿主中通过（见第 4 节） |

## 2. 后端审计要点（证据见 audit-backend.md）

- `main.rs` 装配 **153 条 `/api/v1` 注册（约 150 条路由）**；handler 约 18k 行，`AppState` 31 个字段。
- 业务编排大量写在 handler 内，典型高价值抽取点：`qrcode_status` 登录初始化与 `load_initial_session` 双实现、`update_config` 级联热更、账号切换的 manager 补建与体检、文件域的错误映射/预热重试。
- 响应形状有 7+ 种：非 200 `ApiError` JSON、HTTP 200 `ApiResponse{code,message}`、裸 `StatusCode`、`TransferApiResponse` 等；**每个域的适配器必须逐一保留旧形状**，不能共享“万能映射”。
- 事件现状：`WebSocketManager::send_if_subscribed` 是引擎发布 `TaskEvent` 的主入口；Budget 事件不进该入口；事件没有统一序号。
- 只读 / Web 认证中间件只覆盖 HTTP；FFI 用例必须在 Core 写用例内部自带只读守卫。

**推荐迁移顺序**：系统与配置 → 文件与网盘 → 认证与账号（登录编排）→ 任务域（先只读列表/查询再控制命令）→ 自动备份 / 分享同步（大状态机，最后）。

## 3. 前端审计要点（证据见 audit-frontend.md）

- 12 个视图、90 个源文件、4.2 万行；Vue 层隐含大量业务规则，重写 Flutter 时必须显式决策“上移 Core / 留在 UI / 退役”：
  1. 复制/移动只重提 `-8` 冲突项、含文件夹禁止覆盖；
  2. 下载事件乱序保护：终态不回退、文件夹计数单调、删除墓碑；
  3. 分享路径选择保留尾随空格，取消被祖先覆盖项需展开兄弟并事务回滚；
  4. 轮询/WS 降级矩阵：下载上传 1s→30s、转存 2s、任务摘要 3s/6s、文件夹详情 2s；事件无 seq 时需补齐；
  5. 离线自动下载 `ask_each_time` 由前端执行且状态仅在内存；
  6. 默认策略两层兜底、自动备份缺省值不随系统设置；
  7. 多账号 `owner_uid` 归属按账号逐个处理；
  8. 文件名/失效分享/风控错误目前靠字符串判定，Core 化时应改为错误枚举/错误码。
- Flutter 信息架构需按桌面/移动自适应归并（详见 audit-frontend.md 第 4 节与 `app/` 实现）。

## 4. 路径 / 生命周期 / 平台审计要点（证据见 audit-paths-platform.md）

- **路径**：17 类托管数据；`APP_CONFIG_PATH` 等编译期常量有 16 处运行时引用，配置写盘散落 7 个模块。首选方案：`DataPaths` + `ResolvedPaths`（root → 绝对路径），无 home 时 root=cwd 保留旧行为；显式 home 时所有相对路径以 home 为基。
- **生命周期阻断项（若要求同进程重复 init/shutdown / 测试隔离）**：tracing 全局 subscriber 只能 `.init()` 一次；`notification::NOTIFIER` 全局 `LazyLock` 且 inspector 指向旧 AppState；`temp_cleanup::INSTANCE_ID: OnceLock` / `RECOVERY_DONE`；`state.rs` 两个函数内 `static STARTED`；VIP ticker 等无句柄后台任务。`AppState::shutdown()` 未停 AutoBackupManager / WebSocket 批发送器，也未停下载/上传/转存 manager。
- **平台**：Windows 后端主体可直接复用（explorer 打开目录等已实现）；Android 静态上无编译阻断（notify/libc/sysinfo 有 android 分支），但 cwd=/ 不可写、`EnvDetector::get_os_type` 返回 Unknown、本地文件浏览/默认目录依赖 Unix `/` 与 `/proc`，外部文件访问必须改走 SAF/MediaStore。

### 阶段 1 过渡实现与已知技术债（须在后续收口）

Lead 首批实现为了尽快打通 FFI 纵向链路，有意采用最小过渡方案，正式收口前必须处理：

1. `CoreInitOptions.home_dir` 当前通过 `std::env::set_current_dir(home)` 注入数据根目录（进程级，单 Core 守卫 `ACTIVE`）；尚未落地 `DataPaths/ResolvedPaths`，也未把 `&AppState` 从 FFI 业务签名中完全移除。→ 对应 `audit-paths-platform.md` §2.5 / §4，计划在文件与任务域稳定后优先做。
2. 日志初始化仍在宿主（`main.rs`/FFI 宿主）完成；`Core::start` 内不初始化 tracing，避免二次 `.init()` panic。嵌入式宿主需自行保证只初始化一次；正式方案见审计 §2.4。
3. 事件总线目前只在 `TaskEvent` 域提供 `seq`；Budget/Config/Readonly 等非任务事件尚未接入，快照线性化（subscribe_with_snapshot）未实现。→ 对应 audit-backend.md §3.6。
4. 重复 `Core::start → shutdown → start` 尚未被测试覆盖（全局 NOTIFIER/INSTANCE_ID/static STARTED 等阻断项仍在）；当前只验证单次启动 + 幂等关闭。
5. FFI 事件负载当前是 `payload_json: String`（过渡载体）；待事件模型收口后替换为强类型 DTO。

## 5. 阶段 1 首批成果（本工作树）

| 内容 | 位置 | 验证 |
|---|---|---|
| Core 错误模型、事件总线、运行生命周期 | `backend/src/core/{error,event_bus,runtime}.rs` | `cargo test --lib core::` 7 项通过；`backend/tests/core_runtime.rs` 集成测试通过（真实临时数据目录、启动/状态/账号/事件/幂等关闭） |
| 账号域 Core 抽取（列表/切换/删除/登录后激活/登出 + 活跃账号唯一写入口） | `backend/src/core/accounts.rs`；`server/handlers/accounts.rs`、`auth.rs`、`helpers.rs` 变薄/迁移 | `cargo check` 通过；原 `lib` 测试集与新增测试通过 |
| 文件与网盘域 Core 抽取（8 路由，handler 只做 DTO/旧响应映射） | `backend/src/core/files.rs`、`server/handlers/file.rs`、`backend/tests/core_files.rs` | `cargo check --lib/--bins` 通过；`cargo test --lib file` 186 passed；`--lib core::files` 22 passed；`--test core_files` 1 passed。**缺口**：无 mock NetdiskClient，因此成功路径、`-6` warmup 重试与加密映射命中未做集成测试；只读拦截仍只由 HTTP 中间件负责 |
| 下载任务域 Core 抽取（13 路由，handler 只做状态码/旧 JSON 映射） | `backend/src/core/downloads.rs`、`server/handlers/download.rs`、`backend/tests/core_downloads.rs` | `cargo check --lib` 通过；`cargo test --lib download` 209 passed；`--lib core::downloads` 8 passed；`--lib handlers::download` 3 passed；`--test core_downloads` 1 passed。**缺口**：正向创建/暂停/批量路径依赖既有 manager 测试，未用真实账号/网盘夹具做 Core 端到端 |
| `main.rs` 启动装配收敛到 `Core::start` | `backend/src/main.rs`、`backend/src/core/runtime.rs` | `cargo check --bin baidu-netdisk-rust` 通过；`cargo test --lib` 1550 passed（含 `core::` 新增 7 项）；3 个 Core 集成测试通过 |
| FFI 桥（FRB 2.13.0）：生命周期、账号域、下载域（列表/详情/暂停/继续/删除）、文件域（列表/搜索/建目录/删除/重命名/复制/移动）、事件流、错误对象 | `app/rust/**`、`app/flutter_rust_bridge.yaml`、`app/rust_builder/**`、`app/lib/src/rust/**`（生成） | `cargo check/build --manifest-path app/rust/Cargo.toml` 通过；codegen 幂等；Windows Flutter 集成测试 `app/integration_test/core_smoke_test.dart` **通过**（见下） |
| Flutter 应用底座（设计系统/本地化/自适应外壳/文件·传输·设置页/4 个自动化占位页/fake 数据层/测试/README） | `app/lib/**`、`app/test/**`、`app/README.md`、`app/windows/runner/**`（标题/窗口尺寸）、`app/android/AndroidManifest.xml`（应用名） | `flutter analyze --no-pub`：No issues；`flutter test --no-pub`：**29 passed**（底座 26 + FFI 状态仓库 3）；`flutter build windows --debug` 成功（exe + `pcs_bridge.dll` 均在位）；启动冒烟进程 Responding、窗口标题 BaiduPCS |
| 真实 Core 状态接入 App | `app/lib/main.dart`、`app/lib/data/ffi/ffi_core_status_repository.dart`、`app/test/ffi_core_status_repository_test.dart` | 启动时 `RustLib.init()` → 应用数据目录 `…/core` → FFI `initCore`；状态横幅由真实 Core 驱动；3 项单测通过。**缺口**：文件/传输数据层仍是 demo/fake，尚未接真实仓库 |

### 事件流取消语义（实测踩坑记录）

FRB `StreamSink` 在 Dart 取消订阅时不会立刻通知 Rust；Rust 端若阻塞在 `broadcast::Receiver::recv().await` 且没有新事件，`subscription.cancel()` 会永久挂起（首次集成测试因此超时 11 分钟）。现实现用 2 秒心跳驱动 `sink.add` 探活：心跳事件为 `category=core, event_type=heartbeat`，UI 必须忽略；取消最迟约 2 秒内生效。后续若改用显式取消令牌/专门取消 API，可去掉心跳或降低频率。

### 集成测试真实输出摘要（2026-12-15）

`cd app && flutter test integration_test/core_smoke_test.dart -d windows`：
`Built build\windows\x64\runner\Debug\baidupcs_app.exe` → 步骤全部通过：initCore（幂等）→ listAccounts（空）→ listDownloads（空）/ getDownload（结构化错误）→ listFiles（`not_authenticated` 结构化错误）→ 订阅/取消事件流 → shutdownCore（幂等）→ 关闭后查询报错：`All tests passed!`。首次验证过程中暴露并修复了上述取消挂起问题。

后端完整回归（最终一次）：`cargo test --lib` **1550 passed; 0 failed**；`core_runtime` 1 passed、`core_files` 1 passed、`core_downloads` 1 passed。

Flutter 最终验证：`flutter analyze --no-pub` → `No issues found!`；`flutter test --no-pub` → **29 passed**；`flutter build windows --debug` 成功。注：该构建产物与运行冒烟使用的是含真实 FFI 状态仓库的 `main.dart`；文件/传输页仍展示 demo 数据。
