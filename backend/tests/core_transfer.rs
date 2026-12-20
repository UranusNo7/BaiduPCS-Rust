//! 转存任务域 Core 集成测试：在隔离的临时数据目录、空账号状态下验证
//! `Core` 门面 8 个用例的旧业务码 / 文案 / 响应形状（`TransferApiResponse`，HTTP 200），
//! 以及 `shutdown` 后的 `ensure_running` 守卫。
//!
//! 与 `core_runtime.rs` / `core_downloads.rs` 相同：`Core::start` 通过切换进程工作目录
//! 注入数据目录，且进程内只允许一个 Core，因此本文件只保留一个测试函数，保持串行。

use baidu_netdisk_rust::core::transfer::{
    error_codes, CleanupOrphanedQuery, CreateTransferRequest, PreviewShareDirRequest,
    PreviewShareRequest, TransferListQuery,
};
use baidu_netdisk_rust::core::{Core, CoreError, CoreErrorCode, CoreInitOptions};
use serde_json::json;

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn transfer_core_use_cases_keep_legacy_business_responses_without_accounts() {
    let original_cwd = std::env::current_dir().expect("读取原始工作目录");
    let temp_root = tempfile::tempdir().expect("创建临时目录");
    let home = temp_root.path().join("pcs-home");

    let core = Core::start(CoreInitOptions {
        home_dir: Some(home.to_string_lossy().to_string()),
    })
    .await
    .expect("Core 应在空数据目录上成功启动");

    // ------------------------------------------------------------------
    // 列表：无账号时仍成功（HTTP 200 code=0），空列表 + total=0；uid 过滤同理
    // ------------------------------------------------------------------
    for query in [
        TransferListQuery::default(),
        TransferListQuery {
            is_share_direct_download: Some(true),
            uid: None,
        },
        TransferListQuery {
            is_share_direct_download: None,
            uid: Some(7),
        },
    ] {
        let resp = core.get_all_transfers(query).await.expect("列表用例应成功");
        assert_eq!(resp.code, 0);
        assert_eq!(resp.message, "success");
        let data = resp.data.expect("成功响应应带 data");
        assert!(data.tasks.is_empty());
        assert_eq!(data.total, 0);
    }
    let list_json = serde_json::to_value(
        core.get_all_transfers(TransferListQuery::default())
            .await
            .unwrap(),
    )
    .unwrap();
    assert_eq!(
        list_json,
        json!({"code": 0, "message": "success", "data": {"tasks": [], "total": 0}})
    );

    // ------------------------------------------------------------------
    // 单任务查询 / 删除 / 取消：无归属 manager 且无 active manager
    // → code=1005 “转存管理器未初始化”（不是 Err / 也不是 404）
    // ------------------------------------------------------------------
    let get_resp = core.get_transfer("missing-task").await.unwrap();
    assert_eq!(get_resp.code, error_codes::MANAGER_NOT_READY);
    assert_eq!(get_resp.message, "转存管理器未初始化");
    assert!(get_resp.data.is_none());
    let get_json = serde_json::to_value(&get_resp).unwrap();
    assert_eq!(
        get_json,
        json!({"code": 1005, "message": "转存管理器未初始化"})
    );
    assert!(get_json.get("data").is_none(), "data=None 必须省略");

    for resp in [
        core.delete_transfer("missing-task").await.unwrap(),
        core.cancel_transfer("missing-task").await.unwrap(),
    ] {
        assert_eq!(resp.code, error_codes::MANAGER_NOT_READY);
        assert_eq!(resp.message, "转存管理器未初始化");
        assert!(resp.data.is_none());
    }

    // ------------------------------------------------------------------
    // 预览 / 清理：无 active manager → code=1005 “转存管理器未初始化，请先登录”
    // ------------------------------------------------------------------
    let preview = core
        .preview_share_files(PreviewShareRequest {
            share_url: "https://pan.baidu.com/s/1abc".to_string(),
            password: None,
            page: None,
            num: None,
        })
        .await
        .unwrap();
    assert_eq!(preview.code, error_codes::MANAGER_NOT_READY);
    assert_eq!(preview.message, "转存管理器未初始化，请先登录");
    assert!(preview.data.is_none());

    let preview_dir = core
        .preview_share_dir(PreviewShareDirRequest {
            short_key: "1abc".to_string(),
            shareid: "s".to_string(),
            uk: "u".to_string(),
            bdstoken: "t".to_string(),
            dir: "/sub".to_string(),
            page: None,
            num: None,
            kind: Default::default(),
            token: None,
        })
        .await
        .unwrap();
    assert_eq!(preview_dir.code, error_codes::MANAGER_NOT_READY);
    assert_eq!(preview_dir.message, "转存管理器未初始化，请先登录");
    assert!(preview_dir.data.is_none());

    for include_foreign in [false, true] {
        let cleanup = core
            .cleanup_orphaned_temp_dirs(CleanupOrphanedQuery { include_foreign })
            .await
            .unwrap();
        assert_eq!(cleanup.code, error_codes::MANAGER_NOT_READY);
        assert_eq!(cleanup.message, "转存管理器未初始化，请先登录");
        assert!(cleanup.data.is_none());
    }

    // ------------------------------------------------------------------
    // 创建：未登录且无显式 uid → 1005 “未登录，无法创建转存任务”；
    // 显式未知 uid → 1005 “账号 uid=123 不存在”（先校验账号存在性）
    // ------------------------------------------------------------------
    let create_req = |uid: Option<u64>| CreateTransferRequest {
        share_url: "https://pan.baidu.com/s/1abc".to_string(),
        password: None,
        save_path: "/保存目录".to_string(),
        save_fs_id: 0,
        auto_download: None,
        local_download_path: None,
        is_share_direct_download: false,
        selected_fs_ids: None,
        selected_files: None,
        uid,
    };

    let create = core.create_transfer(create_req(None)).await.unwrap();
    assert_eq!(create.code, error_codes::MANAGER_NOT_READY);
    assert_eq!(create.message, "未登录，无法创建转存任务");
    assert!(create.data.is_none());

    let create = core.create_transfer(create_req(Some(123))).await.unwrap();
    assert_eq!(create.code, error_codes::MANAGER_NOT_READY);
    assert_eq!(create.message, "账号 uid=123 不存在");
    assert!(create.data.is_none());

    // ------------------------------------------------------------------
    // Core 门面在 shutdown 后拒绝执行（ensure_running 守卫）→ Err(Internal)
    // ------------------------------------------------------------------
    core.shutdown().await.expect("关闭 Core");

    let closed: Vec<CoreError> = vec![
        core.get_all_transfers(TransferListQuery::default())
            .await
            .unwrap_err(),
        core.get_transfer("missing-task").await.unwrap_err(),
        core.delete_transfer("missing-task").await.unwrap_err(),
        core.cancel_transfer("missing-task").await.unwrap_err(),
        core.preview_share_files(PreviewShareRequest {
            share_url: "https://pan.baidu.com/s/1abc".to_string(),
            password: None,
            page: None,
            num: None,
        })
        .await
        .unwrap_err(),
        core.preview_share_dir(PreviewShareDirRequest {
            short_key: "1abc".to_string(),
            shareid: "s".to_string(),
            uk: "u".to_string(),
            bdstoken: "t".to_string(),
            dir: "/sub".to_string(),
            page: None,
            num: None,
            kind: Default::default(),
            token: None,
        })
        .await
        .unwrap_err(),
        core.cleanup_orphaned_temp_dirs(CleanupOrphanedQuery::default())
            .await
            .unwrap_err(),
        core.create_transfer(create_req(Some(123)))
            .await
            .unwrap_err(),
    ];
    for err in closed {
        assert_eq!(err.code, CoreErrorCode::Internal, "err={err:?}");
        assert_eq!(err.message, "Core 已关闭");
    }

    // 恢复工作目录后再清理临时目录（Windows 不允许删除仍在使用的当前目录）
    std::env::set_current_dir(&original_cwd).expect("恢复原始工作目录");
    drop(temp_root);
}
