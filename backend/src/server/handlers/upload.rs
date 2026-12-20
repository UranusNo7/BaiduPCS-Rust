//! 上传与扫描 HTTP 适配器（薄层）。
//!
//! 业务编排全部在 `crate::core::upload`；本文件只保留：
//! Axum 参数提取 → 调用 Core 用例 → 把结果 / `CoreError` 按旧契约映射为响应。
//!
//! 旧契约形状：
//! - 创建单文件/文件夹/批量上传：`ApiResult<Json<ApiResponse<_>>>`（错误为
//!   `ApiError`：400 `BadRequest` / 401 `Unauthorized` / 500 `Internal`）。
//! - 列表/查询/单任务控制/clear/批量控制/扫描状态与取消：成功 HTTP 200
//!   `ApiResponse::success(_)`，错误为裸 `StatusCode`（404/409/500/401）。
//! - clear / 批量控制：`AccountUnavailable` 不参与（显式 uid 不校验存在性，
//!   找不到 manager 为旧 500）；创建类接口的 `AccountUnavailable` 按旧行为映射为
//!   `ApiError::BadRequest(message)`（保留“账号 uid=... 不存在”等文案）。

use crate::core::upload as upload_core;
use crate::core::{CoreError, CoreErrorCode};
use crate::server::error::{ApiError, ApiResult};
use crate::server::extractors::UidQuery;
use crate::server::AppState;
use crate::uploader::UploadTask;
use axum::{
    extract::{Path, Query, State},
    http::StatusCode,
    response::Json,
};

use super::common::{
    BatchOperationItem, BatchOperationRequest, BatchOperationResponse,
};

use super::ApiResponse;

/// 旧 HTTP 线缆 DTO 现定义在 Core；保留 `handlers::upload::*` 下的同名可解析路径。
pub use crate::core::upload::{
    CreateBatchUploadRequest, CreateFolderUploadRequest, CreateUploadRequest, FolderScanOptions,
    ScanStartResponse, ScanStatusResponse, UploadClearScopeQuery,
};

/// Core 错误 → 创建类路由（`ApiResult`）的旧 `ApiError` 映射。
///
/// - `AccountUnavailable` → `BadRequest(message)`：旧 create_upload /
///   create_batch_upload / create_folder_upload 对“显式 uid 无 manager / 账号不存在 /
///   文件夹扫描无活跃账号”均返回 `ApiError::BadRequest`（HTTP 400 + 旧文案），
///   与通用 `From<CoreError> for ApiError` 的 `AccountNotAvailable` 不同。
/// - 其余类别沿用通用转换：`InvalidArgument` → 400 `BadRequest(message)`，
///   `NotAuthenticated` → 401 `Unauthorized(message)`，`Internal` → 500
///   `Internal(anyhow!(details 或 message))`。
fn core_error_to_api_error(err: CoreError) -> ApiError {
    match err.code {
        CoreErrorCode::AccountUnavailable => ApiError::BadRequest(err.message),
        _ => ApiError::from(err),
    }
}

/// Core 错误 → 裸 `StatusCode` 路由的旧状态码映射。
///
/// 创建类路由不走这里；这些路由的旧错误只有 404（任务/扫描不存在）、
/// 409（历史/终态或状态冲突）、500（内部错误/管理器缺失）和 401（未登录）。
fn core_error_to_status(err: CoreError) -> StatusCode {
    match err.code {
        CoreErrorCode::InvalidArgument | CoreErrorCode::AccountUnavailable => {
            StatusCode::BAD_REQUEST
        }
        CoreErrorCode::NotAuthenticated | CoreErrorCode::SessionExpired => {
            StatusCode::UNAUTHORIZED
        }
        CoreErrorCode::NotFound => StatusCode::NOT_FOUND,
        CoreErrorCode::Conflict => StatusCode::CONFLICT,
        CoreErrorCode::ReadonlyMode => StatusCode::SERVICE_UNAVAILABLE,
        CoreErrorCode::Internal => StatusCode::INTERNAL_SERVER_ERROR,
    }
}

