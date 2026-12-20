//! 任务摘要 HTTP 适配器（薄层）。
//!
//! 业务编排全部在 [`crate::core::task_summary`]；本文件只保留 Axum 参数提取 →
//! 调用 Core 用例 → 旧 `ApiResponse<TasksSummary>` 映射。
//!
//! 旧契约：`GET /api/v1/tasks/summary` 永远返回 HTTP 200 + `ApiResponse::success`；
//! 摘要只读内存任务/历史库，没有业务失败分支。Core 用例基于 `&AppState` 也不产生
//! 预期内错误，适配器仅对不可预期的 `CoreError` 兜底为 `code=500`（HTTP 仍 200）。
//!
//! 旧公开路径兼容：`TransferSummary` / `TasksSummary` 现定义在 Core，这里按原名称
//! re-export，`handlers::task_summary::*` 与 `handlers::get_tasks_summary` 不变。

use axum::{extract::State, Json};

use crate::core::task_summary as task_summary_core;
use crate::core::{CoreError, CoreResult};
use crate::server::AppState;

use super::ApiResponse;

/// 旧线缆摘要 DTO 现定义在 Core；保留 `handlers::task_summary::*` 同名路径。
pub use crate::core::task_summary::{TasksSummary, TransferSummary};

/// 把 Core 结果映射为旧 `ApiResponse` 线缆响应（成功 `code=0`，意外错误兜底 500）。
fn to_legacy_response(result: CoreResult<TasksSummary>) -> ApiResponse<TasksSummary> {
    match result {
        Ok(summary) => ApiResponse::success(summary),
        Err(err) => core_error_to_response(err),
    }
}

/// Core 意外错误 → 旧 `ApiResponse::error` 兜底（摘要接口历史上没有业务错误码）。
fn core_error_to_response(err: CoreError) -> ApiResponse<TasksSummary> {
    ApiResponse::error(500, err.message)
}

/// GET /api/v1/tasks/summary
/// 上传/下载进度摘要（跨账号聚合，口径同列表页）
pub async fn get_tasks_summary(
    State(app_state): State<AppState>,
) -> Json<ApiResponse<TasksSummary>> {
    let result = task_summary_core::get_tasks_summary(&app_state).await;
    Json(to_legacy_response(result))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn success_response_keeps_legacy_api_response_shape() {
        let legacy = to_legacy_response(Ok(TasksSummary::default()));
        let json = serde_json::to_value(&legacy).unwrap();
        assert_eq!(json["code"], 0);
        assert_eq!(json["message"], "Success");
        assert_eq!(json["data"]["download"]["total"], 0);
        assert_eq!(json["data"]["upload"]["total"], 0);
        assert_eq!(json["data"]["download"]["scanning"], false);
    }

    #[test]
    fn unexpected_core_errors_fall_back_to_legacy_code_500() {
        let legacy = core_error_to_response(CoreError::internal("boom"));
        assert_eq!(legacy.code, 500);
        assert_eq!(legacy.message, "boom");
        assert!(legacy.data.is_none());

        let legacy = to_legacy_response(Err(CoreError::not_authenticated("未登录")));
        assert_eq!(legacy.code, 500);
        assert_eq!(legacy.message, "未登录");
        let json = serde_json::to_value(&legacy).unwrap();
        assert!(json.get("data").is_none(), "失败响应的 data 必须省略");
    }

    #[test]
    fn legacy_dto_paths_remain_addressable_from_handler_module() {
        let summary = crate::server::handlers::task_summary::TasksSummary {
            download: crate::server::handlers::task_summary::TransferSummary::default(),
            upload: TransferSummary {
                total: 1,
                ..TransferSummary::default()
            },
        };
        assert_eq!(summary.upload.total, 1);
    }
}
