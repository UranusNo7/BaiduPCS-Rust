//! 上传任务域 Core 集成测试：在隔离的临时数据目录、空账号状态下验证
//! `Core` 门面方法对 `CoreError` 的分类（即旧 HTTP 400/401/404/409/500 的来源）
//! 以及创建类接口的 uid 路由 / 校验先后顺序。
//!
//! 与 `core_runtime.rs` 相同：`Core::start` 通过切换进程工作目录注入数据目录，
//! 且进程内只允许一个 Core，因此本文件只保留一个测试函数，保持串行。

use baidu_netdisk_rust::core::upload::{
    BatchUploadOperationRequest, CreateBatchUploadRequest, CreateFolderUploadRequest,
    CreateUploadRequest,
};
use baidu_netdisk_rust::core::{Core, CoreErrorCode, CoreInitOptions};

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn uploads_core_use_cases_classify_errors_without_accounts() {
    let original_cwd = std::env::current_dir().expect("读取原始工作目录");
    let temp_root = tempfile::tempdir().expect("创建临时目录");
    let home = temp_root.path().join("pcs-home");

    let core = Core::start(CoreInitOptions {
        home_dir: Some(home.to_string_lossy().to_string()),
    })
    .await
    .expect("Core 应在空数据目录上成功启动");

    // ------------------------------------------------------------------
    // 集合查询：无账号时仍成功返回空集合（旧接口 HTTP 200）
    // ------------------------------------------------------------------
    assert!(core.get_all_uploads(None).await.unwrap().is_empty());
    assert!(core.get_all_uploads(Some(7)).await.unwrap().is_empty());

    // ------------------------------------------------------------------
    // 单任务读取/控制：任何账号池都找不到任务 → NotFound（适配器映射 404）
    // ------------------------------------------------------------------
    let missing = "missing-task";
    for err in [
        core.get_upload(missing).await.unwrap_err(),
        core.pause_upload(missing).await.unwrap_err(),
        core.resume_upload(missing).await.unwrap_err(),
        core.delete_upload(missing).await.unwrap_err(),
    ] {
        assert_eq!(err.code, CoreErrorCode::NotFound, "err={err:?}");
    }

    // ------------------------------------------------------------------
    // 创建单任务：未登录 → NotAuthenticated（旧 401“无活跃账号”）；
    // 显式未知 uid → AccountUnavailable（旧 400“账号 uid=... 不存在”）。
    // uid 解析 / manager 路由先于本地路径校验（保持旧 handler 顺序）。
    // ------------------------------------------------------------------
    let create_req = |uid: Option<u64>| CreateUploadRequest {
        local_path: "/no/such/upload-source.txt".to_string(),
        remote_path: "/remote/a.txt".to_string(),
        encrypt: false,
        conflict_strategy: None,
        skip_rapid_upload: None,
        uid,
    };
    let err = core.create_upload(create_req(None)).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated, "err={err:?}");
    assert_eq!(err.message, "无活跃账号");

    let err = core.create_upload(create_req(Some(123))).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::AccountUnavailable, "err={err:?}");
    assert_eq!(err.message, "账号 uid=123 不存在");

    // ------------------------------------------------------------------
    // 批量创建：与单任务同语义（uid 路由先于 files 路径校验）
    // ------------------------------------------------------------------
    let batch_create_req = |uid: Option<u64>| CreateBatchUploadRequest {
        files: vec![("/no/such/upload-source.txt".to_string(), "/remote/a.txt".to_string())],
        encrypt: false,
        conflict_strategy: None,
        skip_rapid_upload: None,
        uid,
    };
    let err = core
        .create_batch_upload(batch_create_req(None))
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated, "err={err:?}");
    let err = core
        .create_batch_upload(batch_create_req(Some(123)))
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::AccountUnavailable, "err={err:?}");
    assert_eq!(err.message, "账号 uid=123 不存在");

    // ------------------------------------------------------------------
    // 文件夹扫描：显式 uid 不存在 / 无活跃账号在旧 handler 都是 BadRequest(400)，
    // Core 用 AccountUnavailable + 旧文案表达，由上传适配器映射为 400。
    // ------------------------------------------------------------------
    let folder_req = |uid: Option<u64>| CreateFolderUploadRequest {
        local_folder: "/no/such/upload-folder".to_string(),
        remote_folder: "/remote".to_string(),
        scan_options: None,
        encrypt: false,
        conflict_strategy: None,
        skip_rapid_upload: None,
        uid,
    };
    let err = core
        .create_folder_upload(folder_req(None))
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::AccountUnavailable, "err={err:?}");
    assert_eq!(err.message, "无活跃账号，无法启动文件夹扫描");

    let err = core
        .create_folder_upload(folder_req(Some(123)))
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::AccountUnavailable, "err={err:?}");
    assert_eq!(err.message, "账号 uid=123 不存在或已被删除");

    // ------------------------------------------------------------------
    // clear：未登录 → NotAuthenticated（旧 401）；
    // 显式未知 uid 找不到 manager → Internal（旧 500，保持历史不对称语义）。
    // ------------------------------------------------------------------
    for err in [
        core.clear_completed_uploads(None).await.unwrap_err(),
        core.clear_failed_uploads(None).await.unwrap_err(),
    ] {
        assert_eq!(err.code, CoreErrorCode::NotAuthenticated, "err={err:?}");
    }
    for err in [
        core.clear_completed_uploads(Some(123)).await.unwrap_err(),
        core.clear_failed_uploads(Some(123)).await.unwrap_err(),
    ] {
        assert_eq!(err.code, CoreErrorCode::Internal, "err={err:?}");
    }

    // ------------------------------------------------------------------
    // 扫描状态 / 取消：未初始化 ScanManager → Internal（旧 500）
    // ------------------------------------------------------------------
    let err = core.get_scan_status("scan_missing").await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::Internal, "err={err:?}");
    let err = core.cancel_scan("scan_missing").await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::Internal, "err={err:?}");

    // ------------------------------------------------------------------
    // 批量控制：未登录 → NotAuthenticated（旧 401）；
    // 显式未知 uid 找不到 manager → Internal（旧 500）。
    // ------------------------------------------------------------------
    let batch_req = |uid: Option<u64>| BatchUploadOperationRequest {
        task_ids: Some(vec![missing.to_string()]),
        all: None,
        delete_files: Some(true),
        uid,
    };
    for err in [
        core.batch_pause_uploads(batch_req(None))
            .await
            .unwrap_err(),
        core.batch_resume_uploads(batch_req(None))
            .await
            .unwrap_err(),
        core.batch_delete_uploads(batch_req(None))
            .await
            .unwrap_err(),
    ] {
        assert_eq!(err.code, CoreErrorCode::NotAuthenticated, "err={err:?}");
    }
    for err in [
        core.batch_pause_uploads(batch_req(Some(123)))
            .await
            .unwrap_err(),
        core.batch_resume_uploads(batch_req(Some(123)))
            .await
            .unwrap_err(),
        core.batch_delete_uploads(batch_req(Some(123)))
            .await
            .unwrap_err(),
    ] {
        assert_eq!(err.code, CoreErrorCode::Internal, "err={err:?}");
    }

    // ------------------------------------------------------------------
    // Core 门面在 shutdown 后拒绝执行（ensure_running 守卫）
    // ------------------------------------------------------------------
    core.shutdown().await.expect("关闭 Core");
    let err = core.get_all_uploads(None).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::Internal, "err={err:?}");

    // 恢复工作目录后再清理临时目录（Windows 不允许删除仍在使用的当前目录）
    std::env::set_current_dir(&original_cwd).expect("恢复原始工作目录");
    drop(temp_root);
}