// ============================================
// 创建
// ============================================

/// POST /api/v1/uploads
/// 创建单文件上传任务（多账号路由，业务编排见 `core::upload::create_upload`）。
pub async fn create_upload(
    State(app_state): State<AppState>,
    Json(req): Json<CreateUploadRequest>,
) -> ApiResult<Json<ApiResponse<String>>> {
    let task_id = upload_core::create_upload(&app_state, req)
        .await
        .map_err(core_error_to_api_error)?;
    Ok(Json(ApiResponse::success(task_id)))
}

/// POST /api/v1/uploads/folder
/// 创建文件夹上传任务（异步扫描模式）。
pub async fn create_folder_upload(
    State(app_state): State<AppState>,
    Json(req): Json<CreateFolderUploadRequest>,
) -> ApiResult<Json<ApiResponse<ScanStartResponse>>> {
    let response = upload_core::create_folder_upload(&app_state, req)
        .await
        .map_err(core_error_to_api_error)?;
    Ok(Json(ApiResponse::success(response)))
}

/// POST /api/v1/uploads/batch
/// 批量创建上传任务（多账号路由）。
pub async fn create_batch_upload(
    State(app_state): State<AppState>,
    Json(req): Json<CreateBatchUploadRequest>,
) -> ApiResult<Json<ApiResponse<Vec<String>>>> {
    let task_ids = upload_core::create_batch_upload(&app_state, req)
        .await
        .map_err(core_error_to_api_error)?;
    Ok(Json(ApiResponse::success(task_ids)))
}

// ============================================
// 查询
// ============================================

/// GET /api/v1/uploads?uid=
/// 获取所有上传任务（缺省跨账号聚合；`?uid=X` 仅该账号）。
pub async fn get_all_uploads(
    State(app_state): State<AppState>,
    Query(q): Query<UidQuery>,
) -> Result<Json<ApiResponse<Vec<UploadTask>>>, StatusCode> {
    let tasks = upload_core::get_all_uploads(&app_state, q.uid)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(tasks)))
}

/// GET /api/v1/uploads/:id
/// 获取指定上传任务（按 task_id 跨账号反查归属 manager）。
pub async fn get_upload(
    State(app_state): State<AppState>,
    Path(task_id): Path<String>,
) -> Result<Json<ApiResponse<UploadTask>>, StatusCode> {
    let task = upload_core::get_upload(&app_state, &task_id)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(task)))
}

// ============================================
// 单任务控制
// ============================================

/// POST /api/v1/uploads/:id/pause
/// 暂停上传任务（多账号路由）。
pub async fn pause_upload(
    State(app_state): State<AppState>,
    Path(task_id): Path<String>,
) -> Result<Json<ApiResponse<String>>, StatusCode> {
    upload_core::pause_upload(&app_state, &task_id)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success("已暂停".to_string())))
}

/// POST /api/v1/uploads/:id/resume
/// 恢复上传任务（多账号路由）。
pub async fn resume_upload(
    State(app_state): State<AppState>,
    Path(task_id): Path<String>,
) -> Result<Json<ApiResponse<String>>, StatusCode> {
    upload_core::resume_upload(&app_state, &task_id)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success("已恢复".to_string())))
}

/// DELETE /api/v1/uploads/:id
/// 删除上传任务（多账号路由）。
pub async fn delete_upload(
    State(app_state): State<AppState>,
    Path(task_id): Path<String>,
) -> Result<Json<ApiResponse<String>>, StatusCode> {
    upload_core::delete_upload(&app_state, &task_id)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success("已删除".to_string())))
}

// ============================================
// 清理
// ============================================

/// POST /api/v1/uploads/clear/completed
/// 清除已完成的上传任务（按 effective_uid 过滤）。
pub async fn clear_completed_uploads(
    State(app_state): State<AppState>,
    Query(query): Query<UploadClearScopeQuery>,
) -> Result<Json<ApiResponse<usize>>, StatusCode> {
    let count = upload_core::clear_completed_uploads(&app_state, query.uid)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(count)))
}

