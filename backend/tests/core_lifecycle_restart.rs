//! Core 重复生命周期集成测试：同一进程内
//! `Core::start(home A) → shutdown → Core::start(home B) → shutdown`。
//!
//! 锁定以下契约：
//! - 关闭后状态 `ready=false`、全部用例被 `ensure_running` 拒绝、重复 shutdown 幂等；
//! - `ACTIVE` 单实例守卫：启动失败会释放守卫；未关闭时第二个 `Core::start` → Conflict；
//! - 重新启动后数据根目录（`CoreStatus.home_dir` / 进程 cwd / 配置文件位置）确实切到新的 home；
//! - 启动中途失败（已切换 cwd 之后）与 `shutdown` 后恢复启动前的工作目录，重复 shutdown 幂等；
//! - 事件总线每个 Core 实例独立：旧订阅者不会收到新实例的事件，新实例 seq 从自己的起点递增；
//! - 分享直下实例命名空间 `transfer::temp_cleanup::own_namespace()` 跟随新 home 的
//!   `config/instance_id` 重新初始化（不再被首次 `OnceLock` 卡住）；
//! - 旧 AppState 不被全局通知器 inspector / VIP ticker / 周期循环保活（Weak 归零）。
//!
//! 注意：`Core::start` 目前仍通过进程级 `set_current_dir` 注入 home，且进程内只允许
//! 一个活跃 Core；因此本文件只保留一个生命周期测试函数，不与其他测试并行，
//! 也不启动 HTTP 服务。后续 DataPaths 重构会去掉 cwd 依赖，届时可拆成多个独立测试。

use baidu_netdisk_rust::config::LogConfig;
use baidu_netdisk_rust::core::downloads::CreateDownloadRequest;
use baidu_netdisk_rust::core::files::FileListRequest;
use baidu_netdisk_rust::core::{Core, CoreErrorCode, CoreInitOptions};
use baidu_netdisk_rust::logging;
use baidu_netdisk_rust::server::events::{AccountEvent, TaskEvent};
use baidu_netdisk_rust::transfer::temp_cleanup;
use std::path::Path;
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::broadcast::error::TryRecvError;

const INSTANCE_ID_A: &str = "a1a1a1a1a1a1";
const INSTANCE_ID_B: &str = "b2b2b2b2b2b2";

fn file_list_req() -> FileListRequest {
    FileListRequest {
        dir: "/".into(),
        page: 1,
        page_size: 50,
        order: "name".into(),
        desc: false,
        uid: None,
    }
}

fn create_download_req() -> CreateDownloadRequest {
    CreateDownloadRequest {
        fs_id: 1,
        remote_path: "/remote/a.txt".to_string(),
        filename: "a.txt".to_string(),
        total_size: 3,
        conflict_strategy: None,
        uid: None,
    }
}

/// 空数据目录下的基本读取契约：
/// - 账号 / 下载 / 上传列表可读且为空；
/// - 文件列表与创建下载在未登录时返回 `NotAuthenticated`（保持既有错误分类）；
/// - 状态 ready、home_dir / 当前目录 / 配置文件都在 `home` 下。
async fn assert_ready_in_home(core: &Core, home: &Path) {
    let expected_home = home.canonicalize().expect("规范化数据目录");
    let label = expected_home.display().to_string();

    let status = core.status().await.expect("读取状态");
    assert!(status.ready, "[{label}] 启动后 ready 应为 true");
    assert_eq!(status.version, env!("CARGO_PKG_VERSION"));
    assert_eq!(status.active_uid, None);
    assert!(!status.readonly);
    assert_eq!(
        status.home_dir.as_deref(),
        Some(expected_home.to_string_lossy().as_ref()),
        "[{label}] CoreStatus.home_dir 应指向本次启动的数据目录"
    );

    // home_dir 过渡实现通过切换 cwd 生效：cwd 必须真的切到本次 home。
    let cwd = std::env::current_dir().expect("读取当前工作目录");
    assert_eq!(cwd, expected_home, "[{label}] 启动后进程 cwd 应切到本次 home");
    assert!(
        expected_home.join("config").is_dir(),
        "[{label}] config 目录应在本次 home 下创建"
    );
    assert!(
        expected_home.join("config/app.toml").is_file(),
        "[{label}] app.toml 应本次 home 下生成（而不是复用上一次的目录）"
    );

    // 账号 / 下载 / 上传列表：空账号下可正常读取。
    let list = core.list_accounts().await.expect("列出账号");
    assert!(list.accounts.is_empty(), "[{label}] 新 home 不应有账号");
    assert_eq!(list.active_uid, None);
    assert!(
        core.get_all_downloads(None)
            .await
            .expect("空下载列表应可读")
            .is_empty(),
        "[{label}] 新 home 不应有下载任务"
    );
    assert!(
        core.get_all_uploads(None)
            .await
            .expect("空上传列表应可读")
            .is_empty(),
        "[{label}] 新 home 不应有上传任务"
    );

    // 文件列表 / 创建下载：未登录 → NotAuthenticated（既有分类）。
    let err = core
        .get_file_list(file_list_req())
        .await
        .expect_err("未登录时文件列表应返回 NotAuthenticated");
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated, "[{label}] err={err:?}");
    assert_eq!(err.message, "未登录或客户端未初始化");

    let err = core
        .create_download(create_download_req())
        .await
        .expect_err("未登录时创建下载应返回 NotAuthenticated");
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated, "[{label}] err={err:?}");
    assert!(!err.message.is_empty());
}

