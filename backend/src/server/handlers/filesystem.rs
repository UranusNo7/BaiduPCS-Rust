// 文件系统 API 处理器（HTTP 适配器）
//
// 业务编排全部在 `crate::core::filesystem`；本文件只做 Axum 提取、调用 Core 与旧响应映射
// （`FilesystemError` → 旧 HTTP 状态码 + `{code,message,path?}` 错误体）。

use axum::{
    extract::{Query, State},
    http::StatusCode,
    response::{IntoResponse, Response},
    Json,
};
use serde::Serialize;

use crate::core::filesystem::{
    self as core_filesystem, FilesystemError, FilesystemErrorCode, GotoRequest, GotoResponse,
    ListRequest, ListResponse, RootsResponse, ValidateRequest, ValidateResponse,
};
use crate::server::state::AppState;

// 使用 auth 模块的 ApiResponse
use super::auth::ApiResponse;

/// 错误响应
#[derive(Debug, Serialize)]
struct ErrorResponse {
    code: i32,
    message: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    path: Option<String>,
}

impl IntoResponse for FilesystemError {
    fn into_response(self) -> Response {
        let status = match self.code {
            FilesystemErrorCode::PathNotAllowed => StatusCode::FORBIDDEN,
            FilesystemErrorCode::DirectoryNotFound => StatusCode::NOT_FOUND,
            FilesystemErrorCode::PermissionDenied => StatusCode::FORBIDDEN,
            FilesystemErrorCode::SymlinkRejected => StatusCode::FORBIDDEN,
            FilesystemErrorCode::DirectoryReadFailed => StatusCode::INTERNAL_SERVER_ERROR,
            FilesystemErrorCode::InvalidPathFormat => StatusCode::BAD_REQUEST,
            FilesystemErrorCode::PathTraversalDetected => StatusCode::BAD_REQUEST,
            FilesystemErrorCode::FileNotFound => StatusCode::NOT_FOUND,
            FilesystemErrorCode::NotADirectory => StatusCode::BAD_REQUEST,
            FilesystemErrorCode::NotAFile => StatusCode::BAD_REQUEST,
            // 旧 HTTP 路径不会产生；FFI 生命周期错误兜底为 500
            FilesystemErrorCode::CoreUnavailable => StatusCode::INTERNAL_SERVER_ERROR,
        };

        let body = Json(ErrorResponse {
            code: self.code.legacy_code(),
            message: self.message,
            path: self.path,
        });

        (status, body).into_response()
    }
}

/// GET /api/v1/fs/list?path=/&page=0&page_size=100&sort_field=name&sort_order=asc
/// 列出目录内容（支持分页）
pub async fn list_directory(
    State(app_state): State<AppState>,
    Query(req): Query<ListRequest>,
) -> Result<Json<ApiResponse<ListResponse>>, FilesystemError> {
    let response = core_filesystem::list_directory(&app_state, req).await?;
    Ok(Json(ApiResponse::success(response)))
}

/// GET /api/v1/fs/goto?path=/home/user/documents
/// 路径跳转（直达路径）
pub async fn goto_path(
    State(app_state): State<AppState>,
    Query(req): Query<GotoRequest>,
) -> Json<ApiResponse<GotoResponse>> {
    let response = core_filesystem::goto_path(&app_state, req).await;
    Json(ApiResponse::success(response))
}

/// GET /api/v1/fs/validate?path=/xxx&type=file
/// 校验路径有效性
pub async fn validate_path(
    State(app_state): State<AppState>,
    Query(req): Query<ValidateRequest>,
) -> Json<ApiResponse<ValidateResponse>> {
    let response = core_filesystem::validate_path(&app_state, req).await;
    Json(ApiResponse::success(response))
}

/// GET /api/v1/fs/roots
/// 获取根目录列表（含默认目录路径）
pub async fn get_roots(
    State(app_state): State<AppState>,
) -> Result<Json<ApiResponse<RootsResponse>>, FilesystemError> {
    let response = core_filesystem::get_roots(&app_state).await?;
    Ok(Json(ApiResponse::success(response)))
}

#[cfg(test)]
mod tests {
    use super::*;
    use FilesystemErrorCode as C;

    async fn status_and_body(err: FilesystemError) -> (u16, serde_json::Value) {
        let resp = err.into_response();
        let status = resp.status().as_u16();
        let bytes = axum::body::to_bytes(resp.into_body(), usize::MAX)
            .await
            .expect("读取响应体");
        let body = serde_json::from_slice(&bytes).expect("响应体应为 JSON");
        (status, body)
    }

    #[tokio::test]
    async fn filesystem_error_maps_to_legacy_status_codes_and_error_body() {
        let cases = [
            (C::PathNotAllowed, 403, 50001, "路径不在允许访问的范围内"),
            (C::DirectoryNotFound, 404, 50002, "目录不存在"),
            (C::PermissionDenied, 403, 50003, "没有权限访问该路径"),
            (C::SymlinkRejected, 403, 50004, "不允许访问符号链接"),
            (C::DirectoryReadFailed, 500, 50005, "读取目录失败"),
            (C::InvalidPathFormat, 400, 50006, "路径格式无效"),
            (C::PathTraversalDetected, 400, 50007, "检测到路径穿越攻击"),
            (C::FileNotFound, 404, 50008, "文件不存在"),
            (C::NotADirectory, 400, 50009, "指定路径不是目录"),
            (C::NotAFile, 400, 50010, "指定路径不是文件"),
        ];
        for (code, expected_status, legacy_code, message) in cases {
            // 不带 path：响应体省略 path 字段
            let (status, body) = status_and_body(FilesystemError::new(code)).await;
            assert_eq!(status, expected_status, "状态码不匹配: {:?}", code);
            assert_eq!(
                body,
                serde_json::json!({"code": legacy_code, "message": message})
            );
            assert!(body.get("path").is_none());

            // 带 path：响应体保留 path 字段
            let (status, body) =
                status_and_body(FilesystemError::new(code).with_path("/some/path")).await;
            assert_eq!(status, expected_status);
            assert_eq!(
                body,
                serde_json::json!({
                    "code": legacy_code,
                    "message": message,
                    "path": "/some/path"
                })
            );
        }

        // 自定义 message 原样透传
        let (status, body) = status_and_body(
            FilesystemError::new(C::DirectoryReadFailed).with_message("读取目录失败: 拒绝访问"),
        )
        .await;
        assert_eq!(status, 500);
        assert_eq!(
            body,
            serde_json::json!({"code": 50005, "message": "读取目录失败: 拒绝访问"})
        );

        // 仅 FFI 生命周期会产生的 CoreUnavailable 兜底为 500 / 50000
        let (status, body) = status_and_body(FilesystemError::core_unavailable("Core 已关闭")).await;
        assert_eq!(status, 500);
        assert_eq!(
            body,
            serde_json::json!({"code": 50000, "message": "Core 已关闭"})
        );
    }
}
