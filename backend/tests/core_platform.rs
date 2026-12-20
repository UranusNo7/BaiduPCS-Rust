//! 本地文件系统 / 本地文件 / 系统能力域 Core 集成测试。
//!
//! 在隔离的临时数据目录、空账号状态下验证 8 个用例（4 个 `/fs/*`、2 个 `/local-files*`、
//! 2 个 `/system/open-folder`）的：
//! - Core 门面与旧 HTTP 适配器的响应形状（HTTP 状态码、`ApiResponse`、FS 错误体、字段省略）；
//! - 临时目录内的真实列目录/分页/校验/删除行为与越界保护；
//! - `open-folder` 的来源限制（loopback / 代理头）与错误分支（空路径、不存在路径），
//!   **不调用真实打开资源管理器的成功分支**；
//! - Core 关闭后的 `ensure_running` 守卫。
//!
//! 与其它 `core_*.rs` 相同：`Core::start` 通过切换进程工作目录注入数据目录，且进程内只允许
//! 一个 Core，因此本文件只保留一个测试函数，串行执行。

use std::net::SocketAddr;
use std::path::Path;

use axum::extract::{ConnectInfo, Query, State};
use axum::http::{HeaderMap, HeaderValue};
use axum::response::IntoResponse;
use axum::Json;
use baidu_netdisk_rust::core::filesystem::{
    FilesystemErrorCode, GotoRequest, ListRequest, SortField, SortOrder, ValidateRequest,
};
use baidu_netdisk_rust::core::local_files::{
    DeleteLocalFilesRequest, LocalFileListQuery,
};
use baidu_netdisk_rust::core::system::{
    self as core_system, OpenFolderOrigin, OpenFolderRequest, REMOTE_ONLY_REASON,
};
use baidu_netdisk_rust::core::{Core, CoreErrorCode, CoreInitOptions};
use baidu_netdisk_rust::filesystem::EntryType;
use baidu_netdisk_rust::server::handlers::{filesystem, local_files, system};
use serde_json::{json, Value};

async fn json_body(resp: axum::response::Response) -> Value {
    let bytes = axum::body::to_bytes(resp.into_body(), 1024 * 1024)
        .await
        .expect("读取响应体");
    serde_json::from_slice(&bytes).expect("响应体应为 JSON")
}

async fn status_and_json(resp: axum::response::Response) -> (u16, Value) {
    let status = resp.status().as_u16();
    (status, json_body(resp).await)
}

/// 与 `filesystem::guard::strip_extended_length_prefix` 一致，便于比较路径字符串。
fn plain_path(p: &Path) -> String {
    let s = p.canonicalize().unwrap().to_string_lossy().into_owned();
    #[cfg(target_os = "windows")]
    {
        if let Some(rest) = s.strip_prefix(r"\\?\UNC\") {
            return format!(r"\\{}", rest);
        }
        if let Some(rest) = s.strip_prefix(r"\\?\") {
            return rest.to_string();
        }
    }
    s
}

fn fs_list(path: impl Into<String>) -> ListRequest {
    ListRequest {
        path: path.into(),
        page: 0,
        page_size: 100,
        sort_field: SortField::Name,
        sort_order: SortOrder::Asc,
        keyword: None,
    }
}

