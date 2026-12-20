//! 跨账号操作 HTTP 适配器（薄层）。
//!
//! 业务编排全部在 [`crate::core::cross_account`]；本文件只保留：
//! Axum 参数提取 → 调用 Core 用例 → 把结果 / `CoreError` 映射回旧契约。
//!
//! 旧契约注意：3 个跨账号路由的**所有**响应（成功、参数校验失败、未登录、任务不存在）
//! 都是 HTTP 200 + `ApiResponse { code, message, data? }`，业务失败不改传输层状态：
//! - `InvalidArgument` → `code=400`（字段/路径校验、源与目标同账号、账号不存在或未登录、
//!   目标转存管理器未初始化）；
//! - `NotAuthenticated` → `code=401`（`source_uid` 缺省且无活跃账号，文案“未登录”）；
//! - `NotFound` → `code=404`（单任务查询不存在或过期，文案“任务不存在或已过期”）；
//! - 其余意外类别兜底 `code=500`。
//!
//! `message` 直接沿用 `CoreError.message`（Core 已生成与旧 handler 完全一致的文案）。
//!
//! 旧公开路径兼容：请求 DTO 现定义在 Core，这里按原名称 re-export；
//! `CrossAccountJob` / `CrossAccountMode` 也保持可从本模块解析
//! （`handlers::cross_account::*`）。

use crate::core::cross_account as cross_account_core;
use crate::core::{CoreError, CoreErrorCode};
use crate::server::handlers::ApiResponse;
use crate::server::AppState;
use axum::{
    extract::{Path, State},
    http::StatusCode,
    Json,
};

pub use crate::core::cross_account::CreateCrossAccountJobRequest;
pub use crate::cross_account::{CrossAccountJob, CrossAccountMode};

/// Core 错误 → 旧 HTTP 200 `ApiResponse::error(code, message)`。
///
/// 跨账号域历史上没有裸 `StatusCode` 错误分支；业务码仅 400/401/404（意外兜底 500）。
fn core_error_to_response<T>(err: CoreError) -> Json<ApiResponse<T>> {
    let code = match err.code {
        CoreErrorCode::InvalidArgument => 400,
        CoreErrorCode::NotAuthenticated => 401,
        CoreErrorCode::NotFound => 404,
        _ => 500,
    };
    Json(ApiResponse::error(code, err.message))
}

/// 创建跨账号复制 / 移动 / 下载任务（后台执行，立即返回任务快照）
///
/// POST /api/v1/cross-account/jobs
pub async fn create_cross_account_job(
    State(state): State<AppState>,
    Json(req): Json<CreateCrossAccountJobRequest>,
) -> Result<Json<ApiResponse<CrossAccountJob>>, StatusCode> {
    match cross_account_core::create_cross_account_job(&state, req).await {
        Ok(job) => Ok(Json(ApiResponse::success(job))),
        Err(err) => Ok(core_error_to_response(err)),
    }
}

/// 查询单个跨账号任务
///
/// GET /api/v1/cross-account/jobs/:id
pub async fn get_cross_account_job(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<ApiResponse<CrossAccountJob>>, StatusCode> {
    match cross_account_core::get_cross_account_job(&state, &id).await {
        Ok(job) => Ok(Json(ApiResponse::success(job))),
        Err(err) => Ok(core_error_to_response(err)),
    }
}

/// 列出跨账号任务（含最近一小时内结束的），新的在前
///
/// GET /api/v1/cross-account/jobs
pub async fn list_cross_account_jobs(
    State(state): State<AppState>,
) -> Result<Json<ApiResponse<Vec<CrossAccountJob>>>, StatusCode> {
    match cross_account_core::list_cross_account_jobs(&state).await {
        Ok(jobs) => Ok(Json(ApiResponse::success(jobs))),
        Err(err) => Ok(core_error_to_response(err)),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 旧契约映射：Core 错误类别 → 旧 `ApiResponse.code`（HTTP 始终 200）。
    #[test]
    fn core_error_maps_to_legacy_business_codes() {
        let cases = [
            (CoreError::invalid_argument("x"), 400),
            (CoreError::not_authenticated("未登录"), 401),
            (CoreError::not_found("任务不存在或已过期"), 404),
            (CoreError::internal("x"), 500),
            (CoreError::session_expired("x"), 500),
            (CoreError::account_unavailable(), 500),
            (CoreError::conflict("x"), 500),
            (CoreError::readonly_mode(), 500),
        ];
        for (err, expected) in cases {
            let Json(resp) = core_error_to_response::<CrossAccountJob>(err.clone());
            assert_eq!(resp.code, expected, "err={err:?}");
            assert_eq!(resp.message, err.message);
            assert!(resp.data.is_none());
        }
    }

    #[test]
    fn legacy_error_responses_keep_exact_messages_and_omit_data() {
        let Json(resp) = core_error_to_response::<CrossAccountJob>(CoreError::not_authenticated(
            cross_account_core::NOT_LOGGED_IN_MESSAGE,
        ));
        let json = serde_json::to_value(&resp).unwrap();
        assert_eq!(json, serde_json::json!({"code": 401, "message": "未登录"}));

        let Json(resp) =
            core_error_to_response::<CrossAccountJob>(CoreError::not_found(
                cross_account_core::JOB_NOT_FOUND_MESSAGE,
            ));
        let json = serde_json::to_value(&resp).unwrap();
        assert_eq!(
            json,
            serde_json::json!({"code": 404, "message": "任务不存在或已过期"})
        );

        let Json(resp) = core_error_to_response::<CrossAccountJob>(CoreError::invalid_argument(
            "目标账号转存管理器未初始化，请重新登录目标账号",
        ));
        let json = serde_json::to_value(&resp).unwrap();
        assert_eq!(json["code"], 400);
        assert_eq!(
            json["message"],
            "目标账号转存管理器未初始化，请重新登录目标账号"
        );
        assert!(json.get("data").is_none());
    }

    #[test]
    fn legacy_public_dto_paths_remain_addressable_from_handler_module() {
        let req: crate::server::handlers::cross_account::CreateCrossAccountJobRequest =
            serde_json::from_str(
                r#"{"target_uid":2,"paths":["/a"],"target_dir":"/dst/","mode":"move"}"#,
            )
            .unwrap();
        assert_eq!(req.mode, crate::server::handlers::cross_account::CrossAccountMode::Move);
        assert_eq!(req.source_uid, None);
        let job = crate::cross_account::CrossAccountJob::new(
            req.mode,
            crate::auth::Uid::new(1),
            crate::auth::Uid::new(2),
            vec!["/a".to_string()],
            req.target_dir.clone(),
        );
        let legacy: crate::server::handlers::ApiResponse<
            crate::server::handlers::cross_account::CrossAccountJob,
        > = ApiResponse::success(job);
        let json = serde_json::to_value(&legacy).unwrap();
        assert_eq!(json["code"], 0);
        assert_eq!(json["message"], "Success");
        assert_eq!(json["data"]["mode"], "move");
    }
}
