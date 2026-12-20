# 路径、启动生命周期与平台耦合审计

> 阶段 0 只读审计。范围：`backend/src`（以生产代码为准，测试模块不计）；结论均来自静态阅读，未在本机执行构建/测试。
>
> **基线与并行改动说明**：本文行号基线为 git `745b74e`（审计开始时的启动前代码）。审计进行中已有并行 Core 改造落盘（见 0.1）；未改动文件的行号仍有效，`server/state.rs`、`handlers/accounts.rs`、`handlers/auth.rs`、`websocket/manager.rs` 的偏移与迁移位置见 0.1，实施时以符号名 + 0.1 映射为准。

## 0. 结论摘要

- **路径改造面中等偏大，但高度集中**。托管数据共 17 类（`config/app.toml`、`config/accounts.json`、`config/baidu-pcs.db`、`wal/`、`logs/`、`config/temp`、加密/备份/分享同步/跨账号台账等）。`APP_CONFIG_PATH` 是编译期常量，有 **16 处运行时使用**（写配置散落在 7 个模块），另有 `DEFAULT_AUTH_STORE_PATH`、`LEDGER_FILE` 等独立常量与字符串默认值。多数底层组件已经接受路径参数，主要工作是把 `AppState::new()`/`main.rs` 的硬编码"抬"到 `DataPaths` 并改掉少数硬编码 + 全量写盘入口。
- **没有全局 `AppState` 单例，但存在阻断重复 init/多 Core 同进程的进程级状态**：tracing 全局 subscriber 只能 `.init()` 一次；`notification::NOTIFIER` 为 `LazyLock` 且 inspector 指向旧 `AppState`；`transfer::temp_cleanup` 的 `INSTANCE_ID: OnceLock`/`RECOVERY_DONE`；`server/state.rs` 两个函数内 `static STARTED`；`main.rs` 的 VIP 定时任务无句柄且持有 `Arc<AppState>`。此外相对路径依赖进程 cwd、`main.rs` 下载目录校验失败会 `std::process::exit(1)`。
- **关闭流程不完整**：`AppState::shutdown()` 只停 cloud_dl、memory monitor、share_sync、persistence；未调用已存在的 `AutoBackupManager::shutdown()`、WebSocket `stop_batch_sender()`，也未停止 download/upload/transfer manager 与无句柄周期循环。旧二进制靠返回后 Tokio runtime 被丢弃"兜底"，不能直接用于常驻 Rust Core 的重复 init/shutdown。
- **Windows 桌面可直接复用后端主体**：已有 `explorer` 打开目录、驱动器枚举、`\\?\` 剥离、`dunce` 规范化、`ReadDirectoryChangesW` watcher；风险在 cwd 相对路径、进程退出、文件锁释放和全局状态。
- **Android 没有编译期阻断（静态看）**：`notify 6.1.1` 对 `target_os="android"` 有 inotify 后端，`libc` 支持 android，`sysinfo 0.30` 也有 android 分支；但业务层没有 `target_os="android"` 分支，`EnvDetector::get_os_type` 返回 `Unknown`，本地文件浏览/默认目录依赖 Unix `/` 与 `/proc`，并且 Android 进程 cwd 通常为 `/`（不可写）。必须显式注入 home，外部文件访问改走平台适配（SAF 等），文件监听/打开目录/系统通知实际可用性需真机验证。
- **建议最小方案**：新增 `DataPaths`（root → 具体文件）与 `ResolvedPaths`（`bind(&AppConfig)` 后全绝对路径），`CoreInitOptions{home: Option<PathBuf>, ...}`；无 home 时 `root = cwd`，完整保留旧布局与 `app.toml` 字段语义；显式 home 时所有托管文件落在 `<home>` 下，绝对路径配置保持原样、相对路径配置改以 `<home>` 为基。`Core::bootstrap()` 接管日志、AppState、session 初始化与任务登记，`Core::shutdown()` 幂等逆序回收；`main` 仅变成 legacy 参数 + `run_http_server()` 的薄壳。

### 0.1 并行改造观测（截至本次审计结束，工作树新增）

- 新增 `backend/src/core/{mod,error,event_bus,runtime,accounts}.rs`，`lib.rs` 已 `pub mod core`；`AppState` 新增 `core_events: Arc<CoreEventBus>` 字段，`WebSocketManager::with_core_event_bus` 让所有 `send_if_subscribed` 事件进入总线（`backend/src/server/websocket/manager.rs:118` 起）。
- 当前 `core/runtime.rs:6-25,79-101,298-317` 用**进程级 `set_current_dir(home)` + `static ACTIVE` 单实例守卫**实现 `home_dir` 过渡，`shutdown` 后释放 ACTIVE（`:202-212`）；模块注释已明确后续替换为显式 `DataPaths`。注意：这仍是进程全局状态，Android cwd 通常为只读 `/` 时 `set_current_dir` 会失败，且无法支持同进程多 Core；应与本文推荐方案对齐（显式路径，不切 cwd）。
- `runtime.rs:171-181` 仍保留**无句柄的 VIP 6 小时循环**（持有 `AppState`）；`AppState::shutdown()` 未补 2.3 的清单；`Core::start` 当前不初始化日志，旧 `main.rs` 仍用 `APP_CONFIG_PATH`/`init_logging`。也就是说 2.3/2.4 的缺口在过渡实现中仍存在。
- 已移动/偏移的定位点：`handlers/accounts.rs:289` 的 `clear_default_download_account` 已迁入 `backend/src/core/accounts.rs`，`save_to_file(APP_CONFIG_PATH)` 现位于 `core/accounts.rs:429`；`handlers/auth.rs:342` → `343`。`server/state.rs`：`AppState::new` 391→393、`load_or_default` 397→399、`session/accounts` 498-499→504-505、`static STARTED` 1146/1217→1153/1224、`load_initial_session` 中 `config_dir` 935→942、`build_and_register_managers_for_account` 中 2717→2724、`shutdown` 3397→3404；结构体/构造新增事件总线后约 +2/+6/+7 行。`server/websocket/manager.rs`：`start_batch_sender` 600→621、`stop_batch_sender` 635→656。当前 `APP_CONFIG_PATH` 仍为 16 处：`main.rs:94,218`、`state.rs:399`、`handlers/config.rs:8 处`、`handlers/autobackup.rs:1045`、`handlers/budget.rs:149,205`、`transfer/manager.rs:1646`、`core/accounts.rs:429`。

---

## 1. 数据路径清单

### 1.1 现状解析规则（改造前必须明确）

1. 所有 `"config/..."`、`"logs"`、`"wal"`、`"config/temp"` 等相对路径均相对**进程当前工作目录**（`std::env::current_dir()`），不是相对可执行文件或配置目录。
2. `PersistenceManager::new(config, base_dir)` 的 `base_dir` 在 `AppState::new()` 里硬编码为 `Path::new(".")`（`backend/src/server/state.rs:467-468`），因此 `wal_dir`/`db_path` 相对配置实际按 cwd 解析；但 `config/mod.rs:1005` 注释写的是"相对于配置文件目录"，注释与实现不一致。
3. 部分使用方直接拿 `config.persistence.db_path` / `config.autobackup.*` 原字符串再 `PathBuf::from`（如 `state.rs:477-478`、`state.rs:1679-1681`、`state.rs:1908`），没有统一的基准目录；所以只改一个 `base_dir` 不足以完成注入，必须返回**已解析的绝对路径**给所有使用方。
4. Docker 环境通过 `EnvDetector::is_docker()`（`/.dockerenv`、`/proc/1/cgroup`、环境变量 `container`，`backend/src/config/env_detector.rs:55-74`）影响默认下载目录 `/app/downloads` 与默认监听地址（`config/mod.rs:1315-1332`）。容器实际 `WORKDIR /app`，因此相对路径落在 `/app`，与 docker-compose 挂载的 `/app/config`、`/app/logs`、`/app/wal`、`/app/downloads` 对应（`Dockerfile:48,65,84`）。

### 1.2 由数据根托管的数据（DataPaths 管理）

| 逻辑数据 | 现状路径 / 默认值来源 | 主要读写、派生位置 | 归类 | 建议字段 |
|---|---|---|---|---|
| 主配置 `app.toml` | `APP_CONFIG_PATH = "config/app.toml"`（`config/mod.rs:24`） | 读：`main.rs:94`（仅取 log 表）、`state.rs:397`；写：见 1.4 全量清单 | 数据根 / 配置 | `app_config` |
| 旧单账号 `session.json`、`session.json.migrated` | `"config/session.json"`（`state.rs:498`）；`SessionManager::new(None)` 默认 `"./config/session.json"`（`auth/session.rs:23`） | 迁移：`state.rs:498-502` → `AccountManager::migrate_from_session`；备份清单：`persistence/backup.rs:23-30`；`AppState` 的 `SessionManager` 只用默认值占位（`state.rs:631`），不再读该文件 | 数据根 / 兼容迁移 | `session_file`、`legacy_session_file` |
| 多账号 `accounts.json`、`.bak`、`.json.tmp.<pid>` | `"config/accounts.json"`（`state.rs:499`） | 读/迁移/写：`state.rs:502`、`auth/account_manager.rs:114-186`（临时文件 `153`）；预热回写：`state.rs:784-786`；备份：`persistence/backup.rs:23-30` | 数据根 / 凭据（高敏） | `accounts_file` |
| Web 认证凭证 `auth.json` | `DEFAULT_AUTH_STORE_PATH = "config/auth.json"`（`web_auth/store.rs:11`），`create_auth_store()`（`store.rs:237-239`） | 仅 `main.rs:183-218` 创建并加载；读写实现 `web_auth/store.rs:59-100`（按注入的 `path`） | 数据根 / 凭据（高敏） | `auth_file` |
| 主 SQLite `baidu-pcs.db`（含 `-wal`/`-shm`） | `PersistenceConfig.db_path` 默认 `"config/baidu-pcs.db"`（`config/mod.rs:1043-1045`、`1075`） | `state.rs:477-479`（`BackupRecordManager`）、`state.rs:529`（迁移矩阵）、`state.rs:1680`（autobackup）、`state.rs:1908`（share_sync）、`state.rs:1849-1852`（cloud_dl）；`persistence/manager.rs:98-113`；`persistence/backup.rs:9-10`（含边车文件备份） | 数据根 / 数据库 | `db_path` |
| WAL 与任务元数据目录 `wal/` | `PersistenceConfig.wal_dir` 默认 `"wal"`（`config/mod.rs:1039-1041`），`base_dir="."`（`state.rs:467-468`） | `persistence/manager.rs:85-96`；文件：`*.wal`、`*.meta`、`folders/folder_*.json`、`history.jsonl`/`folder_history.jsonl`（旧格式，`persistence/folder.rs:191-196,270`、`persistence/history.rs:30`）、上传扫描 checkpoint `*.json`（`uploader/scan_manager.rs:616,679,696`）；传给 Folder/Scan manager：`state.rs:872-875,970` | 数据根 / 运行时状态 | `wal_dir` |
| 自动备份配置 `autobackup_configs.json` | `AutoBackupConfig.config_path` 默认 `"config/autobackup_configs.json"`（`config/mod.rs:348-352,481-483`） | `state.rs:1679,1687-1694` 传给 `AutoBackupManager::new`；落盘 `autobackup/manager.rs:4790` | 数据根 / 配置 | `autobackup_config` |
| 加密密钥 `encryption.json` | 由传入的 `config_dir` 派生（`encryption/config_store.rs:60-63`） | `UploadManager::new_for_account(..., config_dir)`（`uploader/manager.rs:142-148,201-202`；调用点 `state.rs:935,2717`、`handlers/auth.rs:342`）；`AutoBackupManager::new` 取 `config_path.parent()`（`autobackup/manager.rs:180-181`）；`state.rs:1737-1742` 提出共享 store | 数据根 / 凭据（高敏） | `encryption_file` |
| 加密/自动备份临时目录 `config/temp/` | `AutoBackupConfig.temp_dir` 默认 `"config/temp"`（`config/mod.rs:477-479,493`）；**上传管理器另有一份硬编码** `PathBuf::from("config/temp")`（`uploader/manager.rs:704-706,745`） | `state.rs:1681` → `AutoBackupManager::new`（`autobackup/manager.rs:176-177` 建目录）；上传加密临时文件 `uploader/manager.rs:704-745`；自动备份临时文件 `autobackup/common/temp_file.rs:126-153` | 缓存 / 临时（可重建） | `temp_dir` |
| 扫描缓存 `scan_cache.db` | 由 `db_path.parent()` 派生：`<db父目录>/scan_cache.db`（`autobackup/manager.rs:233-240`） | `state.rs:1680` → autobackup；`autobackup/scan_cache.rs:46-51` | 缓存 / 可重建 | `scan_cache_db` |
| 备份同步状态 `sync_state.db` | 由 `db_path.parent()` 派生（`autobackup/manager.rs:1156-1157,1185-1186,9987-9988,10321-10322`） | autobackup 同步计划/状态读写 | 数据根 / 可重建（但属状态） | `sync_state_db` |
| 分享同步旧订阅 `share_sync/subscriptions.json`（导入后 `.migrated`） | 由 `db_path.parent()` 派生：`parent/share_sync/subscriptions.json`（`state.rs:1908-1910`） | `ShareSyncManager::new` 仅兼容导入（`share_sync/manager.rs:323-338,1116-1131`）；现行订阅已并入主库 | 数据根 / 兼容迁移 | `share_sync_legacy_config` |
| 跨账号待撤销分享台账 `cross_account_shares.json` | `LEDGER_FILE = "config/cross_account_shares.json"`（`cross_account/mod.rs:47`）；`CrossAccountRegistry::default()`（`mod.rs:197-201`） | `state.rs:659` 用 `default()` 构造；读写 `cross_account/mod.rs:246-264`；`with_ledger_path` 当前是私有函数（`mod.rs:204`） | 数据根 / 运行时状态 | `cross_account_ledger` |
| 实例 ID `instance_id` | `config/instance_id`（`state.rs:400` 传 `"config"`；`transfer/temp_cleanup.rs:46,61-92`） | 生成/持久化实例 ID，用于网盘上分享直下临时目录命名空间 `inst-{id}`（`temp_cleanup.rs:8-9,95-97`） | 数据根 / 状态（复制目录会重复，见风险） | `instance_id_file` |
| 迁移前备份 `config/backups/pre_migration_*`、`backup_manifest.json`、`.last_backup_version` | `config_dir/backups`（`persistence/backup.rs:34-47,86,104-112`） | `state.rs:422-455`（版本判定、创建/保留）；备份内容清单 `persistence/backup.rs:23-30` | 数据根 / 备份 | `backups_dir` |
| 日志目录 `logs/` | `LogConfig.log_dir` 默认 `"logs"`（`config/mod.rs:609-611,627-629`）；`main.rs:92-107` 仅从 app.toml 读 `[log]`，失败回退默认 | `main.rs:261-264` 初始化；`logging.rs:215-297` 建目录/文件（`baidu-pcs-rust.<时间戳>.log`）、`281,304-364` 清理过期；不随 `config/` 目录走 | 数据根 / 可重建（日志） | `logs_dir`（独立目录） |
| 默认下载目录 `downloads/` | `AppConfig::default()`：Docker → `/app/downloads`，否则 `cwd/downloads`（`config/mod.rs:1315-1325`）；缺少 app.toml 时 `create_default` 会创建（`config/mod.rs:1554-1578`） | `state.rs:459-461` → `FolderDownloadManager::new(download_dir)`；`state.rs:814,829-839`、`state.rs:2683-2703`、`handlers/auth.rs` 同类；`downloader/manager.rs:315-329` 缺目录时再创建 | **用户数据**（默认值来自 cwd） | `default_download_dir`（首次生成默认值用；之后以用户配置为准） |
| 原子写临时文件 | `.{原文件名}.tmp.{pid}.{seq}`，与目标同目录（`common/atomic_write.rs:14-24`） | `config/` 的残留只在启动时按 `state.rs:393-394` 清理 `config` 目录；其他目录（日志等）无统一清理 | 缓存 / 临时 | 不单独设字段；启动清理改用 `paths.config_dir` |

> 说明：表中 `config/` 下的相对默认值共同构成"旧布局"：`<cwd>/config/{app.toml,accounts.json,auth.json,baidu-pcs.db,autobackup_configs.json,encryption.json,temp/,backups/,instance_id,cross_account_shares.json,...}`、`<cwd>/wal/`、`<cwd>/logs/`、`<cwd>/downloads/`。Docker 下 `<cwd>` 即 `/app`。

### 1.3 不属于 DataPaths（外部路径 / 远端路径 / 部署资源）

| 类别 | 位置与行为 | 处理建议 |
|---|---|---|
| 用户下载目标 | `download.download_dir`（必须绝对路径，`config/mod.rs:668-676,1136-1148`）、`download.default_directory`、`recent_directory`（`config/mod.rs:668-676`）；实际读写用户选定磁盘目录；下载中临时文件 `.downloading` 紧邻最终文件（`downloader/engine.rs:63,104`），解密临时文件 `.decrypt-<epoch>.tmp` 紧邻目标（`downloader/scheduler.rs:2180-2181`） | 不纳入 home；作为外部用户数据。Core 仅注入首次默认值 `<home>/downloads`（Windows）或由 App 显式传入；Android 需替换为平台选择结果 |
| 本地文件浏览/上传白名单 | `filesystem.allowed_paths`、`filesystem.default_path`（`config/mod.rs:900-919,932-993`）；根列表来自驱动器/挂载点 | 外部路径。Windows 可沿用；Android 不能用可遍历路径模型，需存储抽象（SAF） |
| 自动备份源目录 | `BackupConfig.local_path`（`autobackup/config.rs:8-20`）；监听注册 `autobackup/manager.rs:1228-1229`；目录由用户配置 | 外部路径。watcher/轮询在 Android 上的能力需适配 |
| 上传源文件/目录 | 用户经接口传入的本地路径（`server/handlers/upload.rs`、`filesystem`、`local_files` 等），无固定默认根 | 外部路径；Android 需内容 URI/临时拷贝抽象 |
| 分享直下临时目录 | `share_direct_download.temp_dir` 默认 `"/.bpr_share_temp/"`（`config/mod.rs:509-544`），路径校验要求以 `/` 开头（`config/mod.rs:572-588`）；实际是**百度网盘远端目录**（`transfer/manager.rs:445-458`） | **不是本地路径，不要重定位**；只是 `instance_id` 本地文件的命名空间来源 |
| 前端静态资源 | `detect_frontend_dir()` 依次探测 `./frontend/dist`、`./frontend`、`../frontend/*`、`/app/frontend/*`、`./dist`、`{exe_dir}/frontend*`（`main.rs:36-87`） | 部署资源，只读；由 `run_http_server(ServerOptions{static_dir})` 注入；FFI/Android 不加载 |
| 写入测试探针 | 下载目录 `.baidu_write_test`（`main.rs:145-149`）、通用校验 `.write_test`（`config/path_validator.rs:157-168`） | 临时探针；改为返回错误，不再 `exit` |

### 1.4 改为 DataPaths 必须触碰的文件与函数

**核心装配（主要改动）**

- `backend/src/config/mod.rs`：`APP_CONFIG_PATH`（24）、`AutoBackupConfig` 路径字段默认值（348-352、477-483）、`LogConfig.log_dir` 默认（610-629）、`PersistenceConfig.wal_dir/db_path` 默认（1004-1045）、`AppConfig::default` 中 `download_dir`（1307-1326）、`load_from_file/save_to_file/load_or_default/create_default/write_to_file`（1390-1581，当前接受 `&str`，建议改 `&Path`）。`DownloadConfig::validate_download_dir*` 可保留。
- `backend/src/server/state.rs`：`AppState` 增加 `paths: Arc<ResolvedPaths>`；`AppState::new()`（391-670）中 `cleanup_stale_tmp_files("config")`（394）、`load_or_default(APP_CONFIG_PATH)`（397）、`init_instance_id("config")`（400）、迁移前备份的 `config_dir`/`session_path`/`accounts_path`/`db_path`/`wal_dir` 解析（412-456）、`PersistenceManager::new(config.persistence, Path::new("."))`（467-469）、`BackupRecordManager::new(&db_path)`（477-479）、`session_path`/`accounts_path`（498-499）、`migration_db_path`（529）、`UploadManager::new_for_account(..., "config")`（935）、`CrossAccountRegistry::default()`（659）、`load_initial_session` 内的 `config_dir`（935 同文件）与 `init_autobackup_manager`（1677-1694）、`build_and_register_managers_for_account`（2716-2724 的 `"config"`）、`init_share_sync_manager`（1905-1910 派生订阅路径）。
- `backend/src/main.rs`：`load_log_config` 读 `APP_CONFIG_PATH`（92-107）、`init_web_auth_state` 使用 `create_auth_store()` 与 `APP_CONFIG_PATH`（179-226）、`main` 中日志初始化（261-264）、`AppState::new()`（272）、`ensure_download_dir_accessible` 的 `process::exit`（112-173）、VIP 定时任务（807-817）。

**路径常量 / 写盘入口**

- `backend/src/transfer/manager.rs:1646`（`execute_task` 转存成功后保存最近目录）仍写 `APP_CONFIG_PATH`，需注入 `app_config_path`（`TransferManager` 当前不持有 AppState）。
- `backend/src/server/handlers/config.rs`：`APP_CONFIG_PATH` 导入第 5 行，写盘点 8 处——`reset_to_recommended`(103)、`update_config`(283)、`update_recent_dir`(692)、`set_default_download_dir`(739)、`set_default_download_account`(797)、`get_transfer_config`(874)、`update_transfer_config`(934)、`update_notification_config`(1016)。
- `backend/src/server/handlers/accounts.rs:289`（`clear_default_download_account`）。
- `backend/src/server/handlers/autobackup.rs:1045`（`update_trigger_config`）。
- `backend/src/server/handlers/budget.rs:149,205`（`update_multi_account_budget`、`update_vip_recommended`）。
- `backend/src/server/handlers/auth.rs:342`（登录后构造 `UploadManager` 的 `"config"`）。
- `backend/src/web_auth/store.rs:11,41,237-239`（`DEFAULT_AUTH_STORE_PATH`/`with_default_path`/`create_auth_store`）与 `web_auth/state.rs:39-40,69-96`（`app_config_path: String` 应改 `PathBuf` 或直接持 `ResolvedPaths`）。
- `backend/src/logging.rs:215-297`：`init_logging(&LogConfig)` 用 `config.log_dir`；调用方需先解析，或改为 `init_logging(&LogConfig, &Path)`。

**底层已基本可注入、只需传入正确路径 / 少量硬编码**

- `backend/src/persistence/manager.rs:85-113`（已接受 `base_dir`；但 `wal_dir`、`db_path` 各自判断绝对/相对，改成接收绝对路径更稳）；`persistence/backup.rs:23-30`（清单文件名，随 `config_dir` 变化无需改常量）。
- `backend/src/autobackup/manager.rs:147-153,176-181,229-240`（`config_path/db_path/temp_dir` 已参数化；`encryption.json` 来源由 `config_path.parent()` 隐式派生，建议独立显式传入 `encryption_config_dir`；`scan_cache.db`/`sync_state.db` 由 `db_path.parent()` 派生，若 db 目录变化自动跟随）；`autobackup/config.rs:8-20` 的 `local_path` 留作用户目录。
- `backend/src/share_sync/manager.rs:234-245`（`ManagerConfig{config_path, db_path}` 已可注入；由 `state.rs:1908-1910` 按新根派生）。
- `backend/src/cross_account/mod.rs:47,197-210`：`Default` 写死旧路径；需将 `with_ledger_path` 提升为 `pub fn with_ledger_path(...)`（或 `new(paths)`），`state.rs:659` 改用它。
- `backend/src/encryption/config_store.rs:60-63`：已接受 `config_dir`，无需改内部。
- `backend/src/transfer/temp_cleanup.rs:43-44,61-107`：`INSTANCE_ID`/`RECOVERY_DONE` 全局，`state.rs:400,1082` 是调用点；`init_instance_id` 需要改成按 Core 生命周期初始化/持有。
- `backend/src/uploader/manager.rs:142-148,201-202,704-745`：`new_for_account` 已接收 `config_dir` 供 `encryption.json`，但上传加密临时目录仍硬编码 `"config/temp"`，需要增加 `temp_dir: &Path`（或传 `&ResolvedPaths`）。
- `backend/src/auth/session.rs:23`：默认 `./config/session.json`；仅兼容/测试使用，可改为 `SessionManager::new(path: PathBuf)` 或保留但由 `ResolvedPaths` 构造。
- `backend/src/auth/account_manager.rs:114-186,448-491`：已按传入路径工作，无需改内部（只要 `state.rs` 传新路径）。
- `backend/src/netdisk/cloud_dl_monitor.rs:363-381`、`persistence/history_db.rs:38-52`、`autobackup/record/record_manager.rs:23-44`、`share_sync/persistence.rs:92-97`、`autobackup/scan_cache.rs:46-51`：均按传入的 `db_path` 打开，无需改。
- `backend/src/downloader/manager.rs:315-329,7304-7315`：按 `download_dir` 参数工作；`state.rs` 注入新默认值即可。

**APP_CONFIG_PATH 全量运行时清单（16 处）**

| 文件 | 行 | 上下文 |
|---|---|---|
| `backend/src/main.rs` | 94 | `load_log_config` 读取 `[log]` |
| `backend/src/main.rs` | 218 | `init_web_auth_state` → `WebAuthState::with_app_config` |
| `backend/src/server/state.rs` | 397 | `AppConfig::load_or_default` |
| `backend/src/server/handlers/config.rs` | 103,283,692,739,797,874,934,1016 | 见上 |
| `backend/src/server/handlers/accounts.rs` → 现 `core/accounts.rs` | 289 → 429 | `clear_default_download_account`（业务已迁入 core） |
| `backend/src/server/handlers/autobackup.rs` | 1045 | `update_trigger_config` |
| `backend/src/server/handlers/budget.rs` | 149,205 | 预算/VIP 推荐表保存 |
| `backend/src/transfer/manager.rs` | 1646 | 转存后保存最近目录 |

另：`DEFAULT_AUTH_STORE_PATH` 在 `main.rs:183`（导入）、`198,204`（错误提示）、`store.rs:41`（默认构造）被引用；`create_auth_store()` 仅 `main.rs:188` 调用。

---

## 2. 启动与生命周期

### 2.1 `main` 初始化顺序（`backend/src/main.rs:258-863`）

1. `load_log_config().await` 只读 `APP_CONFIG_PATH` 的 `[log]`，失败回退默认（92-107、261）。
2. `logging::init_logging(&log_config)` 安装全局 tracing subscriber，返回 `_log_guard` 必须活到结束（263-264；`logging.rs:202-297`）。
3. `AppState::new().await?`（272）：
   - 清 `config` 残留原子写临时文件（394）；加载/首次创建 app.toml（397 → `config/mod.rs:1519-1581`，会创建默认下载目录并尝试写盘）。
   - `init_instance_id("config")`（400）。
   - 迁移前完整备份判定/创建（412-456；备份失败仅告警）。
   - `FolderDownloadManager::new(download_dir)` + `start_pending_refill_loop()`（459-464）；`PersistenceManager::new(config.persistence, ".")` + `start()`（467-470）；`WebSocketManager::new()`（473）；`BackupRecordManager::new(db)` + `SnapshotManager`（477-479）；`MemoryMonitor`（483）；代理 fallback（487-494）。
   - 账号加载/迁移 `AccountManager::migrate_from_session`（498-514）；启动迁移矩阵（SQLite ALTER/回填，529-595；失败置 `readonly_mode=true`）；`BudgetScheduler`（606-607）；`decrypt_semaphore`（619-621）；`notification::apply_config(&config.notification)`（624，写全局 NOTIFIER）；构造 `AppState`（626-660）；`notification::set_task_event_inspector(...)`（662-667，写全局 NOTIFIER）。
4. 下载目录可访问性检查：存在则创建；写 `.baidu_write_test`；失败打印横幅、`sleep(30s)` 后 `std::process::exit(1)`（112-173、274-280）。
5. 注入 proxy hot updater（282-285）；探测代理，失败按配置回退（287-326）。
6. `init_web_auth_state`（179-226、332-335）：`create_auth_store().load()`（失败 bail）、`WebAuthState::new(...).with_app_config(..., APP_CONFIG_PATH)`、`start_cleanup_tasks()`（仅非 `None` 模式启动）。
7. 组装路由/中间件（337-345、348-772）、探测前端静态目录（775-780）、路由静态资源；**尚未 bind 端口**（797-825）。
8. `app_state.load_initial_session().await?`（798）：
   - 读 active 账号（673-688）；若存在：构造 `NetdiskClient`，预热（网络请求，762-792）；注入 `client_pool`（798-806）；构造 `DownloadManager::new_for_account`（829-839）并 `start_auto_requeue_consumer`（861）；构造 `FolderDownloadManager` 各项依赖（864-918）；`UploadManager::new_for_account(..., "config")`（935-943）；`ScanManager`（966-974）；`TransferManager::new`（978-986）；注册 active 到 per-uid 池（1031-1039）；为非 active 持久化账号逐个 `build_and_register_managers_for_account`（1040-1063，同样构造三 manager 并注入）；`init_cloud_dl_monitor()`（1070，spawn 监听）；`recover_tasks`（1073-1079）；`mark_recovery_done()`（1082）；启动清理（1085-1087）；`start_orphan_temp_sweep_loop`（1090）；`start_finished_task_reclaim_loop`（1093）；`tokio::spawn(revoke_leftover_shares)`（1096-1099）。
   - 无条件：`ws_manager.start_batch_sender()`（1103）；`memory_monitor.start()`（1107）；`init_autobackup_manager()`（1111）；对每个已注册 uid `wire_manager_runtime_deps_for_uid`（1122-1131）；`init_share_sync_manager()`（1134）。
9. `preheat_inactive_clients()`（803-805，非致命）。
10. 启动 VIP 等级刷新任务：`tokio::spawn` 每 6 小时、`interval` 首次立即触发，无句柄（807-817）。
11. bind TCP（828）；`axum::serve` 与 `shutdown_signal()` `select!`（839-853）。`shutdown_signal`：Unix 监听 Ctrl+C 与 SIGTERM，其他平台仅 Ctrl+C（233-256）。
12. 退出：`web_auth_state.stop_cleanup_tasks()`（857）→ `app_state.shutdown()`（859）→ 返回，`_log_guard` 在 main 末尾 drop（264）。

### 2.2 后台任务、线程与文件句柄

| 资源 | 启动点 | 现存停止/释放 | 可嵌入性问题 |
|---|---|---|---|
| tracing 全局 subscriber + 非阻塞日志 worker 线程 + 日志文件 | `main.rs:264`；`logging.rs:215-297`（258 建 worker，269 `.init()`） | `LogGuard` drop（`logging.rs:202-206`）；main 结束隐式 | `.init()` 二次调用 panic；subscriber 不能换日志目录；`LogGuard` 丢失后写入停止 |
| PersistenceManager 3 个后台任务（flush/cleanup/archive）+ SQLite 连接 | `state.rs:467-470`；`persistence/manager.rs:215-247,432-484` | `pm.shutdown()` 通过 broadcast 停止并 await（`manager.rs:489-520`） | 设计良好，是 shutdown 基础 |
| BackupRecordManager r2d2 SQLite 连接池 | `state.rs:477-479`；`record_manager.rs:23-44` | 无显式 close；靠 drop | 若被后台任务/循环持有 Arc，文件锁不释放（Windows 下同一目录重开/删除会失败） |
| HistoryDbManager / ShareSyncPersistence / BackupPersistence / ScanCacheManager SQLite 连接 | 各处构造：`history_db.rs:38-52`、`share_sync/persistence.rs:92-97`、`autobackup/manager.rs:229-240` | 随各自 Arc drop；autobackup/share_sync 无完整 shutdown 时仍被调度任务持有 | 同上，Windows 文件锁敏感 |
| FolderDownloadManager 后台循环 | `state.rs:464` → `downloader/folder_manager.rs:1351-1364`（每 3s） | **无停止条件/无句柄**，持 `Arc<FolderDownloadManager>` | 旧 Core 永不释放；重复 init 累积循环 |
| WebSocket 批量发送器 | `state.rs:1103` → `server/websocket/manager.rs:600-638`（现 621-659） | 有 `stop_batch_sender()`（原 634-638，现 655-659），`AppState::shutdown` 未调用；靠 200ms 内 Weak 升级失败 | 弱引用降低泄漏，但 `running` 仍 true、需显式停 |
| MemoryMonitor 采样任务 | `state.rs:1107`；`common/memory_monitor.rs:262` | `stop()` 置标志（313-317）；`state.rs:3426` 调用 | 标志式停止，任务下一轮 sleep 后退出 |
| 孤儿临时目录清理循环 | `state.rs:1090` → `state.rs:1144-1199` | **函数内 `static STARTED`（1146）+ 无句柄**；循环持 `Arc<transfer_managers/config>` | 第二次 Core 不再启动；旧循环永久持有旧状态 |
| 已结束任务内存回收循环 | `state.rs:1093` → `state.rs:1213-1280+` | 同上：`static STARTED`（1217）+ 无句柄 | 同上 |
| VIP 等级刷新 | `main.rs:807-817`；`state.rs:3184` | **无句柄**，持 `Arc<AppState>` | 关闭后仍按 6h ticker 运行；永久保活旧 AppState |
| DownloadManager（每账号）：slot 清理、auto-requeue 消费、调度器任务 | `state.rs:829-861`、`build_and_register_managers_for_account`（2693-2714）；`downloader/manager.rs:382,1905`、`scheduler.rs` | 无 manager 级 `shutdown`；`ChunkScheduler::stop()` 仅置 `scheduler_running=false`（`downloader/scheduler.rs:1614-1618`）；`TaskSlotPool::shutdown` 存在但未被调用 | 关闭后仍可能持任务/文件句柄/槽位 |
| UploadManager（每账号）：slot 清理、调度器、上传任务 | `state.rs:936-943,2718`；`uploader/manager.rs:142-148,193-202` | 无 manager 级 `shutdown`；`scheduler.rs:1674-1677` 仅置标志；`TaskSlotPool::shutdown` 未调用 | 同上；加密临时目录文件可能残留 |
| TransferManager（每账号） | `state.rs:978-1007`、`2744-2764` | 无 shutdown 方法 | 任务驱动的 spawn 可能在关闭后继续 |
| CloudDlMonitor（每 uid） | `state.rs:1888-1890` spawn `monitor.start()`；`init_cloud_dl_monitor_for`（1808-1894） | `monitor.stop()` 并 clear（`state.rs:3401-3405`）；有 init 锁双检（1809-1822） | 已处理，注意关闭后 `init` 路径仍可再建 |
| AutoBackupManager：聚合器（`new` 内即 spawn `manager.rs:162-165`）、事件消费（`1771`→`5462`）、传输完成监听（`1774`→`6541`）、全局轮询 scheduler、notify `FileWatcher`（`1217-1229`） | `state.rs:1633-1799` | 有完整 `shutdown()`（`autobackup/manager.rs:8728`，会停 watcher/scheduler/持久化任务），**但 `AppState::shutdown` 未调用**；重复 `init_autobackup_manager` 靠池中已有实例早退（1644-1675） | 关闭泄漏；同进程重复 bootstrap 会复用旧池/旧路径 |
| ShareSyncManager schedulers / 执行任务 | `state.rs:1897-1958`；`share_sync/manager.rs:244-359` | `shutdown()`（`manager.rs:2796-2804`）由 `state.rs:3430-3433` 调用 | 基本处理；`stop_scheduler_for` 只 spawn + 200ms sleep，不是严格等待所有子任务 |
| Web 认证 rate limiter / token 清理任务 | `main.rs:334` → `web_auth/state.rs:105-117` → `rate_limiter.rs:62`、`token.rs:83` | `state.stop_cleanup_tasks()`（`main.rs:857`、`web_auth/state.rs:120-124`） | 已处理；`WebAuthState` 目前在 `AppState` 外，需要 Core 一并持有 |
| CrossAccount 后台 job / 启动撤销遗留分享 | `cross_account/mod.rs:306`、`state.rs:1096-1099` | 自然结束，无登记 | 关闭时可能仍向已关闭状态写结果 |
| ProxyFallback 回退任务 | `common/proxy_fallback.rs:472`（触发时） | 未登记/未停止 | 同上，属于次要任务 |
| 日志文件句柄 | `logging.rs:77-82` 打开；滚动时 `rotate_*` 重建（99-133） | `LogGuard` drop 时 worker flush/结束；文件随后释放 | Core 关闭应释放，否则 Windows 上不能移动/删除日志目录 |

### 2.3 关闭顺序现状与缺口

`main.rs:855-860` 实际只做：`web_auth_state.stop_cleanup_tasks()` → `AppState::shutdown()`（`state.rs:3397-3445`：停并清 CloudDlMonitor → 清 init 锁/WS 订阅映射 → `memory_monitor.stop()` → `share_sync_manager.shutdown()` → `folder_download_manager.flush_dirty_folders(true)` → `persistence_manager.shutdown()`）→ 返回后 runtime 丢弃。

缺口：
- 未调 `AutoBackupManager::shutdown()`（watcher/poll/任务持久化/临时文件只会在 runtime 丢弃时硬停）。
- 未调 `ws_manager.stop_batch_sender()`；未停 download/upload 调度器和任务、TransferManager、TaskSlotPool；未停无句柄的 VIP ticker、孤儿清理循环、回收循环、FolderDownloadManager pending-refill 循环、代理回退任务。
- `AppState::shutdown(&self)` 没有 `stopped` 状态/所有权约束，外部 `Arc<AppState>` 仍可继续写入；重复调用多数步骤近似无操作，但 `share_sync.shutdown` 会再次 spawn 停止任务、状态也不可复用。
- 日志 `LogGuard` 在 main 栈上，不在 AppState/Core 生命周期内，库化后无法由 `shutdown_core` 控制。

**建议的关闭顺序**（新 `Core::shutdown`）：
1. 进入 `Stopping`（幂等锁）：停止接收新工作；HTTP 模式先停 accept/连接，广播关闭通知。
2. 停 Web 认证清理任务；停并取消 VIP ticker、孤儿清理、回收、pending-refill 等登记任务。
3. 调 `AutoBackupManager::shutdown()`；调 `ShareSyncManager::shutdown()`；取消/等待各下载/上传/转存任务并 `ChunkScheduler::stop()`、`TaskSlotPool::shutdown()`；停 per-uid `CloudDlMonitor`、代理回退任务。
4. `memory_monitor.stop()`；`ws_manager.stop_batch_sender()`；取消 cross-account 后台任务。
5. `folder_download_manager.flush_dirty_folders(true)`；`persistence_manager.shutdown()`（最后刷 WAL）。
6. 清空全局注册（notification inspector/config、实例状态等），drop 各 manager/DB 连接；最后 flush/释放日志句柄。

### 2.4 全局状态 / 进程级耦合

| 全局对象 | 位置 | 影响 | 改造方向 |
|---|---|---|---|
| tracing 全局 subscriber（`.init()`） | `logging.rs:232-235,249-252,269-273,288-291` | 第二次 init panic；无法在同一进程切换日志目录；单测/FFI 宿主已有 subscriber 时崩溃 | `init_logging_once(&LogConfig, log_dir) -> Result<LogHandle>`：进程级 Once + 可重载/可替换的 writer 或仅一次安装；文件句柄由 `Core` 持有并在 shutdown 释放；测试用 scoped subscriber |
| `notification::NOTIFIER: LazyLock<Notifier>` + 全局 inspector | `notification/mod.rs:229-240,243-263`；写入 `state.rs:624,662-667`、`handlers/config.rs:289,1020`；读取 `notify/current_config` 等（`share_sync/manager.rs:2589,2595`、`ws/manager.rs:519`、`downloader/scheduler.rs:1742-1778`） | 两个 Core 共享通知配置；inspector 持有旧 AppState 的 Arc（`state.rs:662-667`）导致泄漏；热更新配置串扰；并发测试相互影响 | 将 `Notifier` 实例化由 `Core`/`AppState` 持有（`Arc<Notifier>`），传入 WS/downloader/share_sync 等构造；或最低限度在 shutdown 清空 inspector 并声明单 Core/进程。建议正式方案实例化 |
| `temp_cleanup::INSTANCE_ID: OnceLock<String>`、`RECOVERY_DONE: AtomicBool` | `transfer/temp_cleanup.rs:43-44,61-92,100-107`；调用 `state.rs:400,1082,1090,1093` | 第二次 bootstrap 忽略新 config_dir（沿用第一个实例 ID/命名空间）；`RECOVERY_DONE` 首次后永远 true，新 Core 在恢复完成前就允许孤儿清理；测试间串扰 | 改为 `TransferTempState{instance_id: Option<String>, recovery_done: AtomicBool}` 由 `TransferManager`/Core 持有；`init_instance_id(&self, config_dir) -> Option<String>`，相关 free fn 接收 `&TransferTempState` |
| `server/state.rs` 两个函数内 `static STARTED: AtomicBool` | `state.rs:1146`（孤儿清理）、`state.rs:1217`（内存回收） | 第二个 Core 不会启动这两个循环；第一个循环永久持旧 Arc；无法优雅停止 | 删除 static，改成 `AppState` 字段 `loops_started: AtomicBool` + 保存 JoinHandle 到 `CoreTasks`（watch/CancellationToken 通知退出） |
| VIP ticker + 各类无句柄 spawn | `main.rs:807-817`；`folder_manager.rs:1354`；`state.rs:1090,1093,1096,1888`；`proxy_fallback.rs:472` 等 | Arc 保活旧 Core、重复 init 后重复定时器/网络请求、资源无法释放 | `CoreTasks{stop_tx: watch::Sender<bool>, handles: Vec<JoinHandle<_>>}`，统一登记与停等；`main` 不再自带业务任务 |
| `std::env::current_dir()` / cwd | `config/mod.rs:1322-1324`；所有相对路径；`filesystem/guard.rs:302` 测试 | 启动目录不同则数据位置/默认下载目录不同；测试并行改 cwd 会互相污染；Flutter/Android 宿主无法依赖 cwd | 用 `DataPaths` 注入绝对根；仅 `DataPaths::legacy_cwd()` 读一次 cwd 并固化；业务代码不直接读 cwd/env 判路径 |
| `std::process::exit(1)` | `main.rs:139,170` | FFI 进程内调用会直接杀 App，无法返回错误 | 改为 `anyhow::Result`/`CoreError`，由宿主决定提示/退出 |
| `EnvDetector`（`/.dockerenv`、`/proc/1/cgroup`、env `container`；`get_os_type`） | `config/env_detector.rs:55-105`；用于 `config/mod.rs:1160-1164,1313-1332`、`filesystem/service.rs:446-450`、`handlers/system.rs:50` | 只反映进程环境，不是注入配置；Android 返回 `Unknown`；影响默认下载目录、默认 host、Docker 挂载校验/open-folder 能力 | 保留作 legacy 推断；把 `is_docker`、平台能力等纳入 `CoreInitOptions`/`PlatformAdapter` 显式输入 |
| `common::atomic_write` 的 `TMP_SEQ`、`WARNED` | `common/atomic_write.rs:15,112` | 仅临时文件序号/一次性告警，无正确性问题 | 可保留；`WARNED` 是进程级提示 |
| `config::mod` 的 `WRITE_LOCK` | `config/mod.rs:1502-1507` | 进程内串行化 app.toml 写，当前只防不同路径写入交错；无害，但在多 Core 独立 home 时会不必要串行 | 可保留；更理想是每个 config store 自带锁 |
| `netdisk::client::RE: LazyLock<Regex>` | `netdisk/client.rs:4880` | 纯函数缓存，无状态泄漏 | 保留 |

**结论**：不存在单一 `static APP_STATE`，所以单 Core 常驻本身可行；但若要求"同一进程重复 init/shutdown、测试隔离、未来多实例"，上表中 tracing、NOTIFIER、INSTANCE_ID/RECOVERY_DONE、两个 `STARTED` 与未登记任务属于真实阻断/串扰项，必须处理。`WRITE_LOCK`、`TMP_SEQ`、`RE` 可不动。

### 2.5 建议的生命周期 API

```rust
// backend/src/core/paths.rs（新增）
#[derive(Debug, Clone)]
pub struct DataPaths { root: PathBuf }
impl DataPaths {
    /// 旧入口：root = cwd，保持旧行为
    pub fn legacy_cwd() -> std::io::Result<Self>;
    /// 显式数据根：root = home 的绝对路径
    pub fn from_home(home: impl Into<PathBuf>) -> Self;
    pub fn root(&self) -> &Path;
    pub fn config_dir(&self) -> PathBuf;            // root/config
    pub fn app_config_file(&self) -> PathBuf;       // root/config/app.toml
    /// 绝对路径原样；相对路径以 root 为基（旧模式 root=cwd 等价旧行为）
    pub fn resolve_configured(&self, raw: &Path) -> PathBuf;
    /// 将 app.toml 配置字段解析成一组绝对路径
    pub fn bind(&self, cfg: &AppConfig) -> ResolvedPaths;
}

#[derive(Debug, Clone)]
pub struct ResolvedPaths { /* 全部绝对路径 */
    pub root: PathBuf, pub config_dir: PathBuf, pub app_config: PathBuf,
    pub accounts_file: PathBuf, pub session_file: PathBuf, pub auth_file: PathBuf,
    pub db_path: PathBuf, pub wal_dir: PathBuf, pub logs_dir: PathBuf,
    pub autobackup_config: PathBuf, pub scan_cache_db: PathBuf, pub sync_state_db: PathBuf,
    pub encryption_file: PathBuf, pub temp_dir: PathBuf,
    pub cross_account_ledger: PathBuf, pub instance_id_file: PathBuf,
    pub share_sync_legacy_config: PathBuf, pub backups_dir: PathBuf,
    pub default_download_dir: PathBuf,
}

