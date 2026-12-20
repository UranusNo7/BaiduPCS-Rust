//! 加密数据导出 HTTP 适配器（薄层）。
//!
//! 业务编排全部在 [`crate::core::encryption_export`]；本文件只保留：
//! Axum 参数提取 → 调用 Core 用例 → 把结果 / `CoreError` 映射回旧契约。
//!
//! 实现解密数据包导出功能的 API 端点：
//! - POST /api/v1/encryption/export-bundle: 导出完整解密数据包（ZIP）
//! - GET /api/v1/encryption/export-mapping: 导出映射数据（JSON）
//! - GET /api/v1/encryption/export-keys: 导出密钥配置（JSON）
//!
//! 旧响应形状（混合，逐路由保持）：
//! - 成功导出映射/密钥：HTTP 200 + 本模块的 `ApiResponse<T>` = `{success:true,data,error:null}`；
//! - 导出 ZIP：HTTP 200 二进制，响应头 `Content-Type: application/zip`、
//!   `Content-Disposition: attachment; filename="decrypt_bundle_<UTC时间戳>.zip"`、
//!   `Content-Length: <字节数>`；
//! - 失败：`ApiError` 非 200 `{code,message,details?}`。`CoreError::Internal` 经
//!   `From<CoreError> for ApiError` 变为 HTTP 500 `{code:500,message:"Internal server error",
//!   details:"<Core 文案>"}`；`CoreError::NotFound` → HTTP 404 `{code:404,message:"没有密钥配置"}`。
//!
//! 旧公开路径兼容：`KeyExportResponse` / `KeyInfo`（以及导出载荷 `ExportBundleFile`）
//! 现定义在 Core，这里按原名称 re-export；本模块的 `ApiResponse<T>` 与三个 handler 函数名不变。

use axum::{
    body::Body,
    extract::State,
    http::{header, StatusCode},
    response::Response,
    Json,
};
use serde::Serialize;

use crate::core::encryption_export as encryption_export_core;
use crate::encryption::MappingExport;
use crate::server::{ApiError, ApiResult, AppState};

pub use crate::core::encryption_export::{ExportBundleFile, KeyExportResponse, KeyInfo};

/// API 响应包装（旧加密导出接口的 `{success,data,error}` 线缆形状）
#[derive(Debug, Serialize)]
pub struct ApiResponse<T> {
    pub success: bool,
    pub data: Option<T>,
    pub error: Option<String>,
}

impl<T> ApiResponse<T> {
    pub fn success(data: T) -> Self {
        Self {
            success: true,
            data: Some(data),
            error: None,
        }
    }

    #[allow(dead_code)]
    pub fn error(message: &str) -> Self {
        Self {
            success: false,
            data: None,
            error: Some(message.to_string()),
        }
    }
}

/// POST /api/v1/encryption/export-bundle
///
/// 导出完整的解密数据包（ZIP 格式）
/// 包含 encryption.json 和 mapping.json
pub async fn export_bundle(
    State(state): State<AppState>,
) -> Result<Response, ApiError> {
    // 业务编排在 Core（取活跃账号的配置存储、生成 ZIP、组装文件名/内容类型）
    let bundle = encryption_export_core::export_bundle(&state)
        .await
        .map_err(ApiError::from)?;

    // 返回 ZIP 文件响应（旧响应头顺序/取值不变）
    let response = Response::builder()
        .status(StatusCode::OK)
        .header(header::CONTENT_TYPE, bundle.content_type.as_str())
        .header(
            header::CONTENT_DISPOSITION,
            format!("attachment; filename=\"{}\"", bundle.filename),
        )
        .header(header::CONTENT_LENGTH, bundle.data.len())
        .body(Body::from(bundle.data))
        .map_err(|e| ApiError::Internal(anyhow::anyhow!("构建响应失败: {}", e)))?;

    Ok(response)
}

/// GET /api/v1/encryption/export-mapping
///
/// 导出映射数据（JSON 格式）
pub async fn export_mapping(
    State(state): State<AppState>,
) -> ApiResult<Json<ApiResponse<MappingExport>>> {
    // 业务编排在 Core（生成映射数据）
    let mapping = encryption_export_core::export_mapping(&state)
        .await
        .map_err(ApiError::from)?;

    Ok(Json(ApiResponse::success(mapping)))
}

