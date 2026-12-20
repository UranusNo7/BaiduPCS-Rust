//! Core 运行时集成测试：在隔离的临时数据目录中验证启动、状态、事件总线、账号用例与幂等关闭。
//!
//! 注意：本文件只包含一个测试函数。`Core::start` 当前通过切换进程工作目录注入数据目录
//! （见 `core/runtime.rs` 模块文档），多个测试并行会互相干扰，因此保持单测试串行。

use baidu_netdisk_rust::core::{Core, CoreErrorCode, CoreInitOptions};
use baidu_netdisk_rust::server::events::{AccountEvent, TaskEvent};

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn core_lifecycle_and_account_event_bus() {
    let original_cwd = std::env::current_dir().expect("读取原始工作目录");
    let temp_root = tempfile::tempdir().expect("创建临时目录");
    let home = temp_root.path().join("pcs-home");

    let core = Core::start(CoreInitOptions {
        home_dir: Some(home.to_string_lossy().to_string()),
    })
    .await
    .expect("Core 应在空数据目录上成功启动");

    // 数据目录被创建并成为实际工作目录
    assert!(home.is_dir(), "数据目录应自动创建");
    let cwd_after_start = std::env::current_dir().expect("读取切换后的工作目录");
    let expected_home = home.canonicalize().expect("规范化数据目录");
    assert_eq!(cwd_after_start, expected_home);
    assert!(expected_home.join("config").is_dir(), "config 目录应在数据目录下创建");

    // 状态快照
    let status = core.status().await.expect("读取状态");
    assert!(status.ready, "启动后 ready 应为 true");
    assert_eq!(status.version, env!("CARGO_PKG_VERSION"));
    assert_eq!(status.active_uid, None);
    assert!(!status.readonly);
    assert_eq!(
        status.home_dir.as_deref(),
        Some(expected_home.to_string_lossy().as_ref())
    );

    // 同一进程不允许重复启动
    match Core::start(CoreInitOptions::default()).await {
        Ok(_) => panic!("重复启动应被拒绝"),
        Err(err) => assert_eq!(err.code, CoreErrorCode::Conflict),
    }

    // 账号用例：空数据目录 → 无账号、无活跃 UID
    let list = core.list_accounts().await.expect("列出账号");
    assert!(list.accounts.is_empty());
    assert_eq!(list.active_uid, None);

    // 事件总线：通过现有唯一事件发布入口发送账号切换事件，FFI 订阅者应收到带序号的信封
    let mut rx = core.subscribe_events();
    core.state().ws_manager.send_if_subscribed(
        TaskEvent::Account(AccountEvent::Switched {
            new_active_uid: Some(42),
        }),
        None,
    );
    let envelope = tokio::time::timeout(std::time::Duration::from_secs(2), rx.recv())
        .await
        .expect("等待事件超时")
        .expect("事件通道应打开");
    assert!(envelope.seq >= 1);
    match envelope.event {
        TaskEvent::Account(AccountEvent::Switched { new_active_uid }) => {
            assert_eq!(new_active_uid, Some(42));
        }
        other => panic!("收到意外事件: {other:?}"),
    }
    assert!(core.latest_event_seq() >= envelope.seq);

    // 幂等关闭
    core.shutdown().await.expect("首次关闭成功");
    core.shutdown().await.expect("重复关闭应幂等成功");
    assert!(core.is_shutdown());
    assert!(!core.status().await.expect("关闭后读取状态").ready);

    // 关闭后用例拒绝执行
    match core.list_accounts().await {
        Ok(_) => panic!("关闭后 list_accounts 应失败"),
        Err(err) => assert_eq!(err.code, CoreErrorCode::Internal),
    }

    // 恢复工作目录后再清理临时目录（Windows 不允许删除仍在使用的当前目录）
    std::env::set_current_dir(&original_cwd).expect("恢复原始工作目录");
    drop(temp_root);
}
