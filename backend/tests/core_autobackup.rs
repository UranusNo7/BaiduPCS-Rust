//! 自动备份域 Core 用例 + HTTP 适配器集成测试（单测试串行，避免进程工作目录切换互相干扰）。
//!
//! 在临时数据目录上启动真实 Core（空账号状态不会注册 AutoBackupManager），覆盖：
//! - 无管理器时全部 29 个 manager 依赖用例的 `Internal("自动备份管理器未初始化")`；
//! - 全局触发配置读写/落盘/校验顺序与文案（管理器缺失时仍可保存并忽略调度器刷新）；
//! - 注入真实 `AutoBackupManager` + 测试账号后：配置 CRUD、owner_uid 校验顺序、
//!   Sync+Watch warnings、启停、删除、同步状态重置/tombstone、任务/子任务查询错误分类；
//! - 加密密钥生成/导出/删除/导入/强制删除与状态映射（含算法 Debug 名称）；
//! - 状态/统计/清理、调试诊断接口、文件监听能力探测；
//! - 全部写用例的只读兜底（`ReadonlyMode`）与旧 API 错误映射；
//! - Core 关闭后全部 32 个门面方法的 `ensure_running` 拒绝；
//! - 关键 HTTP 适配器的状态码、信封字段、warnings 省略/出现、错误 body 形状。
//!
//! 不访问真实百度网络：注入的管理器不启动 event consumer / transfer listeners，不触发真实备份任务。

use std::path::PathBuf;
use std::sync::atomic::Ordering;
use std::sync::Arc;

use axum::extract::{Path as AxumPath, Query, State};
use axum::response::IntoResponse;
use axum::Json;
use baidu_netdisk_rust::auth::{Uid, UserAuth};
use baidu_netdisk_rust::autobackup::{
    AutoBackupManager, BackupDirection, CreateBackupConfigRequest, FilterConfig, PollConfig,
    UpdateBackupConfigRequest, WatchConfig,
};
use baidu_netdisk_rust::config::AppConfig;
use baidu_netdisk_rust::core::autobackup::{
    BackupTasksQuery, CleanupRecordsRequest, FileStateQuery, FileTasksQuery, GenerateKeyRequest,
    GenerateKeyResponse, GlobalTriggerConfigResponse, ImportKeyRequest,
    UpdateDownloadTriggerRequest, UpdateTriggerConfigRequest, UpdateUploadTriggerRequest,
};
use baidu_netdisk_rust::core::{Core, CoreErrorCode, CoreInitOptions};
use baidu_netdisk_rust::server::handlers;
use serde_json::{json, Value};

async fn json_body(resp: axum::response::Response) -> Value {
    let bytes = axum::body::to_bytes(resp.into_body(), 1024 * 1024)
        .await
        .expect("读取响应体");
    serde_json::from_slice(&bytes).expect("响应体应为 JSON")
}

async fn status_and_json_body(resp: axum::response::Response) -> (u16, Value) {
    let status = resp.status().as_u16();
    (status, json_body(resp).await)
}

fn empty_update() -> UpdateBackupConfigRequest {
    UpdateBackupConfigRequest {
        name: None,
        local_path: None,
        remote_path: None,
        watch_config: None,
        poll_config: None,
        filter_config: None,
        enabled: None,
        upload_conflict_strategy: None,
        download_conflict_strategy: None,
        sync_conflict_strategy: None,
        sync_init_mode: None,
    }
}

fn create_req(
    name: &str,
    local_path: &str,
    remote_path: &str,
    direction: BackupDirection,
    watch_enabled: bool,
    uid: Option<u64>,
) -> CreateBackupConfigRequest {
    CreateBackupConfigRequest {
        name: name.to_string(),
        local_path: local_path.to_string(),
        remote_path: remote_path.to_string(),
        direction,
        watch_config: WatchConfig {
            enabled: watch_enabled,
            debounce_ms: 3000,
        },
        poll_config: PollConfig {
            enabled: false,
            ..Default::default()
        },
        filter_config: FilterConfig::default(),
        encrypt_enabled: false,
        upload_conflict_strategy: None,
        download_conflict_strategy: None,
        sync_conflict_strategy: None,
        sync_init_mode: None,
        uid,
    }
}

