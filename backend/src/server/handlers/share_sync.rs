//! 分享同步 HTTP 适配器（薄层，`/api/v1/share-sync/*`）。
//!
//! 业务编排全部在 [`crate::core::share_sync`]；本文件只保留：
//! Axum 参数提取 → 调用 Core 用例 → 按旧契约包装 `ApiResponse {success,data,error?}`
//! 或把 `CoreError` 映射回旧 `ApiError`（非 200 `{code,message,details?}`）。
//!
//! 旧契约（逐类保持）：
//! - 成功：HTTP 200 + `{ "success": true, "data": <payload> }`（`error` 为 `None` 时省略；
//!   与 `transfer/autobackup` 的 `ApiResponse` 形状一致）；
//! - 失败：旧实现通过 `ApiError` 返回非 200：
//!   - 400 `BadRequest`：manager 未初始化、目标账号未登录、`ShareSyncError` 的
//!     配置/链接/文件系统/网络/转存/下载/调度/取消扫描/可归类持久化错误、参数校验；
//!   - 400 `account_not_available`：创建订阅时 owner / 新引入目标账号的 client 不在池中；
//!   - 404 `NotFound`：订阅不存在、运行记录不存在、暂无快照；
//!   - 409 `Conflict`：订阅已存在、正在运行、取消扫描不可用（含缺失/不匹配 `run_id`）；
//!   - 500 `Internal`：`ShareSyncError::Internal` 与不可归类的持久化错误（body 为旧
//!     `Internal server error` + `details`）。
//!   Core 已用 `CoreErrorCode` 表达上述分类与文案，适配器统一经 `From<CoreError> for
//!   ApiError` 映射，不做任何业务分支；
//! - 旧公开 DTO/类型名仍可从本模块路径解析（自 Core re-export）。

use crate::core::share_sync as share_sync_core;
use crate::server::error::ApiError;
use crate::server::AppState;
use axum::{
    extract::{Path, Query, State},
    Json,
};
use serde::Serialize;

/// 旧公开 DTO / 响应类型现定义在 Core；保留 `handlers::share_sync::*` 同名路径。
pub use crate::core::share_sync::{
    CancelScanRequest, CreateShareSubscriptionRequest, CronPreviewRequest, CronPreviewResponse,
    DeleteSubscriptionResponse, ExcludeRuleCapabilities, ListQuery, PreviewTreeRequest,
    PreviewTreeResponse, RegexRuleLimits, ResumeSubscriptionResponse, RuleValidationError,
    RunDetailDto, RunItemFacets, RunItemFilter, RunItemRecord, RunItemsPageDto, RunItemsQuery,
    RunRecord, RunsQuery, SetEnabledResponse, ShareSnapshot, ShareSubscription, ShareSyncSubtask,
    TreeNode, TriggerSubscriptionResponse, UpdateShareSubscriptionRequest,
    ValidateExcludeRulesRequest, ValidateExcludeRulesResponse,
};

pub type ApiResult<T> = Result<T, ApiError>;

/// 统一响应体（与 transfer/autobackup 一致）
#[derive(Debug, Serialize)]
pub struct ApiResponse<T> {
    pub success: bool,
    pub data: T,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

impl<T: Serialize> ApiResponse<T> {
    pub fn success(data: T) -> Self {
        Self {
            success: true,
            data,
            error: None,
        }
    }
}

/// 旧 `serde_json::Value` 响应载荷：把 Core 响应 DTO 序列化为等价线缆 JSON。
fn response_value<T: Serialize>(value: T) -> ApiResult<serde_json::Value> {
    serde_json::to_value(value)
        .map_err(|e| ApiError::Internal(anyhow::anyhow!("响应序列化失败: {}", e)))
}

// =====================================================
// 订阅 CRUD / 启停 / 恢复 / 触发 / 取消扫描
// =====================================================

/// GET /api/v1/share-sync/subscriptions
///
/// 默认返回全部账号的订阅（与 transfer/autobackup 一致）；传 `?uid=` 时按账号过滤。
pub async fn list_subscriptions(
    State(state): State<AppState>,
    Query(q): Query<ListQuery>,
) -> ApiResult<Json<ApiResponse<Vec<ShareSubscription>>>> {
    let list = share_sync_core::list_subscriptions(&state, q)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(list)))
}

