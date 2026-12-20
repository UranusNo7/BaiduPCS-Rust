//! 离线下载域 Core / HTTP 适配器集成测试。
//!
//! 在隔离的临时数据目录、空账号状态下验证：
//! 1. `Core` 门面 7 个用例对 `CoreError` 的分类与文案（未登录 401 / 跨账号拒绝 400 /
//!    客户端懒加载失败 500 / shutdown 后 Internal）；
//! 2. 旧 HTTP 契约：7 个 handler 在未登录、跨账号、客户端构造失败时仍返回
//!    `Ok(Json(ApiResponse { code, message }))`（无 `data` 字段，HTTP 200），
//!    `uid` / `owner_uid` alias 一致。路由注册未改动（由 `cargo check --bins` 覆盖）。
//!
//! 与其它 Core 集成测试相同：`Core::start` 通过切换进程工作目录注入数据目录，
//! 且进程内只允许一个 Core，因此本文件只保留一个测试函数，保持串行。
//! 需要真实百度网络的成功路径不在本测试覆盖范围（`NetdiskClient` 无 mock 端口）。

use axum::extract::{Path, State};
use axum::Json;
use baidu_netdisk_rust::auth::Uid;
use baidu_netdisk_rust::core::cloud_dl::{AddTaskRequest, NOT_LOGGED_IN_MESSAGE};
use baidu_netdisk_rust::core::{Core, CoreErrorCode, CoreInitOptions};
use baidu_netdisk_rust::server::handlers::cloud_dl;
use serde_json::json;

