//! 认证域 Core 集成测试：在隔离的临时数据目录中验证「未登录 / 空 Cookie / 缺少 BDUSS」
//! 三类无需联网的失败路径的错误分类、文案以及 HTTP 适配器的旧 ApiResponse 线缆形状。
//!
//! 需要访问百度的用例（generate_qrcode / qrcode_status 轮询）不在此触发；进程内只允许
//! 一个 Core，因此本文件仅保留一个测试函数，串行执行。

use axum::extract::State;
use axum::response::IntoResponse;
use baidu_netdisk_rust::auth::CookieLoginApiRequest;
use baidu_netdisk_rust::core::{Core, CoreErrorCode, CoreInitOptions};
use baidu_netdisk_rust::server::handlers::auth;
use serde_json::Value;

async fn json_body(resp: axum::response::Response) -> Value {
    assert_eq!(resp.status(), 200, "认证端点的业务失败仍是 HTTP 200");
    let bytes = axum::body::to_bytes(resp.into_body(), 1024 * 1024)
        .await
        .expect("读取响应体");
    serde_json::from_slice(&bytes).expect("响应体应为 JSON")
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn auth_core_use_cases_and_http_adapter_keep_legacy_semantics() {
    let original_cwd = std::env::current_dir().expect("读取原始工作目录");
    let temp_root = tempfile::tempdir().expect("创建临时目录");
    let home = temp_root.path().join("pcs-home");

    let core = Core::start(CoreInitOptions {
        home_dir: Some(home.to_string_lossy().to_string()),
    })
    .await
    .expect("Core 应在空数据目录上成功启动");

    // ------------------------------------------------------------------
    // Core：get_current_user —— 无活跃账号 → NotAuthenticated("Not logged in")
    // ------------------------------------------------------------------
    let err = core.get_current_user().await.expect_err("未登录应返回错误");
    assert_eq!(err.code, CoreErrorCode::NotAuthenticated);
    assert_eq!(err.message, "Not logged in");

    // ------------------------------------------------------------------
    // Core：cookie_login —— 空/纯空白 Cookie → InvalidArgument("cookies 字段不能为空")
    // ------------------------------------------------------------------
    for raw in ["", "   ", "\t\r\n"] {
        let err = core.cookie_login(raw).await.expect_err("空 Cookie 应被拒绝");
        assert_eq!(err.code, CoreErrorCode::InvalidArgument);
        assert_eq!(err.message, "cookies 字段不能为空");
    }

    // 缺少 BDUSS：CookieLoginAuth 在联网前直接报错，Core 原样透传该文案并归为 400
    let err = core
        .cookie_login("PTOKEN=only-ptoken; STOKEN=abc")
        .await
        .expect_err("缺少 BDUSS 应被拒绝");
    assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    assert!(
        err.message.contains("BDUSS"),
        "应透传 CookieLoginAuth 的缺 BDUSS 文案: {}",
        err.message
    );

    // ------------------------------------------------------------------
    // HTTP 适配器：旧 ApiResponse 形状（HTTP 200 + code/message，无 data）
    // ------------------------------------------------------------------
    let state = core.state().clone();

    let resp = auth::get_current_user(State(state.clone()))
        .await
        .expect("handler 不返回非 200 StatusCode")
        .into_response();
    let body = json_body(resp).await;
    assert_eq!(
        body,
        serde_json::json!({"code": 401, "message": "Not logged in"})
    );

    let resp = auth::cookie_login(
        State(state.clone()),
        axum::Json(CookieLoginApiRequest {
            cookies: "  ".to_string(),
        }),
    )
    .await
    .expect("handler 不返回非 200 StatusCode")
    .into_response();
    let body = json_body(resp).await;
    assert_eq!(
        body,
        serde_json::json!({"code": 400, "message": "cookies 字段不能为空"})
    );

    let resp = auth::cookie_login(
        State(state),
        axum::Json(CookieLoginApiRequest {
            cookies: "PTOKEN=only-ptoken".to_string(),
        }),
    )
    .await
    .expect("handler 不返回非 200 StatusCode")
    .into_response();
    let body = json_body(resp).await;
    assert_eq!(body["code"], 400);
    assert!(body.get("data").is_none());
    assert!(
        body["message"].as_str().unwrap_or_default().contains("BDUSS"),
        "message={}",
        body["message"]
    );

    // ------------------------------------------------------------------
    // 清理：Core 关闭后恢复工作目录
    // ------------------------------------------------------------------
    core.shutdown().await.expect("Core 应可正常关闭");
    drop(core);
    std::env::set_current_dir(original_cwd).ok();
}
