// 认证API处理器（HTTP 适配器）
//
// 业务编排全部在 `crate::core::auth`；本文件只做 Axum 参数提取与旧响应映射
// （HTTP 200 + `ApiResponse{code,message,data}`，成功 `"Success"`，错误码 400/401/500）。
//
// 路由：
//   POST /api/v1/auth/qrcode/generate
//   GET  /api/v1/auth/qrcode/status?sign=xxx[&add=true]
//   GET  /api/v1/auth/user
//   POST /api/v1/auth/logout
//   POST /api/v1/auth/cookie/login

use crate::auth::{
    CookieLoginApiRequest, PublicUserInfo, QRCode, QRCodeStatusResponse,
};
use crate::core::auth::QrCodePollOutcome;
use crate::core::{CoreError, CoreErrorCode};
use crate::server::AppState;
use axum::{
    extract::{Query, State},
    http::StatusCode,
    response::IntoResponse,
    Json,
};
use serde::{Deserialize, Serialize};
use tracing::{error, info};

/// 统一API响应格式
#[derive(Debug, Serialize)]
pub struct ApiResponse<T> {
    /// 状态码 (0: 成功, 其他: 错误码)
    pub code: i32,
    /// 消息
    pub message: String,
    /// 数据
    #[serde(skip_serializing_if = "Option::is_none")]
    pub data: Option<T>,
}

impl<T> ApiResponse<T> {
    pub fn success(data: T) -> Self {
        Self {
            code: 0,
            message: "Success".to_string(),
            data: Some(data),
        }
    }

    pub fn success_with_message(data: T, message: impl Into<String>) -> Self {
        Self {
            code: 0,
            message: message.into(),
            data: Some(data),
        }
    }

    pub fn error(code: i32, message: String) -> Self {
        Self {
            code,
            message,
            data: None,
        }
    }
}

/// Core 错误 → 旧 `ApiResponse.code`（这些认证端点的业务错误码仅 400/401/500）。
fn business_code(code: CoreErrorCode) -> i32 {
    match code {
        CoreErrorCode::InvalidArgument => 400,
        CoreErrorCode::NotAuthenticated | CoreErrorCode::SessionExpired => 401,
        _ => 500,
    }
}

/// Core 错误 → 旧 HTTP 200 `ApiResponse::error`（message 已由 Core 按旧文案组装）。
fn error_response<T>(err: CoreError) -> ApiResponse<T> {
    ApiResponse::error(business_code(err.code), err.message)
}

impl From<QrCodePollOutcome> for QRCodeStatusResponse {
    fn from(outcome: QrCodePollOutcome) -> Self {
        match outcome {
            QrCodePollOutcome::Waiting => Self::Waiting,
            QrCodePollOutcome::Scanned => Self::Scanned,
            QrCodePollOutcome::Success { user } => Self::Success { user: user.into() },
            QrCodePollOutcome::Expired => Self::Expired,
            QrCodePollOutcome::Failed { reason } => Self::Failed { reason },
        }
    }
}

/// 生成登录二维码
///
/// POST /api/v1/auth/qrcode/generate
pub async fn generate_qrcode(
    State(state): State<AppState>,
) -> Result<Json<ApiResponse<QRCode>>, StatusCode> {
    match crate::core::auth::generate_qrcode(&state).await {
        Ok(qrcode) => Ok(Json(ApiResponse::success(qrcode))),
        Err(e) => Ok(Json(error_response(e))),
    }
}

/// 查询参数：sign
#[derive(Debug, Deserialize)]
pub struct QRCodeStatusQuery {
    pub sign: String,
    /// 是否处于"添加账号"模式（多账号）。
    ///
    /// 添加账号时用户通常已经有一个活跃账号，必须跳过下面"已有活跃账号即视为
    /// 登录成功"的防呆短路，否则会在用户尚未扫码时就用旧账号返回 Success，
    /// 导致前端误报"账号添加成功"。
    #[serde(default)]
    pub add: bool,
}

/// 查询扫码状态
///
/// GET /api/v1/auth/qrcode/status?sign=xxx
pub async fn qrcode_status(
    State(state): State<AppState>,
    Query(params): Query<QRCodeStatusQuery>,
) -> Result<Json<ApiResponse<QRCodeStatusResponse>>, StatusCode> {
    match crate::core::auth::qrcode_status(&state, &params.sign, params.add).await {
        Ok(outcome) => Ok(Json(ApiResponse::success(QRCodeStatusResponse::from(
            outcome,
        )))),
        Err(e) => Ok(Json(error_response(e))),
    }
}

/// 获取当前用户信息
///
/// GET /api/v1/auth/user
///
/// 从 `active_uid → AccountManager.get_user` 取，符合运行时真源原则。
/// 多账号场景下返回的就是当前 active_uid 对应的账号。
/// 只返回脱敏信息（`PublicUserInfo`），凭证不出后端。
pub async fn get_current_user(
    State(state): State<AppState>,
) -> Result<impl IntoResponse, StatusCode> {
    match crate::core::auth::get_current_user(&state).await {
        Ok(outcome) => Ok(Json(ApiResponse::success(PublicUserInfo::from(
            outcome.user,
        )))),
        Err(e) => Ok(Json(error_response::<PublicUserInfo>(e))),
    }
}

