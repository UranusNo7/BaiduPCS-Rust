//! 分享同步域 Core 用例（阶段 1 · 切片 15）。
//!
//! 由 `server/handlers/share_sync.rs` 的业务编排迁入；handler 只保留 Axum 提取与旧响应映射。
//!
//! 约定：
//! - DTO 均实现 `Serialize + Deserialize`，字段名/默认值/alias/省略规则与旧 HTTP 线缆一致；
//! - 有状态的用例统一返回 `CoreResult<T>`；纯校验/预览用例（cron、排除规则）不依赖
//!   `AppState`，同样以 `CoreResult<T>` 暴露，便于 FFI 统一处理；
//! - 错误模型：`ShareSyncError` → `CoreError` 保留旧 handler 的 HTTP 分类
//!   （`SubscriptionNotFound` → 404；`SubscriptionExists` / `AlreadyRunning` /
//!   `ScanNotCancellable` → 409；其余配置/链接/文件系统/网络/转存/下载/调度/取消扫描
//!   及文本可归类的持久化错误 → 400；`Internal` 与不可归类持久化错误 → 500）。
//!   旧 `ApiError` 的 JSON 形状/文案由 HTTP 适配器经 `From<CoreError>` 维持不变；
//! - 多账号：列表默认返回全部账号、传 `uid`/`owner_uid` 时按账号过滤；创建订阅按
//!   `uid`/`owner_uid` → 活跃账号解析归属并校验 client 在线；更新仅校验本次新引入的
//!   显式目标账号；其余资源按 id 直接访问（不做账号拦截，执行时由 manager 按订阅
//!   `owner_uid` 路由）。
//!
//! 用例清单（对应旧 19 个 handler）：
//! `list_subscriptions` / `get_subscription` / `create_subscription` /
//! `update_subscription` / `delete_subscription` / `enable_subscription` /
//! `disable_subscription` / `resume_subscription` / `trigger_subscription` /
//! `cancel_subscription_scan`（旧 handler 名 `cancel_scan`；Core 门面方法同名以免与
//! 上传域 `Core::cancel_scan` 冲突） / `list_runs` / `get_run` / `list_run_items` /
//! `list_subtasks` / `latest_snapshot` / `preview_tree` / `preview_cron` /
//! `exclude_rule_capabilities` / `validate_exclude_rules`。

use crate::auth::Uid;
use crate::core::{Core, CoreError, CoreResult};
use crate::server::AppState;
use crate::share_sync::manager::TriggerOutcome;
use serde::{Deserialize, Serialize};
use std::future::Future;
use std::pin::Pin;
use std::sync::Arc;

use crate::share_sync::{
    infer_share_root, normalize_pagination, normalize_share_path, CronSchedule, ShareSyncError,
    ShareSyncManager, SyncTarget, MIN_POLL_INTERVAL_SECS,
};
pub use crate::share_sync::{
    CreateShareSubscriptionRequest, RunItemFacets, RunItemFilter, RunItemRecord, RunRecord,
    ShareSnapshot, ShareSubscription, ShareSyncSubtask, UpdateShareSubscriptionRequest,
};

// =====================================================
// 请求 DTO（线缆字段名 / alias / 默认值与旧 handler 一致）
// =====================================================

/// 列表查询参数：可选 `uid` 按账号过滤（缺省返回全部账号）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ListQuery {
    #[serde(default, alias = "owner_uid")]
    pub uid: Option<u64>,
}

/// 运行历史列表查询参数。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct RunsQuery {
    #[serde(default)]
    pub page: Option<usize>,
    #[serde(default)]
    pub page_size: Option<usize>,
}

/// 运行明细查询参数（分页 + 状态/动作/路径筛选）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct RunItemsQuery {
    #[serde(default)]
    pub page: Option<usize>,
    #[serde(default)]
    pub page_size: Option<usize>,
    /// 按状态筛选（`failed` / `completed` / `skipped` / `excluded` / `in_progress` …；空或 `all` = 不筛选）
    #[serde(default)]
    pub status: Option<String>,
    /// 按动作筛选（`added` / `modified` / `removed` / `skipped` / `excluded`；空或 `all` = 不筛选）
    #[serde(default)]
    pub action: Option<String>,
    /// 路径关键字（字面包含匹配）
    #[serde(default)]
    pub q: Option<String>,
}

impl RunItemsQuery {
    /// 转成引擎的筛选条件（空串 / `all` 忽略、关键字去首尾空白）。
    pub fn filter(&self) -> RunItemFilter {
        RunItemFilter::from_query(
            self.status.as_deref(),
            self.action.as_deref(),
            self.q.as_deref(),
        )
    }
}

/// 取消扫描的请求体。
///
/// `run_id` 必须是用户观察到的那一轮：迟到的旧请求不得取消新一轮。缺失或不匹配
/// 一律返回 409，且不取消任何一轮。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct CancelScanRequest {
    /// 必填：要取消的那一轮扫描
    #[serde(default)]
    pub run_id: Option<String>,
}

/// 展开分享目录树的请求体。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PreviewTreeRequest {
    pub share_url: String,
    #[serde(default)]
    pub password: Option<String>,
    /// 按订阅所属账号路由网盘 client（编辑订阅时传订阅自己的 owner_uid，
    /// 不传则回退当前 active 账号——转存对话框创建场景 owner=active）。
    /// 对齐 AutoBackup：操作按资源 owner_uid 路由，不要求用户先切号。
    #[serde(default)]
    pub owner_uid: Option<u64>,
    /// 展开深度（1 = 仅根，2 = 根 + 1 层子目录，默认 2）
    #[serde(default = "default_tree_depth")]
    pub depth: u32,
}

fn default_tree_depth() -> u32 {
    2
}

/// cron 表达式预览请求体。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CronPreviewRequest {
    pub expr: String,
    /// 返回接下来几次触发时间（默认 5，最多 10）
    #[serde(default)]
    pub count: Option<usize>,
}

/// 排除规则试匹配请求体。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ValidateExcludeRulesRequest {
    /// 通配符规则（历史字段）
    #[serde(default)]
    pub exclude_patterns: Vec<String>,
    /// 正则规则
    #[serde(default)]
    pub exclude_regex_patterns: Vec<String>,
    /// 可选试匹配路径（相对分享根）
    #[serde(default)]
    pub test_path: Option<String>,
}

// =====================================================
// 响应 DTO（字段名 / 省略规则与旧 HTTP JSON 完全一致）
// =====================================================

/// 删除订阅响应数据：`{"deleted": "<id>"}`。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DeleteSubscriptionResponse {
    pub deleted: String,
}

/// 启用/禁用订阅响应数据：`{"enabled": true|false}`。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SetEnabledResponse {
    pub enabled: bool,
}

/// 恢复订阅响应数据：`{"subscription_id": "<id>", "resumed": true}`。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ResumeSubscriptionResponse {
    pub subscription_id: String,
    pub resumed: bool,
}

/// 手动触发订阅响应数据。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TriggerSubscriptionResponse {
    pub subscription_id: String,
    pub triggered: bool,
    pub run_id: Option<String>,
    pub resumed_existing: bool,
    pub pending_resume: bool,
}

impl TriggerSubscriptionResponse {
    fn from_outcome(subscription_id: String, outcome: TriggerOutcome) -> Self {
        let (triggered, run_id, resumed_existing, pending_resume) = match outcome {
            TriggerOutcome::Started { run_id } => (true, Some(run_id), false, false),
            TriggerOutcome::WokeResuming { run_id } => (true, Some(run_id), true, false),
            TriggerOutcome::PendingResume => (false, None, false, true),
        };
        Self {
            subscription_id,
            triggered,
            run_id,
            resumed_existing,
            pending_resume,
        }
    }
}

/// 取消扫描响应数据：`{"subscription_id": "<id>", "run_id": "<run_id>", "cancelled": true}`。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CancelScanResponse {
    pub subscription_id: String,
    pub run_id: String,
    pub cancelled: bool,
}

/// 运行详情：`RunRecord` 展平 + 分页明细 + facets。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RunDetailDto {
    #[serde(flatten)]
    pub run: RunRecord,
    pub items: Vec<RunItemRecord>,
    /// 符合筛选条件的条数（未传筛选参数时 = 全部条数，与旧版一致）
    pub item_total_count: usize,
    pub item_page: usize,
    pub item_page_size: usize,
    /// 整个 run 按状态 / 动作分组计数（不受筛选影响），新增字段
    pub item_facets: RunItemFacets,
}

