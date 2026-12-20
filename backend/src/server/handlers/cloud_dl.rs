//! 离线下载 HTTP 适配器（薄层）。
//!
//! 业务编排全部在 [`crate::core::cloud_dl`]；本文件只保留：
//! Axum 参数提取 → 调用 Core 用例 → 把结果 / `CoreError` 映射回旧契约。
//!
//! 旧契约注意：7 个离线下载路由的**所有**响应（成功、参数校验失败、未登录、任务不存在、
//! 上游失败）都是 HTTP 200 + `ApiResponse { code, message, data? }`：
//! - `InvalidArgument` → `code=400`（仅跨账号创建被拒绝）
//! - `NotAuthenticated` → `code=401`（未登录 / 客户端未初始化）
//! - `NotFound` → `code=404`（仅查询任务为空：“任务不存在”）
//! - `Internal` → `code=500`（客户端构造失败、上游失败、自动下载监控初始化失败的半成功错误）
//!
//! `message` 直接沿用 `CoreError.message`（Core 已生成与旧 handler 完全一致的文案），
//! `data` 保持旧形状（`{task_id}` / `{tasks}` / `{total}` / `{success}` / 任务对象）。
//!
//! 旧公开路径兼容：请求/响应 DTO 现定义在 Core，这里按原名称 re-export，
//! `handlers::cloud_dl::*` 的旧调用方无需改动。
//!
//! 路由：
//! - `POST   /api/v1/cloud-dl/tasks`
//! - `GET    /api/v1/cloud-dl/tasks`
//! - `DELETE /api/v1/cloud-dl/tasks/clear`
//! - `POST   /api/v1/cloud-dl/tasks/refresh`
//! - `GET    /api/v1/cloud-dl/tasks/:task_id`
//! - `DELETE /api/v1/cloud-dl/tasks/:task_id`
//! - `POST   /api/v1/cloud-dl/tasks/:task_id/cancel`

use crate::core::cloud_dl as cloud_dl_core;
use crate::core::{CoreError, CoreErrorCode};
use crate::server::handlers::ApiResponse;
use crate::server::AppState;
use axum::{
    extract::{Path, State},
    http::StatusCode,
    Json,
};

/// 旧 HTTP 线缆 DTO 现定义在 Core；保留 `handlers::cloud_dl::*` 下的同名可解析路径。
pub use crate::core::cloud_dl::{
    AddTaskRequest, AddTaskResponse, ClearTasksResponse, CloudDlTaskInfo, OperationResponse,
    TaskListResponse,
};

/// Core 错误 → 旧 HTTP 200 `ApiResponse::error(code, message)`。
///
/// 离线下载域历史上没有裸 `StatusCode` 错误分支；业务码仅 400/401/404/500。
/// `SessionExpired` 等本域当前不产生的类别按旧口径兜底为 500（`ReadonlyMode` 由 Axum
/// 只读中间件先行拦截 503）。
fn core_error_to_response<T>(err: CoreError) -> Json<ApiResponse<T>> {
    let code = match err.code {
        CoreErrorCode::InvalidArgument => 400,
        CoreErrorCode::NotAuthenticated => 401,
        CoreErrorCode::NotFound => 404,
        _ => 500,
    };
    Json(ApiResponse::error(code, err.message))
}

// =====================================================
// 添加任务
// =====================================================

/// 添加离线下载任务
///
/// POST /api/v1/cloud-dl/tasks
pub async fn add_task(
    State(state): State<AppState>,
    Json(req): Json<AddTaskRequest>,
) -> Result<Json<ApiResponse<AddTaskResponse>>, StatusCode> {
    match cloud_dl_core::add_task(&state, req).await {
        Ok(response) => Ok(Json(ApiResponse::success(response))),
        Err(err) => Ok(core_error_to_response(err)),
    }
}

// =====================================================
// 查询任务列表
// =====================================================

/// 获取离线下载任务列表
///
/// GET /api/v1/cloud-dl/tasks
pub async fn list_tasks(
    State(state): State<AppState>,
) -> Result<Json<ApiResponse<TaskListResponse>>, StatusCode> {
    match cloud_dl_core::list_tasks(&state).await {
        Ok(response) => Ok(Json(ApiResponse::success(response))),
        Err(err) => Ok(core_error_to_response(err)),
    }
}

// =====================================================
// 查询单个任务
// =====================================================

/// 查询单个离线下载任务详情
///
/// GET /api/v1/cloud-dl/tasks/:task_id
pub async fn query_task(
    State(state): State<AppState>,
    Path(task_id): Path<i64>,
) -> Result<Json<ApiResponse<CloudDlTaskInfo>>, StatusCode> {
    match cloud_dl_core::query_task(&state, task_id).await {
        Ok(task) => Ok(Json(ApiResponse::success(task))),
        Err(err) => Ok(core_error_to_response(err)),
    }
}

// =====================================================
// 取消任务
// =====================================================

/// 取消离线下载任务
///
/// POST /api/v1/cloud-dl/tasks/:task_id/cancel
pub async fn cancel_task(
    State(state): State<AppState>,
    Path(task_id): Path<i64>,
) -> Result<Json<ApiResponse<OperationResponse>>, StatusCode> {
    match cloud_dl_core::cancel_task(&state, task_id).await {
        Ok(response) => Ok(Json(ApiResponse::success(response))),
        Err(err) => Ok(core_error_to_response(err)),
    }
}

// =====================================================
// 删除任务
// =====================================================