#[derive(Debug, Clone)]
pub struct CoreInitOptions {
    pub home: Option<PathBuf>,          // None → legacy_cwd()
    pub download_dir: Option<PathBuf>,  // 仅首次生成默认配置时使用；否则由 app.toml / App 设置
    pub log: LogInitOptions,            // 字段对应 LogConfig 的 enabled/level/retention_days/max_file_size；log_dir 由 ResolvedPaths 决定
}

#[derive(Debug, Clone)]
pub struct AppConfigDefaults { /* 相对默认值：downloads→root/downloads 绝对路径、config/baidu-pcs.db、wal、config/temp、config/autobackup_configs.json、logs */ }
impl AppConfig {
    pub async fn load_or_default_at(path: &Path, defaults: AppConfigDefaults) -> anyhow::Result<Self>;
    pub async fn save_to_file(&self, path: &Path) -> anyhow::Result<PathValidationResult>; // 由 &str 改 &Path
}

impl AppState {
    pub async fn new_with_paths(paths: Arc<ResolvedPaths>, config: AppConfig) -> anyhow::Result<Self>;
    // 旧签名保留为薄包装：DataPaths::legacy_cwd() → bind(load_or_default(APP_CONFIG_PATH)) → new_with_paths
}

pub struct Core { /* state: Arc<AppState>, paths: Arc<ResolvedPaths>, tasks: CoreTasks, log: LogHandle, ... */ }
impl Core {
    pub async fn bootstrap(opts: CoreInitOptions) -> anyhow::Result<Arc<Core>>;
    pub async fn shutdown(&self) -> anyhow::Result<()>; // 幂等，内部状态 Mutex<Running|Stopping|Stopped>
    pub fn state(&self) -> &Arc<AppState>;
    pub fn paths(&self) -> &Arc<ResolvedPaths>;
}

