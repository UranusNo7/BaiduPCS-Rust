//! 配置域 Core 集成测试：在隔离的临时数据目录、空账号状态下验证
//! 14 个用例的读写往返、持久化、参数校验错误分类、转存未登录特例与只读拦截。
//!
//! 与 `core_runtime.rs` 相同：`Core::start` 通过切换进程工作目录注入数据目录，
//! 且进程内只允许一个 Core，因此本文件只保留一个测试函数，保持串行。

use baidu_netdisk_rust::common::{ProxyConfig, ProxyRuntimeStatus};
use baidu_netdisk_rust::config::{AppConfig, VipType};
use baidu_netdisk_rust::core::config::{
    NotificationTestRequest, SetDefaultDirRequest, SetDefaultDownloadAccountRequest,
    UpdateRecentDirRequest, UpdateTransferConfigRequest,
};
use baidu_netdisk_rust::core::{Core, CoreErrorCode, CoreInitOptions};
use baidu_netdisk_rust::notification::NotificationConfig;
use baidu_netdisk_rust::web_auth::AuthMode;
use serde_json::json;
use std::sync::atomic::Ordering;

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn config_core_use_cases_roundtrip_persist_and_classify_errors() {
    let original_cwd = std::env::current_dir().expect("读取原始工作目录");
    let temp_root = tempfile::tempdir().expect("创建临时目录");
    let home = temp_root.path().join("pcs-home");

    let core = Core::start(CoreInitOptions {
        home_dir: Some(home.to_string_lossy().to_string()),
    })
    .await
    .expect("Core 应在空数据目录上成功启动");

    // ------------------------------------------------------------------
    // get_config / get_recommended_config / reset_to_recommended
    // ------------------------------------------------------------------
    let initial = core.get_config().await.expect("读取初始配置");
    assert_eq!(
        initial.download.max_global_threads, 15,
        "默认使用 SVIP 配置"
    );

    let rec = core.get_recommended_config().await.expect("推荐配置");
    assert_eq!(rec.vip_type, 0, "无当前用户按普通用户 (0) 计算");
    assert_eq!(rec.vip_name, "普通用户");
    assert_eq!(rec.recommended.threads, 1);
    assert_eq!(rec.recommended.chunk_size, 4);
    assert_eq!(rec.recommended.max_tasks, 1);
    assert_eq!(rec.recommended.file_size_limit_gb, 4);
    assert_eq!(rec.warnings.len(), 1, "默认 15 线程超过普通用户推荐值");
    assert!(rec.warnings[0].contains("普通用户线程数超过推荐值"));

    let message = core.reset_to_recommended().await.expect("恢复推荐配置");
    assert_eq!(message, "已恢复为推荐配置");
    let config = core.get_config().await.expect("读取重置后配置");
    assert_eq!(config.download.max_global_threads, 1);
    assert_eq!(config.download.chunk_size_mb, 4);
    assert_eq!(config.download.max_concurrent_tasks, 1);
    assert!(
        config.download.validate_for_vip(VipType::Normal).is_ok(),
        "重置后应满足普通用户推荐值"
    );
    let rec = core
        .get_recommended_config()
        .await
        .expect("再次读取推荐配置");
    assert!(rec.warnings.is_empty());

    // 持久化文件反映重置结果
    let persisted = AppConfig::load_from_file("config/app.toml")
        .await
        .expect("读取持久化配置");
    assert_eq!(persisted.download.max_global_threads, 1);

    // ------------------------------------------------------------------
    // update_config：格式 / 必填下限 / 代理校验失败保持旧 400 文案
    // ------------------------------------------------------------------
    let err = core.update_config(json!({})).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert!(
        err.message.starts_with("配置格式不合法: "),
        "{}",
        err.message
    );

    let mut raw = serde_json::to_value(core.get_config().await.unwrap()).unwrap();
    raw["download"]["max_global_threads"] = json!(0);
    let err = core.update_config(raw).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "download.max_global_threads 必须大于 0");

    let mut raw = serde_json::to_value(core.get_config().await.unwrap()).unwrap();
    raw["upload"]["max_concurrent_tasks"] = json!(0);
    let err = core.update_config(raw).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "upload.max_concurrent_tasks 必须大于 0");

    let mut raw = serde_json::to_value(core.get_config().await.unwrap()).unwrap();
    raw["network"]["proxy"] = json!({"proxy_type": "http", "host": "", "port": 0});
    let err = core.update_config(raw).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "代理配置验证失败: 代理主机地址不能为空");

    let mut raw = serde_json::to_value(core.get_config().await.unwrap()).unwrap();
    raw["notification"] = json!({
        "enabled": true,
        "webhook": {"enabled": true, "url": "not-a-url"}
    });
    let err = core.update_config(raw).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert!(
        err.message.starts_with("消息通知配置校验失败: "),
        "{}",
        err.message
    );

    let mut raw = serde_json::to_value(core.get_config().await.unwrap()).unwrap();
    raw["share_sync"]["exclude_regex_preset_rules"] = json!(["("]);
    let err = core.update_config(raw).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert!(
        err.message.starts_with("分享同步排除规则校验失败: "),
        "{}",
        err.message
    );

    // 上述失败均不得改动当前配置
    let after_failures = core.get_config().await.unwrap();
    assert_eq!(after_failures.download.max_global_threads, 1);
    assert!(!after_failures.notification.webhook.enabled);

    // ------------------------------------------------------------------
    // update_notification_config + update_config 保留 notification / web_auth
    // ------------------------------------------------------------------
    let mut saved_notification = NotificationConfig::default();
    saved_notification.enabled = true;
    saved_notification.share_sync_file_list_limit = 7;
    let returned = core
        .update_notification_config(saved_notification.clone())
        .await
        .expect("更新通知配置");
    assert_eq!(returned, saved_notification);
    assert_eq!(
        core.get_notification_config().await.unwrap(),
        saved_notification
    );

    // 模拟服务端已开启 Web 认证；提交的旧/伪造 web_auth 必须被忽略
    {
        let mut stored = core.state().config.write().await;
        stored.web_auth.enabled = true;
        stored.web_auth.mode = AuthMode::Password;
    }
    let mut raw = serde_json::to_value(core.get_config().await.unwrap()).unwrap();
    raw["download"]["max_global_threads"] = json!(2);
    raw["web_auth"] = json!({"enabled": false, "mode": "none"});
    raw.as_object_mut().unwrap().remove("notification");
    let update_resp = core.update_config(raw).await.expect("更新配置成功");
    assert_eq!(update_resp.message, "配置已更新");
    assert!(update_resp.path_validation.valid);
    assert!(update_resp.path_validation.exists);
    assert!(update_resp.path_validation.is_writable);

    let updated = core.get_config().await.unwrap();
    assert_eq!(updated.download.max_global_threads, 2);
    assert_eq!(
        updated.notification, saved_notification,
        "旧客户端缺失 notification 段时应保留服务端值"
    );
    assert!(updated.web_auth.enabled, "web_auth 必须保持服务端值");
    assert_eq!(updated.web_auth.mode, AuthMode::Password);

    let persisted = AppConfig::load_from_file("config/app.toml")
        .await
        .expect("读取更新后的持久化配置");
    assert_eq!(persisted.download.max_global_threads, 2);
    assert_eq!(persisted.notification, saved_notification);
    assert!(persisted.web_auth.enabled);

    // ------------------------------------------------------------------
    // update_recent_dir
    // ------------------------------------------------------------------
    let err = core
        .update_recent_dir(UpdateRecentDirRequest {
            dir_type: "download".to_string(),
            path: "relative/path".to_string(),
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "路径必须是绝对路径");

    let recent_dl = temp_root.path().join("recent-dl");
    std::fs::create_dir_all(&recent_dl).unwrap();
    let err = core
        .update_recent_dir(UpdateRecentDirRequest {
            dir_type: "bogus".to_string(),
            path: recent_dl.to_string_lossy().to_string(),
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(
        err.message,
        "无效的目录类型: bogus，必须是 'download' 或 'upload'"
    );

    let message = core
        .update_recent_dir(UpdateRecentDirRequest {
            dir_type: "download".to_string(),
            path: recent_dl.to_string_lossy().to_string(),
        })
        .await
        .expect("更新下载最近目录");
    assert_eq!(message, "最近目录已更新");
    let recent_up = temp_root.path().join("recent-up");
    std::fs::create_dir_all(&recent_up).unwrap();
    core.update_recent_dir(UpdateRecentDirRequest {
        dir_type: "upload".to_string(),
        path: recent_up.to_string_lossy().to_string(),
    })
    .await
    .expect("更新上传最近目录");
    let config = core.get_config().await.unwrap();
    assert_eq!(
        config.download.recent_directory.as_deref(),
        Some(recent_dl.as_path())
    );
    assert_eq!(
        config.upload.recent_directory.as_deref(),
        Some(recent_up.as_path())
    );

    // ------------------------------------------------------------------
    // set_default_download_dir / set_default_download_account
    // ------------------------------------------------------------------
    let missing_dir = temp_root.path().join("missing-download-dir");
    let err = core
        .set_default_download_dir(SetDefaultDirRequest {
            path: missing_dir.to_string_lossy().to_string(),
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(
        err.message,
        format!("目录不存在: {}", missing_dir.display())
    );

    let new_download_dir = temp_root.path().join("default-downloads");
    std::fs::create_dir_all(&new_download_dir).unwrap();
    let message = core
        .set_default_download_dir(SetDefaultDirRequest {
            path: new_download_dir.to_string_lossy().to_string(),
        })
        .await
        .expect("设置默认下载目录");
    assert_eq!(message, "默认下载目录已设置");
    let config = core.get_config().await.unwrap();
    assert_eq!(config.download.download_dir, new_download_dir);
    assert_eq!(
        config.download.default_directory.as_deref(),
        Some(new_download_dir.as_path())
    );

    let err = core
        .set_default_download_account(SetDefaultDownloadAccountRequest { uid: Some(424242) })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "账号不存在或已移除: UID 424242");
    let message = core
        .set_default_download_account(SetDefaultDownloadAccountRequest { uid: None })
        .await
        .expect("取消默认下载账号");
    assert_eq!(message, "默认下载账号已设置");
    assert_eq!(
        core.get_config()
            .await
            .unwrap()
            .download
            .default_download_account_uid,
        None
    );

    // ------------------------------------------------------------------
    // get_transfer_config / update_transfer_config
    // ------------------------------------------------------------------
    let transfer = core.get_transfer_config().await.expect("读取转存配置");
    assert_eq!(transfer.default_behavior, "transfer_only");
    assert_eq!(transfer.recent_save_fs_id, None);
    assert_eq!(transfer.recent_save_path, None);

    let err = core
        .update_transfer_config(UpdateTransferConfigRequest {
            default_behavior: Some("invalid".to_string()),
            recent_save_fs_id: None,
            recent_save_path: None,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(
        err.message,
        "无效的默认行为: invalid，必须是 'transfer_only' 或 'transfer_and_download'"
    );

    let message = core
        .update_transfer_config(UpdateTransferConfigRequest {
            default_behavior: Some("transfer_and_download".to_string()),
            recent_save_fs_id: Some(42),
            // 根目录走旧接口的短路分支，不需要登录客户端
            recent_save_path: Some("/".to_string()),
        })
        .await
        .expect("更新转存配置");
    assert_eq!(message, "转存配置已更新");
    let transfer = core.get_transfer_config().await.expect("读取转存配置");
    assert_eq!(transfer.default_behavior, "transfer_and_download");
    assert_eq!(transfer.recent_save_fs_id, Some(42));
    assert_eq!(transfer.recent_save_path.as_deref(), Some("/"));

    // 非空最近目录 + 无活跃账号客户端 → NotAuthenticated（HTTP 适配器映射为 200/code=401）
    core.update_transfer_config(UpdateTransferConfigRequest {
        default_behavior: None,
        recent_save_fs_id: None,
        recent_save_path: Some("/saved".to_string()),
    })
    .await
    .expect("更新转存最近目录");
    let err = core.get_transfer_config().await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated);
    assert_eq!(err.message, "未登录或客户端未初始化");

    // ------------------------------------------------------------------
    // get_proxy_status / test_proxy_connection / test_notification
    // ------------------------------------------------------------------
    let proxy_status = core.get_proxy_status().await.expect("读取代理状态");
    assert_eq!(proxy_status.status, ProxyRuntimeStatus::NoProxy);
    assert_eq!(proxy_status.flap_count, 0);

    let err = core
        .test_proxy_connection(ProxyConfig::default())
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "代理类型不能为 none");

    let err = core
        .test_notification(NotificationTestRequest { config: None })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "请至少启用一个通知渠道（Webhook 或 Gotify）");

    let mut draft = NotificationConfig::default();
    draft.webhook.enabled = true;
    draft.webhook.url = "bad-url".to_string();
    let err = core
        .test_notification(NotificationTestRequest {
            config: Some(draft),
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert!(
        err.message.starts_with("消息通知配置校验失败: "),
        "{}",
        err.message
    );

    // ------------------------------------------------------------------
    // 只读保护：写用例全部 ReadonlyMode，读用例仍可用
    // ------------------------------------------------------------------
    core.state().readonly_mode.store(true, Ordering::SeqCst);
    let err = core.update_config(json!({})).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::ReadonlyMode);
    let err = core.reset_to_recommended().await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::ReadonlyMode);
    let err = core
        .update_recent_dir(UpdateRecentDirRequest {
            dir_type: "download".to_string(),
            path: recent_dl.to_string_lossy().to_string(),
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::ReadonlyMode);
    let err = core
        .set_default_download_dir(SetDefaultDirRequest {
            path: new_download_dir.to_string_lossy().to_string(),
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::ReadonlyMode);
    let err = core
        .set_default_download_account(SetDefaultDownloadAccountRequest { uid: None })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::ReadonlyMode);
    let err = core
        .update_transfer_config(UpdateTransferConfigRequest {
            default_behavior: None,
            recent_save_fs_id: None,
            recent_save_path: None,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::ReadonlyMode);
    let err = core
        .update_notification_config(NotificationConfig::default())
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::ReadonlyMode);

    assert!(core.get_config().await.is_ok());
    assert!(core.get_recommended_config().await.is_ok());
    assert_eq!(
        core.get_notification_config().await.unwrap(),
        saved_notification
    );
    core.state().readonly_mode.store(false, Ordering::SeqCst);

    // 只读解除后写用例恢复可用
    assert!(core
        .update_recent_dir(UpdateRecentDirRequest {
            dir_type: "download".to_string(),
            path: recent_dl.to_string_lossy().to_string(),
        })
        .await
        .is_ok());

    // ------------------------------------------------------------------
    // 关闭与清理
    // ------------------------------------------------------------------
    core.shutdown().await.expect("关闭 Core");
    let err = core.get_config().await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::Internal, "关闭后用例应拒绝执行");

    std::env::set_current_dir(&original_cwd).expect("恢复原始工作目录");
    drop(temp_root);
}