/// GET /api/v1/share-sync/subscriptions/:id
pub async fn get_subscription(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<Json<ApiResponse<ShareSubscription>>> {
    let sub = share_sync_core::get_subscription(&state, &id)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(sub)))
}

/// POST /api/v1/share-sync/subscriptions
pub async fn create_subscription(
    State(state): State<AppState>,
    Json(req): Json<CreateShareSubscriptionRequest>,
) -> ApiResult<Json<ApiResponse<ShareSubscription>>> {
    let sub = share_sync_core::create_subscription(&state, req)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(sub)))
}

/// PUT /api/v1/share-sync/subscriptions/:id
pub async fn update_subscription(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Json(req): Json<UpdateShareSubscriptionRequest>,
) -> ApiResult<Json<ApiResponse<ShareSubscription>>> {
    let sub = share_sync_core::update_subscription(&state, &id, req)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(sub)))
}

/// DELETE /api/v1/share-sync/subscriptions/:id
pub async fn delete_subscription(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<Json<ApiResponse<serde_json::Value>>> {
    let result = share_sync_core::delete_subscription(&state, &id)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response_value(result)?)))
}

/// POST /api/v1/share-sync/subscriptions/:id/enable
pub async fn enable_subscription(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<Json<ApiResponse<serde_json::Value>>> {
    let result = share_sync_core::enable_subscription(&state, &id)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response_value(result)?)))
}

/// POST /api/v1/share-sync/subscriptions/:id/disable
pub async fn disable_subscription(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<Json<ApiResponse<serde_json::Value>>> {
    let result = share_sync_core::disable_subscription(&state, &id)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response_value(result)?)))
}

/// POST /api/v1/share-sync/subscriptions/:id/resume
///
/// 「我已更新链接，恢复」：清除链接失效标记 + 连续失效计数，恢复轮询并立即重试一次。
pub async fn resume_subscription(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<Json<ApiResponse<serde_json::Value>>> {
    let result = share_sync_core::resume_subscription(&state, &id)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response_value(result)?)))
}

/// POST /api/v1/share-sync/subscriptions/:id/trigger
pub async fn trigger_subscription(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<Json<ApiResponse<serde_json::Value>>> {
    let result = share_sync_core::trigger_subscription(&state, &id)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response_value(result)?)))
}

/// POST /api/v1/share-sync/subscriptions/:id/cancel-scan
///
/// 取消当前扫描（不影响订阅本身）：必须带上观察到的那一轮 `run_id`，
/// 没有扫描、轮次已变化或已进入执行阶段时返回 409。
pub async fn cancel_scan(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Json(req): Json<CancelScanRequest>,
) -> ApiResult<Json<ApiResponse<serde_json::Value>>> {
    let result = share_sync_core::cancel_subscription_scan(&state, &id, req)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(response_value(result)?)))
}

// =====================================================
// 运行历史 / 明细 / 子任务 / 最新快照
// =====================================================

/// GET /api/v1/share-sync/subscriptions/:id/runs
pub async fn list_runs(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Query(q): Query<RunsQuery>,
) -> ApiResult<Json<ApiResponse<Vec<RunRecord>>>> {
    let list = share_sync_core::list_runs(&state, &id, q)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(list)))
}

/// GET /api/v1/share-sync/runs/:id
pub async fn get_run(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Query(q): Query<RunItemsQuery>,
) -> ApiResult<Json<ApiResponse<RunDetailDto>>> {
    let detail = share_sync_core::get_run(&state, &id, q)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(detail)))
}

/// GET /api/v1/share-sync/runs/:id/items
pub async fn list_run_items(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Query(q): Query<RunItemsQuery>,
) -> ApiResult<Json<ApiResponse<RunItemsPageDto>>> {
    let page = share_sync_core::list_run_items(&state, &id, q)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(page)))
}

/// GET /api/v1/share-sync/subscriptions/:id/subtasks
///
/// 列出该订阅当前「进行中子任务」的进度（下载段 + 内部转存段），供前端轮询兜底
/// （WS `item_progress` 事件断线时使用）。与 WS 广播共用同一数据形状。
pub async fn list_subtasks(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<Json<ApiResponse<Vec<ShareSyncSubtask>>>> {
    let subs = share_sync_core::list_subtasks(&state, &id)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(subs)))
}

