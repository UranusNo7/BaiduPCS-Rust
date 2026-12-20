// 配置管理 API（HTTP 适配器）
//
// 业务编排全部在 `crate::core::config`；本文件只做 Axum 提取、调用 Core 与旧响应映射。
//
// 兼容性要点：
// - 绝大多数接口成功/失败都用 `ApiResult<Json<ApiResponse<T>>>`：成功 HTTP 200，
//   校验/持久化失败走 `ApiError`（非 200，`{code,message,details?}`）；
// - `get_transfer_config` 在“有最近目录但未登录/无客户端”时保持旧的 HTTP 200
//   `{code:401, message:"未登录或客户端未初始化"}`；
// - `test_proxy_connection` 探测失败保持 HTTP 200 + `success:false` + 延迟/错误文案。

use crate::common::ProxyConfig;
use crate::core::config as core_config;
use crate::core::CoreErrorCode;
use crate::server::{
    error::{ApiError, ApiResult},
    AppState,
};
use axum::{extract::State, Json};

use super::ApiResponse;

// 公开 DTO 名保持原路径可用（`handlers/mod.rs` 的 `pub use config::*` 不受影响）。
pub use crate::core::config::{
    ConfigUpdateResponse, NotificationTestRequest, NotificationTestResponse, ProxyStatusResponse,
    ProxyTestResponse, RecommendedConfigResponse, SetDefaultDirRequest,
    SetDefaultDownloadAccountRequest, TransferConfigResponse, UpdateRecentDirRequest,
    UpdateTransferConfigRequest,
};

/// GET /api/v1/config
/// 获取当前配置
pub async fn get_config(
    State(state): State<AppState>,
) -> ApiResult<Json<ApiResponse<crate::config::AppConfig>>> {
    let config = core_config::get_config(&state)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(config)))
}

/// GET /api/v1/config/recommended
/// 获取当前用户的推荐配置
pub async fn get_recommended_config(
    State(state): State<AppState>,
) -> ApiResult<Json<ApiResponse<RecommendedConfigResponse>>> {
    let response = core_config::get_recommended_config(&state)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response)))
}

/// POST /api/v1/config/reset
/// 恢复为推荐的默认配置
pub async fn reset_to_recommended(
    State(state): State<AppState>,
) -> ApiResult<Json<ApiResponse<String>>> {
    let message = core_config::reset_to_recommended(&state)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(message)))
}

/// PUT /api/v1/config
/// 更新配置
pub async fn update_config(
    State(state): State<AppState>,
    Json(raw): Json<serde_json::Value>,
) -> ApiResult<Json<ApiResponse<ConfigUpdateResponse>>> {
    let response = core_config::update_config(&state, raw)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response)))
}

/// POST /api/v1/config/recent-dir
/// 更新最近使用的目录（下载/上传）
pub async fn update_recent_dir(
    State(state): State<AppState>,
    Json(req): Json<UpdateRecentDirRequest>,
) -> ApiResult<Json<ApiResponse<String>>> {
    let message = core_config::update_recent_dir(&state, req)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(message)))
}

/// POST /api/v1/config/default-download-dir
/// 设置默认下载目录
pub async fn set_default_download_dir(
    State(state): State<AppState>,
    Json(req): Json<SetDefaultDirRequest>,
) -> ApiResult<Json<ApiResponse<String>>> {
    let message = core_config::set_default_download_dir(&state, req)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(message)))
}

/// POST /api/v1/config/default-download-account
/// 设置「用其他账号下载」默认选中的账号
pub async fn set_default_download_account(
    State(state): State<AppState>,
    Json(req): Json<SetDefaultDownloadAccountRequest>,
) -> ApiResult<Json<ApiResponse<String>>> {
    let message = core_config::set_default_download_account(&state, req)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(message)))
}

/// GET /api/v1/config/transfer
/// 获取转存配置
pub async fn get_transfer_config(
    State(state): State<AppState>,
) -> ApiResult<Json<ApiResponse<TransferConfigResponse>>> {
    match core_config::get_transfer_config(&state).await {
        Ok(response) => Ok(Json(ApiResponse::success(response))),
        // 旧接口：有最近目录但未登录/无客户端时，HTTP 200 + 业务码 401。
        Err(err) if err.code == CoreErrorCode::NotAuthenticated => {
            Ok(Json(ApiResponse::error(401, err.message)))
        }
        Err(err) => Err(ApiError::from(err)),
    }
}

