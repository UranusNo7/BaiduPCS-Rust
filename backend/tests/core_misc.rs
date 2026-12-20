//! 任务摘要 / 跨账号 / 加密导出域 Core 集成测试。
//!
//! 在隔离的临时数据目录、空账号状态下验证 7 个 Core 用例的离线可验证分支：
//! - 任务摘要：无任务时返回全 0 摘要（HTTP 200 `{code:0,message:"Success",data}`）；
//! - 跨账号：列表为空、单任务查询 NotFound、未登录 NotAuthenticated、字段校验/同账号/
//!   账号不存在的 InvalidArgument 及**校验顺序**与精确文案；适配器 HTTP 200 业务码映射；
//! - 加密导出：映射导出成功（空记录 `MappingExport`）与旧 `{success,data,error}` 形状；
//!   无活跃账号时 `export_bundle` / `export_keys` → Internal“自动备份管理器未初始化”，
//!   适配器渲染为 HTTP 500 `{code:500,message:"Internal server error",details}`；
//! - Core 门面 shutdown 后的 `ensure_running` 守卫（全部 7 个方法 → “Core 已关闭”）。
//!
//! 与其它 `core_*.rs` 相同：`Core::start` 通过切换进程工作目录注入数据目录，且进程内只允许
//! 一个 Core，因此本文件只保留一个测试函数，串行执行。需要真实百度网络/账号登录的分支
//! （跨账号任务后台执行、真实密钥配置的导出）不在本离线集成测试内。

use axum::extract::{Path, State};
use axum::response::IntoResponse;
use axum::Json;
use baidu_netdisk_rust::core::cross_account::CreateCrossAccountJobRequest;
use baidu_netdisk_rust::core::task_summary::TasksSummary;
use baidu_netdisk_rust::core::{Core, CoreErrorCode, CoreInitOptions};
use baidu_netdisk_rust::cross_account::CrossAccountMode;
use baidu_netdisk_rust::server::handlers::{cross_account, encryption_export, task_summary};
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

