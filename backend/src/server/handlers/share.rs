//! 分享管理 HTTP 适配器（薄层）。
//!
//! 业务编排全部在 [`crate::core::share`]；本文件只保留：
//! Axum 参数提取 → 调用 Core 用例 → 把结果 / `CoreError` 映射回旧契约。
//!
//! 旧契约注意：5 个分享接口的**所有**响应（成功、参数校验失败、未登录、百度业务失败、
//! 请求失败）都是 HTTP 200 + `ApiResponse { code, message, data? }`：
//! - Core 用例的 `ShareApiResponse<T>` 已按旧文案/业务码（0 / 400 / 401 / 500 / 百度 errno）
//!   组装好，适配器只做同名字段转换；
//! - `CoreError` 仅作为意外兜底：`InvalidArgument` → 400、`NotAuthenticated` → 401、
//!   其余 → 500，HTTP 状态仍为 200。
//!
//! 旧公开路径兼容：请求/响应 DTO 与纯校验/随机密码辅助函数现定义在 Core，
//! 这里按原名称 re-export，`handlers::share::*` 与 `handlers::*` 的旧调用方无需改动。

use crate::core::share as share_core;
use crate::core::{CoreError, CoreErrorCode};
use crate::server::handlers::ApiResponse;
use crate::server::AppState;
use axum::{
    extract::{Path, Query, State},
    http::StatusCode,
    Json,
};

/// 旧 HTTP 线缆 DTO / 辅助函数现定义在 Core；保留 `handlers::share::*` 同名路径。
pub use crate::core::share::{
    generate_random_pwd, validate_period, validate_pwd, CancelShareRequest, CancelShareResult,
    CreateShareRequest, ModifyShareExpireRequest, ModifyShareExpireResult, ShareApiResponse,
    ShareDetailData, ShareExpireItemResult, ShareListData, ShareListQuery, ShareRecordData,
    ShareResult, VALID_PERIODS,
};

/// Core 响应体 `ShareApiResponse<T>` → 旧 `ApiResponse<T>`（字段名与省略规则一致）。
impl<T> From<ShareApiResponse<T>> for ApiResponse<T> {
    fn from(response: ShareApiResponse<T>) -> Self {
        Self {
            code: response.code,
            message: response.message,
            data: response.data,
        }
    }
}

/// Core 意外错误 → 旧的 HTTP 200 `ApiResponse::error` 兜底映射。
fn core_error_to_response<T>(err: CoreError) -> ApiResponse<T> {
    let code = match err.code {
        CoreErrorCode::InvalidArgument => 400,
        CoreErrorCode::NotAuthenticated => 401,
        _ => 500,
    };
    ApiResponse::error(code, err.message)
}

/// 创建分享
///
/// POST /api/v1/shares
pub async fn create_share(
    State(state): State<AppState>,
    Json(request): Json<CreateShareRequest>,
) -> Result<Json<ApiResponse<ShareResult>>, StatusCode> {
    match share_core::create_share(&state, request).await {
        Ok(response) => Ok(Json(response.into())),
        Err(err) => Ok(Json(core_error_to_response(err))),
    }
}

/// 取消分享
///
/// DELETE /api/v1/shares
pub async fn cancel_share(
    State(state): State<AppState>,
    Json(request): Json<CancelShareRequest>,
) -> Result<Json<ApiResponse<CancelShareResult>>, StatusCode> {
    match share_core::cancel_share(&state, request).await {
        Ok(response) => Ok(Json(response.into())),
        Err(err) => Ok(Json(core_error_to_response(err))),
    }
}

/// 修改分享有效期（单条或批量）
///
/// POST /api/v1/shares/expire  `{ "share_ids": [..], "days": 1|3|7|30|-1 }`
///
/// 逐条调用百度 `share/mexpire`；返回每条的结果（部分失败不影响其它条）。
pub async fn modify_share_expire(
    State(state): State<AppState>,
    Json(request): Json<ModifyShareExpireRequest>,
) -> Result<Json<ApiResponse<ModifyShareExpireResult>>, StatusCode> {
    match share_core::modify_share_expire(&state, request).await {
        Ok(response) => Ok(Json(response.into())),
        Err(err) => Ok(Json(core_error_to_response(err))),
    }
}

/// 获取分享列表
///
/// GET /api/v1/shares?page=1
pub async fn get_share_list(
    State(state): State<AppState>,
    Query(query): Query<ShareListQuery>,
) -> Result<Json<ApiResponse<ShareListData>>, StatusCode> {
    match share_core::get_share_list(&state, query).await {
        Ok(response) => Ok(Json(response.into())),
        Err(err) => Ok(Json(core_error_to_response(err))),
    }
}

