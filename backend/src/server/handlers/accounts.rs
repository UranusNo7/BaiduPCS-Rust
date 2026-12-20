// 多账号管理 API（HTTP 适配器）
//
// 路由（在 main.rs 注册）：
//   GET    /api/v1/accounts/list      → 列出所有账号（脱敏摘要 + active_uid）
//   POST   /api/v1/accounts/switch    → 切换活跃账号（body: { uid: u64 }）
//   DELETE /api/v1/accounts/:uid      → 删除账号；?force=true 时强制关闭运行中任务
//
// 业务编排全部在 `crate::core::accounts`；本文件只做参数提取与响应映射。

use crate::auth::AccountSummary;
use crate::server::{
    error::{ApiError, ApiResult},
    AppState,
};
use axum::{
    extract::{Path, Query, State},
    Json,
};
use serde::{Deserialize, Serialize};
use tracing::info;

// ============================================================================
// DTO（HTTP 线缆格式，保持与旧 API 兼容）
// ============================================================================

/// `GET /accounts/list` 响应
#[derive(Debug, Serialize)]
pub struct ListAccountsResponse {
    /// 所有账号脱敏摘要
    pub accounts: Vec<AccountSummary>,
    /// 当前活跃账号 UID（`null` = 无活跃账号）
    pub active_uid: Option<u64>,
}

/// `POST /accounts/switch` 请求体
#[derive(Debug, Deserialize)]
pub struct SwitchAccountRequest {
    /// 要切换到的目标 UID（HTTP 线缆 `u64`）
    pub uid: u64,
}

/// `POST /accounts/switch` 响应
#[derive(Debug, Serialize)]
pub struct SwitchAccountResponse {
    /// 切换后的活跃 UID
    pub active_uid: u64,
}

/// `DELETE /accounts/:uid` 查询参数
#[derive(Debug, Default, Deserialize)]
pub struct DeleteAccountQuery {
    /// 是否强制删除（关闭运行中任务 + 持久化清理）
    #[serde(default)]
    pub force: bool,
}

/// `DELETE /accounts/:uid` 响应
#[derive(Debug, Serialize)]
pub struct DeleteAccountResponse {
    /// 被删除的 UID
    pub deleted_uid: u64,
    /// 删除后剩余的活跃 UID（`null` 表示删除的是最后一个账号）
    pub new_active_uid: Option<u64>,
}

// ============================================================================
// Handlers
// ============================================================================

/// `GET /api/v1/accounts/list`
pub async fn list_accounts(State(state): State<AppState>) -> ApiResult<Json<ListAccountsResponse>> {
    let list = crate::core::accounts::list_accounts(&state)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(ListAccountsResponse {
        accounts: list.accounts,
        active_uid: list.active_uid,
    }))
}

/// `POST /api/v1/accounts/switch`
pub async fn switch_account(
    State(state): State<AppState>,
    Json(body): Json<SwitchAccountRequest>,
) -> ApiResult<Json<SwitchAccountResponse>> {
    let outcome = crate::core::accounts::switch_account(&state, body.uid)
        .await
        .map_err(ApiError::from)?;
    info!("switch_account: 已切换到 uid={}", outcome.active_uid);
    Ok(Json(SwitchAccountResponse {
        active_uid: outcome.active_uid,
    }))
}

/// `DELETE /api/v1/accounts/:uid?force=true|false`
pub async fn delete_account(
    State(state): State<AppState>,
    Path(uid): Path<u64>,
    Query(q): Query<DeleteAccountQuery>,
) -> ApiResult<Json<DeleteAccountResponse>> {
    let outcome = crate::core::accounts::delete_account(&state, uid, q.force)
        .await
        .map_err(ApiError::from)?;
    Ok(Json(DeleteAccountResponse {
        deleted_uid: outcome.deleted_uid,
        new_active_uid: outcome.new_active_uid,
    }))
}
