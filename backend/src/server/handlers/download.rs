//! 下载任务 HTTP 适配器（薄层）。
//!
//! 业务编排全部在 `crate::core::downloads`；本文件只保留：
//! Axum 参数提取 → 调用 Core 用例 → 把结果 / `CoreError` 按旧契约映射为
//! `Result<Json<ApiResponse<_>>, StatusCode>`（裸 StatusCode 错误、404/409 等语义不变）。

use crate::core::downloads::{
    self as download_core, BatchDownloadOperationRequest, BatchOperationResponse,
};
use crate::core::CoreError;
use crate::downloader::DownloadTask;
use crate::server::extractors::UidQuery;
use crate::server::AppState;
use axum::{
    extract::{Path, Query, State},
    http::StatusCode,
    response::Json,
};

use super::common::BatchOperationRequest;

use super::ApiResponse;

/// 旧 HTTP 线缆 DTO 现定义在 Core；保留 `handlers::download::*` 下的同名可解析路径。
pub use crate::core::downloads::{
    BatchDownloadError, BatchDownloadItem, BatchDownloadResponse, ClearScopeQuery,
    CreateBatchDownloadRequest, CreateDownloadRequest, DeleteDownloadQuery,
};

/// 单个任务控制接口成功时的旧 `data` 文案。
const TASK_PAUSED_DATA: &str = "Task paused";
const TASK_RESUMED_DATA: &str = "Task resumed";
const TASK_DELETED_DATA: &str = "Task deleted";

/// Core 错误 → 旧 downloads 路由的裸 HTTP 状态码。
///
/// 旧契约：401（未登录）、400（显式 uid 不可用 / 批量下载目标目录创建失败）、
/// 404（任务不存在）、409（历史/终态任务或状态冲突）、500（内部错误）。
/// 下载 Core 用例当前不会产生 `ReadonlyMode`（只读模式由 Axum 中间件先拦截 503），
/// 若后续产生则按全局口径映射为 503。
fn core_error_to_status(err: CoreError) -> StatusCode {
    use crate::core::CoreErrorCode as Code;
    match err.code {
        Code::InvalidArgument | Code::AccountUnavailable => StatusCode::BAD_REQUEST,
        Code::NotAuthenticated | Code::SessionExpired => StatusCode::UNAUTHORIZED,
        Code::NotFound => StatusCode::NOT_FOUND,
        Code::Conflict => StatusCode::CONFLICT,
        Code::ReadonlyMode => StatusCode::SERVICE_UNAVAILABLE,
        Code::Internal => StatusCode::INTERNAL_SERVER_ERROR,
    }
}

// ============================================
// 单任务创建 / 查询 / 控制
// ============================================

/// POST /api/v1/downloads
/// 创建下载任务（多账号路由，业务编排见 `core::downloads::create_download`）。
pub async fn create_download(
    State(app_state): State<AppState>,
    Json(req): Json<CreateDownloadRequest>,
) -> Result<Json<ApiResponse<String>>, StatusCode> {
    let outcome = download_core::create_download(&app_state, req)
        .await
        .map_err(core_error_to_status)?;
    if outcome.skipped {
        Ok(Json(ApiResponse::success_with_message(
            outcome.task_id,
            download_core::SKIPPED_MESSAGE,
        )))
    } else {
        Ok(Json(ApiResponse::success(outcome.task_id)))
    }
}

/// GET /api/v1/downloads?uid=
/// 获取所有下载任务（缺省跨账号聚合；`?uid=X` 仅该账号）。
pub async fn get_all_downloads(
    State(app_state): State<AppState>,
    Query(q): Query<UidQuery>,
) -> Result<Json<ApiResponse<Vec<DownloadTask>>>, StatusCode> {
    let tasks = download_core::get_all_downloads(&app_state, q.uid)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(tasks)))
}

/// GET /api/v1/downloads/active?uid=
/// 获取活跃的下载任务（用于降级轮询）。
pub async fn get_active_downloads(
    State(app_state): State<AppState>,
    Query(q): Query<UidQuery>,
) -> Result<Json<ApiResponse<Vec<DownloadTask>>>, StatusCode> {
    let tasks = download_core::get_active_downloads(&app_state, q.uid)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(tasks)))
}

/// GET /api/v1/downloads/:id
/// 获取指定下载任务（按 task_id 跨账号反查归属 manager）。
pub async fn get_download(
    State(app_state): State<AppState>,
    Path(task_id): Path<String>,
) -> Result<Json<ApiResponse<DownloadTask>>, StatusCode> {
    let task = download_core::get_download(&app_state, &task_id)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(task)))
}

/// POST /api/v1/downloads/:id/pause
/// 暂停下载任务（多账号路由）。
pub async fn pause_download(
    State(app_state): State<AppState>,
    Path(task_id): Path<String>,
) -> Result<Json<ApiResponse<String>>, StatusCode> {
    download_core::pause_download(&app_state, &task_id)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(TASK_PAUSED_DATA.to_string())))
}

/// POST /api/v1/downloads/:id/resume
/// 恢复下载任务（多账号路由）。
pub async fn resume_download(
    State(app_state): State<AppState>,
    Path(task_id): Path<String>,
) -> Result<Json<ApiResponse<String>>, StatusCode> {
    download_core::resume_download(&app_state, &task_id)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(TASK_RESUMED_DATA.to_string())))
}