/// 删除离线下载任务
///
/// DELETE /api/v1/cloud-dl/tasks/:task_id
pub async fn delete_task(
    State(state): State<AppState>,
    Path(task_id): Path<i64>,
) -> Result<Json<ApiResponse<OperationResponse>>, StatusCode> {
    match cloud_dl_core::delete_task(&state, task_id).await {
        Ok(response) => Ok(Json(ApiResponse::success(response))),
        Err(err) => Ok(core_error_to_response(err)),
    }
}

// =====================================================
// 清空任务记录
// =====================================================

/// 清空离线下载任务记录
///
/// DELETE /api/v1/cloud-dl/tasks/clear
pub async fn clear_tasks(
    State(state): State<AppState>,
) -> Result<Json<ApiResponse<ClearTasksResponse>>, StatusCode> {
    match cloud_dl_core::clear_tasks(&state).await {
        Ok(response) => Ok(Json(ApiResponse::success(response))),
        Err(err) => Ok(core_error_to_response(err)),
    }
}

// =====================================================
// 手动刷新
// =====================================================

/// 手动刷新离线下载任务列表
///
/// POST /api/v1/cloud-dl/tasks/refresh
pub async fn refresh_tasks(
    State(state): State<AppState>,
) -> Result<Json<ApiResponse<TaskListResponse>>, StatusCode> {
    match cloud_dl_core::refresh_tasks(&state).await {
        Ok(response) => Ok(Json(ApiResponse::success(response))),
        Err(err) => Ok(core_error_to_response(err)),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::server::handlers::auth::ApiResponse as WireApiResponse;

    /// 旧契约映射：Core 错误类别 → 旧 `ApiResponse.code`（HTTP 始终 200）。
    #[test]
    fn core_error_maps_to_legacy_business_codes() {
        let cases = [
            (CoreError::invalid_argument("x"), 400),
            (CoreError::not_authenticated("x"), 401),
            (CoreError::not_found("x"), 404),
            (CoreError::internal("x"), 500),
            (CoreError::session_expired("x"), 500),
            (CoreError::account_unavailable(), 500),
            (CoreError::conflict("x"), 500),
            (CoreError::readonly_mode(), 500),
        ];
        for (err, expected) in cases {
            let Json(resp) = core_error_to_response::<AddTaskResponse>(err.clone());
            assert_eq!(resp.code, expected, "err={err:?}");
            assert_eq!(resp.message, err.message, "message 应逐字沿用 Core 文案");
            assert!(resp.data.is_none());
        }
    }

    /// 旧 401 / 400 / 404 / 半成功 500 的精确文案与 `data` 省略形状。
    #[test]
    fn legacy_error_responses_keep_exact_message_and_omit_data() {
        let Json(resp) = core_error_to_response::<AddTaskResponse>(CoreError::not_authenticated(
            cloud_dl_core::NOT_LOGGED_IN_MESSAGE,
        ));
        let json = serde_json::to_value(&resp).unwrap();
        assert_eq!(json["code"], 401);
        assert_eq!(json["message"], "未登录或客户端未初始化");
        assert!(json.get("data").is_none());

        let Json(resp) = core_error_to_response::<OperationResponse>(CoreError::invalid_argument(
            "离线下载只能在当前账号下创建 (当前账号 uid=1, 请求 uid=2)",
        ));
        let json = serde_json::to_value(&resp).unwrap();
        assert_eq!(json["code"], 400);
        assert_eq!(
            json["message"],
            "离线下载只能在当前账号下创建 (当前账号 uid=1, 请求 uid=2)"
        );
        assert!(json.get("data").is_none());

        let Json(resp) =
            core_error_to_response::<CloudDlTaskInfo>(CoreError::not_found("任务不存在"));
        let json = serde_json::to_value(&resp).unwrap();
        assert_eq!(json["code"], 404);
        assert_eq!(json["message"], "任务不存在");
        assert!(json.get("data").is_none());

        let Json(resp) = core_error_to_response::<AddTaskResponse>(CoreError::internal(
            "离线下载任务创建成功 (task_id=9)，但自动下载监控初始化失败，请稍后重试自动下载注册",
        ));
        let json = serde_json::to_value(&resp).unwrap();
        assert_eq!(json["code"], 500);
        assert_eq!(
            json["message"],
            "离线下载任务创建成功 (task_id=9)，但自动下载监控初始化失败，请稍后重试自动下载注册"
        );
        assert!(json.get("data").is_none());
    }

    /// 成功响应与旧 `ApiResponse::success` 完全一致：`code=0`、`message="Success"`、带 data。
    #[test]
    fn success_responses_keep_legacy_api_response_shape() {
        let wire: WireApiResponse<AddTaskResponse> =
            ApiResponse::success(AddTaskResponse { task_id: 7 });
        let json = serde_json::to_value(&wire).unwrap();
        assert_eq!(
            json,
            serde_json::json!({
                "code": 0,
                "message": "Success",
                "data": { "task_id": 7 }
            })
        );

        let wire: WireApiResponse<OperationResponse> =
            ApiResponse::success(OperationResponse::success());
        let json = serde_json::to_value(&wire).unwrap();
        assert_eq!(
            json,
            serde_json::json!({
                "code": 0,
                "message": "Success",
                "data": { "success": true }
            })
        );

        let wire: WireApiResponse<ClearTasksResponse> =
            ApiResponse::success(ClearTasksResponse { total: 3 });
        let json = serde_json::to_value(&wire).unwrap();
        assert_eq!(json["data"], serde_json::json!({ "total": 3 }));
    }
}