/// POST /api/v1/uploads/clear/failed
/// 清除失败的上传任务（按 effective_uid 过滤）。
pub async fn clear_failed_uploads(
    State(app_state): State<AppState>,
    Query(query): Query<UploadClearScopeQuery>,
) -> Result<Json<ApiResponse<usize>>, StatusCode> {
    let count = upload_core::clear_failed_uploads(&app_state, query.uid)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(count)))
}

// ============================================
// 扫描状态 / 取消
// ============================================

/// GET /api/v1/uploads/scan/:id
/// 查询扫描任务状态。
pub async fn get_scan_status(
    State(app_state): State<AppState>,
    Path(scan_task_id): Path<String>,
) -> Result<Json<ApiResponse<ScanStatusResponse>>, StatusCode> {
    let response = upload_core::get_scan_status(&app_state, &scan_task_id)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(response)))
}

/// POST /api/v1/uploads/scan/:id/cancel
/// 取消扫描任务。
pub async fn cancel_scan(
    State(app_state): State<AppState>,
    Path(scan_task_id): Path<String>,
) -> Result<Json<ApiResponse<String>>, StatusCode> {
    upload_core::cancel_scan(&app_state, &scan_task_id)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success("已取消".to_string())))
}

// ==================== 批量操作 ====================

impl From<BatchOperationRequest> for upload_core::BatchUploadOperationRequest {
    fn from(req: BatchOperationRequest) -> Self {
        Self {
            task_ids: req.task_ids,
            all: req.all,
            delete_files: req.delete_files,
            uid: req.uid,
        }
    }
}

impl From<upload_core::BatchUploadOperationResponse> for BatchOperationResponse {
    fn from(response: upload_core::BatchUploadOperationResponse) -> Self {
        Self {
            total: response.total,
            success_count: response.success_count,
            failed_count: response.failed_count,
            results: response
                .results
                .into_iter()
                .map(|item| BatchOperationItem {
                    task_id: item.task_id,
                    success: item.success,
                    error: item.error,
                })
                .collect(),
        }
    }
}

/// POST /api/v1/uploads/batch/pause
pub async fn batch_pause_uploads(
    State(app_state): State<AppState>,
    Json(req): Json<BatchOperationRequest>,
) -> Result<Json<ApiResponse<BatchOperationResponse>>, StatusCode> {
    let response = upload_core::batch_pause_uploads(&app_state, req.into())
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(response.into())))
}

/// POST /api/v1/uploads/batch/resume
pub async fn batch_resume_uploads(
    State(app_state): State<AppState>,
    Json(req): Json<BatchOperationRequest>,
) -> Result<Json<ApiResponse<BatchOperationResponse>>, StatusCode> {
    let response = upload_core::batch_resume_uploads(&app_state, req.into())
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(response.into())))
}

/// POST /api/v1/uploads/batch/delete
pub async fn batch_delete_uploads(
    State(app_state): State<AppState>,
    Json(req): Json<BatchOperationRequest>,
) -> Result<Json<ApiResponse<BatchOperationResponse>>, StatusCode> {
    let response = upload_core::batch_delete_uploads(&app_state, req.into())
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(response.into())))
}

