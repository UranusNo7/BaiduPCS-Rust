//! 下载任务域 Core 集成测试：在隔离的临时数据目录、空账号状态下验证
//! `Core` 门面方法对 `CoreError` 的分类（即旧 HTTP 400/401/404/409/500 的来源）
//! 以及批量下载的目录前置校验顺序。
//!
//! 与 `core_runtime.rs` 相同：`Core::start` 通过切换进程工作目录注入数据目录，
//! 且进程内只允许一个 Core，因此本文件只保留一个测试函数，保持串行。

use baidu_netdisk_rust::core::downloads::{
    BatchDownloadOperationRequest, CreateBatchDownloadRequest, CreateDownloadRequest,
};
use baidu_netdisk_rust::core::{Core, CoreErrorCode, CoreInitOptions};

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn downloads_core_use_cases_classify_errors_without_accounts() {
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
    assert!(core.get_all_downloads(None).await.unwrap().is_empty());
    assert!(core.get_all_downloads(Some(7)).await.unwrap().is_empty());
    assert!(core.get_active_downloads(None).await.unwrap().is_empty());
    assert!(core.get_active_downloads(Some(7)).await.unwrap().is_empty());

    // ------------------------------------------------------------------
    // 单任务读取/控制：任何账号池都找不到任务 → NotFound（适配器映射 404）
    // ------------------------------------------------------------------
    let missing = "missing-task";
    for err in [
        core.get_download(missing).await.unwrap_err(),
        core.pause_download(missing).await.unwrap_err(),
        core.resume_download(missing).await.unwrap_err(),
        core.delete_download(missing, false).await.unwrap_err(),
    ] {
        assert_eq!(err.code, CoreErrorCode::NotFound, "err={err:?}");
    }

    // ------------------------------------------------------------------
    // 创建单任务：未登录 → NotAuthenticated（旧 401）；
    // 显式未知 uid → AccountUnavailable（旧 400）
    // ------------------------------------------------------------------
    let create_req = |uid: Option<u64>| CreateDownloadRequest {
        fs_id: 1,
        remote_path: "/remote/a.txt".to_string(),
        filename: "a.txt".to_string(),
        total_size: 3,
        conflict_strategy: None,
        uid,
    };
    let err = core.create_download(create_req(None)).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated, "err={err:?}");
    assert!(!err.message.is_empty());

    let err = core
        .create_download(create_req(Some(123)))
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::AccountUnavailable, "err={err:?}");

    // ------------------------------------------------------------------
    // clear / 批量控制：未登录 → NotAuthenticated（旧 401）；
    // 显式未知 uid 找不到 manager → Internal（旧 500，保持历史不对称语义）
    // ------------------------------------------------------------------
    let err = core.clear_completed(None).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated, "err={err:?}");
    let err = core.clear_failed(None).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated, "err={err:?}");
    let err = core.clear_completed(Some(123)).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::Internal, "err={err:?}");
    let err = core.clear_failed(Some(123)).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::Internal, "err={err:?}");

    let batch_req = |uid: Option<u64>| BatchDownloadOperationRequest {
        task_ids: Some(vec![missing.to_string()]),
        all: None,
        delete_files: Some(true),
        uid,
    };
    for err in [
        core.batch_pause_downloads(batch_req(None))
            .await
            .unwrap_err(),
        core.batch_resume_downloads(batch_req(None))
            .await
            .unwrap_err(),
        core.batch_delete_downloads(batch_req(None))
            .await
            .unwrap_err(),
    ] {
        assert_eq!(err.code, CoreErrorCode::NotAuthenticated, "err={err:?}");
    }
    for err in [
        core.batch_pause_downloads(batch_req(Some(123)))
            .await
            .unwrap_err(),
        core.batch_resume_downloads(batch_req(Some(123)))
            .await
            .unwrap_err(),
        core.batch_delete_downloads(batch_req(Some(123)))
            .await
            .unwrap_err(),
    ] {
        assert_eq!(err.code, CoreErrorCode::Internal, "err={err:?}");
    }

    // ------------------------------------------------------------------
    // 批量下载：目标目录校验先于 uid 解析（旧 handler 顺序）；
    // 目录创建失败 → InvalidArgument（旧 400）；
    // 未登录 → NotAuthenticated（旧 401）；显式未知 uid → AccountUnavailable（旧 400）
    // ------------------------------------------------------------------
    let target_unauthenticated = temp_root.path().join("batch-no-login");
    let err = core
        .create_batch_download(CreateBatchDownloadRequest {
            items: Vec::new(),
            target_dir: target_unauthenticated.to_string_lossy().to_string(),
            conflict_strategy: None,
            uid: None,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated, "err={err:?}");
    assert!(
        target_unauthenticated.is_dir(),
        "目标目录应在 uid 解析之前创建（保持旧逻辑顺序）"
    );

    let target_explicit_uid = temp_root.path().join("batch-explicit-uid");
    let err = core
        .create_batch_download(CreateBatchDownloadRequest {
            items: Vec::new(),
            target_dir: target_explicit_uid.to_string_lossy().to_string(),
            conflict_strategy: None,
            uid: Some(123),
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::AccountUnavailable, "err={err:?}");
    assert!(target_explicit_uid.is_dir());

    // 目标目录路径的父级是普通文件：create_dir_all 失败 → InvalidArgument（旧 400）
    let blocking_file = temp_root.path().join("not-a-directory");
    std::fs::write(&blocking_file, b"x").expect("写入占位文件");
    let impossible_target = blocking_file.join("child");
    let err = core
        .create_batch_download(CreateBatchDownloadRequest {
            items: Vec::new(),
            target_dir: impossible_target.to_string_lossy().to_string(),
            conflict_strategy: None,
            uid: None,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument, "err={err:?}");
    assert!(err.details.is_some(), "目录创建失败应保留底层诊断 details");

    // ------------------------------------------------------------------
    // Core 门面在 shutdown 后拒绝执行（ensure_running 守卫）
    // ------------------------------------------------------------------
    core.shutdown().await.expect("关闭 Core");
    let err = core.get_all_downloads(None).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::Internal, "err={err:?}");

    // 恢复工作目录后再清理临时目录（Windows 不允许删除仍在使用的当前目录）
    std::env::set_current_dir(&original_cwd).expect("恢复原始工作目录");
    drop(temp_root);
}