/// 运行明细分页响应数据。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RunItemsPageDto {
    pub items: Vec<RunItemRecord>,
    /// 符合筛选条件的条数
    pub total: usize,
    pub page: usize,
    pub page_size: usize,
    /// 整个 run 按状态 / 动作分组计数（不受筛选影响），新增字段
    pub facets: RunItemFacets,
}

/// 分享目录树节点。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TreeNode {
    pub path: String,
    pub name: String,
    pub is_dir: bool,
    pub size: u64,
    pub fs_id: u64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub children: Option<Vec<TreeNode>>,
}

/// 分享目录树预览响应数据。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PreviewTreeResponse {
    pub root: Vec<TreeNode>,
    pub short_key: String,
    pub shareid: String,
}

/// cron 预览响应数据。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CronPreviewResponse {
    /// 语法合法且满足最小轮询间隔，可直接保存
    pub valid: bool,
    /// 中文描述（语法合法即返回，即便触发过密）
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub description: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
    /// 接下来的触发时刻（服务器本地时区，`YYYY-MM-DD HH:MM`）
    pub next_runs: Vec<String>,
    /// 服务器时区相对 UTC 的偏移分钟数（前端据此提示与浏览器时区不一致）
    pub utc_offset_minutes: i32,
}

/// 正则规则限制（与 `share_sync::exclusion` 的实际编译边界一致）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RegexRuleLimits {
    pub max_rules: usize,
    pub max_rule_bytes: usize,
    pub max_total_bytes: usize,
    pub max_test_path_bytes: usize,
}

/// 排除规则能力探测响应数据。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ExcludeRuleCapabilities {
    pub supports_regex: bool,
    pub regex_limits: RegexRuleLimits,
}

/// 单条排除规则校验错误。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RuleValidationError {
    pub kind: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub index: Option<usize>,
    pub message: String,
}

/// 排除规则校验 / 试匹配响应数据。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ValidateExcludeRulesResponse {
    pub valid: bool,
    pub errors: Vec<RuleValidationError>,
    /// 仅在规则全部合法且提供了 `test_path` 时返回
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub excluded: Option<bool>,
}

// =====================================================
// 私有 helper：错误映射 / manager 获取 / 账号校验
// =====================================================

/// 旧 `map_share_err` 的 Core 等价映射（保持 404/409/400/500 分类与文案）。
fn map_share_err(e: ShareSyncError) -> CoreError {
    match e {
        ShareSyncError::SubscriptionNotFound(m) => CoreError::not_found(m),
        ShareSyncError::SubscriptionExists(m)
        | ShareSyncError::AlreadyRunning(m)
        | ShareSyncError::ScanNotCancellable(m) => CoreError::conflict(m),
        ShareSyncError::ConfigError(m)
        | ShareSyncError::ShareLinkError(m)
        | ShareSyncError::FileSystemError(m)
        | ShareSyncError::TransferError(m)
        | ShareSyncError::DownloadError(m)
        | ShareSyncError::SchedulerError(m)
        | ShareSyncError::ScanCancelled(m) => CoreError::invalid_argument(m),
        ShareSyncError::NetworkError(m) => CoreError::invalid_argument(format!("网络错误: {}", m)),
        ShareSyncError::PersistenceError(m) => {
            if m.contains("读取配置")
                || m.contains("保存配置")
                || m.contains("路径")
                || m.contains("目录")
                || m.contains("权限")
            {
                CoreError::invalid_argument(m)
            } else {
                CoreError::internal(m)
            }
        }
        ShareSyncError::Internal(m) => CoreError::internal(m),
    }
}

/// 获取 ShareSyncManager；未初始化（未登录）→ 400 旧文案。
async fn get_manager(state: &AppState) -> CoreResult<Arc<ShareSyncManager>> {
    let g = state.share_sync_manager.read().await;
    match &*g {
        Some(m) => Ok(Arc::clone(m)),
        None => Err(CoreError::invalid_argument(
            "ShareSyncManager 未初始化，请先登录并重试",
        )),
    }
}

/// 按 id 取订阅；不存在 → 404「订阅不存在」。
fn require_subscription(
    manager: &Arc<ShareSyncManager>,
    id: &str,
) -> CoreResult<ShareSubscription> {
    manager
        .get_subscription(id)
        .ok_or_else(|| CoreError::not_found("订阅不存在"))
}

/// 创建资源时的 owner 解析：显式 `uid` 优先，否则回退活跃账号；都没有 → 账号不可用。
async fn resolve_owner_uid_for_create(state: &AppState, requested: Option<u64>) -> CoreResult<Uid> {
    if let Some(raw) = requested {
        return Ok(Uid::new(raw));
    }
    (*state.active_uid.read().await).ok_or_else(CoreError::account_unavailable)
}

/// 校验给定 `Uid` 在 `client_pool` 中存在；缺失 → 账号不可用。
async fn ensure_client_available(state: &AppState, uid: Uid) -> CoreResult<()> {
    let pool = state.client_pool.read().await;
    if pool.get_client(uid).is_some() {
        Ok(())
    } else {
        Err(CoreError::account_unavailable())
    }
}

/// 校验同步目标里显式指定的账号（跨账号保存）都已登录。
///
/// 只校验本次新引入的账号：沿用原配置里的账号即使暂时掉线也允许保存其他修改，
/// 执行时该账号的目标会单独报错。「跟随默认下载账号」在执行时实时解析，不在此校验。
async fn ensure_target_accounts_available(
    state: &AppState,
    targets: &[SyncTarget],
    previous: &[SyncTarget],
) -> CoreResult<()> {
    let known: Vec<u64> = previous
        .iter()
        .filter_map(|t| t.explicit_account_uid())
        .collect();
    for uid in targets.iter().filter_map(|t| t.explicit_account_uid()) {
        if known.contains(&uid) {
            continue;
        }
        if ensure_client_available(state, Uid::new(uid)).await.is_err() {
            return Err(CoreError::invalid_argument(format!(
                "同步目标指定的账号(uid={})未登录或不存在",
                uid
            )));
        }
    }
    Ok(())
}

// =====================================================
// 订阅 CRUD / 启停 / 恢复 / 触发 / 取消扫描
// =====================================================

/// GET /api/v1/share-sync/subscriptions
///
/// 默认返回全部账号的订阅；传 `?uid=`（或 `owner_uid`）时按账号过滤。
pub async fn list_subscriptions(
    state: &AppState,
    query: ListQuery,
) -> CoreResult<Vec<ShareSubscription>> {
    let m = get_manager(state).await?;
    Ok(match query.uid {
        Some(uid) => m.list_for_owner(uid),
        None => m.list_subscriptions(),
    })
}

/// GET /api/v1/share-sync/subscriptions/:id
pub async fn get_subscription(state: &AppState, id: &str) -> CoreResult<ShareSubscription> {
    let m = get_manager(state).await?;
    require_subscription(&m, id)
}

/// POST /api/v1/share-sync/subscriptions
///
/// 归属账号：优先用请求里的 `uid`/`owner_uid`，缺省回退到当前活跃账号。
/// 创建前校验该账号确实已登录（`client_pool` 中存在），避免存下无法同步的孤儿订阅；
/// 随后校验目标里新引入的显式账号在线，最后由 manager 校验并落库。
pub async fn create_subscription(
    state: &AppState,
    req: CreateShareSubscriptionRequest,
) -> CoreResult<ShareSubscription> {
    let owner_uid = resolve_owner_uid_for_create(state, req.uid).await?;
    ensure_client_available(state, owner_uid).await?;
    ensure_target_accounts_available(state, &req.targets, &[]).await?;
    let m = get_manager(state).await?;
    let mut sub = req.into_subscription();
    sub.owner_uid = owner_uid.raw();
    m.create_subscription(sub).map_err(map_share_err)
}

