//! 多账号资源配额 HTTP API（薄适配器）
//!
//! 业务编排全部在 `crate::core::budget`；本文件只做 Axum 提取、调用 Core 与旧响应映射。
//!
//! 路由：
//! - `GET  /api/v1/budget`                            → 全量配额快照
//! - `PUT  /api/v1/config/multi_account_budget`       → 更新机器总上限 + 权重
//! - `PUT  /api/v1/config/vip_recommended`            → 更新 VIP 推荐表
//! - `PUT  /api/v1/accounts/:uid/custom_config`       → 更新单账号 custom_config
//!
//! 所有写接口在落盘 + 调度器热更新成功后，Core 会主动推送一次
//! `WsServerMessage::Budget(BudgetEvent::BudgetRecomputed { .. })` 给所有连接，
//! 前端无须轮询。
//!
//! 兼容性要点：
//! - A 类路由：成功 HTTP 200 `{code:0,message:"Success",data:...}`，校验/持久化/
//!   账号不存在等失败经 `ApiError::from(CoreError)` 保持旧的 400/404/500/503 形状；
//! - 旧公开 DTO 名（`BudgetSnapshotDto` / `AccountConfigPartial` 等）与公开 helper
//!   （`broadcast_budget_recomputed` / `broadcast_usage_snapshot`）保持原路径可用。

use crate::config::{MultiAccountBudgetConfig, MultiAccountVipRecommendedConfig};
use crate::core::budget as core_budget;
use crate::server::{
    error::{ApiError, ApiResult},
    AppState,
};
use axum::{
    extract::{Path, State},
    Json,
};

use super::ApiResponse;

// 公开 DTO 名保持原路径可用（`handlers::budget::*` 引用不受影响）。
pub use crate::core::budget::{
    AccountConfigPartial, AccountDownloadConfigPartial, AccountUploadConfigPartial,
    BudgetSnapshotDto,
};

/// 从调度器拉一次快照并广播 `BudgetRecomputed`（保持旧路径/签名；实现在 Core）。
pub async fn broadcast_budget_recomputed(app_state: &AppState) {
    core_budget::broadcast_budget_recomputed(app_state).await;
}

/// 仅推送 `used` 增量（保持旧路径/签名；实现在 Core）。
#[allow(dead_code)]
pub async fn broadcast_usage_snapshot(app_state: &AppState) {
    core_budget::broadcast_usage_snapshot(app_state).await;
}

/// GET /api/v1/budget
/// 获取当前全量配额快照
pub async fn get_budget(
    State(app_state): State<AppState>,
) -> ApiResult<Json<ApiResponse<BudgetSnapshotDto>>> {
    let snapshot = core_budget::get_budget(&app_state)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(snapshot)))
}

/// PUT /api/v1/config/multi_account_budget
/// 更新机器总上限 + VIP 权重
pub async fn update_multi_account_budget(
    State(app_state): State<AppState>,
    Json(body): Json<MultiAccountBudgetConfig>,
) -> ApiResult<Json<ApiResponse<BudgetSnapshotDto>>> {
    let snapshot = core_budget::update_multi_account_budget(&app_state, body)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(snapshot)))
}

/// PUT /api/v1/config/vip_recommended
/// 更新 VIP 推荐配置表（普通/VIP/SVIP 三档）
pub async fn update_vip_recommended(
    State(app_state): State<AppState>,
    Json(body): Json<MultiAccountVipRecommendedConfig>,
) -> ApiResult<Json<ApiResponse<BudgetSnapshotDto>>> {
    let snapshot = core_budget::update_vip_recommended(&app_state, body)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(snapshot)))
}

/// PUT /api/v1/accounts/:uid/custom_config
/// 更新单账号 `custom_config`（部分字段 merge 语义）
pub async fn update_account_custom_config(
    State(app_state): State<AppState>,
    Path(uid_raw): Path<u64>,
    Json(body): Json<AccountConfigPartial>,
) -> ApiResult<Json<ApiResponse<BudgetSnapshotDto>>> {
    let snapshot = core_budget::update_account_custom_config(&app_state, uid_raw, body)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ApiResponse::success(snapshot)))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn reexported_dtos_keep_legacy_public_names_and_wire_shape() {
        let dto = BudgetSnapshotDto {
            machine_budget_download: 16,
            machine_budget_upload: 8,
            per_account: vec![],
        };
        let value = serde_json::to_value(&dto).unwrap();
        assert_eq!(
            value,
            json!({
                "machine_budget_download": 16,
                "machine_budget_upload": 8,
                "per_account": []
            })
        );

        let req: AccountConfigPartial = serde_json::from_value(json!({
            "auto_apply_recommended": false,
            "download": {"max_global_threads": 4},
            "upload": {"skip_hidden_files": true}
        }))
        .unwrap();
        assert_eq!(req.auto_apply_recommended, Some(false));
        assert_eq!(
            req.download.unwrap().max_global_threads,
            Some(4)
        );
        assert_eq!(req.upload.unwrap().skip_hidden_files, Some(true));

        let empty: AccountConfigPartial = serde_json::from_value(json!({})).unwrap();
        assert!(empty.auto_apply_recommended.is_none());

        fn assert_public<T>() {}
        assert_public::<BudgetSnapshotDto>();
        assert_public::<AccountConfigPartial>();
        assert_public::<AccountDownloadConfigPartial>();
        assert_public::<AccountUploadConfigPartial>();
    }
}