/// PUT /api/v1/config/transfer
/// 更新转存配置
pub async fn update_transfer_config(
    State(state): State<AppState>,
    Json(req): Json<UpdateTransferConfigRequest>,
) -> ApiResult<Json<ApiResponse<String>>> {
    let message = core_config::update_transfer_config(&state, req)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(message)))
}

/// GET /api/v1/proxy/status
/// 查询代理运行状态
pub async fn get_proxy_status(
    State(state): State<AppState>,
) -> ApiResult<Json<ApiResponse<ProxyStatusResponse>>> {
    let response = core_config::get_proxy_status(&state)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response)))
}

/// GET /api/v1/config/notification
/// 获取消息通知配置
pub async fn get_notification_config(
    State(state): State<AppState>,
) -> ApiResult<Json<ApiResponse<crate::notification::NotificationConfig>>> {
    let cfg = core_config::get_notification_config(&state)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(cfg)))
}

/// PUT /api/v1/config/notification
/// 更新消息通知配置（只改 notification 段，立即热生效）
pub async fn update_notification_config(
    State(state): State<AppState>,
    Json(req): Json<crate::notification::NotificationConfig>,
) -> ApiResult<Json<ApiResponse<crate::notification::NotificationConfig>>> {
    let cfg = core_config::update_notification_config(&state, req)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(cfg)))
}

/// POST /api/v1/config/notification/test
/// 发送测试通知：同步等待各渠道结果；只看渠道开关，不受总开关 / 事件开关影响。
/// 纯无副作用：不修改已保存配置。
pub async fn test_notification(
    State(state): State<AppState>,
    Json(req): Json<NotificationTestRequest>,
) -> ApiResult<Json<ApiResponse<NotificationTestResponse>>> {
    let response = core_config::test_notification(&state, req)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response)))
}

/// POST /api/v1/proxy/test
/// 纯无副作用：不修改 AppState，不影响当前代理状态
pub async fn test_proxy_connection(
    Json(proxy): Json<ProxyConfig>,
) -> ApiResult<Json<ApiResponse<ProxyTestResponse>>> {
    let response = core_config::test_proxy_connection(proxy)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response)))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reexported_dtos_keep_legacy_public_names_and_wire_shape() {
        let resp = RecommendedConfigResponse {
            vip_type: 2,
            vip_name: "超级会员".to_string(),
            recommended: crate::config::VipRecommendedConfig {
                threads: 15,
                chunk_size: 5,
                max_tasks: 5,
                file_size_limit_gb: 20,
            },
            warnings: vec![],
        };
        let value = serde_json::to_value(&resp).unwrap();
        assert_eq!(value["vip_type"], 2);
        assert_eq!(value["vip_name"], "超级会员");

        let cfg_update = ConfigUpdateResponse {
            message: "配置已更新".to_string(),
            path_validation: crate::config::PathValidationResult::success(false),
        };
        let value = serde_json::to_value(&cfg_update).unwrap();
        assert_eq!(value["message"], "配置已更新");
        assert_eq!(value["path_validation"]["valid"], true);

        let req: UpdateRecentDirRequest =
            serde_json::from_value(serde_json::json!({"dir_type":"upload","path":"/tmp"})).unwrap();
        assert_eq!(req.dir_type, "upload");
        let req: SetDefaultDownloadAccountRequest =
            serde_json::from_value(serde_json::json!({})).unwrap();
        assert_eq!(req.uid, None);
        let req: UpdateTransferConfigRequest =
            serde_json::from_value(serde_json::json!({})).unwrap();
        assert!(req.default_behavior.is_none());
        let req: NotificationTestRequest = serde_json::from_value(serde_json::json!({})).unwrap();
        assert!(req.config.is_none());

        fn assert_public<T>() {}
        assert_public::<ProxyStatusResponse>();
        assert_public::<ProxyTestResponse>();
        assert_public::<NotificationTestResponse>();
        assert_public::<TransferConfigResponse>();
        assert_public::<SetDefaultDirRequest>();
    }
}