/// 通过现有唯一事件发布入口发一条账号事件，并断言订阅者收到带序号的信封。
async fn publish_and_recv_account_event(
    core: &Core,
    rx: &mut tokio::sync::broadcast::Receiver<baidu_netdisk_rust::core::CoreEventEnvelope>,
    uid: u64,
) -> u64 {
    let before = core.latest_event_seq();
    core.state().ws_manager.send_if_subscribed(
        TaskEvent::Account(AccountEvent::Switched {
            new_active_uid: Some(uid),
        }),
        None,
    );
    let envelope = tokio::time::timeout(Duration::from_secs(2), rx.recv())
        .await
        .expect("等待事件超时")
        .expect("事件通道应打开");
    assert_eq!(
        envelope.seq,
        before + 1,
        "新发布事件的序号应紧接本实例的 latest_event_seq"
    );
    assert!(core.latest_event_seq() >= envelope.seq);
    match envelope.event {
        TaskEvent::Account(AccountEvent::Switched { new_active_uid }) => {
            assert_eq!(new_active_uid, Some(uid));
        }
        other => panic!("收到意外事件: {other:?}"),
    }
    envelope.seq
}

/// 关闭后：状态 ready=false、所有用例被拒（`Core 已关闭`）、重复 shutdown 幂等。
async fn assert_closed_and_rejecting(core: &Core, home: &Path) {
    let expected_home = home.canonicalize().expect("规范化数据目录");
    core.shutdown().await.expect("首次关闭成功");
    core.shutdown().await.expect("重复关闭应幂等成功");
    assert!(core.is_shutdown());

    let status = core.status().await.expect("关闭后读取状态快照");
    assert!(!status.ready, "关闭后 ready 应为 false");
    assert_eq!(
        status.home_dir.as_deref(),
        Some(expected_home.to_string_lossy().as_ref()),
        "关闭后状态仍应报告自己所属的 home"
    );

    for (name, err) in [
        ("list_accounts", core.list_accounts().await.err()),
        ("get_all_downloads", core.get_all_downloads(None).await.err()),
        ("get_all_uploads", core.get_all_uploads(None).await.err()),
        ("get_file_list", core.get_file_list(file_list_req()).await.err()),
        ("create_download", core.create_download(create_download_req()).await.err()),
    ] {
        let err = err.unwrap_or_else(|| panic!("关闭后 {name} 应被拒绝"));
        assert_eq!(err.code, CoreErrorCode::Internal, "{name}: err={err:?}");
        assert_eq!(err.message, "Core 已关闭", "{name}: err={err:?}");
    }
}