/// PUT /api/v1/share-sync/subscriptions/:id
///
/// 手动 patch 合并：仅覆盖请求里出现的字段（`Option<Option<String>>` 的 password
/// 支持显式 `null` 清空）；目标变更时只校验本次新引入的显式账号。
pub async fn update_subscription(
    state: &AppState,
    id: &str,
    req: UpdateShareSubscriptionRequest,
) -> CoreResult<ShareSubscription> {
    let m = get_manager(state).await?;
    let existing = require_subscription(&m, id)?;
    let mut new_sub = existing.clone();
    if let Some(v) = req.name {
        new_sub.name = v;
    }
    if let Some(v) = req.share_url {
        new_sub.share_url = v;
    }
    if let Some(v) = req.password {
        new_sub.password = v;
    }
    if let Some(v) = req.include_paths {
        new_sub.include_paths = v;
    }
    if let Some(v) = req.exclude_patterns {
        new_sub.exclude_patterns = v;
    }
    if let Some(v) = req.exclude_regex_patterns {
        new_sub.exclude_regex_patterns = v;
    }
    if let Some(v) = req.include_patterns {
        new_sub.include_patterns = v;
    }
    if let Some(v) = req.include_regex_patterns {
        new_sub.include_regex_patterns = v;
    }
    if let Some(v) = req.exclude_paths {
        new_sub.exclude_paths = v;
    }
    if let Some(v) = req.targets {
        ensure_target_accounts_available(state, &v, &existing.targets).await?;
        new_sub.targets = v;
    }
    if let Some(v) = req.conflict_strategy {
        new_sub.conflict_strategy = v;
    }
    if let Some(v) = req.delete_missing {
        new_sub.delete_missing = v;
    }
    if let Some(v) = req.poll_config {
        new_sub.poll_config = v;
    }
    if let Some(v) = req.enabled {
        new_sub.enabled = v;
    }
    m.update_subscription(id, new_sub).map_err(map_share_err)
}

/// DELETE /api/v1/share-sync/subscriptions/:id
pub async fn delete_subscription(
    state: &AppState,
    id: &str,
) -> CoreResult<DeleteSubscriptionResponse> {
    let m = get_manager(state).await?;
    require_subscription(&m, id)?;
    m.delete_subscription(id).await.map_err(map_share_err)?;
    Ok(DeleteSubscriptionResponse {
        deleted: id.to_string(),
    })
}

/// POST /api/v1/share-sync/subscriptions/:id/enable
pub async fn enable_subscription(state: &AppState, id: &str) -> CoreResult<SetEnabledResponse> {
    let m = get_manager(state).await?;
    require_subscription(&m, id)?;
    m.set_enabled(id, true).map_err(map_share_err)?;
    Ok(SetEnabledResponse { enabled: true })
}

/// POST /api/v1/share-sync/subscriptions/:id/disable
pub async fn disable_subscription(state: &AppState, id: &str) -> CoreResult<SetEnabledResponse> {
    let m = get_manager(state).await?;
    require_subscription(&m, id)?;
    m.set_enabled(id, false).map_err(map_share_err)?;
    Ok(SetEnabledResponse { enabled: false })
}

/// POST /api/v1/share-sync/subscriptions/:id/resume
///
/// 「我已更新链接，恢复」：清除链接失效标记 + 连续失效计数，恢复轮询并立即重试一次。
pub async fn resume_subscription(
    state: &AppState,
    id: &str,
) -> CoreResult<ResumeSubscriptionResponse> {
    let m = get_manager(state).await?;
    require_subscription(&m, id)?;
    m.resume_link_invalid(id).await.map_err(map_share_err)?;
    Ok(ResumeSubscriptionResponse {
        subscription_id: id.to_string(),
        resumed: true,
    })
}

/// POST /api/v1/share-sync/subscriptions/:id/trigger
pub async fn trigger_subscription(
    state: &AppState,
    id: &str,
) -> CoreResult<TriggerSubscriptionResponse> {
    tracing::info!("share-sync: POST /subscriptions/{}/trigger", id);
    let m = get_manager(state).await?;
    require_subscription(&m, id)?;
    let outcome = m.trigger_one(id).await.map_err(map_share_err)?;
    Ok(TriggerSubscriptionResponse::from_outcome(
        id.to_string(),
        outcome,
    ))
}

/// 取用户观察到的 `run_id`（去空白）；缺失/空白 → 409 旧文案。
fn normalize_cancel_scan_run_id(req: &CancelScanRequest) -> CoreResult<String> {
    let expected_run_id = req.run_id.as_deref().unwrap_or_default().trim().to_string();
    if expected_run_id.is_empty() {
        return Err(CoreError::conflict("缺少 run_id：无法确认要取消哪一轮扫描"));
    }
    Ok(expected_run_id)
}

/// POST /api/v1/share-sync/subscriptions/:id/cancel-scan
///
/// 取消当前扫描（不影响订阅本身）：必须带上观察到的那一轮 `run_id`，
/// 没有扫描、轮次已变化或已进入执行阶段时返回 409。
pub async fn cancel_subscription_scan(
    state: &AppState,
    id: &str,
    req: CancelScanRequest,
) -> CoreResult<CancelScanResponse> {
    tracing::info!("share-sync: POST /subscriptions/{}/cancel-scan", id);
    let m = get_manager(state).await?;
    require_subscription(&m, id)?;
    let expected_run_id = normalize_cancel_scan_run_id(&req)?;
    let outcome = m.cancel_scan(id, &expected_run_id).map_err(map_share_err)?;
    Ok(CancelScanResponse {
        subscription_id: id.to_string(),
        run_id: outcome.run_id,
        cancelled: true,
    })
}

// =====================================================
// 运行历史 / 明细 / 子任务 / 最新快照
// =====================================================

/// 运行明细默认每页条数。
pub const RUN_ITEM_DEFAULT_PAGE_SIZE: usize = 100;
/// 运行明细单页上限。
pub const RUN_ITEM_MAX_PAGE_SIZE: usize = 200;

/// 运行明细分页归一化：page 最小 1；page_size 默认 100、钳制到 [1, 200]。
pub fn normalize_run_item_pagination(
    page: Option<usize>,
    page_size: Option<usize>,
) -> (usize, usize) {
    let p = page.unwrap_or(1).max(1);
    let ps = page_size
        .unwrap_or(RUN_ITEM_DEFAULT_PAGE_SIZE)
        .clamp(1, RUN_ITEM_MAX_PAGE_SIZE);
    (p, ps)
}

/// GET /api/v1/share-sync/subscriptions/:id/runs
pub async fn list_runs(state: &AppState, id: &str, q: RunsQuery) -> CoreResult<Vec<RunRecord>> {
    let m = get_manager(state).await?;
    require_subscription(&m, id)?;
    let (page, ps) = normalize_pagination(q.page, q.page_size);
    m.persistence()
        .list_runs(id, page, ps)
        .map_err(map_share_err)
}

/// GET /api/v1/share-sync/runs/:id
pub async fn get_run(state: &AppState, id: &str, q: RunItemsQuery) -> CoreResult<RunDetailDto> {
    let m = get_manager(state).await?;
    let rec = m
        .persistence()
        .get_run(id)
        .map_err(map_share_err)?
        .ok_or_else(|| CoreError::not_found("运行记录不存在"))?;
    let (page, page_size) = normalize_run_item_pagination(q.page, q.page_size);
    let filter = q.filter();
    let item_total_count = m
        .persistence()
        .count_run_items_filtered(id, &filter)
        .map_err(map_share_err)?;
    let items = m
        .persistence()
        .list_run_items_page_filtered(id, &filter, page, page_size)
        .map_err(map_share_err)?;
    let item_facets = m.persistence().run_item_facets(id).map_err(map_share_err)?;
    Ok(RunDetailDto {
        run: rec,
        items,
        item_total_count,
        item_page: page,
        item_page_size: page_size,
        item_facets,
    })
}

/// GET /api/v1/share-sync/runs/:id/items
pub async fn list_run_items(
    state: &AppState,
    id: &str,
    q: RunItemsQuery,
) -> CoreResult<RunItemsPageDto> {
    let m = get_manager(state).await?;
    if m.persistence()
        .get_run(id)
        .map_err(map_share_err)?
        .is_none()
    {
        return Err(CoreError::not_found("运行记录不存在"));
    }
    let (page, page_size) = normalize_run_item_pagination(q.page, q.page_size);
    let filter = q.filter();
    let total = m
        .persistence()
        .count_run_items_filtered(id, &filter)
        .map_err(map_share_err)?;
    let items = m
        .persistence()
        .list_run_items_page_filtered(id, &filter, page, page_size)
        .map_err(map_share_err)?;
    let facets = m.persistence().run_item_facets(id).map_err(map_share_err)?;
    Ok(RunItemsPageDto {
        items,
        total,
        page,
        page_size,
        facets,
    })
}

/// GET /api/v1/share-sync/subscriptions/:id/subtasks
///
/// 列出该订阅当前「进行中子任务」的进度（下载段 + 内部转存段），供前端轮询兜底。
pub async fn list_subtasks(state: &AppState, id: &str) -> CoreResult<Vec<ShareSyncSubtask>> {
    let m = get_manager(state).await?;
    require_subscription(&m, id)?;
    m.subtasks(id).await.map_err(map_share_err)
}

