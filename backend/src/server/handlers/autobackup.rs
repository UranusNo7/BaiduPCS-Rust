//! 自动备份 HTTP 适配器（薄层）。
//!
//! 业务编排全部在 [`crate::core::autobackup`]；本文件只保留：
//! Axum 参数提取 → 调用 Core 用例 → 包装旧 `{success,data,error[,warnings]}` 响应或
//! 把 `CoreError` 经 `From<CoreError> for ApiError` 映射回旧 `ApiError`（非 200
//! `{code,message,details?}`）。
//!
//! 旧契约（逐类保持）：
//! - 成功：HTTP 200 + `{ "success": true, "data": <payload>, "error": null }`；
//!   `warnings` 仅在非空时出现（如 `create_backup_config` 的 Sync+Watch 提示、
//!   `reset_sync_state` 的固定提示），空时省略；
//! - 失败：旧实现通过 `ApiError` 返回非 200：
//!   - 400 `BadRequest`：参数/owner_uid 校验、manager 的创建/更新/删除/触发/任务操作/
//!     加密导入导出失败、`reset_sync_state` / `list_tombstones` 的配置/方向/任务状态校验；
//!   - 404 `NotFound`：配置不存在（仅 `get_backup_config`）、任务不存在；
//!   - 500 `Internal`：自动备份管理器未初始化、保存触发配置失败、密钥生成/删除失败、
//!     记录统计/清理失败（body 为旧 `Internal server error` + `details`）；
//!   - 503 `ReadonlyMode`：只读兜底（HTTP 仍先由全局只读中间件拦截）；
//! - 旧公开 DTO/类型名仍可从本模块路径解析（自 Core re-export）；
//! - 未注册到路由的 `get_file_state` / `get_health_check` 作为诊断能力保留（未纳入公开契约）。

use axum::{
    extract::{Path, Query, State},
    Json,
};
use serde::Serialize;

use crate::core::autobackup as autobackup_core;
use crate::core::autobackup::{
    BackupConfig, BackupTask, CreateBackupConfigRequest, TombstoneInfo, UpdateBackupConfigRequest,
};
use crate::server::{ApiError, ApiResult, AppState};

/// 旧公开 DTO / 响应类型现定义在 Core；保留 `handlers::autobackup::*` 同名路径。
pub use crate::core::autobackup::{
    BackupTasksQuery, BackupTasksResponse, CleanupRecordsRequest, CleanupRecordsResponse,
    DownloadTriggerConfigResponse, EncryptionStatusResponse, ExportKeyResponse, FileStateHistory,
    FileStateQuery, FileStateResponse, FileTasksQuery, FileTasksResponse, GenerateKeyRequest,
    GenerateKeyResponse, GlobalTriggerConfigResponse, HealthCheckResponse, ImportKeyRequest,
    ManagerStatusResponse, RecordStatsResponse, TriggerBackupResponse,
    UpdateDownloadTriggerRequest, UpdateTriggerConfigRequest, UpdateUploadTriggerRequest,
    UploadTriggerConfigResponse, WatchCapabilityResponse,
};

// ==================== 备份配置 API ====================

/// 获取所有备份配置
pub async fn list_backup_configs(
    State(state): State<AppState>,
) -> ApiResult<Json<ApiResponse<Vec<BackupConfig>>>> {
    let configs = autobackup_core::list_backup_configs(&state)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(configs)))
}

/// 获取单个备份配置
pub async fn get_backup_config(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<Json<ApiResponse<BackupConfig>>> {
    let config = autobackup_core::get_backup_config(&state, &id)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(config)))
}

/// 创建备份配置
pub async fn create_backup_config(
    State(state): State<AppState>,
    Json(request): Json<CreateBackupConfigRequest>,
) -> ApiResult<Json<ApiResponse<BackupConfig>>> {
    let outcome = autobackup_core::create_backup_config(&state, request)
        .await
        .map_err(ApiError::from)?;
    if outcome.warnings.is_empty() {
        Ok(Json(ApiResponse::success(outcome.config)))
    } else {
        Ok(Json(ApiResponse::success_with_warnings(
            outcome.config,
            outcome.warnings,
        )))
    }
}

/// 更新备份配置
pub async fn update_backup_config(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Json(request): Json<UpdateBackupConfigRequest>,
) -> ApiResult<Json<ApiResponse<BackupConfig>>> {
    let config = autobackup_core::update_backup_config(&state, &id, request)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(config)))
}

/// 启用备份配置
pub async fn enable_backup_config(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<Json<ApiResponse<BackupConfig>>> {
    let config = autobackup_core::enable_backup_config(&state, &id)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(config)))
}

/// 禁用备份配置
pub async fn disable_backup_config(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<Json<ApiResponse<BackupConfig>>> {
    let config = autobackup_core::disable_backup_config(&state, &id)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(config)))
}