/// GET /api/v1/share-sync/subscriptions/:id/snapshots/latest
pub async fn latest_snapshot(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<Json<ApiResponse<serde_json::Value>>> {
    let snapshot = share_sync_core::latest_snapshot(&state, &id)
        .await
        .map_err(ApiError::from)?;
    let value = serde_json::to_value(&snapshot)
        .map_err(|e| ApiError::Internal(anyhow::anyhow!("快照序列化失败: {}", e)))?;
    Ok(Json(ApiResponse::success(value)))
}

// =====================================================
// 预览分享目录树（用于前端选择 include_paths）
// =====================================================

/// POST /api/v1/share-sync/preview-tree
///
/// 输入：分享链接 + 提取码 + 深度
/// 输出：根节点直接 children 的目录树（每项含 `path` 用于回填 include_paths）
pub async fn preview_tree(
    State(state): State<AppState>,
    Json(req): Json<PreviewTreeRequest>,
) -> ApiResult<Json<ApiResponse<PreviewTreeResponse>>> {
    let result = share_sync_core::preview_tree(&state, req)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(result)))
}

// =====================================================
// cron 表达式预览
// =====================================================

/// POST /api/v1/share-sync/cron/preview
///
/// 编辑订阅时实时解释 cron 表达式：描述 + 接下来几次触发时间（按服务器时区）。
pub async fn preview_cron(
    Json(req): Json<CronPreviewRequest>,
) -> ApiResult<Json<ApiResponse<CronPreviewResponse>>> {
    let result = share_sync_core::preview_cron(req).map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(result)))
}

// =====================================================
// 排除规则能力与试匹配
// =====================================================

/// GET /api/v1/share-sync/exclude-rules/capabilities
///
/// 前端据此决定是否提供「正则表达式」选项；不支持时保持纯 glob 编辑。
pub async fn exclude_rule_capabilities() -> ApiResult<Json<ApiResponse<ExcludeRuleCapabilities>>> {
    let result = share_sync_core::exclude_rule_capabilities().map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(result)))
}

