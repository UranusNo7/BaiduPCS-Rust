//! 文件与网盘 HTTP 适配器（薄层）。
//!
//! 业务编排全部在 [`crate::core::files`]；本文件只保留：
//! Axum 参数提取 → 调用 Core 用例 → 把结果 / `CoreError` 映射回旧契约。
//!
//! 旧契约注意：8 个文件接口的**所有**响应（包括校验失败、未登录、内部错误）
//! 都是 HTTP 200 + `ApiResponse { code, message, data? }`；本适配器保持该行为：
//! - `InvalidArgument` → `code=400`
//! - `NotAuthenticated` → `code=401`
//! - `Conflict` → `code=132`（仅 `delete_files` 的百度风控 errno=132）
//! - `SessionExpired` / `Internal` → `code=500`（`message` 已是旧最终文案）

use crate::core::files as file_core;
use crate::core::{CoreError, CoreErrorCode};
use crate::server::handlers::ApiResponse;
use crate::server::AppState;
use axum::{
    extract::{Query, State},
    http::StatusCode,
    Json,
};

/// 旧 HTTP 线缆 DTO 现定义在 Core；保留 `handlers::file::*` 下的同名可解析路径。
pub use crate::core::files::{
    CopyFilesRequest, CreateFolderRequest, CreateFolderResponse as CreateFolderData,
    DeleteFilesRequest, DeleteFilesResponse as DeleteFilesData,
    DownloadUrlRequest as DownloadUrlQuery, DownloadUrlResponse as DownloadUrlData,
    FileItemWithEncryption, FileListRequest as FileListQuery, FileListResponse as FileListData,
    FileOperationResponse as FileOperationOutcomeDto, MoveFilesRequest, RenameFileRequest,
    SearchFilesRequest as SearchQuery, SearchFilesResponse as SearchData,
};

/// 旧文件域 `CoreError` → `ApiResponse.code` 映射。
///
/// 文件域旧实现无论哪类错误都返回 HTTP 200 的 `ApiResponse::error(code, msg)`，
/// 因此这里只把 `CoreError.code` 还原为业务 `code`；`message` 直接沿用
/// `CoreError.message`（Core 已生成与旧 handler 完全一致的用户文案）。
fn map_core_error<T>(err: CoreError) -> Json<ApiResponse<T>> {
    let code = match err.code {
        CoreErrorCode::InvalidArgument => 400,
        CoreErrorCode::NotAuthenticated => 401,
        // 仅 delete_files 在百度业务响应 errno=132 时返回 Conflict；HTTP 旧契约
        // 将该值直接透传为业务 code=132（由前端弹安全验证引导），而非 409。
        CoreErrorCode::Conflict => 132,
        // SessionExpired（-6 重试后仍失败）与 Internal 在旧 handler 中均为 code=500。
        CoreErrorCode::SessionExpired | CoreErrorCode::Internal => 500,
        // 文件域当前不产生以下类别；按旧实现兜底为 500。
        CoreErrorCode::NotFound
        | CoreErrorCode::AccountUnavailable
        | CoreErrorCode::ReadonlyMode => 500,
    };
    Json(ApiResponse::error(code, err.message))
}

/// 获取文件列表
///
/// GET /api/v1/files?dir=/&page=1&page_size=100
pub async fn get_file_list(
    State(state): State<AppState>,
    Query(params): Query<FileListQuery>,
) -> Result<Json<ApiResponse<FileListData>>, StatusCode> {
    match file_core::get_file_list(&state, params).await {
        Ok(data) => Ok(Json(ApiResponse::success(data))),
        Err(err) => Ok(map_core_error(err)),
    }
}

/// 搜索文件
///
/// GET /api/v1/files/search?key=xxx&page=1&num=100&recursion=1
pub async fn search_files(
    State(state): State<AppState>,
    Query(params): Query<SearchQuery>,
) -> Result<Json<ApiResponse<SearchData>>, StatusCode> {
    match file_core::search_files(&state, params).await {
        Ok(data) => Ok(Json(ApiResponse::success(data))),
        Err(err) => Ok(map_core_error(err)),
    }
}

/// 获取下载链接
///
/// GET /api/v1/files/download?fs_id=123456&path=/apps/test/file.zip
pub async fn get_download_url(
    State(state): State<AppState>,
    Query(params): Query<DownloadUrlQuery>,
) -> Result<Json<ApiResponse<DownloadUrlData>>, StatusCode> {
    match file_core::get_download_url(&state, params).await {
        Ok(data) => Ok(Json(ApiResponse::success(data))),
        Err(err) => Ok(map_core_error(err)),
    }
}

/// 删除文件
///
/// POST /api/v1/files/delete
/// Body: { "paths": ["/path/to/file1", "/path/to/file2"] }
pub async fn delete_files(
    State(state): State<AppState>,
    Json(request): Json<DeleteFilesRequest>,
) -> Result<Json<ApiResponse<DeleteFilesData>>, StatusCode> {
    match file_core::delete_files(&state, request).await {
        Ok(data) => Ok(Json(ApiResponse::success(data))),
        Err(err) => Ok(map_core_error(err)),
    }
}

/// 创建文件夹
///
/// POST /api/v1/files/folder
/// Body: { "path": "/apps/test/新建文件夹" }
pub async fn create_folder(
    State(state): State<AppState>,
    Json(request): Json<CreateFolderRequest>,
) -> Result<Json<ApiResponse<CreateFolderData>>, StatusCode> {
    match file_core::create_folder(&state, request).await {
        Ok(data) => Ok(Json(ApiResponse::success(data))),
        Err(err) => Ok(map_core_error(err)),
    }
}

/// 批量复制文件
///
/// POST /api/v1/files/copy
/// Body: { "items": [{"path":"/a/x.mp4","dest":"/b","newname":"x.mp4"}, ...] }
pub async fn copy_files(
    State(state): State<AppState>,
    Json(request): Json<CopyFilesRequest>,
) -> Result<Json<ApiResponse<FileOperationOutcomeDto>>, StatusCode> {
    match file_core::copy_files(&state, request).await {
        Ok(data) => Ok(Json(ApiResponse::success(data))),
        Err(err) => Ok(map_core_error(err)),
    }
}

/// 批量移动文件
///
/// POST /api/v1/files/move
/// Body: { "items": [{"path":"/a/x.mp4","dest":"/b","newname":"x.mp4"}, ...] }
pub async fn move_files(
    State(state): State<AppState>,
    Json(request): Json<MoveFilesRequest>,
) -> Result<Json<ApiResponse<FileOperationOutcomeDto>>, StatusCode> {
    match file_core::move_files(&state, request).await {
        Ok(data) => Ok(Json(ApiResponse::success(data))),
        Err(err) => Ok(map_core_error(err)),
    }
}

/// 重命名单个文件
///
/// POST /api/v1/files/rename
/// Body: { "item": {"path":"/a/x.mp4","newname":"y.mp4","id":1234} }
pub async fn rename_file(
    State(state): State<AppState>,
    Json(request): Json<RenameFileRequest>,
) -> Result<Json<ApiResponse<FileOperationOutcomeDto>>, StatusCode> {
    match file_core::rename_file(&state, request).await {
        Ok(data) => Ok(Json(ApiResponse::success(data))),
        Err(err) => Ok(map_core_error(err)),
    }
}
