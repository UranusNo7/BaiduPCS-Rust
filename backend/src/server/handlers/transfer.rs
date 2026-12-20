//! 转存与分享预览 HTTP 适配器（薄层）。
//!
//! 业务编排全部在 `crate::core::transfer`；本文件只保留：
//! Axum 参数提取 → 调用 Core 用例 → 按旧契约包装 `TransferApiResponse<T>`。
//!
//! 旧契约：8 个路由的响应都是 HTTP 200 的 `{code, message, data?}`（`data` 为 `None` 时
//! 省略）；业务码 `0` / `1001–1009` / `-1` 与文案已由 Core 组装在响应里，本适配器不做
//! 业务分支或错误分类，仅在 `CoreResult` 意外返回 `Err`（Core 未运行 / 内部错误）时按
//! 旧默认口径映射为 `code = -1`。`get_all_transfers` 的返回类型保留旧的
//! `Result<Json<_>, StatusCode>`，`Err` 兜底为 500。

use crate::core::transfer as transfer_core;
use crate::core::CoreError;
use crate::server::AppState;
use axum::{
    extract::{Path, Query, State},
    http::StatusCode,
    response::Json,
};

pub use crate::core::transfer::{
    error_codes, CleanupOrphanedQuery, CleanupOrphanedResponse, CreateTransferRequest,
    CreateTransferResponse, PreviewShareDirRequest, PreviewShareInfo, PreviewShareRequest,
    PreviewShareResponse, TransferApiResponse, TransferListQuery, TransferListResponse,
};

/// Core 意外错误 → 旧 `TransferApiResponse`（HTTP 200，`code = -1`，文案沿用 Core.message）。
fn core_error_to_response<T>(err: CoreError) -> TransferApiResponse<T> {
    TransferApiResponse::error(transfer_core::GENERIC_ERROR_CODE, err.message)
}

/// POST /api/v1/transfers
/// 创建转存任务（编排见 `core::transfer::create_transfer`）。
pub async fn create_transfer(
    State(app_state): State<AppState>,
    Json(req): Json<CreateTransferRequest>,
) -> Json<TransferApiResponse<CreateTransferResponse>> {
    Json(
        transfer_core::create_transfer(&app_state, req)
            .await
            .unwrap_or_else(core_error_to_response),
    )
}

/// GET /api/v1/transfers?is_share_direct_download=&uid=
/// 获取所有转存任务（跨账号聚合 / 单账号过滤 / 排序见 Core）。
pub async fn get_all_transfers(
    State(app_state): State<AppState>,
    Query(query): Query<TransferListQuery>,
) -> Result<Json<TransferApiResponse<TransferListResponse>>, StatusCode> {
    transfer_core::get_all_transfers(&app_state, query)
        .await
        .map(Json)
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)
}

/// GET /api/v1/transfers/:id
pub async fn get_transfer(
    State(app_state): State<AppState>,
    Path(task_id): Path<String>,
) -> Json<TransferApiResponse<crate::transfer::TransferTask>> {
    Json(
        transfer_core::get_transfer(&app_state, &task_id)
            .await
            .unwrap_or_else(core_error_to_response),
    )
}

/// DELETE /api/v1/transfers/:id
/// 删除转存任务。
pub async fn delete_transfer(
    State(app_state): State<AppState>,
    Path(task_id): Path<String>,
) -> Json<TransferApiResponse<String>> {
    Json(
        transfer_core::delete_transfer(&app_state, &task_id)
            .await
            .unwrap_or_else(core_error_to_response),
    )
}

/// POST /api/v1/transfers/:id/cancel
/// 取消转存任务。
pub async fn cancel_transfer(
    State(app_state): State<AppState>,
    Path(task_id): Path<String>,
) -> Json<TransferApiResponse<String>> {
    Json(
        transfer_core::cancel_transfer(&app_state, &task_id)
            .await
            .unwrap_or_else(core_error_to_response),
    )
}

/// POST /api/v1/transfers/preview
/// 预览分享链接中的文件列表（不执行转存）。
pub async fn preview_share_files(
    State(app_state): State<AppState>,
    Json(req): Json<PreviewShareRequest>,
) -> Json<TransferApiResponse<PreviewShareResponse>> {
    Json(
        transfer_core::preview_share_files(&app_state, req)
            .await
            .unwrap_or_else(core_error_to_response),
    )
}

/// POST /api/v1/transfers/preview/dir
/// 浏览分享链接中指定目录的文件列表（文件夹导航）。
pub async fn preview_share_dir(
    State(app_state): State<AppState>,
    Json(req): Json<PreviewShareDirRequest>,
) -> Json<TransferApiResponse<PreviewShareResponse>> {
    Json(
        transfer_core::preview_share_dir(&app_state, req)
            .await
            .unwrap_or_else(core_error_to_response),
    )
}

/// POST /api/v1/transfers/cleanup?include_foreign=
/// 手动清理孤立的临时目录。
pub async fn cleanup_orphaned_temp_dirs(
    State(app_state): State<AppState>,
    Query(query): Query<CleanupOrphanedQuery>,
) -> Json<TransferApiResponse<CleanupOrphanedResponse>> {
    Json(
        transfer_core::cleanup_orphaned_temp_dirs(&app_state, query)
            .await
            .unwrap_or_else(core_error_to_response),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn core_error_falls_back_to_legacy_generic_response() {
        let resp: TransferApiResponse<String> = core_error_to_response(CoreError::internal("boom"));
        assert_eq!(resp.code, -1);
        assert_eq!(resp.message, "boom");
        assert!(resp.data.is_none());

        let resp: TransferApiResponse<CreateTransferResponse> =
            core_error_to_response(CoreError::not_authenticated("未登录"));
        assert_eq!(resp.code, -1);
        assert_eq!(resp.message, "未登录");
        assert!(resp.data.is_none());
    }

    #[test]
    fn legacy_modules_keep_same_public_re_exports() {
        // 旧公开路径 handlers::transfer::error_codes 与 handlers::transfer::TransferApiResponse 仍可用
        assert_eq!(error_codes::NEED_PASSWORD, 1001);
        assert_eq!(error_codes::TASK_NOT_FOUND, 1006);
        assert_eq!(error_codes::DOWNLOAD_FAILED, 1009);
        let resp = TransferApiResponse::success("ok".to_string());
        assert_eq!(resp.code, 0);
        assert_eq!(resp.message, "success");
        assert_eq!(resp.data.as_deref(), Some("ok"));
    }
}