fn reset_sync_state_warning(deleted: usize) -> String {
    format!(
        "同步状态已重置（清除 {} 条记录），下次同步将重新建立基线。建议等待下一次完整同步自动完成后再编辑本地文件，或手动触发一次同步。",
        deleted
    )
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn autobackup_core_use_cases_and_http_adapters_keep_legacy_contracts() {
    let original_cwd = std::env::current_dir().expect("读取原始工作目录");
    let temp_root = tempfile::tempdir().expect("创建临时目录");
    let home = temp_root.path().join("pcs-home");
    let sync_local = temp_root.path().join("local-sync");
    let upload_local = temp_root.path().join("local-upload");
    std::fs::create_dir_all(&sync_local).expect("创建同步本地目录");
    std::fs::create_dir_all(&upload_local).expect("创建上传本地目录");
    let sync_local_str = sync_local.to_string_lossy().to_string();
    let upload_local_str = upload_local.to_string_lossy().to_string();

    let core = Core::start(CoreInitOptions {
        home_dir: Some(home.to_string_lossy().to_string()),
    })
    .await
    .expect("Core 应在空数据目录上成功启动");
    let state = core.state().clone();

    macro_rules! assert_manager_missing {
        ($expr:expr, $name:literal) => {{
            let err = ($expr)
                .await
                .expect_err(concat!($name, " 在无管理器时应返回错误"));
            assert_eq!(err.code, CoreErrorCode::Internal, "{}: {err:?}", $name);
            assert_eq!(err.message, "自动备份管理器未初始化", "{}: {err:?}", $name);
        }};
    }

    // ==================================================================
    // 1. 无管理器：全部 29 个 manager 依赖用例 → Internal + 固定文案
    // ==================================================================
    assert_manager_missing!(core.list_backup_configs(), "list_backup_configs");
    assert_manager_missing!(core.get_backup_config("cfg"), "get_backup_config");
    assert_manager_missing!(
        core.create_backup_config(create_req(
            "n",
            &sync_local_str,
            "/backup",
            BackupDirection::Upload,
            false,
            None
        )),
        "create_backup_config"
    );
    assert_manager_missing!(
        core.update_backup_config("cfg", empty_update()),
        "update_backup_config"
    );
    assert_manager_missing!(core.enable_backup_config("cfg"), "enable_backup_config");
    assert_manager_missing!(core.disable_backup_config("cfg"), "disable_backup_config");
    assert_manager_missing!(core.delete_backup_config("cfg"), "delete_backup_config");
    assert_manager_missing!(core.trigger_backup("cfg"), "trigger_backup");
    assert_manager_missing!(core.get_backup_task("task"), "get_backup_task");
    assert_manager_missing!(
        core.list_backup_tasks("cfg", BackupTasksQuery::default()),
        "list_backup_tasks"
    );
    assert_manager_missing!(core.cancel_backup_task("task"), "cancel_backup_task");
    assert_manager_missing!(core.pause_backup_task("task"), "pause_backup_task");
    assert_manager_missing!(core.resume_backup_task("task"), "resume_backup_task");
    assert_manager_missing!(core.delete_backup_task("task"), "delete_backup_task");
    assert_manager_missing!(
        core.list_file_tasks("task", FileTasksQuery::default()),
        "list_file_tasks"
    );
    assert_manager_missing!(core.retry_file_task("task", "file"), "retry_file_task");
    assert_manager_missing!(core.get_encryption_status(), "get_encryption_status");
    assert_manager_missing!(
        core.generate_encryption_key(GenerateKeyRequest::default()),
        "generate_encryption_key"
    );
    assert_manager_missing!(
        core.import_encryption_key(ImportKeyRequest {
            key: "AAAA".to_string(),
            algorithm: None,
        }),
        "import_encryption_key"
    );
    assert_manager_missing!(core.export_encryption_key(), "export_encryption_key");
    assert_manager_missing!(core.delete_encryption_key(), "delete_encryption_key");
    assert_manager_missing!(
        core.force_delete_encryption_key(),
        "force_delete_encryption_key"
    );
    assert_manager_missing!(core.get_manager_status(), "get_manager_status");
    assert_manager_missing!(core.get_record_stats(), "get_record_stats");
    assert_manager_missing!(
        core.cleanup_records(CleanupRecordsRequest::default()),
        "cleanup_records"
    );
    assert_manager_missing!(core.reset_sync_state("cfg"), "reset_sync_state");
    assert_manager_missing!(core.list_tombstones("cfg"), "list_tombstones");
    assert_manager_missing!(
        core.get_file_state(FileStateQuery {
            path: "/a".to_string()
        }),
        "get_file_state"
    );
    assert_manager_missing!(core.get_health_check(), "get_health_check");

    // 无管理器时 HTTP 适配器渲染旧 500 形状（details 为 Core 文案）
    let resp = match handlers::autobackup::list_backup_configs(State(state.clone())).await {
        Ok(_) => panic!("无管理器时 list_backup_configs 应失败"),
        Err(err) => err.into_response(),
    };
    let (status, body) = status_and_json_body(resp).await;
    assert_eq!(status, 500);
    assert_eq!(
        body,
        json!({
            "code": 500,
            "message": "Internal server error",
            "details": "自动备份管理器未初始化"
        })
    );

    // get_watch_capability 不依赖管理器
    let cap = core
        .get_watch_capability()
        .await
        .expect("watch capability 不依赖管理器");
    let expected_platform = if cfg!(target_os = "windows") {
        "windows"
    } else if cfg!(target_os = "macos") {
        "macos"
    } else if cfg!(target_os = "linux") {
        "linux"
    } else {
        "unknown"
    };
    assert_eq!(cap.platform, expected_platform);
    let cap_json = serde_json::to_value(&cap).unwrap();
    for key in [
        "available",
        "platform",
        "backend",
        "reason",
        "suggestion",
        "warnings",
    ] {
        assert!(
            cap_json.get(key).is_some(),
            "缺少 watch capability 字段: {key}"
        );
    }
    assert!(cap_json["warnings"].is_array());
    if cfg!(target_os = "windows") {
        assert!(cap
            .warnings
            .iter()
            .any(|w| w == "Windows 文件监听可能不稳定，建议同时启用间隔轮询兜底"));
    }

    // ==================================================================
    // 2. 全局触发配置：默认值、部分更新、落盘、校验顺序、只读
    // ==================================================================
    let initial = core.get_trigger_config().await.expect("读取初始触发配置");
    assert!(initial.upload_trigger.watch_enabled);
    assert_eq!(initial.upload_trigger.watch_debounce_ms, 3000);
    assert_eq!(initial.download_trigger.poll_mode, "scheduled");
    assert_eq!(initial.download_trigger.poll_interval_minutes, 60);

    let update_req = UpdateTriggerConfigRequest {
        upload_trigger: Some(UpdateUploadTriggerRequest {
            watch_enabled: Some(false),
            watch_debounce_ms: Some(1500),
            watch_recursive: Some(false),
            fallback_interval_enabled: Some(false),
            fallback_interval_minutes: Some(15),
            fallback_scheduled_enabled: Some(false),
            fallback_scheduled_hour: Some(5),
            fallback_scheduled_minute: Some(6),
        }),
        download_trigger: Some(UpdateDownloadTriggerRequest {
            poll_mode: Some("interval".to_string()),
            poll_interval_minutes: Some(12),
            poll_scheduled_hour: Some(7),
            poll_scheduled_minute: Some(8),
        }),
    };
    let updated = core
        .update_trigger_config(update_req)
        .await
        .expect("更新触发配置应成功");
    assert!(!updated.upload_trigger.watch_enabled);
    assert_eq!(updated.upload_trigger.watch_debounce_ms, 1500);
    assert!(!updated.upload_trigger.watch_recursive);
    assert!(!updated.upload_trigger.fallback_interval_enabled);
    assert_eq!(updated.upload_trigger.fallback_interval_minutes, 15);
    assert!(!updated.upload_trigger.fallback_scheduled_enabled);
    assert_eq!(updated.upload_trigger.fallback_scheduled_hour, 5);
    assert_eq!(updated.upload_trigger.fallback_scheduled_minute, 6);
    assert_eq!(updated.download_trigger.poll_mode, "interval");
    assert_eq!(updated.download_trigger.poll_interval_minutes, 12);
    assert_eq!(updated.download_trigger.poll_scheduled_hour, 7);
    assert_eq!(updated.download_trigger.poll_scheduled_minute, 8);

    let persisted = AppConfig::load_from_file("config/app.toml")
        .await
        .expect("读取落盘配置");
    assert!(!persisted.autobackup.upload_trigger.watch_enabled);
    assert_eq!(persisted.autobackup.upload_trigger.watch_debounce_ms, 1500);
    assert_eq!(
        persisted.autobackup.upload_trigger.fallback_scheduled_hour,
        5
    );
    assert_eq!(persisted.autobackup.download_trigger.poll_mode, "interval");
    assert_eq!(
        persisted.autobackup.download_trigger.poll_interval_minutes,
        12
    );
    assert_eq!(
        core.get_trigger_config().await.unwrap(),
        updated,
        "内存配置应与响应/落盘一致"
    );

    // 校验失败：固定文案 + 不修改配置/落盘
    let invalid_cases = vec![
        (
            UpdateTriggerConfigRequest {
                upload_trigger: None,
                download_trigger: Some(UpdateDownloadTriggerRequest {
                    poll_mode: Some("cron".to_string()),
                    ..Default::default()
                }),
            },
            "无效的轮询模式，必须是 'interval' 或 'scheduled'",
        ),
        (
            UpdateTriggerConfigRequest {
                upload_trigger: None,
                download_trigger: Some(UpdateDownloadTriggerRequest {
                    poll_scheduled_hour: Some(24),
                    ..Default::default()
                }),
            },
            "小时必须在 0-23 之间",
        ),
        (
            UpdateTriggerConfigRequest {
                upload_trigger: None,
                download_trigger: Some(UpdateDownloadTriggerRequest {
                    poll_scheduled_minute: Some(60),
                    ..Default::default()
                }),
            },
            "分钟必须在 0-59 之间",
        ),
        (
            UpdateTriggerConfigRequest {
                upload_trigger: Some(UpdateUploadTriggerRequest {
                    fallback_scheduled_hour: Some(24),
                    ..Default::default()
                }),
                download_trigger: None,
            },
            "小时必须在 0-23 之间",
        ),
        (
            UpdateTriggerConfigRequest {
                upload_trigger: Some(UpdateUploadTriggerRequest {
                    fallback_scheduled_minute: Some(60),
                    ..Default::default()
                }),
                download_trigger: None,
            },
            "分钟必须在 0-59 之间",
        ),
    ];
    for (req, expected) in invalid_cases {
        let err = core.update_trigger_config(req).await.unwrap_err();
        assert_eq!(err.code, CoreErrorCode::InvalidArgument);
        assert_eq!(err.message, expected);
    }
    // 顺序：下载模式非法优先于上传小时非法
    let err = core
        .update_trigger_config(UpdateTriggerConfigRequest {
            upload_trigger: Some(UpdateUploadTriggerRequest {
                fallback_scheduled_hour: Some(99),
                ..Default::default()
            }),
            download_trigger: Some(UpdateDownloadTriggerRequest {
                poll_mode: Some("bad".to_string()),
                ..Default::default()
            }),
        })
        .await
        .unwrap_err();
    assert_eq!(
        err.message,
        "无效的轮询模式，必须是 'interval' 或 'scheduled'"
    );
    assert_eq!(
        core.get_trigger_config().await.unwrap(),
        updated,
        "校验失败不得修改内存配置"
    );
    let persisted = AppConfig::load_from_file("config/app.toml").await.unwrap();
    assert_eq!(
        persisted.autobackup.upload_trigger.fallback_scheduled_hour,
        5
    );
    assert_eq!(
        persisted.autobackup.download_trigger.poll_interval_minutes,
        12
    );

    // HTTP 适配器：成功信封（无 warnings 字段）/ 校验失败 400 body
    let resp = handlers::autobackup::get_trigger_config(State(state.clone()))
        .await
        .expect("get_trigger_config")
        .into_response();
    let (status, body) = status_and_json_body(resp).await;
    assert_eq!(status, 200);
    assert_eq!(
        body,
        json!({
            "success": true,
            "data": serde_json::to_value(&updated).unwrap(),
            "error": null
        })
    );
    assert!(body.get("warnings").is_none());

    let resp = match handlers::autobackup::update_trigger_config(
        State(state.clone()),
        Json(UpdateTriggerConfigRequest {
            upload_trigger: None,
            download_trigger: Some(UpdateDownloadTriggerRequest {
                poll_scheduled_hour: Some(24),
                ..Default::default()
            }),
        }),
    )
    .await
    {
        Ok(_) => panic!("非法更新应失败"),
        Err(err) => err.into_response(),
    };
    let (status, body) = status_and_json_body(resp).await;
    assert_eq!(status, 400);
    assert_eq!(
        body,
        json!({"code": 400, "message": "小时必须在 0-23 之间"})
    );

    // 通过适配器做一次合法更新（仅改防抖），确认响应/落盘
    let resp = handlers::autobackup::update_trigger_config(
        State(state.clone()),
        Json(UpdateTriggerConfigRequest {
            upload_trigger: Some(UpdateUploadTriggerRequest {
                watch_debounce_ms: Some(2500),
                ..Default::default()
            }),
            download_trigger: None,
        }),
    )
    .await
    .expect("合法更新应成功")
    .into_response();
    let (status, body) = status_and_json_body(resp).await;
    assert_eq!(status, 200);
    assert_eq!(body["success"], true);
    assert_eq!(body["error"], Value::Null);
    assert_eq!(body["data"]["upload_trigger"]["watch_debounce_ms"], 2500);
    assert_eq!(body["data"]["upload_trigger"]["watch_enabled"], false);
    assert!(body.get("warnings").is_none());
    let persisted = AppConfig::load_from_file("config/app.toml").await.unwrap();
    assert_eq!(persisted.autobackup.upload_trigger.watch_debounce_ms, 2500);
    let after_handler_update: GlobalTriggerConfigResponse =
        core.get_trigger_config().await.unwrap();
    assert_eq!(after_handler_update.upload_trigger.watch_debounce_ms, 2500);

    // ==================================================================
    // 3. 注入真实 AutoBackupManager + 测试账号：配置 CRUD / 校验 / warnings
    // ==================================================================
    let cfg_snapshot = state.config.read().await.clone();
    let manager = AutoBackupManager::new(
        PathBuf::from(&cfg_snapshot.autobackup.config_path),
        PathBuf::from(&cfg_snapshot.persistence.db_path),
        PathBuf::from(&cfg_snapshot.autobackup.temp_dir),
        Arc::clone(&state.backup_record_manager),
        Arc::clone(&state.snapshot_manager),
    )
    .await
    .expect("构造 AutoBackupManager");
    state
        .autobackup_managers
        .insert(Uid::new(1001), Arc::new(manager));

    // 3.1 owner 解析/校验（manager 已存在，state.active_uid 仍为 None）
    let err = core
        .create_backup_config(create_req(
            "无主任务",
            &upload_local_str,
            "/backup/no-owner",
            BackupDirection::Upload,
            false,
            None,
        ))
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(
        err.message,
        "无活跃账号且未显式传入 uid，无法创建备份配置（请先登录）"
    );
    let err = core
        .create_backup_config(create_req(
            "死账号任务",
            &upload_local_str,
            "/backup/dead-uid",
            BackupDirection::Upload,
            false,
            Some(999),
        ))
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(
        err.message,
        "账号 uid=999 不存在或已被删除，无法创建备份配置"
    );

    // 添加账号 1001（只写账号管理器；state.active_uid 保持 None，模拟显式 uid 场景）
    state
        .account_manager
        .lock()
        .await
        .add_user(UserAuth::new(
            1001,
            "tester".to_string(),
            "bduss".to_string(),
        ))
        .await
        .expect("添加测试账号");

    // 3.2 创建 Sync+Watch 配置：owner 注入 + warnings
    let outcome = core
        .create_backup_config(create_req(
            "同步配置",
            &sync_local_str,
            "/backup/sync",
            BackupDirection::Sync,
            true,
            Some(1001),
        ))
        .await
        .expect("创建 Sync 配置");
    assert_eq!(outcome.config.owner_uid, Some(1001));
    assert_eq!(outcome.config.name, "同步配置");
    assert_eq!(outcome.config.direction, BackupDirection::Sync);
    assert!(outcome.config.enabled);
    assert!(outcome.config.needs_full_sync);
    assert_eq!(outcome.warnings.len(), 1);
    assert!(outcome.warnings[0].contains("Watch 触发时使用隐式 LocalWins"));
    assert!(outcome.warnings[0].contains("NewerWins"));
    let sync_id = outcome.config.id.clone();
    assert!(!sync_id.is_empty());

    // 通过 HTTP 适配器创建 Upload 配置：无 warnings 字段，owner_uid 正确
    let resp = handlers::autobackup::create_backup_config(
        State(state.clone()),
        Json(create_req(
            "上传配置",
            &upload_local_str,
            "/backup/upload",
            BackupDirection::Upload,
            false,
            Some(1001),
        )),
    )
    .await
    .expect("创建 Upload 配置")
    .into_response();
    let (status, body) = status_and_json_body(resp).await;
    assert_eq!(status, 200);
    assert_eq!(body["success"], true);
    assert_eq!(body["error"], Value::Null);
    assert!(
        body.get("warnings").is_none(),
        "空 warnings 应省略字段: {body}"
    );
    assert_eq!(body["data"]["name"], "上传配置");
    assert_eq!(body["data"]["owner_uid"], 1001);
    assert_eq!(body["data"]["direction"], "upload");
    assert_eq!(body["data"]["enabled"], true);
    let upload_id = body["data"]["id"].as_str().unwrap().to_string();
    assert!(!upload_id.is_empty());

    // 3.3 列表/详情/404
    let configs = core.list_backup_configs().await.unwrap();
    assert_eq!(configs.len(), 2);
    assert!(configs.iter().any(|c| c.id == sync_id));
    assert!(configs.iter().any(|c| c.id == upload_id));
    let detail = core.get_backup_config(&sync_id).await.unwrap();
    assert_eq!(detail.id, sync_id);
    assert_eq!(detail.owner_uid, Some(1001));

    let resp =
        handlers::autobackup::get_backup_config(State(state.clone()), AxumPath(sync_id.clone()))
            .await
            .expect("获取配置详情")
            .into_response();
    let (status, body) = status_and_json_body(resp).await;
    assert_eq!(status, 200);
    assert_eq!(body["success"], true);
    assert_eq!(body["error"], Value::Null);
    assert_eq!(body["data"]["id"], sync_id);
    assert!(body.get("warnings").is_none());

    let err = core.get_backup_config("missing-config").await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotFound);
    assert_eq!(err.message, "配置不存在");
    let resp = match handlers::autobackup::get_backup_config(
        State(state.clone()),
        AxumPath("missing-config".to_string()),
    )
    .await
    {
        Ok(_) => panic!("缺失配置应 404"),
        Err(err) => err.into_response(),
    };
    let (status, body) = status_and_json_body(resp).await;
    assert_eq!(status, 404);
    assert_eq!(body, json!({"code": 404, "message": "配置不存在"}));

    let resp = handlers::autobackup::list_backup_configs(State(state.clone()))
        .await
        .expect("list_backup_configs")
        .into_response();
    let (status, body) = status_and_json_body(resp).await;
    assert_eq!(status, 200);
    assert_eq!(body["success"], true);
    assert_eq!(body["data"].as_array().unwrap().len(), 2);
    assert_eq!(body["error"], Value::Null);

    // 3.4 更新 / 启用 / 禁用
    let renamed = core
        .update_backup_config(
            &sync_id,
            UpdateBackupConfigRequest {
                name: Some("同步配置改名".to_string()),
                ..empty_update()
            },
        )
        .await
        .expect("更新配置名称");
    assert_eq!(renamed.id, sync_id);
    assert_eq!(renamed.name, "同步配置改名");
    assert_eq!(renamed.owner_uid, Some(1001));
    assert_eq!(
        core.get_backup_config(&sync_id).await.unwrap().name,
        "同步配置改名"
    );

    let disabled = core.disable_backup_config(&sync_id).await.unwrap();
    assert!(!disabled.enabled);
    assert!(!core.get_backup_config(&sync_id).await.unwrap().enabled);
    let enabled = core.enable_backup_config(&sync_id).await.unwrap();
    assert!(enabled.enabled);
    assert!(core.get_backup_config(&sync_id).await.unwrap().enabled);

    let err = core
        .update_backup_config("missing-config", empty_update())
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);

    // 3.5 同步状态重置 / tombstone / 非 Sync 错误
    let tombstones = core.list_tombstones(&sync_id).await.unwrap();
    assert!(tombstones.is_empty());
    let outcome = core.reset_sync_state(&sync_id).await.unwrap();
    assert_eq!(outcome.deleted, 0);
    assert_eq!(outcome.warnings, vec![reset_sync_state_warning(0)]);
    assert!(
        core.get_backup_config(&sync_id)
            .await
            .unwrap()
            .needs_full_sync
    );

    let err = core.reset_sync_state(&upload_id).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "仅 Sync 方向的配置可以重置同步状态");
    let err = core.list_tombstones(&upload_id).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "仅 Sync 方向的配置有 tombstone 信息");
    let err = core.reset_sync_state("missing-config").await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "配置不存在");
    let err = core.list_tombstones("missing-config").await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "配置不存在");

    // HTTP 适配器：reset_sync_state → {success,data:null,error:null,warnings:[...]}
    let resp =
        handlers::autobackup::reset_sync_state(State(state.clone()), AxumPath(sync_id.clone()))
            .await
            .expect("重置同步状态")
            .into_response();
    let (status, body) = status_and_json_body(resp).await;
    assert_eq!(status, 200);
    assert_eq!(
        body,
        json!({
            "success": true,
            "data": null,
            "error": null,
            "warnings": [reset_sync_state_warning(0)]
        })
    );

    // HTTP 适配器：list_tombstones 成功（Sync 空列表）与 400（非 Sync）
    let resp =
        handlers::autobackup::list_tombstones(State(state.clone()), AxumPath(sync_id.clone()))
            .await
            .expect("查询 tombstone")
            .into_response();
    let (status, body) = status_and_json_body(resp).await;
    assert_eq!(status, 200);
    assert_eq!(body, json!({"success": true, "data": [], "error": null}));

    let resp = match handlers::autobackup::list_tombstones(
        State(state.clone()),
        AxumPath(upload_id.clone()),
    )
    .await
    {
        Ok(_) => panic!("非 Sync 配置查询 tombstone 应失败"),
        Err(err) => err.into_response(),
    };
    let (status, body) = status_and_json_body(resp).await;
    assert_eq!(status, 400);
    assert_eq!(
        body,
        json!({"code": 400, "message": "仅 Sync 方向的配置有 tombstone 信息"})
    );

    // 3.6 任务/子任务：缺失资源错误分类与分页默认值
    let err = core.get_backup_task("missing-task").await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotFound);
    assert_eq!(err.message, "任务不存在");
    let resp = match handlers::autobackup::get_backup_task(
        State(state.clone()),
        AxumPath("missing-task".to_string()),
    )
    .await
    {
        Ok(_) => panic!("缺失任务应 404"),
        Err(err) => err.into_response(),
    };
    let (status, body) = status_and_json_body(resp).await;
    assert_eq!(status, 404);
    assert_eq!(body, json!({"code": 404, "message": "任务不存在"}));

    let page = core
        .list_backup_tasks("missing-config", BackupTasksQuery::default())
        .await
        .unwrap();
    assert!(page.tasks.is_empty());
    assert_eq!((page.total, page.page, page.page_size), (0, 1, 20));
    let page = core
        .list_backup_tasks(
            "missing-config",
            BackupTasksQuery {
                page: Some(3),
                page_size: Some(7),
            },
        )
        .await
        .unwrap();
    assert_eq!((page.page, page.page_size), (3, 7));
    let page_json = serde_json::to_value(&page).unwrap();
    assert_eq!(
        page_json,
        json!({"tasks": [], "total": 0, "page": 3, "page_size": 7})
    );

    let resp = handlers::autobackup::list_backup_tasks(
        State(state.clone()),
        AxumPath("missing-config".to_string()),
        Query(BackupTasksQuery::default()),
    )
    .await
    .expect("配置任务列表")
    .into_response();
    let (status, body) = status_and_json_body(resp).await;
    assert_eq!(status, 200);
    assert_eq!(
        body,
        json!({
            "success": true,
            "data": {"tasks": [], "total": 0, "page": 1, "page_size": 20},
            "error": null
        })
    );

    // 说明：manager 的 get_file_tasks_async 对 DB 中不存在的任务返回 `Some(([], 0))`
    // （而非 None），因此旧 handler 返回 200 空分页；仅 DB 加载失败才走 404“任务不存在”。
    let missing_files = core
        .list_file_tasks("missing-task", FileTasksQuery::default())
        .await
        .expect("缺失任务在 DB 查询成功时返回空分页");
    assert!(missing_files.file_tasks.is_empty());
    assert_eq!(
        (
            missing_files.total,
            missing_files.page,
            missing_files.page_size
        ),
        (0, 1, 20)
    );
    let resp = handlers::autobackup::list_file_tasks(
        State(state.clone()),
        AxumPath("missing-task".to_string()),
        Query(FileTasksQuery::default()),
    )
    .await
    .expect("缺失任务的子任务列表")
    .into_response();
    let (status, body) = status_and_json_body(resp).await;
    assert_eq!(status, 200);
    assert_eq!(
        body,
        json!({
            "success": true,
            "data": {"file_tasks": [], "total": 0, "page": 1, "page_size": 20},
            "error": null
        })
    );

    let err = core.trigger_backup("missing-config").await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert!(
        err.message.contains("配置不存在"),
        "unexpected trigger error: {}",
        err.message
    );
    let err = core.cancel_backup_task("missing-task").await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert!(!err.message.is_empty());
    let err = core.pause_backup_task("missing-task").await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    let err = core.resume_backup_task("missing-task").await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    let err = core.delete_backup_task("missing-task").await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    let err = core
        .retry_file_task("missing-task", "missing-file")
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);

    // ==================================================================
    // 4. 加密密钥：状态映射 / 生成 / 导出 / 删除 / 导入 / 强制删除
    // ==================================================================
    let st = core.get_encryption_status().await.unwrap();
    assert!(!st.enabled);
    assert!(!st.has_key);
    assert_eq!(st.algorithm, "Aes256Gcm");
    assert_eq!(st.key_created_at, None);
    let st_response = serde_json::to_value(&st).unwrap();
    assert_eq!(
        st_response,
        json!({
            "enabled": false,
            "has_key": false,
            "algorithm": "Aes256Gcm",
            "key_created_at": null
        })
    );

    let generated: GenerateKeyResponse = core
        .generate_encryption_key(GenerateKeyRequest {
            algorithm: Some("ChaCha20-Poly1305".to_string()),
        })
        .await
        .expect("生成 ChaCha20 密钥");
    assert!(!generated.key.is_empty());
    let st = core.get_encryption_status().await.unwrap();
    assert!(st.enabled);
    assert!(st.has_key);
    assert_eq!(st.algorithm, "ChaCha20Poly1305");
    let created_at = st.key_created_at.clone().expect("密钥创建时间");
    assert!(
        created_at.starts_with("20"),
        "key_created_at 应为 RFC3339: {created_at}"
    );

    let resp = handlers::autobackup::get_encryption_status(State(state.clone()))
        .await
        .expect("get_encryption_status")
        .into_response();
    let (status, body) = status_and_json_body(resp).await;
    assert_eq!(status, 200);
    assert_eq!(
        body,
        json!({
            "success": true,
            "data": serde_json::to_value(&st).unwrap(),
            "error": null
        })
    );

    let exported = core.export_encryption_key().await.unwrap();
    assert_eq!(exported.key, generated.key);

    core.delete_encryption_key().await.expect("删除当前密钥");
    let st = core.get_encryption_status().await.unwrap();
    assert!(!st.enabled);
    assert!(!st.has_key);
    assert_eq!(st.key_created_at, None);
    assert_eq!(
        st.algorithm, "ChaCha20Poly1305",
        "delete 保留已有算法配置（旧实现行为）"
    );
    let err = core.export_encryption_key().await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "加密密钥未配置");

    // 导入同一密钥（指定 AES）→ 成功后状态反映 AES
    core.import_encryption_key(ImportKeyRequest {
        key: generated.key.clone(),
        algorithm: Some("Aes256Gcm".to_string()),
    })
    .await
    .expect("导入密钥");
    let st = core.get_encryption_status().await.unwrap();
    assert!(st.enabled);
    assert!(st.has_key);
    assert_eq!(st.algorithm, "Aes256Gcm");
    assert_eq!(
        core.export_encryption_key().await.unwrap().key,
        generated.key
    );

    // 非法密钥 Base64 → 400 分类
    let err = core
        .import_encryption_key(ImportKeyRequest {
            key: "AAAA".to_string(),
            algorithm: None,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert!(!err.message.is_empty(), "非法密钥应带旧 anyhow 文案");

    // 默认算法（缺省）→ AES-256-GCM
    core.force_delete_encryption_key()
        .await
        .expect("强制删除所有密钥");
    let st = core.get_encryption_status().await.unwrap();
    assert!(!st.enabled);
    assert!(!st.has_key);
    assert_eq!(st.key_created_at, None);
    let err = core.export_encryption_key().await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    let generated_aes = core
        .generate_encryption_key(GenerateKeyRequest { algorithm: None })
        .await
        .expect("默认算法生成密钥");
    assert!(!generated_aes.key.is_empty());
    assert_eq!(
        core.get_encryption_status().await.unwrap().algorithm,
        "Aes256Gcm"
    );

    // ==================================================================
    // 5. 状态 / 统计 / 清理 / 调试 / HTTP 形状
    // ==================================================================
    let configs = core.list_backup_configs().await.unwrap();
    let manager_status = core.get_manager_status().await.unwrap();
    assert_eq!(manager_status.config_count, configs.len());
    assert_eq!(manager_status.encryption_enabled, true);
    let status_json = serde_json::to_value(&manager_status).unwrap();
    for key in [
        "config_count",
        "active_task_count",
        "watcher_running",
        "watched_path_count",
        "poll_schedule_count",
        "encryption_enabled",
        "scan_slots",
        "encrypt_slots",
    ] {
        assert!(status_json.get(key).is_some(), "缺少 status 字段 {key}");
    }
    assert!(status_json["scan_slots"].is_string());
    assert!(status_json["encrypt_slots"].is_string());

    let resp = handlers::autobackup::get_manager_status(State(state.clone()))
        .await
        .expect("get_manager_status")
        .into_response();
    let (status, body) = status_and_json_body(resp).await;
    assert_eq!(status, 200);
    assert_eq!(
        body,
        json!({
            "success": true,
            "data": status_json,
            "error": null
        })
    );

    let stats = core.get_record_stats().await.unwrap();
    let stats_json = serde_json::to_value(&stats).unwrap();
    assert_eq!(
        stats_json.as_object().unwrap().len(),
        3,
        "记录统计固定 3 字段"
    );
    assert!(stats_json.get("upload_count").is_some());
    assert!(stats_json.get("download_count").is_some());
    assert!(stats_json.get("snapshot_count").is_some());

    let cleanup = core
        .cleanup_records(CleanupRecordsRequest { days: None })
        .await
        .expect("默认 30 天清理");
    let cleanup_json = serde_json::to_value(&cleanup).unwrap();
    assert_eq!(
        cleanup_json,
        json!({"upload_deleted": cleanup.upload_deleted, "download_deleted": cleanup.download_deleted, "snapshot_deleted": cleanup.snapshot_deleted})
    );
    let cleanup = core
        .cleanup_records(CleanupRecordsRequest { days: Some(7) })
        .await
        .expect("指定天数清理");
    assert_eq!(
        serde_json::to_value(&cleanup)
            .unwrap()
            .as_object()
            .unwrap()
            .len(),
        3
    );

    // 调试接口（未注册路由）：缺失路径返回默认值；健康检查 overall 口径
    let file_state = core
        .get_file_state(FileStateQuery {
            path: "/not/tracked".to_string(),
        })
        .await
        .unwrap();
    assert_eq!(file_state.path, "/not/tracked");
    assert_eq!(file_state.current_state, None);
    assert!(file_state.state_history.is_empty());
    assert_eq!(file_state.dedup_result, None);
    assert!(!file_state.encryption_enabled);
    assert_eq!(file_state.retry_count, 0);
    assert_eq!(file_state.config_id, None);
    assert_eq!(file_state.task_id, None);

    let health = core.get_health_check().await.unwrap();
    assert_eq!(
        health.overall_healthy,
        health.database_ok
            && health.encryption_key_ok
            && health.file_watcher_ok
            && health.disk_space_ok
    );
    assert!(chrono::DateTime::parse_from_rfc3339(&health.checked_at).is_ok());

    // ==================================================================
    // 6. 删除全部配置（清理 watcher）→ 再删除 → 400
    // ==================================================================
    core.delete_backup_config(&sync_id)
        .await
        .expect("删除 Sync 配置");
    core.delete_backup_config(&upload_id)
        .await
        .expect("删除 Upload 配置");
    assert!(core.list_backup_configs().await.unwrap().is_empty());
    let err = core.get_backup_config(&sync_id).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotFound);
    assert_eq!(err.message, "配置不存在");
    let err = core.delete_backup_config(&upload_id).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert!(!err.message.is_empty());
    let resp = match handlers::autobackup::delete_backup_config(
        State(state.clone()),
        AxumPath(upload_id.clone()),
    )
    .await
    {
        Ok(_) => panic!("重复删除应失败"),
        Err(err) => err.into_response(),
    };
    let (status, body) = status_and_json_body(resp).await;
    assert_eq!(status, 400);
    assert_eq!(body["code"], 400);
    assert!(body.get("details").is_none());

    // ==================================================================
    // 7. 只读兜底：全部写用例 ReadonlyMode；读用例仍可用；HTTP → 503
    // ==================================================================
    state.readonly_mode.store(true, Ordering::SeqCst);

    macro_rules! assert_readonly {
        ($expr:expr, $name:literal) => {{
            let err = ($expr)
                .await
                .expect_err(concat!($name, " 在只读模式应被拒绝"));
            assert_eq!(err.code, CoreErrorCode::ReadonlyMode, "{}: {err:?}", $name);
            assert_eq!(
                err.message, "数据处于只读保护模式，暂时无法写入",
                "{}: {err:?}",
                $name
            );
        }};
    }

    assert_readonly!(
        core.update_trigger_config(UpdateTriggerConfigRequest::default()),
        "update_trigger_config"
    );
    assert_readonly!(
        core.create_backup_config(create_req(
            "ro",
            &upload_local_str,
            "/backup/ro",
            BackupDirection::Upload,
            false,
            Some(1001)
        )),
        "create_backup_config"
    );
    assert_readonly!(
        core.update_backup_config("any", empty_update()),
        "update_backup_config"
    );
    assert_readonly!(core.enable_backup_config("any"), "enable_backup_config");
    assert_readonly!(core.disable_backup_config("any"), "disable_backup_config");
    assert_readonly!(core.delete_backup_config("any"), "delete_backup_config");
    assert_readonly!(core.trigger_backup("any"), "trigger_backup");
    assert_readonly!(core.cancel_backup_task("any"), "cancel_backup_task");
    assert_readonly!(core.pause_backup_task("any"), "pause_backup_task");
    assert_readonly!(core.resume_backup_task("any"), "resume_backup_task");
    assert_readonly!(core.delete_backup_task("any"), "delete_backup_task");
    assert_readonly!(core.retry_file_task("any", "file"), "retry_file_task");
    assert_readonly!(
        core.generate_encryption_key(GenerateKeyRequest::default()),
        "generate_encryption_key"
    );
    assert_readonly!(
        core.import_encryption_key(ImportKeyRequest {
            key: "AAAA".to_string(),
            algorithm: None,
        }),
        "import_encryption_key"
    );
    assert_readonly!(core.delete_encryption_key(), "delete_encryption_key");
    assert_readonly!(
        core.force_delete_encryption_key(),
        "force_delete_encryption_key"
    );
    assert_readonly!(
        core.cleanup_records(CleanupRecordsRequest::default()),
        "cleanup_records"
    );
    assert_readonly!(core.reset_sync_state("any"), "reset_sync_state");

    // 读用例不受只读影响
    assert!(core.list_backup_configs().await.unwrap().is_empty());
    let _ = core.get_trigger_config().await.unwrap();
    let _ = core.get_encryption_status().await.unwrap();
    let _ = core.get_watch_capability().await.unwrap();
    let _ = core.get_manager_status().await.unwrap();

    // HTTP 适配器：写请求 → 503 {code:503,message:"readonly_mode"}
    let resp = match handlers::autobackup::create_backup_config(
        State(state.clone()),
        Json(create_req(
            "ro-http",
            &upload_local_str,
            "/backup/ro-http",
            BackupDirection::Upload,
            false,
            Some(1001),
        )),
    )
    .await
    {
        Ok(_) => panic!("只读模式下创建应失败"),
        Err(err) => err.into_response(),
    };
    let (status, body) = status_and_json_body(resp).await;
    assert_eq!(status, 503);
    assert_eq!(body, json!({"code": 503, "message": "readonly_mode"}));
    assert!(body.get("details").is_none());

    let resp = match handlers::autobackup::update_trigger_config(
        State(state.clone()),
        Json(UpdateTriggerConfigRequest::default()),
    )
    .await
    {
        Ok(_) => panic!("只读模式下更新触发配置应失败"),
        Err(err) => err.into_response(),
    };
    let (status, body) = status_and_json_body(resp).await;
    assert_eq!(status, 503);
    assert_eq!(body, json!({"code": 503, "message": "readonly_mode"}));

    state.readonly_mode.store(false, Ordering::SeqCst);

    // ==================================================================
    // 8. 关闭 Core 后全部 32 个门面方法 → ensure_running 拒绝
    // ==================================================================
    core.shutdown().await.expect("Core 应可正常关闭");
    macro_rules! assert_closed {
        ($expr:expr, $name:literal) => {{
            let err = ($expr)
                .await
                .expect_err(concat!($name, " 在 Core 关闭后应失败"));
            assert_eq!(err.code, CoreErrorCode::Internal, "{}: {err:?}", $name);
            assert_eq!(err.message, "Core 已关闭", "{}: {err:?}", $name);
        }};
    }

    assert_closed!(core.list_backup_configs(), "list_backup_configs");
    assert_closed!(core.get_backup_config("cfg"), "get_backup_config");
    assert_closed!(
        core.create_backup_config(create_req(
            "n",
            &upload_local_str,
            "/backup/closed",
            BackupDirection::Upload,
            false,
            Some(1001)
        )),
        "create_backup_config"
    );
    assert_closed!(
        core.update_backup_config("cfg", empty_update()),
        "update_backup_config"
    );
    assert_closed!(core.enable_backup_config("cfg"), "enable_backup_config");
    assert_closed!(core.disable_backup_config("cfg"), "disable_backup_config");
    assert_closed!(core.delete_backup_config("cfg"), "delete_backup_config");
    assert_closed!(core.trigger_backup("cfg"), "trigger_backup");
    assert_closed!(core.get_backup_task("task"), "get_backup_task");
    assert_closed!(
        core.list_backup_tasks("cfg", BackupTasksQuery::default()),
        "list_backup_tasks"
    );
    assert_closed!(core.cancel_backup_task("task"), "cancel_backup_task");
    assert_closed!(core.pause_backup_task("task"), "pause_backup_task");
    assert_closed!(core.resume_backup_task("task"), "resume_backup_task");
    assert_closed!(core.delete_backup_task("task"), "delete_backup_task");
    assert_closed!(
        core.list_file_tasks("task", FileTasksQuery::default()),
        "list_file_tasks"
    );
    assert_closed!(core.retry_file_task("task", "file"), "retry_file_task");
    assert_closed!(core.get_encryption_status(), "get_encryption_status");
    assert_closed!(
        core.generate_encryption_key(GenerateKeyRequest::default()),
        "generate_encryption_key"
    );
    assert_closed!(
        core.import_encryption_key(ImportKeyRequest {
            key: "AAAA".to_string(),
            algorithm: None,
        }),
        "import_encryption_key"
    );
    assert_closed!(core.export_encryption_key(), "export_encryption_key");
    assert_closed!(core.delete_encryption_key(), "delete_encryption_key");
    assert_closed!(
        core.force_delete_encryption_key(),
        "force_delete_encryption_key"
    );
    assert_closed!(core.get_manager_status(), "get_manager_status");
    assert_closed!(core.get_record_stats(), "get_record_stats");
    assert_closed!(
        core.cleanup_records(CleanupRecordsRequest::default()),
        "cleanup_records"
    );
    assert_closed!(core.reset_sync_state("cfg"), "reset_sync_state");
    assert_closed!(core.list_tombstones("cfg"), "list_tombstones");
    assert_closed!(
        core.get_file_state(FileStateQuery {
            path: "/a".to_string()
        }),
        "get_file_state"
    );
    assert_closed!(core.get_health_check(), "get_health_check");
    assert_closed!(core.get_watch_capability(), "get_watch_capability");
    assert_closed!(core.get_trigger_config(), "get_trigger_config");
    assert_closed!(
        core.update_trigger_config(UpdateTriggerConfigRequest::default()),
        "update_trigger_config"
    );

    // 清理：恢复工作目录后再删除临时目录（Windows 不允许删除仍在使用的当前目录）
    drop(state);
    drop(core);
    std::env::set_current_dir(&original_cwd).expect("恢复原始工作目录");
    drop(temp_root);
}