/// GET /api/v1/share-sync/subscriptions/:id/snapshots/latest
///
/// 返回最近基线快照；无快照 → 404「该订阅暂无快照」。
pub async fn latest_snapshot(state: &AppState, id: &str) -> CoreResult<ShareSnapshot> {
    let m = get_manager(state).await?;
    require_subscription(&m, id)?;
    m.persistence()
        .latest_snapshot(id)
        .map_err(map_share_err)?
        .ok_or_else(|| CoreError::not_found("该订阅暂无快照"))
}

// =====================================================
// 预览分享目录树（用于前端选择 include_paths）
// =====================================================

/// POST /api/v1/share-sync/preview-tree
///
/// 输入：分享链接 + 提取码 + 深度
/// 输出：根节点直接 children 的目录树（每项含 `path` 用于回填 include_paths）
pub async fn preview_tree(
    state: &AppState,
    req: PreviewTreeRequest,
) -> CoreResult<PreviewTreeResponse> {
    if req.share_url.trim().is_empty() {
        return Err(CoreError::invalid_argument("share_url 不能为空"));
    }
    let depth = req.depth.clamp(1, 4);

    // 按订阅所属账号路由网盘 client（对齐 AutoBackup）：
    // owner_uid 显式传入 = 编辑既有订阅（按订阅自己的账号路由）；未传 = 新建场景，
    // 用当前 active 账号预览（“新建就是用我当前账号”）。据此区分报错措辞，新建时不提
    // “订阅所属账号”这种令人困惑的说法。
    let is_explicit_owner = req.owner_uid.is_some();
    let owner_uid = match req.owner_uid {
        Some(raw) => Uid::new(raw),
        None => match *state.active_uid.read().await {
            Some(active) => active,
            None => {
                return Err(CoreError::invalid_argument(
                    "当前无已登录百度账号，请先登录后再预览目录树",
                ))
            }
        },
    };
    // 启动期只急切注入「活跃账号」client，非活跃账号是懒加载的；活跃账号预热也可能
    // 因网络/代理短暂失败而未入池。故取 client 前先 `ensure_client_for_uid` 兜底懒加载
    // （用持久化 cookie 构造，不联网），对齐 cloud_dl/accounts handler 的做法，避免
    // 「账号已登录却报未登录」的误报。仅当账号确实不在 AccountManager（需登录）或
    // 凭证失效导致构造失败时才报错。
    let unavailable_msg = |uid: u64, detail: String| {
        if is_explicit_owner {
            CoreError::invalid_argument(format!(
                "订阅所属账号 uid={uid} 不可用（未登录或登录已失效），请登录该账号后再预览目录树：{detail}"
            ))
        } else {
            CoreError::invalid_argument(format!(
                "当前账号 uid={uid} 不可用（未登录或登录已失效），请重新登录后再预览目录树：{detail}"
            ))
        }
    };
    if let Err(e) = state.ensure_client_for_uid(owner_uid).await {
        return Err(unavailable_msg(owner_uid.raw(), e.to_string()));
    }
    let client = state
        .client_pool
        .read()
        .await
        .get_client(owner_uid)
        .ok_or_else(|| unavailable_msg(owner_uid.raw(), "client 未入池".to_string()))?;

    // 解析链接（个人版 / 企业版自动判定）
    let mut share_link = client
        .parse_share_link(&req.share_url)
        .map_err(|e| CoreError::invalid_argument(format!("解析分享链接失败: {}", e)))?;
    let effective_pwd = req.password.or(share_link.password.clone());
    share_link.password = effective_pwd.clone();

    // 访问分享页取 bdstoken
    let page = client
        .access_share_page_for(&share_link, true)
        .await
        .map_err(|e| CoreError::invalid_argument(format!("访问分享页失败: {}", e)))?;
    if page.shareid.is_empty() {
        return Err(CoreError::invalid_argument("分享页面返回的 shareid 为空"));
    }

    // Keep this share's randsk and pass it explicitly while expanding the tree.
    let mut randsk = None;
    if let Some(ref pwd) = effective_pwd {
        if !pwd.is_empty() {
            match client.verify_share_password_for(&page, pwd).await {
                Ok(sekey) => randsk = Some(sekey),
                Err(e) => {
                    return Err(CoreError::invalid_argument(format!(
                        "验证提取码失败: {}",
                        e
                    )))
                }
            }
        }
    }

    // 列根
    let root = client
        .list_share_files_for(&page, 1, 100, randsk.as_deref())
        .await
        .map_err(|e| CoreError::invalid_argument(format!("列根失败: {}", e)))?;
    let root_shareid = if !root.shareid.is_empty() {
        root.shareid
    } else {
        page.shareid.clone()
    };
    let root_uk = if !root.uk.is_empty() {
        root.uk
    } else {
        page.uk.clone()
    };

    // 递归展开时用根目录响应里的 shareid/uk（比分享页解析出的更权威）
    let tree_share_info = crate::transfer::SharePageInfo {
        shareid: root_shareid.clone(),
        uk: root_uk,
        ..page.clone()
    };

    // 展开为 TreeNode（异步递归 → 用 Box<Future> 显式签名）
    let share_root = infer_share_root(&root.files);
    let mut out: Vec<TreeNode> = Vec::with_capacity(root.files.len());
    for f in root.files {
        let node = build_tree_node(
            &client,
            &tree_share_info,
            randsk.as_deref(),
            &share_root,
            f,
            depth - 1,
        )
        .await;
        out.push(node);
    }

    Ok(PreviewTreeResponse {
        root: out,
        short_key: page.short_key,
        shareid: root_shareid,
    })
}

/// 递归构造 TreeNode。返回 `Pin<Box<dyn Future>>` 以支持 async 递归。
fn build_tree_node<'a>(
    client: &'a crate::netdisk::client::NetdiskClient,
    share_info: &'a crate::transfer::SharePageInfo,
    randsk: Option<&'a str>,
    share_root: &'a str,
    info: crate::transfer::SharedFileInfo,
    remaining_depth: u32,
) -> Pin<Box<dyn Future<Output = TreeNode> + Send + 'a>> {
    Box::pin(async move {
        let mut node = TreeNode {
            path: normalize_share_path(&info.path, &info.name, share_root),
            name: info.name.clone(),
            is_dir: info.is_dir,
            size: info.size,
            fs_id: info.fs_id,
            children: None,
        };
        if info.is_dir && remaining_depth > 0 {
            match client
                .list_share_files_in_dir_for(share_info, &info.path, 1, 100, randsk)
                .await
            {
                Ok(files) => {
                    let mut kids: Vec<TreeNode> = Vec::with_capacity(files.len());
                    for f in files {
                        kids.push(
                            build_tree_node(
                                client,
                                share_info,
                                randsk,
                                share_root,
                                f,
                                remaining_depth - 1,
                            )
                            .await,
                        );
                    }
                    node.children = Some(kids);
                }
                Err(e) => {
                    // 子目录展开失败时仍返回当前节点，前端可见"加载失败"
                    tracing::warn!("展开子目录 {} 失败: {}", info.path, e);
                }
            }
        }
        node
    })
}

// =====================================================
// cron 表达式预览
// =====================================================

/// POST /api/v1/share-sync/cron/preview
///
/// 编辑订阅时实时解释 cron 表达式：描述 + 接下来几次触发时间（按服务器时区）。
pub fn preview_cron(req: CronPreviewRequest) -> CoreResult<CronPreviewResponse> {
    Ok(build_cron_preview(
        &req.expr,
        req.count.unwrap_or(5).clamp(1, 10),
        chrono::Local::now(),
    ))
}

fn build_cron_preview<Tz: chrono::TimeZone>(
    expr: &str,
    count: usize,
    now: chrono::DateTime<Tz>,
) -> CronPreviewResponse
where
    Tz::Offset: std::fmt::Display,
{
    use chrono::Offset;
    let utc_offset_minutes = now.offset().fix().local_minus_utc() / 60;
    let cron = match CronSchedule::parse(expr) {
        Ok(c) => c,
        Err(e) => {
            return CronPreviewResponse {
                valid: false,
                description: None,
                error: Some(e),
                next_runs: Vec::new(),
                utc_offset_minutes,
            }
        }
    };
    let error = cron.check_min_gap(MIN_POLL_INTERVAL_SECS).err();
    let next_runs = cron
        .upcoming(&now, count)
        .iter()
        .map(|t| t.format("%Y-%m-%d %H:%M").to_string())
        .collect();
    CronPreviewResponse {
        valid: error.is_none(),
        description: Some(cron.describe()),
        error,
        next_runs,
        utc_offset_minutes,
    }
}

// =====================================================
// 排除规则能力与试匹配
// =====================================================

fn rule_validation_error(err: crate::share_sync::exclusion::RuleError) -> RuleValidationError {
    RuleValidationError {
        kind: err.kind.as_str().to_string(),
        index: err.index,
        message: err.message,
    }
}

