//! 预算/配额域 Core 集成测试：在隔离的临时数据目录中验证
//! 4 个用例的读写往返、持久化、参数校验错误分类、账号合并校验与只读拦截。
//!
//! 与 `core_runtime.rs` / `core_config.rs` 相同：`Core::start` 通过切换进程工作目录
//! 注入数据目录，且进程内只允许一个 Core，因此本文件只保留一个测试函数，保持串行。

use baidu_netdisk_rust::auth::{AccountManager, Uid, UserAuth};
use baidu_netdisk_rust::config::{
    AppConfig, MachineBudget, MultiAccountBudgetConfig, MultiAccountVipRecommendedConfig,
    VipRecommendedEntry,
};
use baidu_netdisk_rust::core::budget::{
    AccountConfigPartial, AccountDownloadConfigPartial, AccountUploadConfigPartial,
};
use baidu_netdisk_rust::core::{Core, CoreErrorCode, CoreInitOptions};
use std::sync::atomic::Ordering;

fn sample_vip_recommended() -> MultiAccountVipRecommendedConfig {
    MultiAccountVipRecommendedConfig {
        normal: VipRecommendedEntry {
            threads: 2,
            chunk_size_mb: 4,
            max_concurrent_tasks: 1,
        },
        vip: VipRecommendedEntry {
            threads: 10,
            chunk_size_mb: 8,
            max_concurrent_tasks: 3,
        },
        svip: VipRecommendedEntry {
            threads: 15,
            chunk_size_mb: 16,
            max_concurrent_tasks: 5,
        },
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn budget_core_use_cases_roundtrip_persist_and_classify_errors() {
    let original_cwd = std::env::current_dir().expect("读取原始工作目录");
    let temp_root = tempfile::tempdir().expect("创建临时目录");
    let home = temp_root.path().join("pcs-home");

    let core = Core::start(CoreInitOptions {
        home_dir: Some(home.to_string_lossy().to_string()),
    })
    .await
    .expect("Core 应在空数据目录上成功启动");

    // ------------------------------------------------------------------
    // get_budget：初始快照形状
    // ------------------------------------------------------------------
    let initial = core.get_budget().await.expect("读取初始预算快照");
    assert!(initial.machine_budget_download > 0);
    assert!(initial.machine_budget_upload > 0);
    assert!(initial.per_account.is_empty(), "空账号目录没有配额条目");
    let value = serde_json::to_value(&initial).unwrap();
    assert!(value.get("machine_budget_download").is_some());
    assert!(value.get("machine_budget_upload").is_some());
    assert_eq!(value["per_account"], serde_json::json!([]));

    // ------------------------------------------------------------------
    // update_multi_account_budget：校验 + 落盘 + 快照
    // ------------------------------------------------------------------
    let mut bad = MultiAccountBudgetConfig::default();
    bad.weight_normal = 0;
    let err = core.update_multi_account_budget(bad).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "权重必须 > 0");

    let mut bad = MultiAccountBudgetConfig::default();
    bad.weight_vip = 0;
    let err = core.update_multi_account_budget(bad).await.unwrap_err();
    assert_eq!(err.message, "权重必须 > 0");

    let mut bad = MultiAccountBudgetConfig::default();
    bad.weight_svip = 0;
    let err = core.update_multi_account_budget(bad).await.unwrap_err();
    assert_eq!(err.message, "权重必须 > 0");

    // 校验失败不得改动已存配置
    assert_eq!(
        core.get_config().await.unwrap().multi_account_budget.weight_normal,
        MultiAccountBudgetConfig::default().weight_normal
    );

    let mut budget = MultiAccountBudgetConfig::default();
    budget.download_machine_budget = MachineBudget::Manual(64);
    budget.upload_machine_budget = MachineBudget::Manual(32);
    budget.weight_normal = 2;
    budget.weight_vip = 4;
    budget.weight_svip = 6;
    let snapshot = core
        .update_multi_account_budget(budget.clone())
        .await
        .expect("更新机器预算");
    assert_eq!(snapshot.machine_budget_download, 64);
    assert_eq!(snapshot.machine_budget_upload, 32);
    assert!(snapshot.per_account.is_empty());

    let config = core.get_config().await.unwrap();
    assert!(matches!(
        config.multi_account_budget.download_machine_budget,
        MachineBudget::Manual(64)
    ));
    assert!(matches!(
        config.multi_account_budget.upload_machine_budget,
        MachineBudget::Manual(32)
    ));
    assert_eq!(config.multi_account_budget.weight_normal, 2);
    assert_eq!(config.multi_account_budget.weight_vip, 4);
    assert_eq!(config.multi_account_budget.weight_svip, 6);

    // 持久化文件反映更新结果
    let persisted = AppConfig::load_from_file("config/app.toml")
        .await
        .expect("读取持久化配置");
    assert!(matches!(
        persisted.multi_account_budget.download_machine_budget,
        MachineBudget::Manual(64)
    ));
    assert_eq!(persisted.multi_account_budget.weight_svip, 6);

    // ------------------------------------------------------------------
    // update_vip_recommended：校验 + 落盘 + 快照
    // ------------------------------------------------------------------
    let mut bad = sample_vip_recommended();
    bad.normal.threads = 0;
    let err = core.update_vip_recommended(bad).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "VIP 推荐表 normal 项含 0 值");

    let mut bad = sample_vip_recommended();
    bad.vip.chunk_size_mb = 0;
    let err = core.update_vip_recommended(bad).await.unwrap_err();
    assert_eq!(err.message, "VIP 推荐表 vip 项含 0 值");

    let mut bad = sample_vip_recommended();
    bad.svip.max_concurrent_tasks = 0;
    let err = core.update_vip_recommended(bad).await.unwrap_err();
    assert_eq!(err.message, "VIP 推荐表 svip 项含 0 值");

    // 校验失败不得改动已存配置（仍为默认推荐表）
    assert_eq!(
        core.get_config()
            .await
            .unwrap()
            .multi_account_vip_recommended
            .normal
            .threads,
        MultiAccountVipRecommendedConfig::default().normal.threads
    );

    let vip = sample_vip_recommended();
    let snapshot = core
        .update_vip_recommended(vip.clone())
        .await
        .expect("更新 VIP 推荐表");
    assert_eq!(snapshot.machine_budget_download, 64);
    assert_eq!(snapshot.machine_budget_upload, 32);
    assert!(snapshot.per_account.is_empty());

    let config = core.get_config().await.unwrap();
    assert_eq!(config.multi_account_vip_recommended.normal.threads, 2);
    assert_eq!(config.multi_account_vip_recommended.vip.chunk_size_mb, 8);
    assert_eq!(
        config.multi_account_vip_recommended.svip.max_concurrent_tasks,
        5
    );
    let persisted = AppConfig::load_from_file("config/app.toml")
        .await
        .expect("读取持久化配置");
    assert_eq!(persisted.multi_account_vip_recommended.normal.threads, 2);
    assert_eq!(persisted.multi_account_vip_recommended.vip.threads, 10);
    assert_eq!(persisted.multi_account_vip_recommended.svip.threads, 15);

    // 广播 helper 在无 WS 连接时安全（预留给 FFI/后台 ticker 的两条路径）
    baidu_netdisk_rust::core::budget::broadcast_budget_recomputed(core.state()).await;
    baidu_netdisk_rust::core::budget::broadcast_usage_snapshot(core.state()).await;

    // ------------------------------------------------------------------
    // update_account_custom_config：不存在账号 → 404 语义
    // ------------------------------------------------------------------
    let err = core
        .update_account_custom_config(99999, AccountConfigPartial::default())
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotFound);
    assert_eq!(err.message, "账号不存在: uid=99999");

    // 播种一个账号（写入 accounts.json），默认 auto=true
    core.state()
        .account_manager
        .lock()
        .await
        .add_user(UserAuth::new(20001, "tester".to_string(), "bduss-test".to_string()))
        .await
        .expect("写入测试账号");

    // 部分更新 merge：只传 download.max_global_threads 与 upload.skip_hidden_files
    let partial = AccountConfigPartial {
        auto_apply_recommended: None,
        download: Some(AccountDownloadConfigPartial {
            max_global_threads: Some(5),
            chunk_size_mb: None,
            max_concurrent_tasks: None,
            max_retries: None,
        }),
        upload: Some(AccountUploadConfigPartial {
            max_global_threads: None,
            chunk_size_mb: None,
            max_concurrent_tasks: None,
            max_retries: None,
            skip_hidden_files: Some(true),
        }),
    };
    let snapshot = core
        .update_account_custom_config(20001, partial)
        .await
        .expect("更新账号自定义配置");
    assert!(snapshot.per_account.is_empty(), "未注册到调度器的 uid 不进快照");

    let updated = {
        let mgr = core.state().account_manager.lock().await;
        mgr.get_user(Uid::new(20001))
            .expect("账号存在")
            .custom_config
            .clone()
    };
    assert!(updated.auto_apply_recommended, "未传字段保留旧值");
    assert_eq!(updated.download.max_global_threads, 5);
    assert_eq!(updated.download.chunk_size_mb, 4);
    assert_eq!(updated.download.max_concurrent_tasks, 3);
    assert_eq!(updated.download.max_retries, 3);
    assert_eq!(updated.upload.max_global_threads, 1);
    assert_eq!(updated.upload.chunk_size_mb, 4);
    assert_eq!(updated.upload.max_concurrent_tasks, 3);
    assert_eq!(updated.upload.max_retries, 3);
    assert!(updated.upload.skip_hidden_files);

    // 持久化到 accounts.json 的内容一致
    let persisted_accounts = AccountManager::load("config/accounts.json")
        .await
        .expect("重新加载 accounts.json");
    let persisted_user = persisted_accounts
        .get_user(Uid::new(20001))
        .expect("持久化账号存在");
    assert_eq!(
        persisted_user.custom_config.download.max_global_threads,
        5
    );
    assert!(persisted_user.custom_config.upload.skip_hidden_files);
    assert!(persisted_user.custom_config.auto_apply_recommended);

    // 0 值硬校验：旧文案 + 不改动已存配置
    let err = core
        .update_account_custom_config(
            20001,
            AccountConfigPartial {
                download: Some(AccountDownloadConfigPartial {
                    max_concurrent_tasks: Some(0),
                    ..Default::default()
                }),
                ..Default::default()
            },
        )
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(
        err.message,
        "配置字段 download.max_concurrent_tasks 不能为 0（会导致调度阀门关闭）"
    );
    let err = core
        .update_account_custom_config(
            20001,
            AccountConfigPartial {
                upload: Some(AccountUploadConfigPartial {
                    chunk_size_mb: Some(0),
                    ..Default::default()
                }),
                ..Default::default()
            },
        )
        .await
        .unwrap_err();
    assert_eq!(
        err.message,
        "配置字段 upload.chunk_size_mb 不能为 0（会导致调度阀门关闭）"
    );
    assert_eq!(
        core.state()
            .account_manager
            .lock()
            .await
            .get_user(Uid::new(20001))
            .unwrap()
            .custom_config
            .download
            .max_concurrent_tasks,
        3,
        "校验失败不得改动已存配置"
    );

    // max_retries = 0 合法；关闭 auto 后仍按部分字段 merge
    let snapshot = core
        .update_account_custom_config(
            20001,
            AccountConfigPartial {
                auto_apply_recommended: Some(false),
                download: None,
                upload: Some(AccountUploadConfigPartial {
                    max_retries: Some(0),
                    ..Default::default()
                }),
            },
        )
        .await
        .expect("max_retries=0 与 auto 切换应成功");
    assert_eq!(snapshot.machine_budget_download, 64);
    let updated = {
        let mgr = core.state().account_manager.lock().await;
        mgr.get_user(Uid::new(20001))
            .unwrap()
            .custom_config
            .clone()
    };
    assert!(!updated.auto_apply_recommended);
    assert_eq!(updated.upload.max_retries, 0);
    assert_eq!(updated.download.max_global_threads, 5);
    assert_eq!(updated.upload.max_global_threads, 1);

    // auto=false 时更新 VIP 推荐表仍成功（该账号不参与 auto 热更新）
    let snapshot = core
        .update_vip_recommended(vip)
        .await
        .expect("再次更新 VIP 推荐表");
    assert_eq!(snapshot.machine_budget_upload, 32);

    // ------------------------------------------------------------------
    // 只读保护：写用例全部 ReadonlyMode，读用例仍可用
    // ------------------------------------------------------------------
    core.state().readonly_mode.store(true, Ordering::SeqCst);

    let err = core
        .update_multi_account_budget(budget)
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::ReadonlyMode);
    let err = core
        .update_vip_recommended(sample_vip_recommended())
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::ReadonlyMode);
    let err = core
        .update_account_custom_config(20001, AccountConfigPartial::default())
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::ReadonlyMode);

    assert!(core.get_budget().await.is_ok(), "只读期间读取快照仍可用");
    assert!(core.get_config().await.is_ok());
    core.state().readonly_mode.store(false, Ordering::SeqCst);

    // 只读解除后写用例恢复可用
    assert!(core
        .update_account_custom_config(
            20001,
            AccountConfigPartial {
                auto_apply_recommended: Some(true),
                ..Default::default()
            },
        )
        .await
        .is_ok());

    // ------------------------------------------------------------------
    // 关闭与清理
    // ------------------------------------------------------------------
    core.shutdown().await.expect("关闭 Core");
    let err = core.get_budget().await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::Internal, "关闭后用例应拒绝执行");

    std::env::set_current_dir(&original_cwd).expect("恢复原始工作目录");
    drop(temp_root);
}
