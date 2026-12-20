//! 文件夹下载 HTTP 适配器（薄层）。
//!
//! 业务编排全部在 `crate::core::folder_download`；本文件只保留：
//! Axum 参数提取 → 调用 Core 用例 → 把结果 / `CoreError` 按旧契约映射为
//! `Result<Json<ApiResponse<_>>, StatusCode>`（裸 StatusCode 错误语义不变）。
//!
//! 旧 HTTP 状态码契约（逐路由）：
//! - `POST /api/v1/downloads/folder`：未登录 401、目标账号不存在 404、创建失败 500；
//! - `GET /api/v1/downloads/folders`：无账号也 200 返回（可能为空的）列表；
//! - `GET /api/v1/downloads/folder/:id` 与 `.../skipped`：找不到 404；
//! - `GET /api/v1/downloads/all`：无账号也 200 返回（可能为空的）混合列表；
//! - `POST .../pause`、`POST .../resume`、`DELETE .../folder/:id`：旧实现对所有底层
//!   失败一律 500，因此 Core 的 `Internal` 映射回 500（这些路由历史上没有 400/404/409）。

use crate::core::folder_download as folder_download_core;
use crate::core::{CoreError, CoreErrorCode};
use crate::downloader::folder::SkippedFile;
use crate::downloader::FolderDownload;
use crate::server::extractors::UidQuery;
use crate::server::AppState;
use axum::{
    extract::{Path, Query, State},
    http::StatusCode,
    response::Json,
};

use super::ApiResponse;

/// 旧 HTTP 线缆 DTO 现定义在 Core；保留 `handlers::folder_download::*`（以及
/// `handlers::*`）下的同名可解析路径。
pub use crate::core::folder_download::{
    CreateFolderDownloadRequest, DeleteFolderQuery, DownloadItem,
};

/// Core 错误 → 旧 folder_download 路由的裸 HTTP 状态码。
///
/// 旧契约只有 401（未登录）、404（目标账号不存在 / 文件夹不存在）、500（其余失败）。
/// pause/resume/cancel 的底层失败在 Core 中统一为 `Internal`，这里仍映射 500；
/// 只读模式由 Axum 中间件先行拦截 503，不由本映射负责。
fn core_error_to_status(err: CoreError) -> StatusCode {
    match err.code {
        CoreErrorCode::NotAuthenticated | CoreErrorCode::SessionExpired => {
            StatusCode::UNAUTHORIZED
        }
        CoreErrorCode::NotFound => StatusCode::NOT_FOUND,
        _ => StatusCode::INTERNAL_SERVER_ERROR,
    }
}

/// POST /api/v1/downloads/folder
/// 创建文件夹下载（业务编排见 `core::folder_download::create_folder_download`）。
pub async fn create_folder_download(
    State(app_state): State<AppState>,
    Json(req): Json<CreateFolderDownloadRequest>,
) -> Result<Json<ApiResponse<String>>, StatusCode> {
    let folder_id = folder_download_core::create_folder_download(&app_state, req)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(folder_id)))
}

/// GET /api/v1/downloads/folders
/// 获取所有文件夹下载（过滤内部隐藏文件夹在 Core 中完成）。
pub async fn get_all_folder_downloads(
    State(app_state): State<AppState>,
) -> Result<Json<ApiResponse<Vec<FolderDownload>>>, StatusCode> {
    let folders = folder_download_core::get_all_folder_downloads(&app_state)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(folders)))
}

/// GET /api/v1/downloads/folder/:id
/// 获取指定文件夹下载。
pub async fn get_folder_download(
    State(app_state): State<AppState>,
    Path(folder_id): Path<String>,
) -> Result<Json<ApiResponse<FolderDownload>>, StatusCode> {
    let folder = folder_download_core::get_folder_download(&app_state, &folder_id)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(folder)))
}

/// GET /api/v1/downloads/folder/:id/skipped
/// 获取该文件夹因冲突策略被跳过的文件明细。
pub async fn get_folder_skipped_files(
    State(app_state): State<AppState>,
    Path(folder_id): Path<String>,
) -> Result<Json<ApiResponse<Vec<SkippedFile>>>, StatusCode> {
    let skipped = folder_download_core::get_folder_skipped_files(&app_state, &folder_id)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(skipped)))
}