/// 登出
///
/// POST /api/v1/auth/logout
///
/// 通过 `delete_account_helper(force = true)` 编排关闭活跃账号的所有
/// per-uid Manager + 移除 client_pool + 删除 AccountManager 条目 + 广播事件。
pub async fn logout(State(state): State<AppState>) -> Result<impl IntoResponse, StatusCode> {
    info!("API: 用户登出");

    match crate::core::accounts::logout(&state).await {
        Ok(_) => {
            info!("登出成功");
            Ok(Json(ApiResponse::<()>::success(())))
        }
        Err(e) => {
            error!("登出失败: {}", e);
            Ok(Json(ApiResponse::<()>::error(
                500,
                format!("Failed to logout: {}", e.message),
            )))
        }
    }
}

/// Cookie 登录
///
/// POST /api/v1/auth/cookie/login
///
/// 接受从浏览器 DevTools 复制的完整 Cookie 字符串，解析出 BDUSS / PTOKEN / STOKEN
/// 等字段后验证有效性并初始化所有管理器（与二维码登录后流程完全一致）。
pub async fn cookie_login(
    State(state): State<AppState>,
    Json(req): Json<CookieLoginApiRequest>,
) -> Result<impl IntoResponse, StatusCode> {
    match crate::core::auth::cookie_login(&state, &req.cookies).await {
        Ok(outcome) => Ok(Json(ApiResponse::success_with_message(
            PublicUserInfo::from(outcome.user),
            outcome.message,
        ))),
        Err(e) => Ok(Json(error_response::<PublicUserInfo>(e))),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn api_response_success_and_error_wire_shape_is_unchanged() {
        let ok: ApiResponse<u32> = ApiResponse::success(7);
        let json = serde_json::to_value(&ok).unwrap();
        assert_eq!(json, serde_json::json!({"code": 0, "message": "Success", "data": 7}));

        let with_msg: ApiResponse<u32> = ApiResponse::success_with_message(7, "done");
        let json = serde_json::to_value(&with_msg).unwrap();
        assert_eq!(json, serde_json::json!({"code": 0, "message": "done", "data": 7}));

        let err: ApiResponse<u32> = ApiResponse::error(401, "Not logged in".to_string());
        let json = serde_json::to_value(&err).unwrap();
        assert_eq!(json, serde_json::json!({"code": 401, "message": "Not logged in"}));
        assert!(json.get("data").is_none());
    }

    #[test]
    fn core_error_maps_to_legacy_business_codes() {
        assert_eq!(business_code(CoreErrorCode::InvalidArgument), 400);
        assert_eq!(business_code(CoreErrorCode::NotAuthenticated), 401);
        assert_eq!(business_code(CoreErrorCode::SessionExpired), 401);
        assert_eq!(business_code(CoreErrorCode::Internal), 500);

        let err: ApiResponse<QRCode> =
            error_response(CoreError::internal("Failed to poll status: boom"));
        assert_eq!(err.code, 500);
        assert_eq!(err.message, "Failed to poll status: boom");
        assert!(err.data.is_none());

        let err: ApiResponse<PublicUserInfo> =
            error_response(CoreError::invalid_argument("cookies 字段不能为空"));
        assert_eq!(err.code, 400);
        assert_eq!(err.message, "cookies 字段不能为空");
    }

    #[test]
    fn qrcode_status_response_shape_is_preserved_through_adapter() {
        let waiting: QRCodeStatusResponse = QrCodePollOutcome::Waiting.into();
        assert_eq!(
            serde_json::to_value(&waiting).unwrap(),
            serde_json::json!({"status": "waiting"})
        );
        let failed: QRCodeStatusResponse = QrCodePollOutcome::Failed {
            reason: "expired".to_string(),
        }
        .into();
        assert_eq!(
            serde_json::to_value(&failed).unwrap(),
            serde_json::json!({"status": "failed", "reason": "expired"})
        );
        let user = crate::auth::UserAuth::new(1, "u".into(), "SECRET".into());
        let success: QRCodeStatusResponse = QrCodePollOutcome::Success {
            user: crate::core::auth::AuthUserInfo::from(&user),
        }
        .into();
        let json = serde_json::to_value(&success).unwrap();
        assert_eq!(json["status"], "success");
        assert_eq!(json["user"]["uid"], 1);
        assert!(!json.to_string().contains("SECRET"));
    }

    #[test]
    fn qrcode_status_query_defaults_add_to_false() {
        let q: QRCodeStatusQuery = serde_json::from_str(r#"{"sign":"abc"}"#).unwrap();
        assert_eq!(q.sign, "abc");
        assert!(!q.add);
        let q: QRCodeStatusQuery = serde_json::from_str(r#"{"sign":"abc","add":true}"#).unwrap();
        assert!(q.add);
    }
}