/// DELETE /api/v1/downloads/:id
/// 删除下载任务（多账号路由）。
pub async fn delete_download(
    State(app_state): State<AppState>,
    Path(task_id): Path<String>,
    Query(query): Query<DeleteDownloadQuery>,
) -> Result<Json<ApiResponse<String>>, StatusCode> {
    download_core::delete_download(&app_state, &task_id, query.delete_file)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(TASK_DELETED_DATA.to_string())))
}

// ============================================
// 清理
// ============================================

/// DELETE /api/v1/downloads/clear/completed
/// 清除已完成的任务（按 effective_uid 过滤）。
pub async fn clear_completed(
    State(app_state): State<AppState>,
    Query(query): Query<ClearScopeQuery>,
) -> Result<Json<ApiResponse<usize>>, StatusCode> {
    let count = download_core::clear_completed(&app_state, query.uid)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(count)))
}

/// DELETE /api/v1/downloads/clear/failed
/// 清除失败的任务（按 effective_uid 过滤）。
pub async fn clear_failed(
    State(app_state): State<AppState>,
    Query(query): Query<ClearScopeQuery>,
) -> Result<Json<ApiResponse<usize>>, StatusCode> {
    let count = download_core::clear_failed(&app_state, query.uid)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(count)))
}

// ============================================
// 批量下载创建
// ============================================

/// POST /api/v1/downloads/batch
/// 批量下载文件/文件夹（目录校验、uid 路由、逐项分流与失败聚合见 Core）。
pub async fn create_batch_download(
    State(app_state): State<AppState>,
    Json(req): Json<CreateBatchDownloadRequest>,
) -> Result<Json<ApiResponse<BatchDownloadResponse>>, StatusCode> {
    let response = download_core::create_batch_download(&app_state, req)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(response)))
}

// ==================== 批量操作 ====================

impl From<BatchOperationRequest> for BatchDownloadOperationRequest {
    fn from(req: BatchOperationRequest) -> Self {
        Self {
            task_ids: req.task_ids,
            all: req.all,
            delete_files: req.delete_files,
            uid: req.uid,
        }
    }
}

/// POST /api/v1/downloads/batch/pause
pub async fn batch_pause_downloads(
    State(app_state): State<AppState>,
    Json(req): Json<BatchOperationRequest>,
) -> Result<Json<ApiResponse<BatchOperationResponse>>, StatusCode> {
    let response = download_core::batch_pause_downloads(&app_state, req.into())
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(response)))
}

/// POST /api/v1/downloads/batch/resume
pub async fn batch_resume_downloads(
    State(app_state): State<AppState>,
    Json(req): Json<BatchOperationRequest>,
) -> Result<Json<ApiResponse<BatchOperationResponse>>, StatusCode> {
    let response = download_core::batch_resume_downloads(&app_state, req.into())
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(response)))
}

/// POST /api/v1/downloads/batch/delete
pub async fn batch_delete_downloads(
    State(app_state): State<AppState>,
    Json(req): Json<BatchOperationRequest>,
) -> Result<Json<ApiResponse<BatchOperationResponse>>, StatusCode> {
    let response = download_core::batch_delete_downloads(&app_state, req.into())
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(response)))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ids_of(req: BatchOperationRequest) -> BatchDownloadOperationRequest {
        req.into()
    }

    #[test]
    fn core_error_maps_to_legacy_status_codes() {
        let cases = [
            (CoreError::invalid_argument("x"), StatusCode::BAD_REQUEST),
            (CoreError::account_unavailable(), StatusCode::BAD_REQUEST),
            (CoreError::not_authenticated("x"), StatusCode::UNAUTHORIZED),
            (CoreError::session_expired("x"), StatusCode::UNAUTHORIZED),
            (CoreError::not_found("x"), StatusCode::NOT_FOUND),
            (CoreError::conflict("x"), StatusCode::CONFLICT),
            (CoreError::internal("x"), StatusCode::INTERNAL_SERVER_ERROR),
            (CoreError::readonly_mode(), StatusCode::SERVICE_UNAVAILABLE),
        ];
        for (err, expected) in cases {
            assert_eq!(core_error_to_status(err), expected);
        }
    }

    #[test]
    fn batch_operation_request_conversion_preserves_wire_fields() {
        let req: BatchOperationRequest = serde_json::from_str(
            r#"{"task_ids":["a","b"],"all":false,"delete_files":true,"owner_uid":7}"#,
        )
        .unwrap();
        let core_req = ids_of(req);
        assert_eq!(
            core_req.task_ids,
            Some(vec!["a".to_string(), "b".to_string()])
        );
        assert_eq!(core_req.all, Some(false));
        assert_eq!(core_req.delete_files, Some(true));
        assert_eq!(core_req.uid, Some(7));
    }

    #[test]
    fn batch_operation_request_conversion_keeps_defaults() {
        let req: BatchOperationRequest = serde_json::from_str("{}").unwrap();
        let core_req = ids_of(req);
        assert_eq!(core_req.task_ids, None);
        assert_eq!(core_req.all, None);
        assert_eq!(core_req.delete_files, None);
        assert_eq!(core_req.uid, None);
    }
}
