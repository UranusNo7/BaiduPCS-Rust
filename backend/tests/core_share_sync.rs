//! 分享同步域 Core 用例集成测试（单测试串行，避免进程工作目录切换互相干扰）。
//!
//! 不访问真实百度网络：在临时数据目录上启动 Core（会初始化真实的 ShareSyncManager），
//! 向 client_pool 注入一个仅用于通过账号在线校验的测试 NetdiskClient，覆盖：
//! - 纯用例：cron 预览（数量钳制/非法表达式）、排除规则能力与校验/试匹配；
//! - preview_tree 的入参校验与显式 owner / 无活跃账号的错误措辞、无效分享链接错误；
//! - 订阅 CRUD / 列表过滤 / patch 更新 / 新引入目标账号校验 / 启停 / 恢复；
//! - trigger / cancel-scan 的错误分类（400 / 409）与文案；
//! - runs / run items / subtasks / latest snapshot 的空状态与 404 文案；
//! - 删除后 404；manager 未初始化时的 400 文案；Core 关闭后的 `ensure_running` 拒绝。

use baidu_netdisk_rust::auth::{Uid, UserAuth};
use baidu_netdisk_rust::core::share_sync::{
    CancelScanRequest, CreateShareSubscriptionRequest, CronPreviewRequest, ListQuery,
    PreviewTreeRequest, RunItemsQuery, RunsQuery, UpdateShareSubscriptionRequest,
    ValidateExcludeRulesRequest,
};
use baidu_netdisk_rust::core::{Core, CoreErrorCode, CoreInitOptions};
use baidu_netdisk_rust::netdisk::NetdiskClient;
use baidu_netdisk_rust::share_sync::{NetdiskTarget, SyncTarget};
use serde_json::json;
use std::sync::Arc;

fn netdisk_target(account_uid: Option<u64>) -> SyncTarget {
    SyncTarget::Netdisk(NetdiskTarget {
        remote_path: "/sync-target".to_string(),
        save_fs_id: 0,
        conflict_strategy: None,
        account_uid,
    })
}