fn local_query(path: impl Into<String>) -> LocalFileListQuery {
    LocalFileListQuery {
        path: path.into(),
        page: 0,
        page_size: 100,
        sort_field: SortField::Name,
        sort_order: SortOrder::Asc,
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn platform_core_use_cases_and_http_adapters_keep_legacy_semantics() {
    let original_cwd = std::env::current_dir().expect("读取原始工作目录");
    let temp_root = tempfile::tempdir().expect("创建临时目录");
    let root = temp_root.path().to_path_buf();
    let home = root.join("pcs-home");

    // ------------------------------------------------------------------
    // 准备仅位于临时根目录下的测试夹具
    // ------------------------------------------------------------------
    let allowed = root.join("allowed");
    let docs = allowed.join("docs");
    let docs_sub = docs.join("sub");
    let forbidden = root.join("forbidden");
    let downloads = root.join("downloads");
    let downloads_folder = downloads.join("folder");
    let outside = root.join("outside");
    for dir in [
        &docs_sub,
        &forbidden,
        &downloads_folder,
        &outside,
    ] {
        std::fs::create_dir_all(dir).unwrap();
    }
    let note = allowed.join("note.txt");
    let doc_a = docs.join("a.txt");
    let doc_b = docs_sub.join("b.txt");
    std::fs::write(&note, b"note").unwrap();
    std::fs::write(&doc_a, b"a").unwrap();
    std::fs::write(&doc_b, b"bb").unwrap();
    std::fs::write(forbidden.join("secret.txt"), b"secret").unwrap();
    std::fs::write(downloads.join("file1.txt"), b"1").unwrap();
    std::fs::write(downloads.join("file2.txt"), b"22").unwrap();
    std::fs::write(downloads_folder.join("child.bin"), b"333").unwrap();
    std::fs::write(outside.join("outside.txt"), b"out").unwrap();

    let core = Core::start(CoreInitOptions {
        home_dir: Some(home.to_string_lossy().to_string()),
    })
    .await
    .expect("Core 应在空数据目录上成功启动");
    let state = core.state().clone();

    // 仅在内存中改写配置（不落盘），把白名单/下载目录限定在临时目录内。
    {
        let mut cfg = state.config.write().await;
        cfg.filesystem.allowed_paths = vec![allowed.to_string_lossy().to_string()];
        cfg.filesystem.default_path = Some(allowed.to_string_lossy().to_string());
        cfg.filesystem.show_hidden = false;
        cfg.filesystem.follow_symlinks = false;
        cfg.download.download_dir = downloads.clone();
    }

    let allowed_str = allowed.to_string_lossy().to_string();
    let docs_str = docs.to_string_lossy().to_string();
    let forbidden_str = forbidden.to_string_lossy().to_string();

    // ==================================================================
    // 1. GET /fs/list
    // ==================================================================
    {
        let resp = filesystem::list_directory(State(state.clone()), Query(fs_list(&docs_str)))
            .await
            .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 200);
        assert_eq!(body["code"], 0);
        assert_eq!(body["message"], "Success");
        let data = &body["data"];
        assert_eq!(data["currentPath"], plain_path(&docs));
        assert_eq!(data["parentPath"], plain_path(&allowed));
        assert_eq!(data["total"], 2);
        assert_eq!(data["page"], 0);
        assert_eq!(data["pageSize"], 100);
        assert_eq!(data["hasMore"], false);
        assert_eq!(data["entries"][0]["name"], "sub");
        assert_eq!(data["entries"][0]["entryType"], "directory");
        assert!(data["entries"][0]["size"].is_null());
        assert_eq!(data["entries"][1]["name"], "a.txt");
        assert_eq!(data["entries"][1]["entryType"], "file");
        assert_eq!(data["entries"][1]["size"], 1);
        assert_eq!(data["entries"][1]["path"], plain_path(&doc_a));
        assert!(data["entries"][1]["createdAt"].is_string());
        assert!(data["entries"][1]["updatedAt"].is_string());
        assert!(data["entries"][1]["icon"].is_string());
        // Windows 无 permissionInfo，Unix 有（形状保持可选）
        #[cfg(target_os = "windows")]
        assert!(data.get("permissionInfo").is_none());

        // 分页选项透传
        let mut req = fs_list(&docs_str);
        req.page_size = 1;
        let resp = filesystem::list_directory(State(state.clone()), Query(req))
            .await
            .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 200);
        assert_eq!(body["data"]["pageSize"], 1);
        assert_eq!(body["data"]["total"], 2);
        assert_eq!(body["data"]["hasMore"], true);
        assert_eq!(body["data"]["entries"].as_array().unwrap().len(), 1);
        assert_eq!(body["data"]["entries"][0]["name"], "sub");
    }

    // ==================================================================
    // 2. /fs/* 错误映射：状态码 + 旧 `{code,message,path?}` 错误体
    // ==================================================================
    {
        // 白名单外 → 403 + 50001，path 为原始请求路径
        let resp = filesystem::list_directory(State(state.clone()), Query(fs_list(&forbidden_str)))
            .await
            .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 403);
        assert_eq!(
            body,
            json!({
                "code": 50001,
                "message": "路径不在允许访问的范围内",
                "path": forbidden_str
            })
        );

        // 穿越 → 400 + 50007
        let traversal = format!("{}/../forbidden", allowed_str);
        let resp = filesystem::list_directory(State(state.clone()), Query(fs_list(&traversal)))
            .await
            .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 400);
        assert_eq!(
            body,
            json!({
                "code": 50007,
                "message": "检测到路径穿越攻击",
                "path": traversal
            })
        );

        // 文件而非目录 → 400 + 50009
        let note_str = note.to_string_lossy().to_string();
        let resp = filesystem::list_directory(State(state.clone()), Query(fs_list(&note_str)))
            .await
            .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 400);
        assert_eq!(
            body,
            json!({
                "code": 50009,
                "message": "指定路径不是目录",
                "path": note_str
            })
        );

        // 不存在的路径 → 404 + 50002
        let missing = allowed.join("missing-dir");
        let missing_str = missing.to_string_lossy().to_string();
        let resp = filesystem::list_directory(State(state.clone()), Query(fs_list(&missing_str)))
            .await
            .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 404);
        assert_eq!(
            body,
            json!({
                "code": 50002,
                "message": "目录不存在",
                "path": missing_str
            })
        );
    }

    // ==================================================================
    // 3. GET /fs/goto + /fs/validate
    // ==================================================================
    {
        let resp = filesystem::goto_path(
            State(state.clone()),
            Query(GotoRequest {
                path: docs_str.clone(),
            }),
        )
        .await
        .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 200);
        assert_eq!(body["code"], 0);
        assert_eq!(body["message"], "Success");
        assert_eq!(
            body["data"],
            json!({
                "valid": true,
                "resolvedPath": plain_path(&docs),
                "entryType": "directory",
                "message": null
            })
        );

        let missing_str = allowed.join("absent").to_string_lossy().to_string();
        let resp = filesystem::goto_path(
            State(state.clone()),
            Query(GotoRequest {
                path: missing_str.clone(),
            }),
        )
        .await
        .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 200);
        assert_eq!(
            body["data"],
            json!({
                "valid": false,
                "resolvedPath": missing_str,
                "entryType": null,
                "message": format!("目录不存在: {}", missing_str)
            })
        );

        let note_str = note.to_string_lossy().to_string();
        let resp = filesystem::validate_path(
            State(state.clone()),
            Query(ValidateRequest {
                path: note_str.clone(),
                entry_type: Some(EntryType::File),
            }),
        )
        .await
        .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 200);
        assert_eq!(
            body["data"],
            json!({
                "valid": true,
                "exists": true,
                "entryType": "file",
                "message": null
            })
        );

        let resp = filesystem::validate_path(
            State(state.clone()),
            Query(ValidateRequest {
                path: docs_str.clone(),
                entry_type: Some(EntryType::File),
            }),
        )
        .await
        .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 200);
        assert_eq!(body["code"], 0);
        assert_eq!(
            body["data"],
            json!({
                "valid": false,
                "exists": true,
                "entryType": "directory",
                "message": "期望类型为文件，但实际不是"
            })
        );
    }

    // ==================================================================
    // 4. GET /fs/roots
    // ==================================================================
    {
        let resp = filesystem::get_roots(State(state.clone()))
            .await
            .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 200);
        assert_eq!(body["code"], 0);
        assert_eq!(body["message"], "Success");
        assert_eq!(body["data"]["defaultPath"], plain_path(&allowed));
        let roots = body["data"]["roots"].as_array().unwrap();
        assert_eq!(roots.len(), 1);
        assert_eq!(roots[0]["name"], "allowed");
        assert_eq!(roots[0]["entryType"], "directory");
        assert_eq!(roots[0]["path"], plain_path(&allowed));
    }

    // ==================================================================
    // 5. GET /local-files（失败仍是 HTTP 200 + 业务码 500）
    // ==================================================================
    {
        let resp = local_files::list_local_files(State(state.clone()), Query(local_query("")))
            .await
            .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 200);
        assert_eq!(body["code"], 0);
        assert_eq!(body["message"], "Success");
        let data = &body["data"];
        assert_eq!(data["currentPath"], plain_path(&downloads));
        assert!(data["parentPath"].is_null());
        assert_eq!(data["total"], 3);
        assert_eq!(data["page"], 0);
        assert_eq!(data["pageSize"], 100);
        assert_eq!(data["hasMore"], false);
        assert_eq!(data["entries"][0]["name"], "folder");
        assert_eq!(data["entries"][0]["entryType"], "directory");
        assert_eq!(data["entries"][1]["name"], "file1.txt");
        assert_eq!(data["entries"][2]["name"], "file2.txt");

        // 分页选项
        let mut q = local_query("");
        q.page_size = 1;
        let resp = local_files::list_local_files(State(state.clone()), Query(q))
            .await
            .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 200);
        assert_eq!(body["code"], 0);
        assert_eq!(body["data"]["pageSize"], 1);
        assert_eq!(body["data"]["total"], 3);
        assert_eq!(body["data"]["hasMore"], true);
        assert_eq!(body["data"]["entries"].as_array().unwrap().len(), 1);

        // 显式子目录
        let folder_str = downloads_folder.to_string_lossy().to_string();
        let resp = local_files::list_local_files(
            State(state.clone()),
            Query(local_query(&folder_str)),
        )
        .await
        .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 200);
        assert_eq!(body["data"]["currentPath"], plain_path(&downloads_folder));
        assert_eq!(body["data"]["parentPath"], plain_path(&downloads));
        assert_eq!(body["data"]["entries"][0]["name"], "child.bin");

        // 白名单外：HTTP 200 + {code:500,message:"列出本地文件失败: ..."}，省略 data
        let outside_str = outside.to_string_lossy().to_string();
        let resp = local_files::list_local_files(
            State(state.clone()),
            Query(local_query(&outside_str)),
        )
        .await
        .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 200);
        assert_eq!(
            body,
            json!({
                "code": 500,
                "message": format!("列出本地文件失败: 路径不在允许访问的范围内: {}", outside_str)
            })
        );
        assert!(body.get("data").is_none());
    }

    // ==================================================================
    // 6. POST /local-files/delete
    // ==================================================================
    {
        // 空列表 → HTTP 200 + code 400
        let resp = local_files::delete_local_files(
            State(state.clone()),
            Json(DeleteLocalFilesRequest { paths: vec![] }),
        )
        .await
        .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 200);
        assert_eq!(body, json!({"code": 400, "message": "路径列表不能为空"}));

        // 混合：下载目录内文件 + 目录成功；越界、穿越、不存在进 failed_paths
        let del_file = downloads.join("del-file.txt");
        let del_dir = downloads.join("del-dir");
        std::fs::write(&del_file, b"del").unwrap();
        std::fs::create_dir_all(del_dir.join("nested")).unwrap();
        std::fs::write(del_dir.join("nested").join("x.txt"), b"x").unwrap();
        let keep_file = downloads.join("keep.txt");
        std::fs::write(&keep_file, b"keep").unwrap();
        let outside_file = outside.join("outside.txt");

        let outside_str = outside_file.to_string_lossy().to_string();
        let traversal_str = format!(
            "{}/../outside/outside.txt",
            downloads.canonicalize().unwrap().to_string_lossy()
        );
        let missing_str = downloads.join("missing.txt").to_string_lossy().to_string();
        let paths = vec![
            del_file.to_string_lossy().to_string(),
            del_dir.to_string_lossy().to_string(),
            outside_str.clone(),
            traversal_str.clone(),
            missing_str.clone(),
        ];
        let resp = local_files::delete_local_files(
            State(state.clone()),
            Json(DeleteLocalFilesRequest { paths }),
        )
        .await
        .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 200);
        assert_eq!(
            body,
            json!({
                "code": 0,
                "message": "Success",
                "data": {
                    "deleted_count": 2,
                    "failed_paths": [outside_str, traversal_str, missing_str]
                }
            })
        );
        assert!(!del_file.exists());
        assert!(!del_dir.exists());
        assert!(keep_file.exists());
        assert!(outside_file.exists(), "越界文件绝不能被删除");
    }

    // ==================================================================
    // 7. GET /system/open-folder：loopback / 代理头 / 桌面环境
    // ==================================================================
    let local_peer: SocketAddr = "127.0.0.1:50000".parse().unwrap();
    let remote_origin = OpenFolderOrigin::default();
    let host_cap = core_system::host_open_folder_capability();
    {
        // 本机来源（无代理头）→ 与宿主能力一致（桌面可用时 supported=true, 省略 reason）
        let resp = system::get_open_folder_capability(
            Some(ConnectInfo(local_peer)),
            HeaderMap::new(),
        )
        .await
        .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 200);
        assert_eq!(body["code"], 0);
        assert_eq!(body["message"], "Success");
        assert_eq!(body["data"], serde_json::to_value(&host_cap).unwrap());
        #[cfg(all(target_os = "windows", not(target_os = "macos")))]
        {
            // 本机 Windows 测试环境（非 Docker）：应支持
            if core_system::desktop_unavailable_reason().is_none() {
                assert_eq!(body["data"], json!({"supported": true}));
            }
        }

        // 无对端信息（远程/未知）→ 按旧顺序：桌面不可用先报环境原因，否则报来源限制
        let resp = system::get_open_folder_capability(None, HeaderMap::new())
            .await
            .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 200);
        assert_eq!(body["code"], 0);
        let expected = core_system::get_open_folder_capability(&remote_origin);
        assert!(!expected.supported);
        assert_eq!(body["data"], serde_json::to_value(&expected).unwrap());
        if core_system::desktop_unavailable_reason().is_none() {
            assert_eq!(body["data"]["reason"], REMOTE_ONLY_REASON);
        }

        // 本机对端 + 同机反代转发远程客户端 → 仍视为远程
        let mut headers = HeaderMap::new();
        headers.insert(
            "x-forwarded-for",
            HeaderValue::from_static("192.168.1.9, 127.0.0.1"),
        );
        let resp = system::get_open_folder_capability(Some(ConnectInfo(local_peer)), headers)
            .await
            .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 200);
        assert_eq!(body["data"]["supported"], false);
        if core_system::desktop_unavailable_reason().is_none() {
            assert_eq!(body["data"]["reason"], REMOTE_ONLY_REASON);
        }

        // 本机对端 + loopback 代理头 → 视为本机
        let mut headers = HeaderMap::new();
        headers.insert("x-forwarded-for", HeaderValue::from_static("127.0.0.1"));
        headers.insert("x-real-ip", HeaderValue::from_static("::1"));
        let resp = system::get_open_folder_capability(Some(ConnectInfo(local_peer)), headers)
            .await
            .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 200);
        assert_eq!(body["data"], serde_json::to_value(&host_cap).unwrap());
    }

    // ==================================================================
    // 8. POST /system/open-folder：只验证不会触达 spawn 的错误分支
    // ==================================================================
    {
        // 远程来源 → HTTP 200 + code 403 + 能力检测得到的 reason
        let resp = system::open_local_folder(
            None,
            HeaderMap::new(),
            Json(OpenFolderRequest {
                path: "/definitely-not-used".to_string(),
            }),
        )
        .await
        .into_response();
        let (status, body) = status_and_json(resp).await;
        assert_eq!(status, 200);
        let expected_reason = core_system::get_open_folder_capability(&remote_origin)
            .reason
            .expect("远程来源必然不支持");
        assert_eq!(body, json!({"code": 403, "message": expected_reason}));
        assert!(body.get("data").is_none());

        if let Some(desktop_reason) = core_system::desktop_unavailable_reason() {
            // 桌面环境不可用：本机来源也在能力门禁处 403，不会走到路径校验/进程启动
            let resp = system::open_local_folder(
                Some(ConnectInfo(local_peer)),
                HeaderMap::new(),
                Json(OpenFolderRequest {
                    path: "/definitely-not-used".to_string(),
                }),
            )
            .await
            .into_response();
            let (status, body) = status_and_json(resp).await;
            assert_eq!(status, 200);
            assert_eq!(body, json!({"code": 403, "message": desktop_reason}));
        } else {
            // 桌面可用（本机 Windows 测试环境）：空/空白路径 → 400
            let resp = system::open_local_folder(
                Some(ConnectInfo(local_peer)),
                HeaderMap::new(),
                Json(OpenFolderRequest {
                    path: "   ".to_string(),
                }),
            )
            .await
            .into_response();
            let (status, body) = status_and_json(resp).await;
            assert_eq!(status, 200);
            assert_eq!(body, json!({"code": 400, "message": "路径不能为空"}));

            // 不存在的路径 → 404（绝不传入真实存在的目录，避免启动资源管理器）
            let missing = root.join("open-missing-dir");
            let missing_str = missing.to_string_lossy().to_string();
            let resp = system::open_local_folder(
                Some(ConnectInfo(local_peer)),
                HeaderMap::new(),
                Json(OpenFolderRequest {
                    path: format!("  {}  ", missing_str),
                }),
            )
            .await
            .into_response();
            let (status, body) = status_and_json(resp).await;
            assert_eq!(status, 200);
            assert_eq!(
                body,
                json!({
                    "code": 404,
                    "message": format!("路径不存在: {}", missing_str)
                })
            );

            // 非法路径（若平台对 NUL 报错）→ 400「无效路径: ...」
            if let Err(abs_err) = std::path::absolute("bad\0path") {
                let resp = system::open_local_folder(
                    Some(ConnectInfo(local_peer)),
                    HeaderMap::new(),
                    Json(OpenFolderRequest {
                        path: "bad\0path".to_string(),
                    }),
                )
                .await
                .into_response();
                let (status, body) = status_and_json(resp).await;
                assert_eq!(status, 200);
                assert_eq!(
                    body,
                    json!({"code": 400, "message": format!("无效路径: {}", abs_err)})
                );
            }
        }
    }

    // ==================================================================
    // 9. Core 门面用例（FFI 同路径）+ 关闭后的 ensure_running 守卫
    // ==================================================================
    {
        // /fs/*
        let listed = core
            .list_directory(fs_list(&docs_str))
            .await
            .expect("Core 列目录应成功");
        assert_eq!(listed.total, 2);
        assert_eq!(listed.current_path, plain_path(&docs));

        let err = core
            .list_directory(fs_list(&forbidden_str))
            .await
            .expect_err("白名单外应失败");
        assert_eq!(err.code, FilesystemErrorCode::PathNotAllowed);
        assert_eq!(err.code.legacy_code(), 50001);
        assert_eq!(err.message, "路径不在允许访问的范围内");
        assert_eq!(err.path.as_deref(), Some(forbidden_str.as_str()));

        let goto = core
            .goto_path(GotoRequest {
                path: docs_str.clone(),
            })
            .await
            .expect("Core goto 应成功");
        assert!(goto.valid);
        assert_eq!(goto.entry_type, Some(EntryType::Directory));

        let validate = core
            .validate_path(ValidateRequest {
                path: note.to_string_lossy().to_string(),
                entry_type: Some(EntryType::File),
            })
            .await
            .expect("Core validate 应成功");
        assert!(validate.valid);
        assert_eq!(validate.entry_type, Some(EntryType::File));

        let roots = core.get_roots().await.expect("Core roots 应成功");
        assert_eq!(roots.roots.len(), 1);
        assert_eq!(roots.roots[0].path, plain_path(&allowed));
        assert_eq!(roots.default_path.as_deref(), Some(plain_path(&allowed).as_str()));

        // /local-files*
        let listed = core
            .list_local_files(local_query(""))
            .await
            .expect("Core 本地文件列表应成功");
        // folder + file1.txt + file2.txt + 前一步保留的 keep.txt
        assert_eq!(listed.total, 4);
        assert_eq!(listed.current_path, plain_path(&downloads));

        let err = core
            .list_local_files(local_query(outside.to_string_lossy().into_owned()))
            .await
            .expect_err("下载目录外应失败");
        assert_eq!(err.code, CoreErrorCode::Internal);
        assert!(err.message.starts_with("列出本地文件失败: "));
        assert!(err.message.contains("路径不在允许访问的范围内"));

        let err = core
            .delete_local_files(DeleteLocalFilesRequest { paths: vec![] })
            .await
            .expect_err("空路径列表应失败");
        assert_eq!(err.code, CoreErrorCode::InvalidArgument);
        assert_eq!(err.message, "路径列表不能为空");

        let core_del_file = downloads.join("core-delete.txt");
        std::fs::write(&core_del_file, b"d").unwrap();
        let data = core
            .delete_local_files(DeleteLocalFilesRequest {
                paths: vec![core_del_file.to_string_lossy().to_string()],
            })
            .await
            .expect("Core 删除应成功");
        assert_eq!(data.deleted_count, 1);
        assert!(data.failed_paths.is_empty());
        assert!(!core_del_file.exists());

        // /system/open-folder*
        let cap = core
            .get_open_folder_capability()
            .await
            .expect("Core 能力探测应成功");
        assert_eq!(cap, host_cap);

        let err = core
            .open_local_folder(OpenFolderRequest {
                path: "   ".to_string(),
            })
            .await
            .expect_err("空路径应失败");
        if core_system::desktop_unavailable_reason().is_some() {
            assert_eq!(err.code, 403);
            assert_eq!(err.message, host_cap.reason.unwrap());
        } else {
            assert_eq!(err.code, 400);
            assert_eq!(err.message, "路径不能为空");
        }

        // ------------------------------------------------------------------
        // 关闭 Core 后：所有门面方法（含纯能力探测）都被 ensure_running 拦截
        // ------------------------------------------------------------------
        core.shutdown().await.expect("关闭 Core");

        let err = core.list_directory(fs_list(&docs_str)).await.unwrap_err();
        assert_eq!(err.code, FilesystemErrorCode::CoreUnavailable);
        assert_eq!(err.code.legacy_code(), 50000);
        assert_eq!(err.message, "Core 已关闭");
        let err = core.goto_path(GotoRequest { path: docs_str.clone() }).await.unwrap_err();
        assert_eq!(err.code, FilesystemErrorCode::CoreUnavailable);
        let err = core
            .validate_path(ValidateRequest {
                path: docs_str.clone(),
                entry_type: None,
            })
            .await
            .unwrap_err();
        assert_eq!(err.code, FilesystemErrorCode::CoreUnavailable);
        let err = core.get_roots().await.unwrap_err();
        assert_eq!(err.code, FilesystemErrorCode::CoreUnavailable);

        let err = core.list_local_files(local_query("")).await.unwrap_err();
        assert_eq!(err.code, CoreErrorCode::Internal);
        assert_eq!(err.message, "Core 已关闭");
        let err = core
            .delete_local_files(DeleteLocalFilesRequest { paths: vec![] })
            .await
            .unwrap_err();
        assert_eq!(err.code, CoreErrorCode::Internal);
        assert_eq!(err.message, "Core 已关闭");

        let err = core.get_open_folder_capability().await.unwrap_err();
        assert_eq!(err.code, 500);
        assert_eq!(err.message, "Core 已关闭");
        let err = core
            .open_local_folder(OpenFolderRequest {
                path: "   ".to_string(),
            })
            .await
            .unwrap_err();
        assert_eq!(err.code, 500);
        assert_eq!(err.message, "Core 已关闭");
    }

    std::env::set_current_dir(&original_cwd).expect("恢复原始工作目录");
    drop(temp_root);
}