// backend/src/server/mod.rs 或 core/bootstrap.rs
pub struct ServerOptions { pub host: String, pub port: u16, pub static_dir: Option<PathBuf>, pub enable_web_auth: bool }
pub async fn run_http_server(core: Arc<Core>, opts: ServerOptions) -> anyhow::Result<()>;

// FFI/FRB 适配层（独立 crate 或 backend::ffi）
// init_core(opts) -> CoreHandle：进程内 Mutex<Option<Arc<Core>>> 单飞；已初始化返回同一句柄或 typed AlreadyInitialized
// shutdown_core()：取出并 await shutdown；之后允许再次 init（依赖 2.4 全局清理完成）
```

`Core::bootstrap` 职责：确定 `DataPaths` → 预解析日志目录 → `init_logging_once` → 清理 `paths.config_dir` 残留临时文件 → `load_or_default_at(paths.app_config, defaults)` → `paths.bind(&cfg)`（含 `default_download_dir`）→ 构造 `AppState`（含 `WithPaths`）→（可选）WebAuthStore/State → `load_initial_session` → 注册 `CoreTasks` 循环与 VIP ticker。**不**创建路由/监听端口、不装全局信号、不探测前端资源、不 `exit`。`run_http_server` 负责原 `main` 中的路由、认证、静态目录、`axum::serve`、关闭信号，并在收到信号时调用 `core.shutdown()`。

---

## 3. 平台耦合

检索范围：`backend/src` 全部 `#[cfg(target_os...)]`/`#[cfg(windows)]`/`#[cfg(unix)]`、`Command`、`current_exe`、`libc`、`notify`、`std::os::{windows,unix}`、`/proc`、环境探测与文件系统分支；外部进程命令仅 `handlers/system.rs` 的 `explorer`/`open`/`xdg-open`。未见 JNI/Android 专用代码。