/// GET /api/v1/encryption/export-keys
///
/// 导出密钥配置（JSON 格式）
pub async fn export_keys(
    State(state): State<AppState>,
) -> ApiResult<Json<ApiResponse<KeyExportResponse>>> {
    // 业务编排在 Core（取配置存储 → 加载 → 转换线缆 DTO）
    let response = encryption_export_core::export_keys(&state)
        .await
        .map_err(ApiError::from)?;

    Ok(Json(ApiResponse::success(response)))
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::response::IntoResponse;
    use crate::core::{CoreError, CoreErrorCode};

    async fn response_json(resp: Response) -> (StatusCode, serde_json::Value) {
        let status = resp.status();
        let bytes = axum::body::to_bytes(resp.into_body(), 1024 * 1024)
            .await
            .expect("读取响应体");
        let json = serde_json::from_slice(&bytes).expect("响应体应为 JSON");
        (status, json)
    }

    #[test]
    fn test_api_response_success() {
        let response: ApiResponse<String> = ApiResponse::success("test".to_string());
        assert!(response.success);
        assert_eq!(response.data, Some("test".to_string()));
        assert!(response.error.is_none());
    }

    #[test]
    fn test_api_response_error() {
        let response: ApiResponse<String> = ApiResponse::error("error message");
        assert!(!response.success);
        assert!(response.data.is_none());
        assert_eq!(response.error, Some("error message".to_string()));
    }

    #[test]
    fn test_key_info_serialization() {
        let key_info = KeyInfo {
            master_key: "base64key".to_string(),
            algorithm: "aes256gcm".to_string(),
            key_version: 1,
            created_at: 1702454400000,
            last_used_at: Some(1702454500000),
            deprecated_at: None,
        };

        let json = serde_json::to_string(&key_info).unwrap();
        assert!(json.contains("base64key"));
        assert!(json.contains("aes256gcm"));
    }

    #[test]
    fn legacy_success_wire_shape_is_unchanged() {
        let resp: ApiResponse<KeyExportResponse> = ApiResponse::success(KeyExportResponse {
            current_key: KeyInfo {
                master_key: "k".to_string(),
                algorithm: "aes256gcm".to_string(),
                key_version: 1,
                created_at: 10,
                last_used_at: None,
                deprecated_at: None,
            },
            key_history: Vec::new(),
        });
        assert_eq!(
            serde_json::to_value(&resp).unwrap(),
            serde_json::json!({
                "success": true,
                "data": {
                    "current_key": {
                        "master_key": "k",
                        "algorithm": "aes256gcm",
                        "key_version": 1,
                        "created_at": 10,
                        "last_used_at": null,
                        "deprecated_at": null
                    },
                    "key_history": []
                },
                "error": null
            })
        );
    }

    #[test]
    fn core_error_maps_through_api_error_with_legacy_categories() {
        let cases = [
            (
                CoreError::internal("自动备份管理器未初始化"),
                CoreErrorCode::Internal,
                "自动备份管理器未初始化",
            ),
            (
                CoreError::internal("导出失败: boom"),
                CoreErrorCode::Internal,
                "导出失败: boom",
            ),
            (
                CoreError::internal("生成映射失败: boom"),
                CoreErrorCode::Internal,
                "生成映射失败: boom",
            ),
            (
                CoreError::internal("加载密钥配置失败: boom"),
                CoreErrorCode::Internal,
                "加载密钥配置失败: boom",
            ),
            (
                CoreError::not_found("没有密钥配置"),
                CoreErrorCode::NotFound,
                "没有密钥配置",
            ),
        ];
        for (err, expected_code, expected_message) in cases {
            assert_eq!(err.code, expected_code);
            assert_eq!(err.message, expected_message);
            let api_err: ApiError = err.into();
            match &api_err {
                ApiError::Internal(anyhow_err) => {
                    assert_eq!(anyhow_err.to_string(), expected_message)
                }
                ApiError::NotFound(msg) => assert_eq!(msg, expected_message),
                other => panic!("unexpected ApiError variant: {other:?}"),
            }
        }
    }

    #[tokio::test]
    async fn internal_core_error_renders_legacy_500_body() {
        let resp: Response = ApiError::from(CoreError::internal("导出失败: boom")).into_response();
        let (status, json) = response_json(resp).await;
        assert_eq!(status, StatusCode::INTERNAL_SERVER_ERROR);
        assert_eq!(
            json,
            serde_json::json!({
                "code": 500,
                "message": "Internal server error",
                "details": "导出失败: boom"
            })
        );
    }

    #[tokio::test]
    async fn not_found_core_error_renders_legacy_404_body() {
        let resp: Response = ApiError::from(CoreError::not_found("没有密钥配置")).into_response();
        let (status, json) = response_json(resp).await;
        assert_eq!(status, StatusCode::NOT_FOUND);
        assert_eq!(
            json,
            serde_json::json!({"code": 404, "message": "没有密钥配置"})
        );
        assert!(json.get("details").is_none());
    }
}