/// 删除备份配置
pub async fn delete_backup_config(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<Json<ApiResponse<()>>> {
    autobackup_core::delete_backup_config(&state, &id)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(())))
}

// ==================== 备份任务 API ====================

/// 手动触发备份
pub async fn trigger_backup(
    State(state): State<AppState>,
    Path(config_id): Path<String>,
) -> ApiResult<Json<ApiResponse<TriggerBackupResponse>>> {
    let response = autobackup_core::trigger_backup(&state, &config_id)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response)))
}

/// 获取备份任务
pub async fn get_backup_task(
    State(state): State<AppState>,
    Path(task_id): Path<String>,
) -> ApiResult<Json<ApiResponse<BackupTask>>> {
    let task = autobackup_core::get_backup_task(&state, &task_id)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(task)))
}

/// 获取配置的任务列表（支持分页）
pub async fn list_backup_tasks(
    State(state): State<AppState>,
    Path(config_id): Path<String>,
    Query(params): Query<BackupTasksQuery>,
) -> ApiResult<Json<ApiResponse<BackupTasksResponse>>> {
    let response = autobackup_core::list_backup_tasks(&state, &config_id, params)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response)))
}

/// 取消备份任务
pub async fn cancel_backup_task(
    State(state): State<AppState>,
    Path(task_id): Path<String>,
) -> ApiResult<Json<ApiResponse<()>>> {
    autobackup_core::cancel_backup_task(&state, &task_id)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(())))
}

/// 暂停备份任务
pub async fn pause_backup_task(
    State(state): State<AppState>,
    Path(task_id): Path<String>,
) -> ApiResult<Json<ApiResponse<()>>> {
    autobackup_core::pause_backup_task(&state, &task_id)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(())))
}

/// 恢复备份任务
pub async fn resume_backup_task(
    State(state): State<AppState>,
    Path(task_id): Path<String>,
) -> ApiResult<Json<ApiResponse<()>>> {
    autobackup_core::resume_backup_task(&state, &task_id)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(())))
}

/// 删除备份任务
pub async fn delete_backup_task(
    State(state): State<AppState>,
    Path(task_id): Path<String>,
) -> ApiResult<Json<ApiResponse<()>>> {
    autobackup_core::delete_backup_task(&state, &task_id)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(())))
}

// ==================== 子任务 API ====================

/// 获取任务的子任务列表（分页）
pub async fn list_file_tasks(
    State(state): State<AppState>,
    Path(task_id): Path<String>,
    Query(params): Query<FileTasksQuery>,
) -> ApiResult<Json<ApiResponse<FileTasksResponse>>> {
    let response = autobackup_core::list_file_tasks(&state, &task_id, params)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response)))
}

/// 重试单个文件任务
pub async fn retry_file_task(
    State(state): State<AppState>,
    Path((task_id, file_task_id)): Path<(String, String)>,
) -> ApiResult<Json<ApiResponse<()>>> {
    autobackup_core::retry_file_task(&state, &task_id, &file_task_id)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(())))
}

// ==================== 加密 API ====================

/// 获取加密状态
pub async fn get_encryption_status(
    State(state): State<AppState>,
) -> ApiResult<Json<ApiResponse<EncryptionStatusResponse>>> {
    let response = autobackup_core::get_encryption_status(&state)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response)))
}

/// 生成加密密钥
pub async fn generate_encryption_key(
    State(state): State<AppState>,
    Json(request): Json<GenerateKeyRequest>,
) -> ApiResult<Json<ApiResponse<GenerateKeyResponse>>> {
    let response = autobackup_core::generate_encryption_key(&state, request)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response)))
}

/// 导入加密密钥
pub async fn import_encryption_key(
    State(state): State<AppState>,
    Json(request): Json<ImportKeyRequest>,
) -> ApiResult<Json<ApiResponse<()>>> {
    autobackup_core::import_encryption_key(&state, request)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(())))
}

/// 导出加密密钥
pub async fn export_encryption_key(
    State(state): State<AppState>,
) -> ApiResult<Json<ApiResponse<ExportKeyResponse>>> {
    let response = autobackup_core::export_encryption_key(&state)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response)))
}

/// 删除加密密钥
pub async fn delete_encryption_key(
    State(state): State<AppState>,
) -> ApiResult<Json<ApiResponse<()>>> {
    autobackup_core::delete_encryption_key(&state)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(())))
}

/// 强制删除所有加密密钥（包括历史）
///
/// 警告：这将导致无法解密任何已加密的文件
pub async fn force_delete_encryption_key(
    State(state): State<AppState>,
) -> ApiResult<Json<ApiResponse<()>>> {
    autobackup_core::force_delete_encryption_key(&state)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(())))
}

// ==================== 状态和统计 API ====================