| 项目 | 代码位置 | Windows 桌面 | Android |
|---|---|---|---|
| 平台识别 / Docker 探测 | `config/env_detector.rs:55-105`；`get_os_type` 仅 windows/macos/linux，否则 `Unknown` | 正确返回 `Windows`；`is_docker()` 对 Unix 文件读取失败返回 false，环境变量优先 | `OsType::Unknown`；`/.dockerenv`、`/proc/1/cgroup` 不适用（失败被忽略）；建议增加 `Android` 或由宿主显式传能力 |
| 入口与信号 | `main.rs:233-256,258-863`：`#[tokio::main]`、`ctrl_c`、Unix SIGTERM | Ctrl+C 可用；无 SIGTERM 分支 | 不能直接作为 App 入口；Android 无 SIGTERM/Ctrl+C 语义，应由 Service 管生命周期。需抽出 `run_http_server` |
| 进程退出 | `main.rs:138-140,169-171`（下载目录不可用/不可写时 sleep 30s + `process::exit(1)`） | 服务器模式可接受但不可嵌入 | **阻断**：FFI 内调用会杀宿主 App；改返回 `CoreError` |
| 可执行文件/静态资源定位 | `main.rs:36-87`，`current_exe()`（55-60）拼接 `frontend/dist` 候选 | 可直接用（打包/便携部署已有候选） | 不适用；HTTP/静态 UI 可关闭，Flutter 不依赖 |
| 打开文件夹 | `server/handlers/system.rs:153-212`：Windows `explorer`（`raw_arg`，164-188）、macOS `open`、其他 `xdg-open`；权限要求 loopback 且非 headless（49-102）；能力探测 104-114 | 桌面 Windows 直接可用（已有 `\\` 处理）；经同机 HTTP 时需 loopback | `desktop_unavailable_reason()` 对 android 返回"当前系统不支持"（49-66），不会误 spawn；FFI 下应改为平台适配接口（Android Intent / Flutter 插件打开），不要在 Rust Core 里假定本机有文件管理器 |
| 本地路径浏览：根目录 | `filesystem/service.rs:345-360`；Windows 枚举 A–Z（415-439）；Unix 非 Docker 返回 `/`（443-485），Docker 读 `/proc/mounts` 挂载点（487-517） | 驱动器枚举可用；空驱动器/网络盘探测可能慢（现有行为） | 非 windows 分支且 `MountDetector` 仅 `target_os="linux"`（`config/mount_detector.rs:27-96`）→ 通常为空 → 返回 `/`；`/` 不是 SAF/共享存储，无实际浏览能力；需要 SAF/MediaStore 适配，不能直接复用 |
| 路径规范化/安全检查 | `filesystem/guard.rs:14-32`（Windows 剥离 `\\?\`、UNC 处理）、`guard.rs:167,225`；`uploader/manager.rs:3945,3957,4034` `dunce::canonicalize` | Windows 前缀剥离、大小写/UNC 已处理；`dunce` 用于上传路径规范化 | `not(windows)` 分支直通；`canonicalize` 受应用沙箱路径限制；SAF URI 不是文件系统路径，需抽象 |
| Unix 权限 / libc | `Cargo.toml:99-101`（非 Windows 才有 `libc`）；`filesystem/service.rs:20-88`（`faccessat`、`getpwuid_r`、`getgrgid_r`、`std::os::unix::fs::MetadataExt`），`185-188` 仅 Unix 返回权限信息 | 不编译 libc 分支，`PermissionInfo=None` | android 属于 `not(windows)` 且 `libc` 支持 android target，编译上可用；但沙箱下 UID/组名、权限展示意义有限，需真机验证；不构成主阻断，但 NDK/交叉编译需验证 |
| 挂载点 / Docker | `config/mount_detector.rs:27-96`（Linux 读 `/proc/mounts`）；`path_validator.rs:126-141` 仅 Docker 校验挂载点 | `get_mount_points` 返回空；仅日志告警 | 非 Linux → 空；不会误判 Docker，除非环境变量 `container` 被设置；Docker 挂载校验不适用 |
| 文件监听 `notify` | `autobackup/watcher/file_watcher.rs:56-99`（`notify::recommended_watcher`）；注册 `autobackup/manager.rs:1217-1229`；能力 API `handlers/autobackup.rs:774-836` | Windows 后端为 `ReadDirectoryChangesW`；对本地任意备份目录监听可用 | `notify 6.1.1` 的依赖在 `target_os="linux"/"android"` 上使用 `inotify`（registry Cargo 元数据），编译预期可行；但 Android 10+ 分区存储使应用无法任意监听外部共享目录，需真机验证并默认依赖既有轮询回退（`autobackup/scheduler/poll_scheduler.rs`、`FileWatcher::should_fallback_to_poll`）；监听源目录本身是用户外部路径 |
| 路径大小写 | `autobackup/validation.rs:135-139`：`#[cfg(windows)]` 归一化小写 | 正确 | 非 windows 保留大小写，可接受 |
| 原子写 / 文件替换 | `common/atomic_write.rs:49-53,65-71,93-100`（Unix 保留权限/属主、fsync 目录）、`103-130`（`EBUSY`/`EXDEV` 退化原地写） | rename 覆盖可用；无目录 fsync / metadata 保留分支（cfg unix 不编译） | `cfg(unix)` 在 Android 编译；`chown`/目录 fsync 失败被忽略；同目录临时文件+rename 在应用私有目录应可用，需在真机验证 |
| 日志 ANSI | `logging.rs:407-409` `console_supports_ansi = !cfg!(windows)` | Windows 控制台关闭 ANSI | Android 判定 true，logcat 可能有 ANSI 码（仅外观）；建议 FFI 接 `tracing-android`/宿主日志订阅 |
| 系统信息 | `Cargo.toml:91` `sysinfo = "0.30"`；`common/memory_monitor.rs:91` 用 `sysinfo::Pid` | 可用 | `sysinfo 0.30.13` 元数据对 android 有分支（依赖 `once_cell`/libc），预期可编译；`/proc` 采样是否在目标 ROM 可用需实测 |
| 原生依赖交叉编译 | `Cargo.toml:20` reqwest(rustls-tls)、`45` rusqlite(bundled)、`41` notify 等 | Windows x86_64 已有 CI 产出（见 plan.md） | 无 Android 专用 cfg；ring/rustls、bundled SQLite 需要 Android NDK 工具链与 `cargo-ndk`/cc 配置；这是构建风险而非业务 API 阻断，需 CI 目标验证 |

