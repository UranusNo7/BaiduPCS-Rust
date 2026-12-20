// 多账号 active_uid 唯一写入 helper 已迁移到传输无关的 Core 层：
//   `crate::core::accounts::set_active_uid` / `broadcast_account_list_changed`
//
// 本模块保留同名 re-export，供尚未迁移的现有调用点（server/state.rs 等）继续使用；
// 新代码请直接依赖 `crate::core::accounts`。不变式不变：
// `*active_uid.write().await = ...` 在 backend/src 全局只允许出现在
// `core/accounts.rs::set_active_uid` 内。

pub use crate::core::accounts::{broadcast_account_list_changed, set_active_uid};

use crate::auth::Uid;
use crate::server::AppState;

/// 解析批量操作 `req.uid` 为 effective_uid。
///
/// 共享 manager 设计下，"all=true" 批量操作 / clear 操作必须按账号过滤，
/// 否则会跨账号误操作。本 helper 统一处理：
///
/// - `req.uid = Some(uid)` → 直接采用，不校验是否存在（与 cloud_dl 不同：
///   批量操作只是过滤条件，不存在的 uid 会过滤出空集合，不构成安全风险）
/// - `req.uid = None`      → 回退到 `state.active_uid`，无活跃账号返回 `None`
///
/// 调用方：handler 拿到 `Some(uid)` 后传给 `*_for_uid` 助手；拿到 `None` 时
/// 应返回 401（未登录）。
pub async fn resolve_batch_owner_uid(state: &AppState, req_uid: Option<u64>) -> Option<Uid> {
    if let Some(raw) = req_uid {
        return Some(Uid::new(raw));
    }
    *state.active_uid.read().await
}