#[cfg(test)]
mod tests {
    use super::*;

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
    fn create_routes_map_core_errors_to_legacy_api_errors() {
        let account_missing = CoreError {
            code: CoreErrorCode::AccountUnavailable,
            message: "账号 uid=42 不存在".to_string(),
            retryable: false,
            details: Some("uid=42 未注册上传管理器".to_string()),
        };
        match core_error_to_api_error(account_missing) {
            ApiError::BadRequest(msg) => assert_eq!(msg, "账号 uid=42 不存在"),
            other => panic!("AccountUnavailable 应映射为 BadRequest，实际: {other:?}"),
        }

        match core_error_to_api_error(CoreError::not_authenticated("无活跃账号")) {
            ApiError::Unauthorized(msg) => assert_eq!(msg, "无活跃账号"),
            other => panic!("NotAuthenticated 应映射为 Unauthorized，实际: {other:?}"),
        }

        match core_error_to_api_error(CoreError::invalid_argument("bad path")) {
            ApiError::BadRequest(msg) => assert_eq!(msg, "bad path"),
            other => panic!("InvalidArgument 应映射为 BadRequest，实际: {other:?}"),
        }

        // 旧 handler 用 ApiError::Internal(anyhow!(e.to_string())) → details 即底层错误文本
        match core_error_to_api_error(CoreError::internal_with_details("创建失败", "boom")) {
            ApiError::Internal(err) => assert_eq!(err.to_string(), "boom"),
            other => panic!("Internal 应映射为 Internal，实际: {other:?}"),
        }
    }

    #[test]
    fn batch_operation_request_conversion_preserves_wire_fields() {
        let req: BatchOperationRequest = serde_json::from_str(
            r#"{"task_ids":["a","b"],"all":false,"delete_files":true,"owner_uid":7}"#,
        )
        .unwrap();
        let core_req: upload_core::BatchUploadOperationRequest = req.into();
        assert_eq!(
            core_req.task_ids,
            Some(vec!["a".to_string(), "b".to_string()])
        );
        assert_eq!(core_req.all, Some(false));
        assert_eq!(core_req.delete_files, Some(true));
        assert_eq!(core_req.uid, Some(7));

        let req: BatchOperationRequest = serde_json::from_str("{}").unwrap();
        let core_req: upload_core::BatchUploadOperationRequest = req.into();
        assert_eq!(core_req.task_ids, None);
        assert_eq!(core_req.all, None);
        assert_eq!(core_req.delete_files, None);
        assert_eq!(core_req.uid, None);
    }

    #[test]
    fn batch_operation_response_conversion_preserves_shape() {
        let core_response = upload_core::BatchUploadOperationResponse::from_results(vec![
            upload_core::BatchUploadOperationItem {
                task_id: "t1".to_string(),
                success: true,
                error: None,
            },
            upload_core::BatchUploadOperationItem {
                task_id: "t2".to_string(),
                success: false,
                error: Some("denied".to_string()),
            },
        ]);
        let legacy: BatchOperationResponse = core_response.into();
        assert_eq!(legacy.total, 2);
        assert_eq!(legacy.success_count, 1);
        assert_eq!(legacy.failed_count, 1);
        let json = serde_json::to_value(&legacy).unwrap();
        assert_eq!(json["total"], 2);
        assert_eq!(json["success_count"], 1);
        assert_eq!(json["failed_count"], 1);
        assert_eq!(json["results"][0]["task_id"], "t1");
        assert_eq!(json["results"][0]["success"], true);
        assert!(json["results"][0].get("error").is_none());
        assert_eq!(json["results"][1]["error"], "denied");
    }

    #[test]
    fn legacy_request_type_names_remain_re_exported() {
        // handlers::upload 下的旧公开类型名继续可用（由 core::upload 重导出）
        let r: CreateUploadRequest =
            serde_json::from_str(r#"{"local_path":"/a","remote_path":"/b"}"#).unwrap();
        assert_eq!(r.skip_rapid_upload, None);
        let r: CreateFolderUploadRequest = serde_json::from_str(
            r#"{"local_folder":"/a","remote_folder":"/b","scan_options":{"skip_hidden":false}}"#,
        )
        .unwrap();
        assert_eq!(r.scan_options.unwrap().skip_hidden, false);
        let r: CreateBatchUploadRequest =
            serde_json::from_str(r#"{"files":[["/a","/b"]],"owner_uid":1}"#).unwrap();
        assert_eq!(r.uid, Some(1));
        let q: UploadClearScopeQuery = serde_json::from_str(r#"{"owner_uid":2}"#).unwrap();
        assert_eq!(q.uid, Some(2));
    }
}