**平台结论**

- **Windows 桌面**：Core 引擎基本直接可用。需要摘掉的是启动/生命周期耦合：`main` 的 `process::exit`、cwd 相对路径、`APP_CONFIG_PATH` 常量写盘、`current_exe`/HTTP/静态服务装配；保留 `explorer` 作为平台命令但建议封装为 `PlatformAdapter::open_folder`，由 FFI 宿主选择直接调用或交由 Flutter 插件。文件锁（SQLite/WAL/日志）在 Windows 上对重复 init/shutdown 很敏感，必须完整 drop。
- **Android**：静态上未见必然编译失败的 API（`notify`/`libc`/`sysinfo` 均声明 android 支持），但运行时不能直接依赖现有路径和系统集成：必须 `home` 指向应用私有目录（`filesDir` 等），默认下载目录与用户选择目录改用 SAF/MediaStore 或应用外部私有目录；本地文件浏览根、路径校验、备份 `local_path`、上传源路径都需要平台存储适配；打开文件夹在 Core 中关闭（能力探测已返回不支持）；文件监听不能假定可监听共享存储，需保留/强化轮询回退并真机验证；日志接 Android 日志系统；原生库交叉编译与 16 KB page/ABI 需 CI 验证。

---

## 4. 可注入数据目录的最小可行方案

