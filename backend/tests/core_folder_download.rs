//! 文件夹下载域 Core 集成测试：在隔离的临时数据目录、空账号状态下验证
//! `Core` 门面 8 个用例对 `CoreError` 的分类是否与旧 HTTP 状态码来源一致
//! （未登录 401 / 账号或文件夹不存在 404 / 其余失败 500），以及 shutdown 守卫。
//!
//! 与 `core_runtime.rs` / `core_downloads.rs` 相同：`Core::start` 通过切换进程工作目录
//! 注入数据目录，且进程内只允许一个 Core，因此本文件只保留一个测试函数，保持串行。

use baidu_netdisk_rust::core::folder_download::CreateFolderDownloadRequest;
use baidu_netdisk_rust::core::{Core, CoreErrorCode, CoreInitOptions};

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn folder_download_core_use_cases_classify_errors_without_accounts() {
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
    assert!(core.get_all_folder_downloads().await.unwrap().is_empty());
    assert!(core.get_all_downloads_mixed(None).await.unwrap().is_empty());
    assert!(core
        .get_all_downloads_mixed(Some(7))
        .await
        .unwrap()
        .is_empty());

    // ------------------------------------------------------------------
    // 单文件夹读取/跳过明细：仅查内存表，找不到 → NotFound（适配器映射 404）
    // ------------------------------------------------------------------
    for err in [
        core.get_folder_download("missing-folder").await.unwrap_err(),
        core.get_folder_skipped_files("missing-folder")
            .await
            .unwrap_err(),
    ] {
        assert_eq!(err.code, CoreErrorCode::NotFound, "err={err:?}");
        assert!(!err.message.is_empty());
    }

    // ------------------------------------------------------------------
    // 创建文件夹下载：
    // - 未传 uid 且无 active_uid → NotAuthenticated（旧 401）
    // - 显式 uid 对应账号不存在 → NotFound（旧 404，保持历史行为而非 400）
    // ------------------------------------------------------------------
    let req = CreateFolderDownloadRequest {
        path: "/remote/dir".to_string(),
        original_name: None,
        conflict_strategy: None,
        uid: None,
    };
    let err = core.create_folder_download(req.clone()).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated, "err={err:?}");

    let err = core
        .create_folder_download(CreateFolderDownloadRequest {
            uid: Some(123),
            ..req.clone()
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotFound, "err={err:?}");

    // ------------------------------------------------------------------
    // pause / resume / cancel：旧 handler 对所有底层 Err 一律 500，因此 Core 统一
    // 归类为 Internal（含“文件夹不存在”/状态不正确），并保留底层 details。
    // ------------------------------------------------------------------
    for err in [
        core.pause_folder_download("missing-folder")
            .await
            .unwrap_err(),
        core.resume_folder_download("missing-folder")
            .await
            .unwrap_err(),
        core.cancel_folder_download("missing-folder", false)
            .await
            .unwrap_err(),
    ] {
        assert_eq!(err.code, CoreErrorCode::Internal, "err={err:?}");
        assert!(err.details.is_some(), "失败应保留底层诊断 details: {err:?}");
    }

    // ------------------------------------------------------------------
    // Core 门面在 shutdown 后拒绝执行（ensure_running 守卫）
    // ------------------------------------------------------------------
    core.shutdown().await.expect("关闭 Core");
    for err in [
        core.get_all_folder_downloads().await.unwrap_err(),
        core.get_all_downloads_mixed(None).await.unwrap_err(),
        core.get_folder_download("missing-folder")
            .await
            .unwrap_err(),
        core.get_folder_skipped_files("missing-folder")
            .await
            .unwrap_err(),
        core.create_folder_download(req).await.unwrap_err(),
        core.pause_folder_download("missing-folder")
            .await
            .unwrap_err(),
        core.resume_folder_download("missing-folder")
            .await
            .unwrap_err(),
        core.cancel_folder_download("missing-folder", false)
            .await
            .unwrap_err(),
    ] {
        assert_eq!(err.code, CoreErrorCode::Internal, "err={err:?}");
        assert_eq!(err.message, "Core 已关闭", "err={err:?}");
    }

    // 恢复工作目录后再清理临时目录（Windows 不允许删除仍在使用的当前目录）
    std::env::set_current_dir(&original_cwd).expect("恢复原始工作目录");
    drop(temp_root);
}