fn create_req(uid: Option<u64>, targets: Vec<SyncTarget>) -> CreateShareSubscriptionRequest {
    CreateShareSubscriptionRequest {
        name: "测试订阅".to_string(),
        share_url: "https://pan.baidu.com/s/1abcde".to_string(),
        password: Some("ab12".to_string()),
        include_paths: vec!["/影视".to_string()],
        exclude_patterns: vec!["*.tmp".to_string()],
        exclude_regex_patterns: vec!["^/缓存/.*$".to_string()],
        include_patterns: Vec::new(),
        include_regex_patterns: Vec::new(),
        exclude_paths: Vec::new(),
        targets,
        conflict_strategy: None,
        delete_missing: None,
        poll_config: None,
        uid,
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn share_sync_core_use_cases_keep_legacy_contracts() {
    let original_cwd = std::env::current_dir().expect("读取原始工作目录");
    let temp_root = tempfile::tempdir().expect("创建临时目录");
    let home = temp_root.path().join("pcs-home");

    let core = Core::start(CoreInitOptions {
        home_dir: Some(home.to_string_lossy().to_string()),
    })
    .await
    .expect("Core 应在空数据目录上成功启动");

    // ------------------------------------------------------------------
    // 纯用例：cron 预览（无需登录）
    // ------------------------------------------------------------------
    let preview = core
        .preview_cron(CronPreviewRequest {
            expr: "*/10 * * * *".to_string(),
            count: None,
        })
        .expect("合法 cron 预览");
    assert!(preview.valid, "error={:?}", preview.error);
    assert!(preview.description.is_some());
    assert_eq!(preview.next_runs.len(), 5);
    assert_eq!(
        preview.next_runs[0].len(),
        "YYYY-MM-DD HH:MM".len(),
        "时间格式保持 YYYY-MM-DD HH:MM"
    );

    let dense = core
        .preview_cron(CronPreviewRequest {
            expr: "*/5 * * * *".to_string(),
            count: Some(999),
        })
        .unwrap();
    assert!(!dense.valid);
    assert!(dense.description.is_some(), "触发过密仍返回描述");
    assert!(dense.error.as_deref().unwrap_or("").contains("过于频繁"));
    assert_eq!(dense.next_runs.len(), 10, "count 上限钳制到 10");

    let bad = core
        .preview_cron(CronPreviewRequest {
            expr: "1 2 3".to_string(),
            count: Some(0),
        })
        .unwrap();
    assert!(!bad.valid);
    assert!(bad.description.is_none());
    assert!(bad.error.is_some());
    assert!(bad.next_runs.is_empty());

    // ------------------------------------------------------------------
    // 纯用例：排除规则能力与校验/试匹配
    // ------------------------------------------------------------------
    let caps = core.exclude_rule_capabilities().unwrap();
    assert!(caps.supports_regex);
    assert_eq!(caps.regex_limits.max_rules, 64);
    assert_eq!(caps.regex_limits.max_rule_bytes, 1024);
    assert_eq!(caps.regex_limits.max_total_bytes, 32768);
    assert_eq!(caps.regex_limits.max_test_path_bytes, 4096);

    let valid = core
        .validate_exclude_rules(ValidateExcludeRulesRequest {
            exclude_patterns: vec!["*.tmp".to_string()],
            exclude_regex_patterns: vec!["^/股票/.*$".to_string()],
            test_path: Some("/股票/2026/a.bin".to_string()),
        })
        .unwrap();
    assert!(valid.valid);
    assert!(valid.errors.is_empty());
    assert_eq!(valid.excluded, Some(true));

    let glob_match = core
        .validate_exclude_rules(ValidateExcludeRulesRequest {
            exclude_patterns: vec!["*.tmp".to_string()],
            exclude_regex_patterns: vec![],
            test_path: Some("/a/b.tmp".to_string()),
        })
        .unwrap();
    assert_eq!(glob_match.excluded, Some(true));

    let no_path = core
        .validate_exclude_rules(ValidateExcludeRulesRequest {
            exclude_patterns: vec!["*.tmp".to_string()],
            exclude_regex_patterns: vec![],
            test_path: None,
        })
        .unwrap();
    assert!(no_path.valid);
    assert!(no_path.excluded.is_none());

    let invalid = core
        .validate_exclude_rules(ValidateExcludeRulesRequest {
            exclude_patterns: vec!["*.tmp".to_string()],
            exclude_regex_patterns: vec!["^/ok$".to_string(), "(".to_string()],
            test_path: Some("/a.tmp".to_string()),
        })
        .unwrap();
    assert!(!invalid.valid);
    assert!(invalid.excluded.is_none(), "非法规则不得执行试匹配");
    assert_eq!(invalid.errors.len(), 1);
    assert_eq!(invalid.errors[0].kind, "regex");
    assert_eq!(invalid.errors[0].index, Some(1));

    let err = core
        .validate_exclude_rules(ValidateExcludeRulesRequest {
            exclude_patterns: vec![],
            exclude_regex_patterns: vec![],
            test_path: Some(format!("/{}", "a".repeat(5000))),
        })
        .unwrap();
    assert!(!err.valid);
    assert_eq!(err.errors[0].kind, "path");

    // ------------------------------------------------------------------
    // preview_tree：入参校验 / 无活跃账号 / 显式 owner 不可用 / 无效链接
    // ------------------------------------------------------------------
    let err = core
        .preview_tree(PreviewTreeRequest {
            share_url: "   ".to_string(),
            password: None,
            owner_uid: None,
            depth: 2,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "share_url 不能为空");

    let err = core
        .preview_tree(PreviewTreeRequest {
            share_url: "https://pan.baidu.com/s/1abcde".to_string(),
            password: None,
            owner_uid: None,
            depth: 2,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "当前无已登录百度账号，请先登录后再预览目录树");

    let err = core
        .preview_tree(PreviewTreeRequest {
            share_url: "https://pan.baidu.com/s/1abcde".to_string(),
            password: None,
            owner_uid: Some(42),
            depth: 2,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert!(
        err.message.starts_with(
            "订阅所属账号 uid=42 不可用（未登录或登录已失效），请登录该账号后再预览目录树："
        ),
        "显式 owner 的错误措辞：{}",
        err.message
    );

    // 注入测试客户端：仅用于通过「账号在线」校验，不做任何网络请求。
    let client = Arc::new(
        NetdiskClient::new(UserAuth::new(
            100,
            "user_100".to_string(),
            "bduss_100".to_string(),
        ))
        .expect("创建测试 NetdiskClient"),
    );
    core.state()
        .client_pool
        .write()
        .await
        .add_client(Uid::new(100), client);

    // 无效分享链接在解析阶段失败（不发起网络请求）
    let err = core
        .preview_tree(PreviewTreeRequest {
            share_url: "not-a-share-link".to_string(),
            password: None,
            owner_uid: Some(100),
            depth: 2,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert!(
        err.message.starts_with("解析分享链接失败: "),
        "{}",
        err.message
    );

    // ------------------------------------------------------------------
    // 订阅 CRUD / 列表过滤 / patch / 新引入目标账号校验 / 启停 / 恢复
    // ------------------------------------------------------------------
    // Core 启动时会初始化 ShareSyncManager；空库列表应为空。
    assert!(core
        .list_subscriptions(ListQuery { uid: None })
        .await
        .unwrap()
        .is_empty());
    assert!(core
        .list_subscriptions(ListQuery { uid: Some(100) })
        .await
        .unwrap()
        .is_empty());

    // 创建：显式 owner uid=100（已在池中）
    let sub = core
        .create_subscription(create_req(Some(100), vec![netdisk_target(None)]))
        .await
        .expect("创建订阅");
    assert_eq!(sub.owner_uid, 100);
    assert_eq!(sub.name, "测试订阅");
    assert_eq!(sub.include_paths, vec!["/影视".to_string()]);
    assert_eq!(sub.exclude_patterns, vec!["*.tmp".to_string()]);
    assert_eq!(sub.exclude_regex_patterns, vec!["^/缓存/.*$".to_string()]);
    assert!(sub.enabled, "默认启用");
    assert_eq!(sub.targets, vec![netdisk_target(None)]);

    let all = core
        .list_subscriptions(ListQuery { uid: None })
        .await
        .unwrap();
    assert_eq!(all.len(), 1);
    assert_eq!(all[0].id, sub.id);
    let owned = core
        .list_subscriptions(ListQuery { uid: Some(100) })
        .await
        .unwrap();
    assert_eq!(owned.len(), 1);
    assert!(core
        .list_subscriptions(ListQuery { uid: Some(999) })
        .await
        .unwrap()
        .is_empty());

    let fetched = core.get_subscription(&sub.id).await.unwrap();
    assert_eq!(fetched.id, sub.id);

    // 创建：目标里新引入的显式账号未登录 → 400 旧文案
    let err = core
        .create_subscription(create_req(Some(100), vec![netdisk_target(Some(999))]))
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "同步目标指定的账号(uid=999)未登录或不存在");

    // 创建：owner 账号不在 client_pool → AccountUnavailable（HTTP 适配为 400 account_not_available）
    let err = core
        .create_subscription(create_req(Some(888), vec![netdisk_target(None)]))
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::AccountUnavailable);
    assert!(
        core.list_subscriptions(ListQuery { uid: None })
            .await
            .unwrap()
            .iter()
            .all(|s| s.id == sub.id),
        "校验失败不得落库"
    );

    // 更新：仅改 name（patch 合并，其他字段保留）
    let updated = core
        .update_subscription(
            &sub.id,
            UpdateShareSubscriptionRequest {
                name: Some("改名后".to_string()),
                ..UpdateShareSubscriptionRequest::default()
            },
        )
        .await
        .unwrap();
    assert_eq!(updated.name, "改名后");
    assert_eq!(updated.include_paths, sub.include_paths);
    assert_eq!(updated.targets, sub.targets);
    assert_eq!(updated.owner_uid, 100);

    // 更新：显式清空 password（Option<Option<String>> 的 Some(None)）
    let updated = core
        .update_subscription(
            &sub.id,
            UpdateShareSubscriptionRequest {
                password: Some(None),
                ..UpdateShareSubscriptionRequest::default()
            },
        )
        .await
        .unwrap();
    assert_eq!(updated.password, None);

    // 更新：引入未登录的目标账号 → 400 且不改变订阅
    let err = core
        .update_subscription(
            &sub.id,
            UpdateShareSubscriptionRequest {
                targets: Some(vec![netdisk_target(Some(999))]),
                ..UpdateShareSubscriptionRequest::default()
            },
        )
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "同步目标指定的账号(uid=999)未登录或不存在");
    assert_eq!(
        core.get_subscription(&sub.id).await.unwrap().targets,
        sub.targets
    );

    // 更新：新目标显式指向已在线的 uid=100 → 允许
    let with_explicit = core
        .update_subscription(
            &sub.id,
            UpdateShareSubscriptionRequest {
                targets: Some(vec![netdisk_target(Some(100))]),
                ..UpdateShareSubscriptionRequest::default()
            },
        )
        .await
        .unwrap();
    assert_eq!(with_explicit.targets, vec![netdisk_target(Some(100))]);

    // 启用/禁用
    let disabled = core.disable_subscription(&sub.id).await.unwrap();
    assert!(!disabled.enabled);
    assert!(
        !core.get_subscription(&sub.id).await.unwrap().enabled,
        "禁用状态应持久化到内存模型"
    );
    let enabled = core.enable_subscription(&sub.id).await.unwrap();
    assert!(enabled.enabled);
    assert!(core.get_subscription(&sub.id).await.unwrap().enabled);
    assert_eq!(
        serde_json::to_value(&enabled).unwrap(),
        json!({"enabled": true})
    );
    assert_eq!(
        serde_json::to_value(core.disable_subscription(&sub.id).await.unwrap()).unwrap(),
        json!({"enabled": false})
    );
    core.enable_subscription(&sub.id).await.unwrap();

    // 恢复（「更新链接后恢复」）：清除标记并返回旧形状；立即重试失败只降级记日志
    let resumed = core.resume_subscription(&sub.id).await.unwrap();
    assert_eq!(
        serde_json::to_value(&resumed).unwrap(),
        json!({"subscription_id": sub.id, "resumed": true})
    );

    // ------------------------------------------------------------------
    // trigger / cancel-scan 的错误分类与文案
    // ------------------------------------------------------------------
    // 测试环境无 TransferManager → 触发前置校验在访问网络前失败 → 400
    let err = core.trigger_subscription(&sub.id).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(
        err.message, "订阅所属账号(uid=100)的转存管理器未就绪",
        "trigger 前置校验失败文案"
    );

    let err = core
        .cancel_subscription_scan(&sub.id, CancelScanRequest { run_id: None })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::Conflict);
    assert_eq!(err.message, "缺少 run_id：无法确认要取消哪一轮扫描");

    let err = core
        .cancel_subscription_scan(
            &sub.id,
            CancelScanRequest {
                run_id: Some("   ".to_string()),
            },
        )
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::Conflict);
    assert_eq!(err.message, "缺少 run_id：无法确认要取消哪一轮扫描");

    let err = core
        .cancel_subscription_scan(
            &sub.id,
            CancelScanRequest {
                run_id: Some("run-not-there".to_string()),
            },
        )
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::Conflict);
    assert!(
        err.message.contains("当前没有正在进行的扫描"),
        "{}",
        err.message
    );

    // 不存在的订阅：所有 :id 路由统一 404「订阅不存在」
    for err in [
        core.get_subscription("missing-id").await.unwrap_err(),
        core.enable_subscription("missing-id").await.unwrap_err(),
        core.disable_subscription("missing-id").await.unwrap_err(),
        core.resume_subscription("missing-id").await.unwrap_err(),
        core.trigger_subscription("missing-id").await.unwrap_err(),
        core.cancel_subscription_scan(
            "missing-id",
            CancelScanRequest {
                run_id: Some("r".to_string()),
            },
        )
        .await
        .unwrap_err(),
        core.list_runs("missing-id", RunsQuery::default())
            .await
            .unwrap_err(),
        core.list_subtasks("missing-id").await.unwrap_err(),
        core.latest_snapshot("missing-id").await.unwrap_err(),
        core.delete_subscription("missing-id").await.unwrap_err(),
    ] {
        assert_eq!(err.code, CoreErrorCode::NotFound, "message={}", err.message);
        assert_eq!(err.message, "订阅不存在");
    }

    // ------------------------------------------------------------------
    // 运行历史 / 明细 / 子任务 / 最新快照
    // ------------------------------------------------------------------
    let runs = core
        .list_runs(
            &sub.id,
            RunsQuery {
                page: None,
                page_size: None,
            },
        )
        .await
        .unwrap();
    assert!(runs.is_empty(), "新订阅暂无运行记录");

    for err in [
        core.get_run("missing-run", RunItemsQuery::default())
            .await
            .unwrap_err(),
        core.list_run_items("missing-run", RunItemsQuery::default())
            .await
            .unwrap_err(),
    ] {
        assert_eq!(err.code, CoreErrorCode::NotFound);
        assert_eq!(err.message, "运行记录不存在");
    }

    let err = core.latest_snapshot(&sub.id).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotFound);
    assert_eq!(err.message, "该订阅暂无快照");

    let subtasks = core.list_subtasks(&sub.id).await.unwrap();
    assert!(subtasks.is_empty(), "无进行中子任务时应返回空列表");

    // 删除：返回旧形状 {"deleted": id}，随后查询 404
    let deleted = core.delete_subscription(&sub.id).await.unwrap();
    assert_eq!(
        serde_json::to_value(&deleted).unwrap(),
        json!({"deleted": sub.id})
    );
    let err = core.get_subscription(&sub.id).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotFound);
    assert_eq!(err.message, "订阅不存在");
    assert!(core
        .list_subscriptions(ListQuery { uid: None })
        .await
        .unwrap()
        .is_empty());

    // ------------------------------------------------------------------
    // manager 未初始化 → 400「ShareSyncManager 未初始化，请先登录并重试」
    // ------------------------------------------------------------------
    let saved_manager = core.state().share_sync_manager.write().await.take();
    assert!(saved_manager.is_some());
    for err in [
        core.list_subscriptions(ListQuery { uid: None })
            .await
            .unwrap_err(),
        core.get_subscription("any").await.unwrap_err(),
        core.list_runs("any", RunsQuery::default())
            .await
            .unwrap_err(),
        core.latest_snapshot("any").await.unwrap_err(),
    ] {
        assert_eq!(err.code, CoreErrorCode::InvalidArgument);
        assert_eq!(err.message, "ShareSyncManager 未初始化，请先登录并重试");
    }
    *core.state().share_sync_manager.write().await = saved_manager;

    // ------------------------------------------------------------------
    // 关闭后 Core 方法统一拒绝（ensure_running 守卫）→ Err(Internal)
    // ------------------------------------------------------------------
    core.shutdown().await.expect("关闭 Core");

    let closed = [
        core.list_subscriptions(ListQuery::default())
            .await
            .unwrap_err(),
        core.get_subscription("s").await.unwrap_err(),
        core.create_subscription(create_req(Some(100), vec![netdisk_target(None)]))
            .await
            .unwrap_err(),
        core.update_subscription("s", UpdateShareSubscriptionRequest::default())
            .await
            .unwrap_err(),
        core.delete_subscription("s").await.unwrap_err(),
        core.enable_subscription("s").await.unwrap_err(),
        core.disable_subscription("s").await.unwrap_err(),
        core.resume_subscription("s").await.unwrap_err(),
        core.trigger_subscription("s").await.unwrap_err(),
        core.cancel_subscription_scan("s", CancelScanRequest::default())
            .await
            .unwrap_err(),
        core.list_runs("s", RunsQuery::default()).await.unwrap_err(),
        core.get_run("r", RunItemsQuery::default())
            .await
            .unwrap_err(),
        core.list_run_items("r", RunItemsQuery::default())
            .await
            .unwrap_err(),
        core.list_subtasks("s").await.unwrap_err(),
        core.latest_snapshot("s").await.unwrap_err(),
        core.preview_tree(PreviewTreeRequest {
            share_url: "https://pan.baidu.com/s/1abcde".to_string(),
            password: None,
            owner_uid: None,
            depth: 2,
        })
        .await
        .unwrap_err(),
        core.preview_cron(CronPreviewRequest {
            expr: "* * * * *".to_string(),
            count: None,
        })
        .unwrap_err(),
        core.exclude_rule_capabilities().unwrap_err(),
        core.validate_exclude_rules(ValidateExcludeRulesRequest::default())
            .unwrap_err(),
    ];
    for err in closed {
        assert_eq!(err.code, CoreErrorCode::Internal);
        assert_eq!(err.message, "Core 已关闭");
    }

    // 恢复工作目录后再清理临时目录（Windows 不允许删除仍在使用的当前目录）
    std::env::set_current_dir(&original_cwd).expect("恢复原始工作目录");
    drop(temp_root);
}