/// 获取管理器状态
pub async fn get_manager_status(
    State(state): State<AppState>,
) -> ApiResult<Json<ApiResponse<ManagerStatusResponse>>> {
    let response = autobackup_core::get_manager_status(&state)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response)))
}

/// 获取记录统计
pub async fn get_record_stats(
    State(state): State<AppState>,
) -> ApiResult<Json<ApiResponse<RecordStatsResponse>>> {
    let response = autobackup_core::get_record_stats(&state)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response)))
}

/// 清理过期记录
pub async fn cleanup_records(
    State(state): State<AppState>,
    Json(request): Json<CleanupRecordsRequest>,
) -> ApiResult<Json<ApiResponse<CleanupRecordsResponse>>> {
    let response = autobackup_core::cleanup_records(&state, request)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response)))
}

// ==================== 调试 API ====================

/// 获取文件状态追踪信息（未注册路由，仅保留为诊断能力）
pub async fn get_file_state(
    State(state): State<AppState>,
    Query(params): Query<FileStateQuery>,
) -> ApiResult<Json<ApiResponse<FileStateResponse>>> {
    let response = autobackup_core::get_file_state(&state, params)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response)))
}

/// 获取系统健康检查状态（未注册路由，仅保留为诊断能力）
pub async fn get_health_check(
    State(state): State<AppState>,
) -> ApiResult<Json<ApiResponse<HealthCheckResponse>>> {
    let response = autobackup_core::get_health_check(&state)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response)))
}

// ==================== 文件监听能力检测 API ====================

/// GET /api/v1/system/watch-capability
/// 检测当前环境的文件监听能力
pub async fn get_watch_capability() -> ApiResult<Json<ApiResponse<WatchCapabilityResponse>>> {
    let response = autobackup_core::get_watch_capability()
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response)))
}

// ==================== 全局触发配置 API ====================

/// GET /api/v1/config/autobackup/trigger
/// 获取全局自动备份触发配置
pub async fn get_trigger_config(
    State(state): State<AppState>,
) -> ApiResult<Json<ApiResponse<GlobalTriggerConfigResponse>>> {
    let response = autobackup_core::get_trigger_config(&state)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response)))
}

/// PUT /api/v1/config/autobackup/trigger
/// 更新全局自动备份触发配置
pub async fn update_trigger_config(
    State(state): State<AppState>,
    Json(req): Json<UpdateTriggerConfigRequest>,
) -> ApiResult<Json<ApiResponse<GlobalTriggerConfigResponse>>> {
    let response = autobackup_core::update_trigger_config(&state, req)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response)))
}

// ==================== 同步状态 API ====================

/// POST /api/v1/autobackup/configs/:config_id/sync-state/reset
/// 重置指定 Sync 配置的同步状态
pub async fn reset_sync_state(
    State(state): State<AppState>,
    Path(config_id): Path<String>,
) -> ApiResult<Json<ApiResponse<()>>> {
    let outcome = autobackup_core::reset_sync_state(&state, &config_id)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success_with_warnings(
        (),
        outcome.warnings,
    )))
}

/// GET /api/v1/autobackup/configs/:config_id/sync-state/tombstones
/// 查询 Sync 配置的 tombstone 列表
pub async fn list_tombstones(
    State(state): State<AppState>,
    Path(config_id): Path<String>,
) -> ApiResult<Json<ApiResponse<Vec<TombstoneInfo>>>> {
    let tombstones = autobackup_core::list_tombstones(&state, &config_id)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(tombstones)))
}

// ==================== 数据结构 ====================

/// API 响应包装
#[derive(Debug, Serialize)]
pub struct ApiResponse<T> {
    pub success: bool,
    pub data: Option<T>,
    pub error: Option<String>,
    /// 非致命警告信息（例如：Sync 配置 + Watch 会自动退化为 Upload-only 快速路径）
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub warnings: Vec<String>,
}

impl<T> ApiResponse<T> {
    pub fn success(data: T) -> Self {
        Self {
            success: true,
            data: Some(data),
            error: None,
            warnings: Vec::new(),
        }
    }

    pub fn success_with_warnings(data: T, warnings: Vec<String>) -> Self {
        Self {
            success: true,
            data: Some(data),
            error: None,
            warnings,
        }
    }