/// 获取分享详情
///
/// GET /api/v1/shares/:id
pub async fn get_share_detail(
    State(state): State<AppState>,
    Path(share_id): Path<u64>,
) -> Result<Json<ApiResponse<ShareDetailData>>, StatusCode> {
    match share_core::get_share_detail(&state, share_id).await {
        Ok(response) => Ok(Json(response.into())),
        Err(err) => Ok(Json(core_error_to_response(err))),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn core_error_fallback_keeps_legacy_http_200_business_codes() {
        let resp: ApiResponse<ShareResult> =
            core_error_to_response(CoreError::invalid_argument("文件路径列表不能为空"));
        assert_eq!(resp.code, 400);
        assert_eq!(resp.message, "文件路径列表不能为空");
        assert!(resp.data.is_none());

        let resp: ApiResponse<CreateShareRequest> =
            core_error_to_response(CoreError::not_authenticated("未登录或客户端未初始化"));
        assert_eq!(resp.code, 401);
        assert_eq!(resp.message, "未登录或客户端未初始化");

        let resp: ApiResponse<CancelShareResult> =
            core_error_to_response(CoreError::internal("Core 已关闭"));
        assert_eq!(resp.code, 500);
        assert_eq!(resp.message, "Core 已关闭");

        // 其他类别兜底为 500（旧分享路由无对应非 500 分支）
        let resp: ApiResponse<CancelShareResult> =
            core_error_to_response(CoreError::conflict("conflict"));
        assert_eq!(resp.code, 500);
        assert_eq!(resp.message, "conflict");
    }

    #[test]
    fn share_api_response_maps_to_legacy_api_response_exactly() {
        let legacy: ApiResponse<ShareResult> = ShareApiResponse::success(ShareResult {
            link: "https://pan.baidu.com/s/1abc".to_string(),
            pwd: "ab12".to_string(),
            shareid: 42,
        })
        .into();
        assert_eq!(legacy.code, 0);
        assert_eq!(legacy.message, "Success");
        assert_eq!(
            serde_json::to_value(&legacy).unwrap(),
            serde_json::json!({
                "code": 0,
                "message": "Success",
                "data": {"link": "https://pan.baidu.com/s/1abc", "pwd": "ab12", "shareid": 42}
            })
        );

        let legacy: ApiResponse<ShareResult> =
            ShareApiResponse::error(110, "创建分享失败: 今日分享次数已达上限（errno=110）").into();
        let json = serde_json::to_value(&legacy).unwrap();
        assert_eq!(
            json,
            serde_json::json!({
                "code": 110,
                "message": "创建分享失败: 今日分享次数已达上限（errno=110）"
            })
        );
        assert!(json.get("data").is_none(), "失败响应的 data 必须省略");
    }

    #[test]
    fn legacy_public_helpers_and_dto_paths_remain_available() {
        // 旧调用方（如 cross_account::mod）仍可通过 handlers::share 路径使用随机密码函数
        let pwd = crate::server::handlers::share::generate_random_pwd();
        assert_eq!(crate::server::handlers::share::validate_pwd(&pwd), Ok(()));
        assert_eq!(VALID_PERIODS, [0, 1, 7, 30]);
        assert_eq!(validate_period(7), Ok(()));
        assert_eq!(validate_pwd("ab12"), Ok(()));

        // handlers::* 通配导出仍能解析旧公开类型名（编译期即验证）
        let _req = crate::server::handlers::CreateShareRequest {
            paths: vec!["/a".to_string()],
            period: 7,
            pwd: None,
        };
        let _cancel = crate::server::handlers::CancelShareRequest { share_ids: vec![1] };
        let _modify = crate::server::handlers::ModifyShareExpireRequest {
            share_ids: vec![1],
            days: -1,
        };
        let _query = crate::server::handlers::ShareListQuery { page: 1 };
        let _list = crate::server::handlers::ShareListData {
            list: vec![crate::server::handlers::ShareRecordData {
                share_id: 1,
                fs_ids: vec![2],
                shortlink: "1abc".to_string(),
                status: 0,
                public: 0,
                typical_category: 0,
                typical_path: "/a".to_string(),
                expired_type: 1,
                expired_time: 0,
                view_count: 0,
                download_count: None,
                transfer_count: None,
            }],
            total: 0,
            count: 1,
            has_more: false,
            nextpage: 0,
            page: 1,
        };
    }
}