fn seed_instance_id(home: &Path, id: &str) {
    let config_dir = home.join("config");
    std::fs::create_dir_all(&config_dir).expect("创建 home/config");
    std::fs::write(config_dir.join("instance_id"), id).expect("写入预置 instance_id");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn core_can_restart_in_same_process_with_a_new_home() {
    let original_cwd = std::env::current_dir().expect("读取原始工作目录");
    let temp_root = tempfile::tempdir().expect("创建临时目录");
    let home_a = temp_root.path().join("pcs-home-a");
    let home_b = temp_root.path().join("pcs-home-b");
    seed_instance_id(&home_a, INSTANCE_ID_A);
    seed_instance_id(&home_b, INSTANCE_ID_B);

    // 1) 日志初始化必须幂等：宿主或重复初始化调用第二次不能 panic，日志仍可用。
    //    这里用仅控制台配置，避免在测试临时目录里创建日志文件句柄影响清理。
    let console_only_log = LogConfig {
        enabled: false,
        ..LogConfig::default()
    };
    let _log_guard_first = logging::init_logging(&console_only_log);
    let _log_guard_second = logging::init_logging(&console_only_log);
    tracing::info!("core_lifecycle_restart: 日志重复初始化已跳过");

    // 2) 启动失败必须释放 ACTIVE 守卫：home 指向一个普通文件 → 启动失败，下一次合法启动仍可成功。
    let not_a_dir = temp_root.path().join("not-a-directory");
    std::fs::write(&not_a_dir, b"file, not dir").expect("写入占位文件");
    let err = match Core::start(CoreInitOptions {
        home_dir: Some(not_a_dir.to_string_lossy().to_string()),
    })
    .await
    {
        Ok(_) => panic!("home 指向普通文件时 Core::start 应失败"),
        Err(err) => err,
    };
    assert!(
        matches!(err.code, CoreErrorCode::Internal | CoreErrorCode::InvalidArgument),
        "启动失败错误分类意外: {err:?}"
    );
    assert_eq!(
        std::env::current_dir().expect("读取当前工作目录"),
        original_cwd,
        "失败的启动不应改变 cwd"
    );

    // 2b) 切换 cwd 之后才失败（配置读取失败）：必须恢复启动前的工作目录。
    let broken_home = temp_root.path().join("pcs-home-broken");
    std::fs::create_dir_all(broken_home.join("config/app.toml"))
        .expect("创建会导致配置读取失败的 app.toml 目录");
    let broken_err = match Core::start(CoreInitOptions {
        home_dir: Some(broken_home.to_string_lossy().to_string()),
    })
    .await
    {
        Ok(_) => panic!("配置无法读取时 Core::start 应失败"),
        Err(err) => err,
    };
    assert_eq!(
        broken_err.code,
        CoreErrorCode::Internal,
        "启动中途失败分类意外: {broken_err:?}"
    );
    assert_eq!(
        std::env::current_dir().expect("读取当前工作目录"),
        original_cwd,
        "切换 cwd 后启动中途失败应恢复原工作目录"
    );

    // 3) 第一次启动：home A。
    let core_a = Core::start(CoreInitOptions {
        home_dir: Some(home_a.to_string_lossy().to_string()),
    })
    .await
    .expect("启动失败后应能重新 Core::start（ACTIVE 已释放）");
    assert_ready_in_home(&core_a, &home_a).await;
    assert_eq!(
        temp_cleanup::own_namespace().as_deref(),
        Some(format!("inst-{INSTANCE_ID_A}").as_str()),
        "首次启动应使用 home A 的 config/instance_id"
    );

    // 未关闭时第二个 Core::start 仍是 Conflict，且不能影响当前 Core 的状态 / cwd / 命名空间。
    match Core::start(CoreInitOptions {
        home_dir: Some(home_b.to_string_lossy().to_string()),
    })
    .await {
        Ok(_) => panic!("第一个 Core 未关闭时第二个 Core::start 应被拒绝"),
        Err(err) => assert_eq!(err.code, CoreErrorCode::Conflict, "err={err:?}"),
    }
    assert_ready_in_home(&core_a, &home_a).await;

    // 4) 订阅事件并记录 seq；保留旧订阅者用于验证重启后事件总线是实例独立的。
    let mut rx_a = core_a.subscribe_events();
    let status_a = core_a.status().await.expect("读取状态");
    assert_eq!(status_a.event_subscribers, 1, "新 Core 事件总线应只有当前订阅者");
    let seq_a = publish_and_recv_account_event(&core_a, &mut rx_a, 42).await;

    let weak_config_a = Arc::downgrade(&core_a.state().config);

    // 5) 关闭 A：状态 / 调用被拒 / 幂等。
    assert_closed_and_rejecting(&core_a, &home_a).await;
    assert!(
        temp_cleanup::own_namespace().is_none(),
        "关闭 Core A 后应清空临时目录实例命名空间，不能把 A 的状态带回下一个 Core"
    );
    assert!(!temp_cleanup::recovery_done(), "关闭后恢复完成标记应复位");
    assert_eq!(
        core_a.latest_event_seq(),
        seq_a,
        "关闭 Core 不应再发布事件"
    );
    assert_eq!(
        std::env::current_dir().expect("读取当前工作目录"),
        original_cwd,
        "关闭 Core A 后应恢复启动前的工作目录，而不是停留在旧 home"
    );

    // 关闭并释放句柄后，旧 AppState 不应再被 VIP ticker / 孤儿清理循环等后台任务保活。
    drop(core_a);
    tokio::time::sleep(Duration::from_millis(100)).await;
    assert!(
        weak_config_a.upgrade().is_none(),
        "关闭并 drop Core A 后，旧 AppState.config 仍被后台任务（VIP ticker / 周期循环）保活"
    );

    // 6) 第二次启动：home B（同一进程）。
    let core_b = Core::start(CoreInitOptions {
        home_dir: Some(home_b.to_string_lossy().to_string()),
    })
    .await
    .expect("Core::shutdown 后应能在同一进程再次 Core::start");
    assert_ready_in_home(&core_b, &home_b).await;

    // 分享直下命名空间必须来自 B 的 config/instance_id，而不是 A 的（OnceLock 回归）。
    assert_eq!(
        temp_cleanup::own_namespace().as_deref(),
        Some(format!("inst-{INSTANCE_ID_B}").as_str()),
        "第二次启动应使用 home B 的 config/instance_id 重新初始化命名空间"
    );

    // 事件总线：新实例独立 seq；旧订阅者收不到新实例发布的事件。
    let mut rx_b = core_b.subscribe_events();
    let status_b = core_b.status().await.expect("读取状态");
    assert_eq!(
        status_b.event_subscribers, 1,
        "新 Core 的事件总线不应沿用旧 Core 的订阅者"
    );
    let seq_b = publish_and_recv_account_event(&core_b, &mut rx_b, 7).await;
    assert_eq!(
        seq_b, 1,
        "新 Core 的事件总线应从序号 1 重新开始，而不是延续旧总线（旧总线末序号 {seq_a}）"
    );
    match rx_a.try_recv() {
        Err(TryRecvError::Empty) | Err(TryRecvError::Closed) => {}
        Ok(ev) => panic!("旧 Core 的订阅者不应收到新 Core 的事件: {ev:?}"),
        Err(other) => panic!("旧订阅者状态意外: {other:?}"),
    }

    let weak_config_b = Arc::downgrade(&core_b.state().config);
    let weak_download_managers_b = Arc::downgrade(&core_b.state().download_managers);
    let weak_folder_manager_b = Arc::downgrade(&core_b.state().folder_download_manager);

    // 7) 再次关闭 B，之后仍可释放全部旧状态、并可再次通过守卫检查。
    assert_closed_and_rejecting(&core_b, &home_b).await;
    match rx_a.try_recv() {
        Err(TryRecvError::Empty) | Err(TryRecvError::Closed) => {}
        Ok(ev) => panic!("关闭后旧订阅者不应再收到事件: {ev:?}"),
        Err(other) => panic!("旧订阅者状态意外: {other:?}"),
    }
    drop(rx_a);
    drop(rx_b);
    drop(core_b);
    tokio::time::sleep(Duration::from_millis(100)).await;

    assert!(
        weak_config_b.upgrade().is_none(),
        "关闭并 drop Core B 后，旧 AppState.config 仍被后台任务保活"
    );
    assert!(
        weak_download_managers_b.upgrade().is_none(),
        "关闭 Core 后通知器 inspector 仍持有旧 AppState 的 download_managers"
    );
    assert!(
        weak_folder_manager_b.upgrade().is_none(),
        "关闭并 drop Core B 后，FolderDownloadManager 仍被 pending-refill 循环等后台任务保活"
    );

    // 关闭 B 后 cwd 应再次回到启动前目录（此时 A 已关闭、B 也已关闭恢复，临时目录可直接清理，
    // Windows 不再因进程仍在旧 home 中而无法删除）。
    assert_eq!(
        std::env::current_dir().expect("读取当前工作目录"),
        original_cwd,
        "关闭 Core B 后应恢复启动前的工作目录"
    );
    drop(temp_root);
}