/// GET /api/v1/share-sync/exclude-rules/capabilities
///
/// 前端据此决定是否提供「正则表达式」选项；不支持时保持纯 glob 编辑。
pub fn exclude_rule_capabilities() -> CoreResult<ExcludeRuleCapabilities> {
    use crate::share_sync::exclusion::{
        MAX_REGEX_RULES, MAX_REGEX_RULE_BYTES, MAX_REGEX_TOTAL_BYTES, MAX_TEST_PATH_BYTES,
    };
    Ok(ExcludeRuleCapabilities {
        supports_regex: true,
        regex_limits: RegexRuleLimits {
            max_rules: MAX_REGEX_RULES,
            max_rule_bytes: MAX_REGEX_RULE_BYTES,
            max_total_bytes: MAX_REGEX_TOTAL_BYTES,
            max_test_path_bytes: MAX_TEST_PATH_BYTES,
        },
    })
}

/// POST /api/v1/share-sync/exclude-rules/validate
///
/// 只校验/试匹配请求里的两份规则列表（不涉及 include 路径、精确目录排除、分享链接）。
/// 规则非法时返回 `valid:false` 且不执行任何匹配。
pub fn validate_exclude_rules(
    req: ValidateExcludeRulesRequest,
) -> CoreResult<ValidateExcludeRulesResponse> {
    use crate::share_sync::exclusion;

    if let Err(e) = exclusion::validate_rules(&req.exclude_patterns, &req.exclude_regex_patterns) {
        return Ok(ValidateExcludeRulesResponse {
            valid: false,
            errors: vec![rule_validation_error(e)],
            excluded: None,
        });
    }

    let Some(raw_path) = req.test_path else {
        return Ok(ValidateExcludeRulesResponse {
            valid: true,
            errors: Vec::new(),
            excluded: None,
        });
    };

    let path = match exclusion::normalize_test_path(&raw_path) {
        Ok(p) => p,
        Err(e) => {
            return Ok(ValidateExcludeRulesResponse {
                valid: false,
                errors: vec![rule_validation_error(e)],
                excluded: None,
            })
        }
    };

    let compiled =
        match exclusion::CompiledRules::compile(&req.exclude_patterns, &req.exclude_regex_patterns)
        {
            Ok(c) => c,
            Err(e) => {
                return Ok(ValidateExcludeRulesResponse {
                    valid: false,
                    errors: vec![rule_validation_error(e)],
                    excluded: None,
                })
            }
        };

    Ok(ValidateExcludeRulesResponse {
        valid: true,
        errors: Vec::new(),
        excluded: Some(compiled.matches_path(&path)),
    })
}

// =====================================================
// Core 门面（FFI / HTTP 统一入口；均带 `ensure_running` 守卫）
// =====================================================

impl Core {
    /// 订阅列表用例（`GET /api/v1/share-sync/subscriptions`）。
    pub async fn list_subscriptions(&self, query: ListQuery) -> CoreResult<Vec<ShareSubscription>> {
        self.ensure_running()?;
        list_subscriptions(self.state(), query).await
    }

    /// 订阅详情用例（`GET /api/v1/share-sync/subscriptions/:id`）。
    pub async fn get_subscription(&self, id: &str) -> CoreResult<ShareSubscription> {
        self.ensure_running()?;
        get_subscription(self.state(), id).await
    }

    /// 创建订阅用例（`POST /api/v1/share-sync/subscriptions`）。
    pub async fn create_subscription(
        &self,
        req: CreateShareSubscriptionRequest,
    ) -> CoreResult<ShareSubscription> {
        self.ensure_running()?;
        create_subscription(self.state(), req).await
    }

    /// 更新订阅用例（`PUT /api/v1/share-sync/subscriptions/:id`）。
    pub async fn update_subscription(
        &self,
        id: &str,
        req: UpdateShareSubscriptionRequest,
    ) -> CoreResult<ShareSubscription> {
        self.ensure_running()?;
        update_subscription(self.state(), id, req).await
    }

    /// 删除订阅用例（`DELETE /api/v1/share-sync/subscriptions/:id`）。
    pub async fn delete_subscription(&self, id: &str) -> CoreResult<DeleteSubscriptionResponse> {
        self.ensure_running()?;
        delete_subscription(self.state(), id).await
    }

    /// 启用订阅用例（`POST /api/v1/share-sync/subscriptions/:id/enable`）。
    pub async fn enable_subscription(&self, id: &str) -> CoreResult<SetEnabledResponse> {
        self.ensure_running()?;
        enable_subscription(self.state(), id).await
    }

    /// 禁用订阅用例（`POST /api/v1/share-sync/subscriptions/:id/disable`）。
    pub async fn disable_subscription(&self, id: &str) -> CoreResult<SetEnabledResponse> {
        self.ensure_running()?;
        disable_subscription(self.state(), id).await
    }

    /// 恢复链接失效订阅用例（`POST /api/v1/share-sync/subscriptions/:id/resume`）。
    pub async fn resume_subscription(&self, id: &str) -> CoreResult<ResumeSubscriptionResponse> {
        self.ensure_running()?;
        resume_subscription(self.state(), id).await
    }

    /// 手动触发同步用例（`POST /api/v1/share-sync/subscriptions/:id/trigger`）。
    pub async fn trigger_subscription(&self, id: &str) -> CoreResult<TriggerSubscriptionResponse> {
        self.ensure_running()?;
        trigger_subscription(self.state(), id).await
    }

    /// 取消当前扫描用例（`POST /api/v1/share-sync/subscriptions/:id/cancel-scan`）。
    ///
    /// 方法名带 `subscription` 以区别于上传域已有的 `Core::cancel_scan`。
    pub async fn cancel_subscription_scan(
        &self,
        id: &str,
        req: CancelScanRequest,
    ) -> CoreResult<CancelScanResponse> {
        self.ensure_running()?;
        cancel_subscription_scan(self.state(), id, req).await
    }

    /// 运行历史列表用例（`GET /api/v1/share-sync/subscriptions/:id/runs`）。
    pub async fn list_runs(&self, id: &str, q: RunsQuery) -> CoreResult<Vec<RunRecord>> {
        self.ensure_running()?;
        list_runs(self.state(), id, q).await
    }

    /// 运行详情用例（`GET /api/v1/share-sync/runs/:id`）。
    pub async fn get_run(&self, id: &str, q: RunItemsQuery) -> CoreResult<RunDetailDto> {
        self.ensure_running()?;
        get_run(self.state(), id, q).await
    }

    /// 运行明细分页用例（`GET /api/v1/share-sync/runs/:id/items`）。
    pub async fn list_run_items(&self, id: &str, q: RunItemsQuery) -> CoreResult<RunItemsPageDto> {
        self.ensure_running()?;
        list_run_items(self.state(), id, q).await
    }

    /// 进行中子任务列表用例（`GET /api/v1/share-sync/subscriptions/:id/subtasks`）。
    pub async fn list_subtasks(&self, id: &str) -> CoreResult<Vec<ShareSyncSubtask>> {
        self.ensure_running()?;
        list_subtasks(self.state(), id).await
    }

    /// 最新基线快照用例（`GET /api/v1/share-sync/subscriptions/:id/snapshots/latest`）。
    pub async fn latest_snapshot(&self, id: &str) -> CoreResult<ShareSnapshot> {
        self.ensure_running()?;
        latest_snapshot(self.state(), id).await
    }

    /// 分享目录树预览用例（`POST /api/v1/share-sync/preview-tree`）。
    pub async fn preview_tree(&self, req: PreviewTreeRequest) -> CoreResult<PreviewTreeResponse> {
        self.ensure_running()?;
        preview_tree(self.state(), req).await
    }

    /// cron 表达式预览用例（`POST /api/v1/share-sync/cron/preview`）。
    pub fn preview_cron(&self, req: CronPreviewRequest) -> CoreResult<CronPreviewResponse> {
        self.ensure_running()?;
        preview_cron(req)
    }

    /// 排除规则能力探测用例（`GET /api/v1/share-sync/exclude-rules/capabilities`）。
    pub fn exclude_rule_capabilities(&self) -> CoreResult<ExcludeRuleCapabilities> {
        self.ensure_running()?;
        exclude_rule_capabilities()
    }