fn copy_req() -> CreateCrossAccountJobRequest {
    CreateCrossAccountJobRequest {
        source_uid: None,
        target_uid: 2,
        paths: vec!["/a".to_string()],
        target_dir: "/dst".to_string(),
        local_download_path: None,
        mode: CrossAccountMode::Copy,
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn misc_core_use_cases_and_http_adapters_keep_legacy_semantics() {
    let original_cwd = std::env::current_dir().expect("读取原始工作目录");
    let temp_root = tempfile::tempdir().expect("创建临时目录");
    let home = temp_root.path().join("pcs-home");

    let core = Core::start(CoreInitOptions {
        home_dir: Some(home.to_string_lossy().to_string()),
    })
    .await
    .expect("Core 应在空数据目录上成功启动");
    let state = core.state().clone();

    // ==================================================================
    // 1. 任务摘要：空账号/空任务 → 全 0 摘要；HTTP 200 + code=0
    // ==================================================================
    let summary = core.get_tasks_summary().await.expect("空任务摘要应成功");
    assert_eq!(summary, TasksSummary::default());
    let summary_json = serde_json::to_value(&summary).unwrap();
    assert_eq!(summary_json["download"]["total"], 0);
    assert_eq!(summary_json["download"]["remaining"], 0);
    assert_eq!(summary_json["download"]["active"], 0);
    assert_eq!(summary_json["download"]["scanning"], false);
    assert_eq!(summary_json["upload"]["total"], 0);
    assert_eq!(summary_json["upload"]["remaining"], 0);
    assert_eq!(summary_json["upload"]["scanning"], false);
    assert_eq!(summary_json["download"].as_object().unwrap().len(), 9);
    assert_eq!(summary_json["upload"].as_object().unwrap().len(), 9);

    let resp = task_summary::get_tasks_summary(State(state.clone()))
        .await
        .into_response();
    assert_eq!(resp.status(), 200);
    let body = json_body(resp).await;
    assert_eq!(body["code"], 0);
    assert_eq!(body["message"], "Success");
    assert_eq!(body["data"], summary_json);

    // ==================================================================
    // 2. 跨账号：空任务表查询 + 入口校验顺序/文案 + 适配器 HTTP 200 业务码
    // ==================================================================
    assert!(core
        .list_cross_account_jobs()
        .await
        .expect("列表应成功")
        .is_empty());

    let err = core
        .get_cross_account_job("missing-id")
        .await
        .expect_err("不存在的任务应返回错误");
    assert_eq!(err.code, CoreErrorCode::NotFound);
    assert_eq!(err.message, "任务不存在或已过期");

    // 2.1 未登录：source_uid 缺省且 active_uid 为空 → NotAuthenticated("未登录")
    let err = core
        .create_cross_account_job(copy_req())
        .await
        .expect_err("无活跃账号应返回未登录");
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated);
    assert_eq!(err.message, "未登录");

    // 2.2 校验顺序：源路径为空先于同账号 / 账号存在性检查
    let mut req = copy_req();
    req.source_uid = Some(1);
    req.target_uid = 1;
    req.paths = Vec::new();
    let err = core.create_cross_account_job(req).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "请选择要操作的文件");

    // 2.3 校验顺序：target_dir 非法先于同账号检查
    let mut req = copy_req();
    req.source_uid = Some(1);
    req.target_uid = 1;
    req.target_dir = "dst".to_string();
    let err = core.create_cross_account_job(req).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "目标目录必须以 / 开头: dst");

    // 2.4 校验顺序：下载模式本地目录缺失先于同账号检查
    let mut req = copy_req();
    req.source_uid = Some(7);
    req.target_uid = 7;
    req.mode = CrossAccountMode::Download;
    req.target_dir = String::new();
    let err = core.create_cross_account_job(req).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "请选择本地下载目录");

    // 2.5 同账号拒绝：复制 / 移动共用文案，下载单独文案（均先于账号存在性）
    let mut req = copy_req();
    req.source_uid = Some(1);
    req.target_uid = 1;
    let err = core.create_cross_account_job(req).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "源账号与目标账号相同，请使用普通的复制 / 移动");

    let mut req = copy_req();
    req.source_uid = Some(7);
    req.target_uid = 7;
    req.mode = CrossAccountMode::Move;
    let err = core.create_cross_account_job(req).await.unwrap_err();
    assert_eq!(err.message, "源账号与目标账号相同，请使用普通的复制 / 移动");

    let mut req = copy_req();
    req.source_uid = Some(7);
    req.target_uid = 7;
    req.mode = CrossAccountMode::Download;
    req.target_dir = String::new();
    req.local_download_path = Some("  D:/dl  ".to_string());
    let err = core.create_cross_account_job(req).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "下载账号与文件所属账号相同，请直接下载");

    // 2.6 显式 source_uid 不需要 active 账号；账号不在池中 → 400 文案含角色与 uid
    let mut req = copy_req();
    req.source_uid = Some(123);
    req.target_uid = 456;
    let err = core.create_cross_account_job(req).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "源账号（uid=123）不存在或未登录");

    // 2.7 HTTP 适配器：全部为 HTTP 200 + ApiResponse {code,message}
    let resp = cross_account::list_cross_account_jobs(State(state.clone()))
        .await
        .expect("handler 不返回非 200 StatusCode")
        .into_response();
    assert_eq!(resp.status(), 200);
    let body = json_body(resp).await;
    assert_eq!(body, json!({"code": 0, "message": "Success", "data": []}));

    let resp = cross_account::get_cross_account_job(
        State(state.clone()),
        Path("missing-id".to_string()),
    )
    .await
    .expect("handler 不返回非 200 StatusCode")
    .into_response();
    assert_eq!(resp.status(), 200);
    let body = json_body(resp).await;
    assert_eq!(
        body,
        json!({"code": 404, "message": "任务不存在或已过期"})
    );

    let resp = cross_account::create_cross_account_job(State(state.clone()), Json(copy_req()))
        .await
        .expect("handler 不返回非 200 StatusCode")
        .into_response();
    assert_eq!(resp.status(), 200);
    let body = json_body(resp).await;
    assert_eq!(body, json!({"code": 401, "message": "未登录"}));

    let mut bad = copy_req();
    bad.source_uid = Some(1);
    bad.target_uid = 1;
    let resp = cross_account::create_cross_account_job(State(state.clone()), Json(bad))
        .await
        .expect("handler 不返回非 200 StatusCode")
        .into_response();
    assert_eq!(resp.status(), 200);
    let body = json_body(resp).await;
    assert_eq!(
        body,
        json!({"code": 400, "message": "源账号与目标账号相同，请使用普通的复制 / 移动"})
    );

    let mut bad = copy_req();
    bad.source_uid = Some(123);
    bad.target_uid = 456;
    let resp = cross_account::create_cross_account_job(State(state.clone()), Json(bad))
        .await
        .expect("handler 不返回非 200 StatusCode")
        .into_response();
    assert_eq!(resp.status(), 200);
    let body = json_body(resp).await;
    assert_eq!(
        body,
        json!({"code": 400, "message": "源账号（uid=123）不存在或未登录"})
    );

    // ==================================================================
    // 3. 加密导出：映射导出成功；无活跃账号时 ZIP/密钥导出 → Internal
    // ==================================================================
    let mapping = core.export_mapping().await.expect("空映射导出应成功");
    assert_eq!(mapping.version, "1.0");
    assert!(mapping.records.is_empty());
    assert!(mapping.exported_at > 0);

    let resp = encryption_export::export_mapping(State(state.clone()))
        .await
        .expect("映射导出成功时应 HTTP 200")
        .into_response();
    assert_eq!(resp.status(), 200);
    let body = json_body(resp).await;
    assert_eq!(body["success"], true);
    assert_eq!(body["error"], Value::Null);
    assert_eq!(body["data"]["version"], "1.0");
    assert_eq!(body["data"]["records"], json!([]));
    assert_eq!(body["data"]["exported_at"], mapping.exported_at);
    assert_eq!(body["data"].as_object().unwrap().len(), 3);

    // 空账号池无 AutoBackupManager → Internal“自动备份管理器未初始化”
    for err in [
        core.export_bundle().await.expect_err("无管理器时导出 ZIP 应失败"),
        core.export_keys().await.expect_err("无管理器时导出密钥应失败"),
    ] {
        assert_eq!(err.code, CoreErrorCode::Internal);
        assert_eq!(err.message, "自动备份管理器未初始化");
    }

    let resp = match encryption_export::export_bundle(State(state.clone())).await {
        Ok(_) => panic!("无活跃备份管理器时 handler 应返回错误"),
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

    let resp = match encryption_export::export_keys(State(state.clone())).await {
        Ok(_) => panic!("无活跃备份管理器时 handler 应返回错误"),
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

    // ==================================================================
    // 4. Core 门面在 shutdown 后拒绝执行（ensure_running 守卫）
    // ==================================================================
    core.shutdown().await.expect("Core 应可正常关闭");
    let errors = [
        core.get_tasks_summary().await.unwrap_err(),
        core.list_cross_account_jobs().await.unwrap_err(),
        core.get_cross_account_job("missing-id").await.unwrap_err(),
        core.create_cross_account_job(copy_req()).await.unwrap_err(),
        core.export_bundle().await.unwrap_err(),
        core.export_mapping().await.unwrap_err(),
        core.export_keys().await.unwrap_err(),
    ];
    for err in errors {
        assert_eq!(err.code, CoreErrorCode::Internal, "err={err:?}");
        assert_eq!(err.message, "Core 已关闭", "err={err:?}");
    }

    // 恢复工作目录后再清理临时目录（Windows 不允许删除仍在使用的当前目录）
    drop(core);
    std::env::set_current_dir(&original_cwd).expect("恢复原始工作目录");
    drop(temp_root);
}