/// POST /api/v1/share-sync/exclude-rules/validate
///
/// 只校验/试匹配请求里的两份规则列表（不涉及 include 路径、精确目录排除、分享链接）。
/// 规则非法时返回 `valid:false` 且不执行任何匹配。
pub async fn validate_exclude_rules(
    Json(req): Json<ValidateExcludeRulesRequest>,
) -> ApiResult<Json<ApiResponse<ValidateExcludeRulesResponse>>> {
    let result = share_sync_core::validate_exclude_rules(req).map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(result)))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::{CoreError, CoreErrorCode};
    use axum::extract::Query;
    use axum::http::Uri;

    #[test]
    fn core_error_maps_to_legacy_api_error_variants() {
        let err = ApiError::from(CoreError::invalid_argument("share_url 不能为空"));
        assert!(matches!(err, ApiError::BadRequest(ref m) if m == "share_url 不能为空"));

        let err = ApiError::from(CoreError::not_found("订阅不存在"));
        assert!(matches!(err, ApiError::NotFound(ref m) if m == "订阅不存在"));

        let err = ApiError::from(CoreError::conflict("缺少 run_id：无法确认要取消哪一轮扫描"));
        assert!(
            matches!(err, ApiError::Conflict(ref m) if m == "缺少 run_id：无法确认要取消哪一轮扫描")
        );

        let err = ApiError::from(CoreError::account_unavailable());
        assert!(matches!(err, ApiError::AccountNotAvailable));

        let err = ApiError::from(CoreError::internal("boom").with_details("inner detail"));
        match err {
            ApiError::Internal(e) => assert_eq!(e.to_string(), "inner detail"),
            other => panic!("expected Internal, got {other:?}"),
        }

        let err = ApiError::from(CoreError {
            code: CoreErrorCode::SessionExpired,
            message: "expired".into(),
            retryable: false,
            details: None,
        });
        assert!(matches!(err, ApiError::TokenExpired(ref m) if m == "expired"));
    }

    #[tokio::test]
    async fn legacy_error_envelope_keeps_status_and_body() {
        use axum::response::IntoResponse;
        let resp = ApiError::from(CoreError::conflict("缺少 run_id：无法确认要取消哪一轮扫描"))
            .into_response();
        assert_eq!(resp.status(), axum::http::StatusCode::CONFLICT);
        let bytes = axum::body::to_bytes(resp.into_body(), usize::MAX)
            .await
            .unwrap();
        let body: serde_json::Value = serde_json::from_slice(&bytes).unwrap();
        assert_eq!(
            body,
            serde_json::json!({"code": 409, "message": "缺少 run_id：无法确认要取消哪一轮扫描"})
        );
        assert!(body.get("details").is_none());

        let resp = ApiError::from(CoreError::internal("db down")).into_response();
        assert_eq!(resp.status(), axum::http::StatusCode::INTERNAL_SERVER_ERROR);
        let bytes = axum::body::to_bytes(resp.into_body(), usize::MAX)
            .await
            .unwrap();
        let body: serde_json::Value = serde_json::from_slice(&bytes).unwrap();
        assert_eq!(
            body,
            serde_json::json!({
                "code": 500,
                "message": "Internal server error",
                "details": "db down"
            })
        );
    }

    #[test]
    fn success_envelope_keeps_success_data_and_omits_error() {
        let resp = ApiResponse::success(DeleteSubscriptionResponse {
            deleted: "s-1".to_string(),
        });
        assert_eq!(
            serde_json::to_value(&resp).unwrap(),
            serde_json::json!({"success": true, "data": {"deleted": "s-1"}})
        );
        let value = serde_json::to_value(
            response_value(TriggerSubscriptionResponse {
                subscription_id: "s-1".to_string(),
                triggered: false,
                run_id: None,
                resumed_existing: false,
                pending_resume: true,
            })
            .unwrap(),
        )
        .unwrap();
        assert_eq!(
            value,
            serde_json::json!({
                "subscription_id": "s-1",
                "triggered": false,
                "run_id": null,
                "resumed_existing": false,
                "pending_resume": true
            })
        );
    }

    #[test]
    fn legacy_public_dto_paths_remain_available() {
        let _q = crate::server::handlers::share_sync::ListQuery { uid: Some(1) };
        let _r = crate::server::handlers::share_sync::RunsQuery {
            page: Some(1),
            page_size: None,
        };
        let _c = crate::server::handlers::share_sync::CancelScanRequest {
            run_id: Some("r".to_string()),
        };
        let _p = crate::server::handlers::share_sync::PreviewTreeRequest {
            share_url: "https://pan.baidu.com/s/1abcde".to_string(),
            password: None,
            owner_uid: None,
            depth: 2,
        };
        let _caps = crate::server::handlers::share_sync::ExcludeRuleCapabilities {
            supports_regex: true,
            regex_limits: crate::server::handlers::share_sync::RegexRuleLimits {
                max_rules: 64,
                max_rule_bytes: 1024,
                max_total_bytes: 32768,
                max_test_path_bytes: 4096,
            },
        };
    }

    // ------------------------------------------------------------------
    // 原有 handler 内联单测：Query 参数解析（传输层）+ 筛选归一化
    // ------------------------------------------------------------------

    fn parse(qs: &str) -> RunItemsQuery {
        let uri: Uri = format!("/api/v1/share-sync/runs/r/items?{qs}")
            .parse()
            .unwrap();
        Query::<RunItemsQuery>::try_from_uri(&uri).unwrap().0
    }

    #[test]
    fn legacy_query_without_filters_means_no_filter() {
        let q = parse("page=2&page_size=100");
        assert_eq!((q.page, q.page_size), (Some(2), Some(100)));
        assert_eq!(q.filter(), RunItemFilter::default());
    }

    #[test]
    fn filter_params_are_parsed_and_all_is_ignored() {
        let q = parse("page=1&status=failed&action=modified&q=%E8%A7%86%E9%A2%91");
        assert_eq!(
            q.filter(),
            RunItemFilter {
                status: Some("failed".into()),
                action: Some("modified".into()),
                keyword: Some("视频".into()),
            }
        );
        let q = parse("status=all&action=&q=");
        assert_eq!(q.filter(), RunItemFilter::default());
    }
}