fn add_req(uid: Option<u64>) -> AddTaskRequest {
    AddTaskRequest {
        source_url: "http://example.com/file.zip".to_string(),
        save_path: "/".to_string(),
        auto_download: false,
        local_download_path: None,
        ask_download_path: false,
        uid,
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn cloud_dl_core_use_cases_and_http_adapter_keep_legacy_contract() {
    let original_cwd = std::env::current_dir().expect("读取原始工作目录");
    let temp_root = tempfile::tempdir().expect("创建临时目录");
    let home = temp_root.path().join("pcs-home");

    let core = Core::start(CoreInitOptions {
        home_dir: Some(home.to_string_lossy().to_string()),
    })
    .await
    .expect("Core 应在空数据目录上成功启动");

    // ==================================================================
    // 一、Core 门面：未登录（无 active_uid）→ NotAuthenticated（旧 401）
    // ==================================================================
    let err = core.add_cloud_dl_task(add_req(None)).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated, "err={err:?}");
    assert_eq!(err.message, NOT_LOGGED_IN_MESSAGE);
    assert_eq!(err.message, "未登录或客户端未初始化");

    for err in [
        core.list_cloud_dl_tasks().await.unwrap_err(),
        core.refresh_cloud_dl_tasks().await.unwrap_err(),
        core.clear_cloud_dl_tasks().await.unwrap_err(),
        core.query_cloud_dl_task(123).await.unwrap_err(),
        core.delete_cloud_dl_task(123).await.unwrap_err(),
        core.cancel_cloud_dl_task(123).await.unwrap_err(),
    ] {
        assert_eq!(err.code, CoreErrorCode::NotAuthenticated, "err={err:?}");
        assert_eq!(err.message, "未登录或客户端未初始化");
    }

    // 未登录时显式 uid 也不放行（先读 active_uid → 401，不会走到跨账号 400）
    let err = core
        .add_cloud_dl_task(add_req(Some(9999)))
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated, "err={err:?}");

    // ==================================================================
    // 二、Core 门面：有 active_uid 但账号不存在 / 客户端缺失
    // ==================================================================
    *core.state().active_uid.write().await = Some(Uid::new(4242));

    // 显式 uid != active → InvalidArgument（旧 400），文案保留两个 uid
    let err = core
        .add_cloud_dl_task(add_req(Some(9999)))
        .await
        .unwrap_err();
    assert_eq!(err.code, CoreErrorCode::InvalidArgument, "err={err:?}");
    assert_eq!(
        err.message,
        "离线下载只能在当前账号下创建 (当前账号 uid=4242, 请求 uid=9999)"
    );

    // uid 缺省 / 等于 active：进入懒加载 client；账号不在 AccountManager → Internal（旧 500）
    for uid in [None, Some(4242)] {
        let err = core.add_cloud_dl_task(add_req(uid)).await.unwrap_err();
        assert_eq!(err.code, CoreErrorCode::Internal, "uid={uid:?} err={err:?}");
        assert_eq!(
            err.message,
            "无法构造目标账号客户端: 账号 uid=4242 不存在于 AccountManager"
        );
    }

    // 有 active_uid 但 client_pool 无客户端：list/query/refresh/cancel/delete/clear → 401
    for err in [
        core.list_cloud_dl_tasks().await.unwrap_err(),
        core.refresh_cloud_dl_tasks().await.unwrap_err(),
        core.query_cloud_dl_task(123).await.unwrap_err(),
        core.cancel_cloud_dl_task(123).await.unwrap_err(),
        core.delete_cloud_dl_task(123).await.unwrap_err(),
        core.clear_cloud_dl_tasks().await.unwrap_err(),
    ] {
        assert_eq!(err.code, CoreErrorCode::NotAuthenticated, "err={err:?}");
        assert_eq!(err.message, "未登录或客户端未初始化");
    }

    // ==================================================================
    // 三、HTTP 适配器：7 个 handler 直接调用，旧 ApiResponse 形状（HTTP 200 业务错）
    // ==================================================================
    let state = core.state().clone();

    // 先回到“未登录”状态（active_uid = None）验证全部 7 个 handler 的 401 形状
    *state.active_uid.write().await = None;
    let add_body: AddTaskRequest =
        serde_json::from_value(json!({ "source_url": "http://example.com/file.zip" }))
            .expect("请求体应可反序列化");
    let Json(resp) = cloud_dl::add_task(State(state.clone()), Json(add_body))
        .await
        .expect("add_task 旧契约始终返回 Ok(Json(..))");
    let value = serde_json::to_value(&resp).unwrap();
    assert_eq!(value["code"], 401, "body={value}");
    assert_eq!(value["message"], "未登录或客户端未初始化");
    assert!(
        value.get("data").is_none(),
        "错误响应不应输出 data: {value}"
    );

    let Json(resp) = cloud_dl::list_tasks(State(state.clone())).await.unwrap();
    let value = serde_json::to_value(&resp).unwrap();
    assert_eq!(value["code"], 401);
    assert_eq!(value["message"], "未登录或客户端未初始化");
    assert!(value.get("data").is_none());

    let Json(resp) = cloud_dl::clear_tasks(State(state.clone())).await.unwrap();
    let value = serde_json::to_value(&resp).unwrap();
    assert_eq!(value["code"], 401);
    assert_eq!(value["message"], "未登录或客户端未初始化");
    assert!(value.get("data").is_none());

    let Json(resp) = cloud_dl::refresh_tasks(State(state.clone())).await.unwrap();
    let value = serde_json::to_value(&resp).unwrap();
    assert_eq!(value["code"], 401);
    assert_eq!(value["message"], "未登录或客户端未初始化");
    assert!(value.get("data").is_none());

    let Json(resp) = cloud_dl::query_task(State(state.clone()), Path(123i64))
        .await
        .unwrap();
    let value = serde_json::to_value(&resp).unwrap();
    assert_eq!(value["code"], 401);
    assert_eq!(value["message"], "未登录或客户端未初始化");
    assert!(value.get("data").is_none());

    let Json(resp) = cloud_dl::delete_task(State(state.clone()), Path(123i64))
        .await
        .unwrap();
    let value = serde_json::to_value(&resp).unwrap();
    assert_eq!(value["code"], 401);
    assert_eq!(value["message"], "未登录或客户端未初始化");
    assert!(value.get("data").is_none());

    let Json(resp) = cloud_dl::cancel_task(State(state.clone()), Path(123i64))
        .await
        .unwrap();
    let value = serde_json::to_value(&resp).unwrap();
    assert_eq!(value["code"], 401);
    assert_eq!(value["message"], "未登录或客户端未初始化");
    assert!(value.get("data").is_none());

    // --- 有 active_uid 后：跨账号创建 code 400；uid / owner_uid alias 行为一致 ---
    *state.active_uid.write().await = Some(Uid::new(4242));
    for body in [
        json!({ "source_url": "http://example.com/file.zip", "uid": 9999 }),
        json!({ "source_url": "http://example.com/file.zip", "owner_uid": 9999 }),
    ] {
        let req: AddTaskRequest = serde_json::from_value(body).expect("请求体应可反序列化");
        let Json(resp) = cloud_dl::add_task(State(state.clone()), Json(req))
            .await
            .unwrap();
        let value = serde_json::to_value(&resp).unwrap();
        assert_eq!(value["code"], 400, "body={value}");
        assert_eq!(
            value["message"],
            "离线下载只能在当前账号下创建 (当前账号 uid=4242, 请求 uid=9999)"
        );
        assert!(value.get("data").is_none());
    }

    // --- 客户端懒加载失败：code 500；缺省 / 等于 active 的 uid 都被允许进入 ---
    for body in [
        json!({ "source_url": "http://example.com/file.zip" }),
        json!({ "source_url": "http://example.com/file.zip", "uid": 4242 }),
    ] {
        let req: AddTaskRequest = serde_json::from_value(body).expect("请求体应可反序列化");
        let Json(resp) = cloud_dl::add_task(State(state.clone()), Json(req))
            .await
            .unwrap();
        let value = serde_json::to_value(&resp).unwrap();
        assert_eq!(value["code"], 500, "body={value}");
        assert_eq!(
            value["message"],
            "无法构造目标账号客户端: 账号 uid=4242 不存在于 AccountManager"
        );
        assert!(value.get("data").is_none());
    }

    // --- 有 active_uid 但无 client：其余 6 个 handler 仍是 code 401 ---
    let Json(resp) = cloud_dl::list_tasks(State(state.clone())).await.unwrap();
    assert_eq!(serde_json::to_value(&resp).unwrap()["code"], 401);
    let Json(resp) = cloud_dl::clear_tasks(State(state.clone())).await.unwrap();
    assert_eq!(serde_json::to_value(&resp).unwrap()["code"], 401);
    let Json(resp) = cloud_dl::refresh_tasks(State(state.clone())).await.unwrap();
    assert_eq!(serde_json::to_value(&resp).unwrap()["code"], 401);
    let Json(resp) = cloud_dl::query_task(State(state.clone()), Path(123i64))
        .await
        .unwrap();
    assert_eq!(serde_json::to_value(&resp).unwrap()["code"], 401);
    let Json(resp) = cloud_dl::delete_task(State(state.clone()), Path(123i64))
        .await
        .unwrap();
    assert_eq!(serde_json::to_value(&resp).unwrap()["code"], 401);
    let Json(resp) = cloud_dl::cancel_task(State(state.clone()), Path(123i64))
        .await
        .unwrap();
    assert_eq!(serde_json::to_value(&resp).unwrap()["code"], 401);

    // ==================================================================
    // 四、Core 门面在 shutdown 后拒绝执行（ensure_running 守卫）
    // ==================================================================
    core.shutdown().await.expect("关闭 Core");
    let err = core.list_cloud_dl_tasks().await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::Internal, "err={err:?}");
    assert_eq!(err.message, "Core 已关闭");
    let err = core.add_cloud_dl_task(add_req(None)).await.unwrap_err();
    assert_eq!(err.code, CoreErrorCode::Internal, "err={err:?}");
    assert_eq!(err.message, "Core 已关闭");

    // 恢复工作目录后再清理临时目录（Windows 不允许删除仍在使用的当前目录）
    std::env::set_current_dir(&original_cwd).expect("恢复原始工作目录");
    drop(temp_root);
}