/// GET /api/v1/downloads/all
/// 获取所有下载（文件+文件夹混合，按创建时间倒序；缺省跨账号聚合，`?uid=X` 仅该账号）。
pub async fn get_all_downloads_mixed(
    State(app_state): State<AppState>,
    Query(q): Query<UidQuery>,
) -> Result<Json<ApiResponse<Vec<DownloadItem>>>, StatusCode> {
    let items = folder_download_core::get_all_downloads_mixed(&app_state, q.uid)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success(items)))
}

/// POST /api/v1/downloads/folder/:id/pause
/// 暂停文件夹下载。
pub async fn pause_folder_download(
    State(app_state): State<AppState>,
    Path(folder_id): Path<String>,
) -> Result<Json<ApiResponse<String>>, StatusCode> {
    folder_download_core::pause_folder_download(&app_state, &folder_id)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success("已暂停".to_string())))
}

/// POST /api/v1/downloads/folder/:id/resume
/// 恢复文件夹下载。
pub async fn resume_folder_download(
    State(app_state): State<AppState>,
    Path(folder_id): Path<String>,
) -> Result<Json<ApiResponse<String>>, StatusCode> {
    folder_download_core::resume_folder_download(&app_state, &folder_id)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success("已恢复".to_string())))
}

/// DELETE /api/v1/downloads/folder/:id
/// 取消/删除文件夹下载（可选 `?delete_files=true` 同时删除本次下载产生的文件）。
pub async fn cancel_folder_download(
    State(app_state): State<AppState>,
    Path(folder_id): Path<String>,
    Query(query): Query<DeleteFolderQuery>,
) -> Result<Json<ApiResponse<String>>, StatusCode> {
    folder_download_core::cancel_folder_download(&app_state, &folder_id, query.delete_files)
        .await
        .map_err(core_error_to_status)?;
    Ok(Json(ApiResponse::success("已取消".to_string())))
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 旧 folder_download 路由只有 401/404/500 三种错误状态；其余类别
    /// （Core 目前不会在这些用例产生）也回落到 500，不引入旧前端未见过的状态码。
    #[test]
    fn core_error_maps_to_legacy_status_codes() {
        let cases = [
            (CoreError::not_authenticated("x"), StatusCode::UNAUTHORIZED),
            (CoreError::session_expired("x"), StatusCode::UNAUTHORIZED),
            (CoreError::not_found("x"), StatusCode::NOT_FOUND),
            (CoreError::internal("x"), StatusCode::INTERNAL_SERVER_ERROR),
            (CoreError::account_unavailable(), StatusCode::INTERNAL_SERVER_ERROR),
            (CoreError::invalid_argument("x"), StatusCode::INTERNAL_SERVER_ERROR),
            (CoreError::conflict("x"), StatusCode::INTERNAL_SERVER_ERROR),
            (CoreError::readonly_mode(), StatusCode::INTERNAL_SERVER_ERROR),
        ];
        for (err, expected) in cases {
            assert_eq!(core_error_to_status(err), expected);
        }
    }

    /// `handlers::folder_download::*` 的旧公开类型路径仍可解析，
    /// 且解析行为（uid/owner_uid alias、delete_files 默认值）与旧 handler 一致。
    #[test]
    fn legacy_dto_paths_remain_addressable_from_handler_module() {
        let req: crate::server::handlers::folder_download::CreateFolderDownloadRequest =
            serde_json::from_str(r#"{"path":"/dir","owner_uid":5}"#).unwrap();
        assert_eq!(req.path, "/dir");
        assert_eq!(req.uid, Some(5));
        assert_eq!(req.original_name, None);
        assert_eq!(req.conflict_strategy, None);

        let q: crate::server::handlers::folder_download::DeleteFolderQuery =
            serde_json::from_str("{}").unwrap();
        assert!(!q.delete_files);

        // DownloadItem 仍是同名可解析类型，且保留内部标签 "type" 的小写线缆形状
        let item = crate::server::handlers::folder_download::DownloadItem::File {
            task: crate::downloader::DownloadTask::new(
                1,
                "/remote/a".to_string(),
                std::path::PathBuf::from("/local/a"),
                3,
                crate::auth::Uid::new(1),
            ),
        };
        let json = serde_json::to_value(&item).unwrap();
        assert_eq!(json["type"], "file");
        assert!(json.get("task").is_none());
    }
}
