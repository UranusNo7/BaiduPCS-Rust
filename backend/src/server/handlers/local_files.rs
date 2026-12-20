// 本地文件 API 处理器（HTTP 适配器）
//
// 业务编排全部在 `crate::core::local_files`；本文件只做 Axum 提取、调用 Core 与旧响应映射
// （全部 HTTP 200 + `ApiResponse{code,message,data?}` 业务形状）。

use axum::{
    extract::{Query, State},
    http::StatusCode,
    Json,
};

use crate::core::filesystem::ListResponse;
use crate::core::local_files as core_local_files;
use crate::core::CoreErrorCode;
use crate::server::handlers::ApiResponse;
use crate::server::AppState;

// 公开 DTO 名保持原路径可用（`handlers::local_files::*` 引用不受影响）。
pub use crate::core::local_files::{
    DeleteLocalFilesData, DeleteLocalFilesRequest, LocalFileListQuery,
};

pub async fn list_local_files(
    State(state): State<AppState>,
    Query(query): Query<LocalFileListQuery>,
) -> Result<Json<ApiResponse<ListResponse>>, StatusCode> {
    match core_local_files::list_local_files(&state, query).await {
        Ok(response) => Ok(Json(ApiResponse::success(response))),
        // 旧接口：任何列表失败都保持 HTTP 200 + 业务码 500 + 完整错误文案。
        Err(err) => Ok(Json(ApiResponse::error(500, err.message))),
    }
}

pub async fn delete_local_files(
    State(state): State<AppState>,
    Json(request): Json<DeleteLocalFilesRequest>,
) -> Result<Json<ApiResponse<DeleteLocalFilesData>>, StatusCode> {
    match core_local_files::delete_local_files(&state, request).await {
        Ok(data) => Ok(Json(ApiResponse::success(data))),
        // 旧接口：空路径列表 → 200/code 400；其余（仅可能的内部错误）→ 200/code 500。
        Err(err) if err.code == CoreErrorCode::InvalidArgument => {
            Ok(Json(ApiResponse::error(400, err.message)))
        }
        Err(err) => Ok(Json(ApiResponse::error(500, err.message))),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reexported_dtos_keep_legacy_wire_shape_and_query_defaults() {
        let q: LocalFileListQuery = serde_json::from_value(serde_json::json!({})).unwrap();
        assert_eq!(q.path, "");
        assert_eq!(q.page, 0);
        assert_eq!(q.page_size, 100);
        assert_eq!(
            serde_json::to_value(q.sort_field).unwrap(),
            serde_json::json!("name")
        );
        assert_eq!(
            serde_json::to_value(q.sort_order).unwrap(),
            serde_json::json!("asc")
        );

        let req: DeleteLocalFilesRequest =
            serde_json::from_value(serde_json::json!({"paths": ["a", "b"]})).unwrap();
        assert_eq!(req.paths, vec!["a".to_string(), "b".to_string()]);

        let data = DeleteLocalFilesData {
            deleted_count: 1,
            failed_paths: vec!["b".to_string()],
        };
        assert_eq!(
            serde_json::to_value(&data).unwrap(),
            serde_json::json!({"deleted_count": 1, "failed_paths": ["b"]})
        );
    }
}