### 4.1 设计约束

1. **旧默认不变**：不传 `home`（旧二进制/旧测试）时 `root = cwd`，生成/读取的物理路径与现在完全一致：`<cwd>/config/...`、`<cwd>/wal`、`<cwd>/logs`、`<cwd>/downloads`（Docker 下 cwd=`/app`，`/app/downloads` 仍由现有 Docker 默认规则或显式默认产生）。
2. **显式 home 不依赖 cwd**：`bootstrap(Some(home))` 后，所有托管数据只落在 `<home>`；进程 cwd 可以被 Flutter/Android 设为只读 `/`，也不应产生写入。
3. **app.toml 字段兼容**：不改字段名/类型；相对路径仍在文件中保持相对，运行时由 `DataPaths::bind(&cfg)` 统一解析为 `<home>/<相对值>`；绝对路径（如用户自定义 `D:\Downloads`、`E:\data\pcs.db`）原样保留。旧模式下 `resolve_configured("wal") = cwd/wal`，与旧行为一致。**不在保存时把用户已有的相对路径自动改成绝对路径**（除首次生成默认下载目录时按校验要求必须绝对）。
4. **派生路径集中推导**：`scan_cache.db`、`sync_state.db`、`share_sync/subscriptions.json` 由最终 `db_path.parent()` 派生；`encryption.json`、`instance_id`、`cross_account_shares.json`、`accounts.json`、`auth.json`、`backups/` 由 `config_dir` 派生；`temp_dir` 由 `autobackup.temp_dir` 解析结果给**上传与自动备份共用**。所有值以绝对路径存入 `ResolvedPaths`，底层不再拿到未解析的 `"config/..."` 字符串。
5. **一处加载、一处保存**：`Core` 持有 `ResolvedPaths`；`AppConfig` 的写盘从 16 处 `APP_CONFIG_PATH` 引用集中到 `state.save_app_config(&cfg)` / `ConfigStore::save(&cfg)`（内部使用 `paths.app_config`、校验、原子写、同步通知模块），避免漏改一处又落回 cwd。