    /// 排除规则校验/试匹配用例（`POST /api/v1/share-sync/exclude-rules/validate`）。
    pub fn validate_exclude_rules(
        &self,
        req: ValidateExcludeRulesRequest,
    ) -> CoreResult<ValidateExcludeRulesResponse> {
        self.ensure_running()?;
        validate_exclude_rules(req)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::CoreErrorCode;
    use chrono::{FixedOffset, TimeZone};
    use serde_json::json;

    // ------------------------------------------------------------------
    // 原有 handler 内联单测：cron 预览
    // ------------------------------------------------------------------

    #[test]
    fn preview_valid_expression() {
        let tz = FixedOffset::east_opt(8 * 3600).unwrap();
        let now = tz.with_ymd_and_hms(2026, 10, 17, 13, 45, 0).unwrap();
        let r = build_cron_preview("*/10 11-13 * * 6", 3, now);
        assert!(r.valid);
        assert_eq!(r.utc_offset_minutes, 480);
        assert_eq!(
            r.next_runs,
            vec!["2026-10-17 13:50", "2026-10-24 11:00", "2026-10-24 11:10"]
        );
        assert!(r.description.is_some());
        assert!(r.error.is_none());
    }

    #[test]
    fn preview_too_dense_keeps_description() {
        let now = chrono::Utc.with_ymd_and_hms(2026, 1, 1, 0, 0, 0).unwrap();
        let r = build_cron_preview("*/5 * * * *", 5, now);
        assert!(!r.valid);
        assert!(r.description.is_some());
        assert!(r.error.unwrap().contains("过于频繁"));
    }

    #[test]
    fn preview_syntax_error() {
        let now = chrono::Utc.with_ymd_and_hms(2026, 1, 1, 0, 0, 0).unwrap();
        let r = build_cron_preview("1 2 3", 5, now);
        assert!(!r.valid);
        assert!(r.description.is_none());
        assert!(r.next_runs.is_empty());
    }

    #[test]
    fn cron_preview_use_case_defaults_and_clamps_count() {
        let r = preview_cron(CronPreviewRequest {
            expr: "*/10 * * * *".to_string(),
            count: None,
        })
        .unwrap();
        assert!(r.valid);
        assert_eq!(r.next_runs.len(), 5);
        assert!(r.description.is_some());
        assert!(r.error.is_none());

        let r = preview_cron(CronPreviewRequest {
            expr: "*/10 * * * *".to_string(),
            count: Some(999),
        })
        .unwrap();
        assert_eq!(r.next_runs.len(), 10);

        let r = preview_cron(CronPreviewRequest {
            expr: "bad".to_string(),
            count: Some(0),
        })
        .unwrap();
        assert!(!r.valid);
        assert!(r.description.is_none());
        assert!(r.error.is_some());
        assert!(r.next_runs.is_empty());
    }

    // ------------------------------------------------------------------
    // 原有 handler 内联单测：排除规则能力与试匹配（改为直调 Core 纯用例）
    // ------------------------------------------------------------------

    fn validate(
        patterns: &[&str],
        regexes: &[&str],
        path: Option<&str>,
    ) -> ValidateExcludeRulesResponse {
        let req = ValidateExcludeRulesRequest {
            exclude_patterns: patterns.iter().map(|p| p.to_string()).collect(),
            exclude_regex_patterns: regexes.iter().map(|p| p.to_string()).collect(),
            test_path: path.map(|p| p.to_string()),
        };
        validate_exclude_rules(req).expect("纯校验不应返回 Err")
    }

    #[test]
    fn capabilities_advertise_regex_and_limits() {
        let data = exclude_rule_capabilities().unwrap();
        assert!(data.supports_regex);
        assert_eq!(data.regex_limits.max_rules, 64);
        assert_eq!(data.regex_limits.max_rule_bytes, 1024);
        assert_eq!(data.regex_limits.max_total_bytes, 32768);
        assert_eq!(data.regex_limits.max_test_path_bytes, 4096);
    }

    #[test]
    fn valid_rules_without_path_have_no_result() {
        let r = validate(&["*.tmp"], &["^/股票/按月归档/2025.*$"], None);
        assert!(r.valid);
        assert!(r.errors.is_empty());
        assert!(r.excluded.is_none());
    }

    #[test]
    fn glob_and_regex_both_participate() {
        let glob = validate(&["*.tmp"], &[], Some("/a/b.tmp"));
        assert_eq!(glob.excluded, Some(true));
        let regex = validate(
            &[],
            &["^/股票/按月归档/2025.*$"],
            Some("/股票/按月归档/2025-03/x.mp4"),
        );
        assert_eq!(regex.excluded, Some(true));
        let neither = validate(&["*.tmp"], &["^/股票/.*$"], Some("/基金/2026-01/a.bin"));
        assert_eq!(neither.excluded, Some(false));
    }

    #[test]
    fn regex_ancestor_prunes_descendants() {
        let r = validate(
            &[],
            &["^/股票/按月归档/临时文件$"],
            Some("/股票/按月归档/临时文件/深层/a.bin"),
        );
        assert!(r.valid);
        assert_eq!(r.excluded, Some(true));
    }

    #[test]
    fn invalid_regex_reports_kind_and_index_without_matching() {
        let r = validate(&["*.tmp"], &["^/ok$", "("], Some("/a.tmp"));
        assert!(!r.valid);
        assert!(r.excluded.is_none(), "非法规则不得执行匹配");
        assert_eq!(r.errors.len(), 1);
        assert_eq!(r.errors[0].kind, "regex");
        assert_eq!(r.errors[0].index, Some(1));
        assert!(!r.errors[0].message.is_empty());
    }

    #[test]
    fn empty_regex_is_rejected() {
        let r = validate(&[], &["  "], None);
        assert!(!r.valid);
        assert_eq!(r.errors[0].kind, "regex");
        assert_eq!(r.errors[0].index, Some(0));
    }

    #[test]
    fn too_many_regex_rules_is_list_level_error() {
        let many: Vec<String> = (0..65).map(|i| format!("^/{i}$")).collect();
        let refs: Vec<&str> = many.iter().map(|s| s.as_str()).collect();
        let r = validate(&[], &refs, None);
        assert!(!r.valid);
        assert_eq!(r.errors[0].kind, "rules");
        assert!(r.errors[0].index.is_none());
    }

    #[test]
    fn oversized_test_path_is_path_error() {
        let long = format!("/{}", "a".repeat(5000));
        let r = validate(&["*.tmp"], &[], Some(&long));
        assert!(!r.valid);
        assert_eq!(r.errors[0].kind, "path");
        assert!(r.errors[0].message.contains("4096"));
    }

    #[test]
    fn test_path_is_normalized_like_snapshot_paths() {
        let r = validate(&[], &["^/a/b$"], Some("//a//b/"));
        assert!(r.valid);
        assert_eq!(r.excluded, Some(true));
        // 空路径归一为虚拟根：只有能匹配 `/` 的规则才命中
        let root = validate(&[], &["^/a$"], Some("  "));
        assert_eq!(root.excluded, Some(false));
    }

    #[test]
    fn test_matches_only_rule_lists_not_exact_dirs() {
        // 精确目录排除不在本接口内，试匹配只反映两份规则列表
        let r = validate(&[], &[], Some("/股票/按月归档/临时文件"));
        assert!(r.valid);
        assert_eq!(r.excluded, Some(false));
    }

    #[test]
    fn match_all_regex_is_legal() {
        let r = validate(&[], &[".*"], Some("/任何/路径"));
        assert!(r.valid);
        assert_eq!(r.excluded, Some(true));
    }

    // ------------------------------------------------------------------
    // ShareSyncError → CoreError 映射（旧 404/409/400/500 分类与文案）
    // ------------------------------------------------------------------

    #[test]
    fn share_sync_error_mapping_preserves_legacy_categories() {
        let cases: Vec<(ShareSyncError, CoreErrorCode, &str)> = vec![
            (
                ShareSyncError::SubscriptionNotFound("m".into()),
                CoreErrorCode::NotFound,
                "m",
            ),
            (
                ShareSyncError::SubscriptionExists("m".into()),
                CoreErrorCode::Conflict,
                "m",
            ),
            (
                ShareSyncError::AlreadyRunning("m".into()),
                CoreErrorCode::Conflict,
                "m",
            ),
            (
                ShareSyncError::ScanNotCancellable("m".into()),
                CoreErrorCode::Conflict,
                "m",
            ),
            (
                ShareSyncError::ConfigError("m".into()),
                CoreErrorCode::InvalidArgument,
                "m",
            ),
            (
                ShareSyncError::ShareLinkError("m".into()),
                CoreErrorCode::InvalidArgument,
                "m",
            ),
            (
                ShareSyncError::FileSystemError("m".into()),
                CoreErrorCode::InvalidArgument,
                "m",
            ),
            (
                ShareSyncError::TransferError("m".into()),
                CoreErrorCode::InvalidArgument,
                "m",
            ),
            (
                ShareSyncError::DownloadError("m".into()),
                CoreErrorCode::InvalidArgument,
                "m",
            ),
            (
                ShareSyncError::SchedulerError("m".into()),
                CoreErrorCode::InvalidArgument,
                "m",
            ),
            (
                ShareSyncError::ScanCancelled("m".into()),
                CoreErrorCode::InvalidArgument,
                "m",
            ),
            (
                ShareSyncError::Internal("m".into()),
                CoreErrorCode::Internal,
                "m",
            ),
        ];
        for (err, code, message) in cases {
            let mapped = map_share_err(err);
            assert_eq!(mapped.code, code, "message={}", mapped.message);
            assert_eq!(mapped.message, message);
        }

        let mapped = map_share_err(ShareSyncError::NetworkError("timeout".into()));
        assert_eq!(mapped.code, CoreErrorCode::InvalidArgument);
        assert_eq!(mapped.message, "网络错误: timeout");
    }

    #[test]
    fn persistence_error_text_heuristic_matches_legacy_mapping() {
        for text in [
            "读取配置失败",
            "保存配置失败",
            "/some/路径 不可写",
            "目录不存在",
            "权限不足",
        ] {
            let mapped = map_share_err(ShareSyncError::PersistenceError(text.into()));
            assert_eq!(mapped.code, CoreErrorCode::InvalidArgument, "{text}");
            assert_eq!(mapped.message, text);
        }
        for text in ["database is locked", "disk I/O error", "约束冲突"] {
            let mapped = map_share_err(ShareSyncError::PersistenceError(text.into()));
            assert_eq!(mapped.code, CoreErrorCode::Internal, "{text}");
            assert_eq!(mapped.message, text);
        }
    }

    // ------------------------------------------------------------------
    // 分页 / 筛选纯逻辑
    // ------------------------------------------------------------------

    #[test]
    fn run_item_pagination_defaults_and_clamps() {
        assert_eq!(normalize_run_item_pagination(None, None), (1, 100));
        assert_eq!(normalize_run_item_pagination(Some(0), Some(0)), (1, 1));
        assert_eq!(normalize_run_item_pagination(Some(3), Some(500)), (3, 200));
        assert_eq!(normalize_run_item_pagination(Some(2), Some(150)), (2, 150));
        assert_eq!(normalize_run_item_pagination(None, Some(1)), (1, 1));
    }

    #[test]
    fn run_items_query_filter_normalizes_all_and_empty() {
        let legacy = RunItemsQuery {
            page: Some(2),
            page_size: Some(100),
            status: None,
            action: None,
            q: None,
        };
        assert_eq!(legacy.filter(), RunItemFilter::default());

        let filtered = RunItemsQuery {
            page: Some(1),
            page_size: None,
            status: Some("failed".into()),
            action: Some("modified".into()),
            q: Some(" 视频 ".into()),
        };
        assert_eq!(
            filtered.filter(),
            RunItemFilter {
                status: Some("failed".into()),
                action: Some("modified".into()),
                keyword: Some("视频".into()),
            }
        );

        for q in [
            RunItemsQuery {
                status: Some("all".into()),
                action: Some(String::new()),
                q: Some(String::new()),
                ..RunItemsQuery::default()
            },
            RunItemsQuery::default(),
        ] {
            assert_eq!(q.filter(), RunItemFilter::default());
        }
    }

    #[test]
    fn cancel_scan_requires_non_empty_trimmed_run_id() {
        for req in [
            CancelScanRequest { run_id: None },
            CancelScanRequest {
                run_id: Some("   ".into()),
            },
            CancelScanRequest {
                run_id: Some(String::new()),
            },
        ] {
            let err = normalize_cancel_scan_run_id(&req).unwrap_err();
            assert_eq!(err.code, CoreErrorCode::Conflict);
            assert_eq!(err.message, "缺少 run_id：无法确认要取消哪一轮扫描");
        }
        let id = normalize_cancel_scan_run_id(&CancelScanRequest {
            run_id: Some("  run-1 ".into()),
        })
        .unwrap();
        assert_eq!(id, "run-1");
    }

    // ------------------------------------------------------------------
    // 请求 DTO alias / 默认值
    // ------------------------------------------------------------------

    #[test]
    fn list_query_accepts_uid_and_owner_uid_alias() {
        let a: ListQuery = serde_json::from_str(r#"{"uid":7}"#).unwrap();
        assert_eq!(a.uid, Some(7));
        let b: ListQuery = serde_json::from_str(r#"{"owner_uid":8}"#).unwrap();
        assert_eq!(b.uid, Some(8));
        let c: ListQuery = serde_json::from_str("{}").unwrap();
        assert_eq!(c.uid, None);
        assert_eq!(serde_json::to_value(&c).unwrap(), json!({"uid": null}));
    }

    #[test]
    fn request_dto_defaults_match_legacy_wire_contract() {
        let p: PreviewTreeRequest = serde_json::from_str(r#"{"share_url":"x"}"#).unwrap();
        assert_eq!(p.share_url, "x");
        assert_eq!(p.password, None);
        assert_eq!(p.owner_uid, None);
        assert_eq!(p.depth, 2);

        let v: ValidateExcludeRulesRequest = serde_json::from_str("{}").unwrap();
        assert!(v.exclude_patterns.is_empty());
        assert!(v.exclude_regex_patterns.is_empty());
        assert!(v.test_path.is_none());
        assert_eq!(v, ValidateExcludeRulesRequest::default());

        let c: CronPreviewRequest = serde_json::from_str(r#"{"expr":"* * * * *"}"#).unwrap();
        assert_eq!(c.count, None);

        let cancel: CancelScanRequest = serde_json::from_str("{}").unwrap();
        assert!(cancel.run_id.is_none());

        let run_items: RunItemsQuery =
            serde_json::from_str(r#"{"page":2,"page_size":100}"#).unwrap();
        assert_eq!(run_items.page, Some(2));
        assert_eq!(run_items.page_size, Some(100));
        assert_eq!(run_items.filter(), RunItemFilter::default());

        let runs: RunsQuery = serde_json::from_str("{}").unwrap();
        assert_eq!((runs.page, runs.page_size), (None, None));
    }

    // ------------------------------------------------------------------
    // 响应 DTO 线缆形状与 roundtrip
    // ------------------------------------------------------------------

    #[test]
    fn command_response_dtos_keep_legacy_json_shapes_and_roundtrip() {
        let deleted = DeleteSubscriptionResponse {
            deleted: "s-1".into(),
        };
        assert_eq!(
            serde_json::to_value(&deleted).unwrap(),
            json!({"deleted": "s-1"})
        );
        assert_eq!(
            serde_json::from_value::<DeleteSubscriptionResponse>(
                serde_json::to_value(&deleted).unwrap()
            )
            .unwrap(),
            deleted
        );

        let enabled = SetEnabledResponse { enabled: true };
        assert_eq!(
            serde_json::to_value(&enabled).unwrap(),
            json!({"enabled": true})
        );
        assert_eq!(
            serde_json::to_value(SetEnabledResponse { enabled: false }).unwrap(),
            json!({"enabled": false})
        );

        let resumed = ResumeSubscriptionResponse {
            subscription_id: "s-1".into(),
            resumed: true,
        };
        assert_eq!(
            serde_json::to_value(&resumed).unwrap(),
            json!({"subscription_id": "s-1", "resumed": true})
        );
        assert_eq!(
            serde_json::from_value::<ResumeSubscriptionResponse>(
                serde_json::to_value(&resumed).unwrap()
            )
            .unwrap(),
            resumed
        );

        let cancelled = CancelScanResponse {
            subscription_id: "s-1".into(),
            run_id: "r-1".into(),
            cancelled: true,
        };
        assert_eq!(
            serde_json::to_value(&cancelled).unwrap(),
            json!({"subscription_id": "s-1", "run_id": "r-1", "cancelled": true})
        );
        assert_eq!(
            serde_json::from_value::<CancelScanResponse>(serde_json::to_value(&cancelled).unwrap())
                .unwrap(),
            cancelled
        );
    }

    #[test]
    fn trigger_response_maps_all_three_outcomes() {
        let started = TriggerSubscriptionResponse::from_outcome(
            "s-1".into(),
            TriggerOutcome::Started {
                run_id: "r-1".into(),
            },
        );
        assert_eq!(
            serde_json::to_value(&started).unwrap(),
            json!({
                "subscription_id": "s-1",
                "triggered": true,
                "run_id": "r-1",
                "resumed_existing": false,
                "pending_resume": false
            })
        );

        let woke = TriggerSubscriptionResponse::from_outcome(
            "s-1".into(),
            TriggerOutcome::WokeResuming {
                run_id: "r-2".into(),
            },
        );
        assert_eq!(
            serde_json::to_value(&woke).unwrap(),
            json!({
                "subscription_id": "s-1",
                "triggered": true,
                "run_id": "r-2",
                "resumed_existing": true,
                "pending_resume": false
            })
        );

        let pending =
            TriggerSubscriptionResponse::from_outcome("s-1".into(), TriggerOutcome::PendingResume);
        let value = serde_json::to_value(&pending).unwrap();
        assert_eq!(
            value,
            json!({
                "subscription_id": "s-1",
                "triggered": false,
                "run_id": null,
                "resumed_existing": false,
                "pending_resume": true
            })
        );
        assert!(
            value.as_object().unwrap().contains_key("run_id"),
            "run_id=None 仍须输出 null（旧 json! 行为）"
        );
        let back: TriggerSubscriptionResponse = serde_json::from_value(value).unwrap();
        assert_eq!(back, pending);
    }

    #[test]
    fn tree_and_cron_dtos_omit_optional_fields_and_roundtrip() {
        let leaf = TreeNode {
            path: "/a".into(),
            name: "a".into(),
            is_dir: false,
            size: 5,
            fs_id: 11,
            children: None,
        };
        let leaf_json = serde_json::to_value(&leaf).unwrap();
        assert_eq!(
            leaf_json,
            json!({"path": "/a", "name": "a", "is_dir": false, "size": 5, "fs_id": 11})
        );
        assert!(leaf_json.get("children").is_none());

        let tree = PreviewTreeResponse {
            root: vec![TreeNode {
                path: "/dir".into(),
                name: "dir".into(),
                is_dir: true,
                size: 0,
                fs_id: 12,
                children: Some(vec![leaf]),
            }],
            short_key: "1abc".into(),
            shareid: "42".into(),
        };
        let tree_json = serde_json::to_value(&tree).unwrap();
        assert_eq!(tree_json["root"][0]["children"][0]["name"], "a");
        let tree_back: PreviewTreeResponse = serde_json::from_value(tree_json).unwrap();
        assert_eq!(
            serde_json::to_value(&tree_back).unwrap(),
            serde_json::to_value(&tree).unwrap()
        );

        let invalid = CronPreviewResponse {
            valid: false,
            description: None,
            error: Some("语法错误".into()),
            next_runs: vec![],
            utc_offset_minutes: 480,
        };
        let invalid_json = serde_json::to_value(&invalid).unwrap();
        assert_eq!(
            invalid_json,
            json!({
                "valid": false,
                "error": "语法错误",
                "next_runs": [],
                "utc_offset_minutes": 480
            })
        );
        let invalid_back: CronPreviewResponse = serde_json::from_value(invalid_json).unwrap();
        assert_eq!(invalid_back, invalid);

        let valid = CronPreviewResponse {
            valid: true,
            description: Some("每 10 分钟".into()),
            error: None,
            next_runs: vec!["2026-10-17 13:50".into()],
            utc_offset_minutes: -300,
        };
        let valid_json = serde_json::to_value(&valid).unwrap();
        assert!(valid_json.get("error").is_none());
        assert_eq!(valid_json["description"], "每 10 分钟");
        let valid_back: CronPreviewResponse = serde_json::from_value(valid_json).unwrap();
        assert_eq!(valid_back, valid);
    }

    #[test]
    fn exclude_rule_dtos_keep_legacy_json_shapes_and_roundtrip() {
        let caps = exclude_rule_capabilities().unwrap();
        let caps_json = serde_json::to_value(&caps).unwrap();
        assert_eq!(
            caps_json,
            json!({
                "supports_regex": true,
                "regex_limits": {
                    "max_rules": 64,
                    "max_rule_bytes": 1024,
                    "max_total_bytes": 32768,
                    "max_test_path_bytes": 4096
                }
            })
        );
        let caps_back: ExcludeRuleCapabilities = serde_json::from_value(caps_json).unwrap();
        assert_eq!(caps_back, caps);

        let list_err = RuleValidationError {
            kind: "rules".into(),
            index: None,
            message: "规则过多".into(),
        };
        let list_err_json = serde_json::to_value(&list_err).unwrap();
        assert_eq!(
            list_err_json,
            json!({"kind": "rules", "message": "规则过多"})
        );
        assert!(list_err_json.get("index").is_none());
        assert_eq!(
            serde_json::from_value::<RuleValidationError>(list_err_json).unwrap(),
            list_err
        );

        let regex_err = RuleValidationError {
            kind: "regex".into(),
            index: Some(1),
            message: "非法".into(),
        };
        assert_eq!(
            serde_json::to_value(&regex_err).unwrap(),
            json!({"kind": "regex", "index": 1, "message": "非法"})
        );

        let ok_without_path = ValidateExcludeRulesResponse {
            valid: true,
            errors: vec![],
            excluded: None,
        };
        let ok_json = serde_json::to_value(&ok_without_path).unwrap();
        assert_eq!(ok_json, json!({"valid": true, "errors": []}));
        assert!(ok_json.get("excluded").is_none());
        assert_eq!(
            serde_json::from_value::<ValidateExcludeRulesResponse>(ok_json).unwrap(),
            ok_without_path
        );

        let matched = ValidateExcludeRulesResponse {
            valid: true,
            errors: vec![],
            excluded: Some(true),
        };
        assert_eq!(
            serde_json::to_value(&matched).unwrap(),
            json!({"valid": true, "errors": [], "excluded": true})
        );
        assert_eq!(
            serde_json::from_value::<ValidateExcludeRulesResponse>(
                serde_json::to_value(&matched).unwrap()
            )
            .unwrap(),
            matched
        );
    }

    #[test]
    fn run_detail_and_page_dtos_flatten_run_and_roundtrip() {
        let run = RunRecord {
            id: "r-1".into(),
            started_at: 100,
            finished_at: None,
            status: "running".into(),
            total_count: 2,
            added_count: 1,
            modified_count: 0,
            removed_count: 0,
            unchanged_count: 1,
            failed_count: 0,
            skipped_count: 0,
            overwritten_count: 0,
            error: None,
            phase: Some("scanning".into()),
            excluded_count: 0,
            excluded_truncated: false,
        };
        let item = RunItemRecord {
            id: 7,
            path: "/a.txt".into(),
            action: "added".into(),
            target: "netdisk".into(),
            transfer_task_id: None,
            download_task_id: None,
            status: "completed".into(),
            versioned_old_path: None,
            error: None,
            reason: None,
        };
        let mut facets = RunItemFacets::default();
        facets.status_counts.insert("completed".into(), 1);

        let detail = RunDetailDto {
            run: run.clone(),
            items: vec![item.clone()],
            item_total_count: 1,
            item_page: 1,
            item_page_size: 100,
            item_facets: facets.clone(),
        };
        let detail_json = serde_json::to_value(&detail).unwrap();
        assert_eq!(detail_json["id"], "r-1");
        assert_eq!(detail_json["status"], "running");
        assert_eq!(detail_json["items"][0]["id"], 7);
        assert_eq!(detail_json["item_total_count"], 1);
        assert_eq!(detail_json["item_page"], 1);
        assert_eq!(detail_json["item_page_size"], 100);
        assert_eq!(detail_json["item_facets"]["status_counts"]["completed"], 1);
        let detail_back: RunDetailDto = serde_json::from_value(detail_json).unwrap();
        assert_eq!(
            serde_json::to_value(&detail_back).unwrap(),
            serde_json::to_value(&detail).unwrap()
        );

        let page = RunItemsPageDto {
            items: vec![item],
            total: 1,
            page: 1,
            page_size: 100,
            facets,
        };
        let page_json = serde_json::to_value(&page).unwrap();
        assert_eq!(
            page_json,
            json!({
                "items": [{
                    "id": 7,
                    "path": "/a.txt",
                    "action": "added",
                    "target": "netdisk",
                    "transfer_task_id": null,
                    "download_task_id": null,
                    "status": "completed",
                    "versioned_old_path": null,
                    "error": null,
                    "reason": null
                }],
                "total": 1,
                "page": 1,
                "page_size": 100,
                "facets": {"status_counts": {"completed": 1}, "action_counts": {}}
            })
        );
        let page_back: RunItemsPageDto = serde_json::from_value(page_json).unwrap();
        assert_eq!(
            serde_json::to_value(&page_back).unwrap(),
            serde_json::to_value(&page).unwrap()
        );
    }
}
