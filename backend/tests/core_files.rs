//! 文件与网盘域 Core 用例集成测试（单测试串行，避免进程工作目录切换互相干扰）。
//!
//! 不 mock 百度的网络接口：覆盖无需登录即可判定的参数校验、未登录错误、
//! DTO 线缆兼容（默认值/字段形状）与 Core 关闭后的拒绝语义。

use baidu_netdisk_rust::core::files::{
    CreateFolderRequest, DeleteFilesRequest, DownloadUrlRequest, FileListRequest,
    FileOperationRequest, RenameFileRequest, SearchFilesRequest,
};
use baidu_netdisk_rust::core::{Core, CoreErrorCode, CoreInitOptions};
use baidu_netdisk_rust::netdisk::{FileOperationItem, OnDup, RenameItem};

fn file_list_req() -> FileListRequest {
    FileListRequest {
        dir: "/".into(),
        page: 1,
        page_size: 50,
        order: "name".into(),
        desc: false,
        uid: None,
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn core_file_usecases_validation_auth_and_dto_contract() {
    let original_cwd = std::env::current_dir().expect("读取原始工作目录");
    let temp_root = tempfile::tempdir().expect("创建临时目录");
    let home = temp_root.path().join("pcs-home");

    let core = Core::start(CoreInitOptions {
        home_dir: Some(home.to_string_lossy().to_string()),
    })
    .await
    .expect("Core 应在空数据目录上成功启动");

    // ── 搜索校验先于任何账号/网络访问（旧 HTTP 为 200 + code=400） ──
    let err = core
        .search_files(SearchFilesRequest {
            key: "   ".into(),
            page: 1,
            num: 100,
            recursion: 1,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "搜索关键词不能为空");

    let err = core
        .search_files(SearchFilesRequest {
            key: "x".repeat(256),
            page: 1,
            num: 100,
            recursion: 1,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "搜索关键词过长");

    // ── 空账号状态：未登录（旧 HTTP 为 200 + code=401，文案固定） ──
    let err = core.get_file_list(file_list_req()).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated);
    assert_eq!(err.message, "未登录或客户端未初始化");

    let err = core
        .get_download_url(DownloadUrlRequest {
            fs_id: 1,
            path: "/a.txt".into(),
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated);
    assert_eq!(err.message, "未登录或客户端未初始化");

    let err = core
        .delete_files(DeleteFilesRequest {
            paths: vec!["/a.txt".into()],
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated);
    assert_eq!(err.message, "未登录或客户端未初始化");

    // ── 创建目录：路径格式校验先于登录判定 ──
    let err = core
        .create_folder(CreateFolderRequest {
            path: "relative/dir".into(),
            uid: None,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "路径必须以 / 开头");

    let err = core
        .create_folder(CreateFolderRequest {
            path: "/ok".into(),
            uid: None,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated);
    assert_eq!(err.message, "未登录或客户端未初始化");

    // ── 删除参数校验 ──
    let err = core
        .delete_files(DeleteFilesRequest { paths: vec![] })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "路径列表不能为空");

    let err = core
        .delete_files(DeleteFilesRequest {
            paths: vec!["/ok".into(), "bad".into()],
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "路径必须以 / 开头: bad");

    // ── copy/move：空列表、根路径、加密命名保护与同父目录规则（均旧 code=400） ──
    let err = core
        .copy_files(FileOperationRequest {
            items: vec![],
            ondup: None,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "items 不能为空");

    let err = core
        .move_files(FileOperationRequest {
            items: vec![],
            ondup: None,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "items 不能为空");

    let err = core
        .copy_files(FileOperationRequest {
            items: vec![FileOperationItem {
                path: "/".into(),
                dest: "/b".into(),
                newname: "b".into(),
            }],
            ondup: None,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "源路径不能为根目录");

    // 加密文件（UUID.dat 形式）禁止 copy/move
    let encrypted_name = "01234567-89ab-cdef-0123-456789abcdef.dat";
    let err = core
        .copy_files(FileOperationRequest {
            items: vec![FileOperationItem {
                path: format!("/dir/{encrypted_name}"),
                dest: "/dst".into(),
                newname: encrypted_name.into(),
            }],
            ondup: None,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert!(err.message.starts_with("加密文件/文件夹禁止移动或复制: "));

    // copy 允许同父 + 改名；同父 + 同名被拒
    let ok_req = FileOperationRequest {
        items: vec![FileOperationItem {
            path: "/a/x.txt".into(),
            dest: "/a".into(),
            newname: "x_copy.txt".into(),
        }],
        ondup: Some(OnDup::Overwrite),
    };
    let err = core.copy_files(ok_req).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated);
    assert_eq!(err.message, "未登录或客户端未初始化");

    let err = core
        .copy_files(FileOperationRequest {
            items: vec![FileOperationItem {
                path: "/a/x.txt".into(),
                dest: "/a".into(),
                newname: "x.txt".into(),
            }],
            ondup: None,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert!(err.message.contains("同目录同名复制会与源文件冲突"));

    // move 同父拒绝、移入自身子目录拒绝；合法 dest 进入未登录分支
    let err = core
        .move_files(FileOperationRequest {
            items: vec![FileOperationItem {
                path: "/a/x.txt".into(),
                dest: "/a".into(),
                newname: "y.txt".into(),
            }],
            ondup: None,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert!(err.message.contains("重命名接口"));

    let err = core
        .move_files(FileOperationRequest {
            items: vec![FileOperationItem {
                path: "/a/folder".into(),
                dest: "/a/folder/sub".into(),
                newname: "folder".into(),
            }],
            ondup: None,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert!(err.message.contains("自己的子目录"));

    let err = core
        .move_files(FileOperationRequest {
            items: vec![FileOperationItem {
                path: "/a/folder".into(),
                dest: "/b".into(),
                newname: "folder".into(),
            }],
            ondup: None,
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated);

    // ── rename：归一化/根/id=0/文件名/加密命名保护的顺序与文案 ──
    let rename = |path: &str, newname: &str, id: u64| RenameFileRequest {
        item: RenameItem {
            path: path.into(),
            newname: newname.into(),
            id,
        },
    };

    let err = core.rename_file(rename("", "y.txt", 1)).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "路径不能为空");

    let err = core.rename_file(rename("/", "y.txt", 1)).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "源路径不能为根目录");

    let err = core.rename_file(rename("/a/x.txt", "y.txt", 0)).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert_eq!(err.message, "fs_id 不能为 0");

    let err = core.rename_file(rename("/a/x.txt", "", 1)).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert!(!err.message.is_empty());

    let err = core
        .rename_file(rename("/a/01234567-89ab-cdef-0123-456789abcdef.dat", "y.txt", 1))
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert!(err.message.starts_with("加密文件/文件夹禁止重命名: "));

    let err = core.rename_file(rename("/a/x.txt", "y.txt", 99)).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated);
    assert_eq!(err.message, "未登录或客户端未初始化");

    // ── DTO 线缆兼容：旧客户端请求（缺省/显式字段/别名）可直接反序列化 ──
    let req: FileListRequest = serde_json::from_value(serde_json::json!({})).unwrap();
    assert_eq!((req.dir.as_str(), req.page, req.page_size, req.order.as_str(), req.desc),
               ("/", 1, 50, "name", false));
    let req: FileListRequest = serde_json::from_value(serde_json::json!({
        "dir": "/docs", "page": 2, "page_size": 100, "order": "time", "desc": true, "uid": 9
    }))
    .unwrap();
    assert_eq!(req.uid, Some(9));

    // ── 关闭后 Core 方法统一拒绝（新用例的 ensure_running 语义） ──
    core.shutdown().await.expect("关闭 Core");
    let err = core.get_file_list(file_list_req()).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::Internal);
    assert_eq!(err.message, "Core 已关闭");

    // 恢复工作目录后再清理临时目录（Windows 不允许删除仍在使用的当前目录）
    std::env::set_current_dir(&original_cwd).expect("恢复原始工作目录");
    drop(temp_root);
}