### 4.2 具体结构与函数签名（见 2.5 的代码清单）

最小新增/改造点：
- 新增 `DataPaths` / `ResolvedPaths`（建议 `backend/src/core/paths.rs` 或 `backend/src/config/paths.rs`；由 `lib.rs` 导出）。
- `AppConfig::load_or_default_at(path: &Path, defaults: AppConfigDefaults)`；`AppConfig::load_from_file/save_to_file` 路径参数由 `&str` 改 `&Path`（或 `impl AsRef<Path>`）。保留 `APP_CONFIG_PATH` 但标注 legacy/deprecated，仅用于 `DataPaths::legacy_cwd()` 的兼容单测/旧常量对照。
- `AppState::new_with_paths(paths: Arc<ResolvedPaths>, config: AppConfig)`；`AppState` 持有 `paths`，`AppState::new()` 改为旧行为薄包装（这样现有测试和旧入口短期不破）。
- `CoreInitOptions`/`Core::bootstrap`/`Core::shutdown`/`run_http_server`；日志 `init_logging_once`；`CoreTasks` 统管循环；`AuthStore::new(paths.auth_file)`、`WebAuthState::with_app_config(..., paths.app_config)`。
- `DataPaths` 字段默认映射建议：

| 配置项 | 旧默认 | 显式 home 默认 | 运行时解析 |
|---|---|---|---|
| `app.toml` | `config/app.toml` | `<home>/config/app.toml` | `paths.app_config`（不来自 app.toml） |
| `auth.json` | `config/auth.json` | `<home>/config/auth.json` | `config_dir/auth.json` |
| `accounts.json` | `config/accounts.json` | `<home>/config/accounts.json` | `config_dir/accounts.json` |
| `persistence.db_path` | `config/baidu-pcs.db` | 首次写默认 `config/baidu-pcs.db` | `resolve_configured`（→ `<home>/config/baidu-pcs.db`） |
| `persistence.wal_dir` | `wal` | 首次写默认 `wal` | `resolve_configured`（→ `<home>/wal`） |
| `log.log_dir` | `logs` | 首次写默认 `logs` | `resolve_configured`（→ `<home>/logs`） |
| `autobackup.config_path` | `config/autobackup_configs.json` | 首次写默认 `config/autobackup_configs.json` | `resolve_configured`（→ `<home>/config/autobackup_configs.json`） |
| `autobackup.temp_dir` | `config/temp` | 首次写默认 `config/temp` | `resolve_configured`（→ `<home>/config/temp`），上传/备份共用 |
| `download.download_dir` | Docker `/app/downloads`；否则 `cwd/downloads` | App 传入或 `<home>/downloads`（绝对，创建目录） | `ResolvedPaths.default_download_dir` 只用于**首次**默认；已有 app.toml 中原值为准 |
| 派生 | 均相对 cwd 或 db 父目录 | 由 `<home>` 下解析后的绝对路径派生 | `scan_cache_db`/`sync_state_db`/`share_sync_legacy_config`/`encryption_file`/`cross_account_ledger`/`instance_id_file`/`backups_dir` |

> 注：显式 home 下 `AppConfigDefaults` 写入的 db/wal/log/temp/autobackup 字段建议继续保存**相对字符串**（`config/baidu-pcs.db`、`wal`、`logs`、`config/temp`），便于整个 home 搬移；下载目录因 `validate_download_dir` 要求绝对路径而生成 `<home>/downloads` 的绝对路径。若 App 希望 Android 下载目录位于外部/SAF 位置，由 `CoreInitOptions.download_dir` 或首次启动前写入的 app.toml 决定。

### 4.3 迁移步骤（每步可独立编译/回归）

1. **加 `DataPaths`/`ResolvedPaths` 与单测（行为零变更）**：实现 `legacy_cwd`、`from_home`、`resolve_configured`、`bind`、`ResolvedPaths`；单测验证旧模式路径与现常量完全一致、绝对配置保留、home 模式派生正确。此步不接入调用方。
2. **`AppState` 接入 `paths`**：新增 `new_with_paths`，把 `state.rs` 内硬编码 `"config"`/`APP_CONFIG_PATH`/`"."` 全部换为 `paths.*`/`self.paths`（含 `AppState::new` 里的 394/397/400/422-426/467/477/478/498/499/529/659、`load_initial_session` 的 935、`init_autobackup_manager` 的 1679-1681、`init_cloud_dl_monitor_for` 的 1849-1852、`init_share_sync_manager` 的 1908-1910、`build_and_register_managers_for_account` 的 2717）。`AppState::new()` 旧签名保留薄包装（内部 `DataPaths::legacy_cwd` + 旧默认），先让现有测试/入口继续通过。
3. **处理所有使用方与写盘入口**：
   - `UploadManager::new_for_account(..., &paths)` 或加 `temp_dir: &Path` 参数，删掉 `uploader/manager.rs:704` 的硬编码；`AutoBackupManager::new` 传 `encryption_config_dir = paths.config_dir`（或显式 `encryption_file`）和绝对 `db_path/temp_dir`。
   - `CrossAccountRegistry::with_ledger_path(paths.cross_account_ledger)` 并公开构造；`state.rs:659` 替换。
   - `ShareSyncManager` 构造使用 `paths.share_sync_legacy_config`、`paths.db_path`。
   - `TransferManager` 增加 `app_config_path: PathBuf`（或 `Arc<ResolvedPaths>`）替换 `transfer/manager.rs:1646`。
   - 所有 handler 的 `save_to_file(APP_CONFIG_PATH)` 改成 `state.save_app_config(&cfg).await`（或 `state.paths().app_config`），覆盖 1.4 清单的 16 处；`WebAuthState::persist_and_apply_config` 由注入路径驱动。建议让 `AppConfig::save_to_file` 对业务层不可见私有/`pub(crate)` 或强依赖 `ConfigStore`，靠类型系统防止漏改。
   - `transfer/temp_cleanup.rs` 去掉 `OnceLock`/`AtomicBool`，把实例状态挂到 Core/TransferManager。
   - `logging::init_logging` 改 `init_logging_once(&LogConfig, log_dir)`；`main.rs::load_log_config` 改读 `paths.app_config`（旧模式仍是 `config/app.toml`）。