    pub fn error(message: &str) -> Self {
        Self {
            success: false,
            data: None,
            error: Some(message.to_string()),
            warnings: Vec::new(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::{CoreError, CoreErrorCode};
    use axum::http::StatusCode;
    use axum::response::IntoResponse;
    use serde_json::{json, Value};

    async fn render(err: CoreError) -> (StatusCode, Value) {
        let resp = ApiError::from(err).into_response();
        let status = resp.status();
        let bytes = axum::body::to_bytes(resp.into_body(), 1024 * 1024)
            .await
            .expect("读取响应体");
        (
            status,
            serde_json::from_slice(&bytes).expect("响应体应为 JSON"),
        )
    }

    #[test]
    fn legacy_success_envelope_keeps_data_error_and_optional_warnings() {
        let resp = ApiResponse::success(TriggerBackupResponse {
            task_id: "t-1".to_string(),
        });
        let value = serde_json::to_value(&resp).unwrap();
        assert_eq!(
            value,
            json!({"success": true, "data": {"task_id": "t-1"}, "error": null})
        );
        assert!(value.get("warnings").is_none(), "空 warnings 省略字段");

        let resp: ApiResponse<()> = ApiResponse::success_with_warnings((), vec!["w".into()]);
        assert_eq!(
            serde_json::to_value(&resp).unwrap(),
            json!({"success": true, "data": null, "error": null, "warnings": ["w"]})
        );

        let resp: ApiResponse<()> = ApiResponse::error("boom");
        assert_eq!(
            serde_json::to_value(&resp).unwrap(),
            json!({"success": false, "data": null, "error": "boom"})
        );
    }

    #[test]
    fn core_error_maps_to_legacy_api_error_variants() {
        assert!(matches!(
            ApiError::from(CoreError::invalid_argument("配置不存在")),
            ApiError::BadRequest(ref m) if m == "配置不存在"
        ));
        assert!(matches!(
            ApiError::from(CoreError::not_found("任务不存在")),
            ApiError::NotFound(ref m) if m == "任务不存在"
        ));
        assert!(matches!(
            ApiError::from(CoreError::internal("自动备份管理器未初始化")),
            ApiError::Internal(_)
        ));
        assert!(matches!(
            ApiError::from(CoreError::readonly_mode()),
            ApiError::ReadonlyMode
        ));
    }

    #[tokio::test]
    async fn core_errors_render_legacy_http_status_and_body() {
        let (status, body) = render(CoreError::invalid_argument("配置不存在")).await;
        assert_eq!(status, StatusCode::BAD_REQUEST);
        assert_eq!(body, json!({"code": 400, "message": "配置不存在"}));

        let (status, body) = render(CoreError::not_found("任务不存在")).await;
        assert_eq!(status, StatusCode::NOT_FOUND);
        assert_eq!(body, json!({"code": 404, "message": "任务不存在"}));
        assert!(body.get("details").is_none());

        // 旧 internal_error(...) → ApiError::Internal(anyhow!("..."))
        let (status, body) = render(CoreError::internal("自动备份管理器未初始化")).await;
        assert_eq!(status, StatusCode::INTERNAL_SERVER_ERROR);
        assert_eq!(
            body,
            json!({
                "code": 500,
                "message": "Internal server error",
                "details": "自动备份管理器未初始化"
            })
        );

        let (status, body) = render(CoreError::internal("重置同步状态失败: db")).await;
        assert_eq!(status, StatusCode::INTERNAL_SERVER_ERROR);
        assert_eq!(body["details"], "重置同步状态失败: db");

        let (status, body) = render(CoreError::readonly_mode()).await;
        assert_eq!(status, StatusCode::SERVICE_UNAVAILABLE);
        assert_eq!(body, json!({"code": 503, "message": "readonly_mode"}));
        assert!(body.get("details").is_none());
    }

    #[test]
    fn legacy_public_dto_paths_remain_available() {
        let _ = crate::server::handlers::autobackup::TriggerBackupResponse {
            task_id: "t".to_string(),
        };
        let _ = crate::server::handlers::autobackup::BackupTasksQuery {
            page: Some(1),
            page_size: Some(20),
        };
        let _ = crate::server::handlers::autobackup::FileTasksQuery {
            page: None,
            page_size: None,
        };
        let _ = crate::server::handlers::autobackup::FileStateQuery {
            path: "/a".to_string(),
        };
        let _ = crate::server::handlers::autobackup::FileStateHistory {
            state: "s".to_string(),
            timestamp: "t".to_string(),
        };
        let _ = crate::server::handlers::autobackup::CleanupRecordsRequest { days: Some(30) };
        let _ = crate::server::handlers::autobackup::GenerateKeyRequest { algorithm: None };
        let _ = crate::server::handlers::autobackup::ImportKeyRequest {
            key: "k".to_string(),
            algorithm: None,
        };
        let _ = crate::server::handlers::autobackup::UpdateTriggerConfigRequest::default();
        let _ = crate::server::handlers::autobackup::UpdateUploadTriggerRequest::default();
        let _ = crate::server::handlers::autobackup::UpdateDownloadTriggerRequest::default();
        let _ = crate::server::handlers::autobackup::ApiResponse::success(());
        let _: CoreErrorCode = CoreErrorCode::Internal;
    }
}