4. **抽出 `Core` 与 `run_http_server`**：把 `main.rs` 第 3–12 步中"业务初始化/后台任务"移入 `Core::bootstrap`，路由与 `axum::serve`/信号移入 `run_http_server`；`ensure_download_dir_accessible` 改返回错误；把 VIP ticker、两个 `STARTED` 循环改成 `CoreTasks` 登记并可取消；`AppState::shutdown` 补齐 2.3 的未停止 manager/循环，并保证所有持有 `Arc<AppState>` 的后台任务先停。`main.rs` 最终只解析 CLI/env（可加 `--home`/`BAIDUPCS_HOME`，优先级：显式参数 > 环境变量 > cwd）→ `Core::bootstrap` → 可选 `run_http_server`。
5. **FFI 生命周期**：`init_core(CoreInitOptions)` 用进程级 `Mutex<Option<Arc<Core>>>` 做单飞并返回 typed error（如 `AlreadyInitialized`）；`shutdown_core` 取出并 `await Core::shutdown`，之后允许再次 init。前提是步骤 3/4 的全局状态清理完成。FRB 同步/异步入口需把 bootstrap 放到 Tokio runtime 上（不能直接调用 `#[tokio::main]`）。
6. **（可选、独立任务）旧安装数据导入**：Windows 上从旧 cwd 布局复制到 app home 时，先调用/复用 `persistence/backup.rs` 的备份语义再复制；`instance_id` 不要原样复制（否则两个实例可能共用同一网盘命名空间互相清理临时目录，`temp_cleanup.rs:53-57` 已说明此风险）；旧二进制无参数仍按旧布局启动，不主动迁移。

### 4.4 风险

1. **漏改写盘点会静默回落到 cwd**：16 处 `APP_CONFIG_PATH` 中最危险的是 `transfer/manager.rs:1646`（无 State）和 `handlers/config.rs:874` 这类边缘接口；`WebAuthState`、`UploadManager`、`AutoBackupManager` 仍各自保留路径字段。对策：上线前全仓 grep/CI 校验（只允许 paths.rs/legacy 包装/测试出现 `APP_CONFIG_PATH` 与 `"config/`），并代码审查 `AppConfig::save_to_file` 调用点；手工测试每个写配置端点后检查 home 下文件 mtime、cwd 下无新文件。
2. **相对/绝对与派生路径不一致**：`scan_cache.db`、`sync_state.db`、`share_sync` 旧路径由 `db_path.parent()` 派生，`encryption.json` 由 `config_path.parent()` 派生；如果只把 `db_path` 改成绝对而另一处仍传 `"config"`，会拆到两个目录。对策：只允许 `ResolvedPaths` 提供给构造器，禁止散落 `PathBuf::from(&cfg...)`；`DataPaths::bind` 一次性推导并单测覆盖。
3. **全局状态导致重复 init 失败/串扰**：tracing `.init()` 会 panic；`NOTIFIER` 旧 inspector 持有旧 AppState；`INSTANCE_ID`/`STARTED` 让第二 Core 用错路径/不启动循环；未登记任务使旧 Core 永不释放。优先级：tracing、VIP/循环任务登记、temp_cleanup 状态 > NOTIFIER 实例化。若阶段 1 暂不实例化 Notifier，必须在文档与 FFI 中明确"单 Core/进程"，并在 `Core::shutdown` 清空 inspector/config，禁止测试/桌面同进程多 Core。
4. **Windows 文件锁与句柄泄漏**：SQLite 连接池、WAL 文件、日志文件、`FileWatcher` 句柄若被旧任务持有，shutdown 后同目录无法删除/重命名，或第二次 init 的 DB 锁/迁移失败。必须等待/abort 所有任务并 drop manager（含 `Arc` 引用），测试中显式验证 home 可 `remove_dir_all`。
5. **cwd 与测试并行**：旧测试/旧入口依赖 cwd，新 `DataPaths` 去掉依赖后仅 legacy 测试读 cwd；Rust 单测进程内修改 cwd 会影响其他并行测试，建议 legacy 测试用串行锁或子进程执行，不把 `set_current_dir` 作为新代码路径。
6. **Android cwd 与存储模型**：不传 home 时相对路径会落到只读 `/` 而启动失败；必须由 FFI 强制传 home。外部路径（下载/备份/上传/浏览）不能直接使用，SAF 是独立适配工作；不要为了"可注入"把远端 `share_direct_download.temp_dir` 也改成本地路径。
7. **日志与可观测性**：`LogGuard` 生命周期必须由 `Core` 托管；重复 `init_logging` 当前 panic；Android 上控制台输出不等于 logcat，需要宿主日志桥。关闭 Core 后若后台任务仍调用 tracing，日志可能静默丢失（可接受但需测试）。
8. **路径类型与 Unicode**：`AppConfig` 的 load/save 以及 `AppState` 部分路径使用 `&str`；Windows 用户名可能含非 UTF-8 字符（较少见）或 Flutter 传来的路径含空格/中文。内部一律 `PathBuf`/`Path`，只在配置序列化/FFI 边界转换；测试覆盖含空格、中文和较长路径的 home。
9. **Docker 旧行为**：旧模式 `root=cwd` 时 Docker 默认下载目录仍是 `/app/downloads`（`is_docker` + cwd `/app`），Docker 挂载校验依赖 `is_docker`；不要在重构中把 `root` 默认改成可执行文件目录或 `config_dir`，否则会破坏已有部署数据位置。
10. **`save_to_file` 的目录存在性检查**：`AppConfig::load_or_default` 首次创建默认下载目录并写盘（`config/mod.rs:1554-1581`），`save_to_file` 要求下载目录存在且可写；Android/显式 home 下默认目录必须提前创建或由 `CoreInitOptions` 创建；不要用配置加载失败回退默认（现有安全设计：损坏配置拒绝启动，`config/mod.rs:1517-1551`）。

### 4.5 测试建议

**单元测试（`DataPaths`）**
- `legacy_cwd_matches_constants`：`DataPaths::legacy_cwd()` 的 `config_dir/app_config/.../logs/temp/backup` 与旧字符串常量逐一相等；`resolve_configured("config/baidu-pcs.db")` = cwd 下旧路径。
- `explicit_home_resolves_everything_under_home`：绝对路径原样保留；相对 `wal`、`config/temp`、`db_path`、`config/autobackup_configs.json` 全部落在 home 下；`scan_cache_db/sync_state_db/subscriptions.json` 跟随最终 db 父目录。
- `home_with_spaces_and_unicode`、`absolute_overrides_are_preserved`、`root_and_config_dir_not_relative`。

**集成测试（临时 home，临时 cwd 指向另一个只读/空目录）**
- `bootstrap_explicit_home_never_touches_cwd`：在 temp cwd 中启动（不实际切 cwd 可用子进程或仅断言无文件生成），完成后 cwd 无 `config/`、`wal/`、`logs/`、`downloads/`、无 `.write_test` 残留；home 下出现预期文件/目录与日志。
- `legacy_bootstrap_layout_regression`：无 home 在临时 cwd 启动，断言旧布局逐一存在（`config/app.toml`、`config/baidu-pcs.db`、`wal`、`logs`、`downloads`），行为与当前一致。
- `all_config_save_endpoints_write_home`：逐个覆盖 `reset_to_recommended/update_config/update_recent_dir/set_default_download_dir/set_default_download_account/get_transfer_config/update_transfer_config/update_notification_config/clear_default_download_account/update_trigger_config/update_multi_account_budget/update_vip_recommended` 及转存保存点；断言 home 下 `app.toml` 更新、cwd 无新文件（至少对无 State 的 `transfer/manager.rs` 路径做单测）。
- `seed_legacy_config_with_absolute_and_relative_paths`：复制旧配置/账号/DB 到 home，验证 `accounts.json` 迁移、`pre_migration_*` 备份仍落在 `paths.config_dir/backups`、历史库/加密密钥/分享订阅可从新路径读取；相对设置被 home 重定位而绝对设置不变。
- `shutdown_releases_resources_and_reinit_with_new_home`：同一 Tokio runtime 内 bootstrap home A → shutdown → home A 目录可删除/重命名；再 bootstrap home B 成功且日志/DB/实例 ID 属于 B；连续两次 shutdown 不 panic；并发两次 init 只有一个成功/返回同一句柄。
- `no_background_task_holds_old_state`：shutdown 后等待一个 ticker 周期，确认无新增日志/文件/网络请求，旧 `Arc<AppState>` 无残留强引用（可在 Core 内暴露调试计数或使用 `Weak` 断言）。
- 兼容性回归：现有 `cargo test` 全绿；Docker 环境（`is_docker`）下临时 cwd 旧布局回归一次。
- Windows 专项：home 含空格/中文（如 `%TEMP%\百度 PCS 数据`），启动后 SQLite/日志文件可被释放（`remove_dir_all` 成功）；从不同 cwd 启动指向同一 home 数据一致；`open-folder` 能力/命令构造单测保持通过。
- Android/FFI 专项（CI/真机）：用只读 cwd 模拟 `/` 运行 bootstrap(home=app files dir)，确认不创建默认目录到 cwd；外部下载目录由 mock 参数注入；`open-folder` 在 Android 返回不支持；文件监听不可用时自动走轮询；`init_core`/`shutdown_core` 重复调用与 Dart 侧重建订阅。日志初始化在子进程测试（避免污染测试进程全局 subscriber）。
- 静态校验：CI 脚本 grep `backend/src` 中 `APP_CONFIG_PATH`、`"config/"`、`"config/temp"`、`PathBuf::from("config")`、`Path::new("config")`、`Path::new(".")` 仅允许出现在 `config/paths.rs`、明确标记的 legacy 包装与测试；否则失败。
