//! 多账号配额预算与账号自定义配置域 Core 用例。
//!
//! 由 `server/handlers/budget.rs` 的业务编排迁入；handler 只保留 Axum 提取与旧响应映射。
//! 约定：
//! - DTO 可 Serialize/Deserialize，字段名与现有 HTTP 线缆兼容；
//! - 统一返回 `CoreResult<T>`；
//! - 在本文件内用 `impl Core { ... }` 暴露用例方法（内部通过 `self.state()` 访问引擎）。
//!
//! 用例清单：
//! - `get_budget`：`GET /api/v1/budget`
//! - `update_multi_account_budget`：`PUT /api/v1/config/multi_account_budget`
//! - `update_vip_recommended`：`PUT /api/v1/config/vip_recommended`
//! - `update_account_custom_config`：`PUT /api/v1/accounts/:uid/custom_config`
//! - `broadcast_budget_recomputed` / `broadcast_usage_snapshot`：预算 WebSocket 推送
//!
//! 错误类别与旧 HTTP 形状的对应关系（由 HTTP 适配器映射）：
//! - 参数/业务校验失败 → `InvalidArgument`（旧 `ApiError::BadRequest`，HTTP 400）；
//! - 账号不存在（或持久化时竞态消失） → `NotFound`（旧 `ApiError::NotFound`，HTTP 404）；
//! - 持久化失败（`app.toml` / `accounts.json`） → `Internal`（旧 `ApiError::Internal`，
//!   HTTP 500，`details` 为原始错误文案）；
//! - 只读保护模式下的写用例 → `ReadonlyMode`（旧响应 503 `readonly_mode`）。

use crate::auth::types::{AccountConfig, Uid};
use crate::config::{
    MultiAccountBudgetConfig, MultiAccountVipRecommendedConfig, APP_CONFIG_PATH,
};
use crate::core::{Core, CoreError, CoreResult};
use crate::downloader::budget_scheduler::{
    BudgetSnapshot, RequestedSource, VipRecommendedTable, VipType as BsVipType, WeightTable,
};
use crate::server::events::{BudgetEvent, UsageSnapshotEntry, WsAccountBudget};
use crate::server::websocket::WsServerMessage;
use crate::server::AppState;
use serde::{Deserialize, Serialize};
use std::sync::atomic::Ordering;
use tracing::{info, warn};

// ============================================================================
// 序列化 DTO（snapshot → JSON）
// ============================================================================

/// `BudgetSnapshot` 的 wire 镜像（`GET /api/v1/budget` 响应 `data`，以及
/// `update_*` 响应的 `data`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct BudgetSnapshotDto {
    pub machine_budget_download: usize,
    pub machine_budget_upload: usize,
    pub per_account: Vec<WsAccountBudget>,
}

impl From<BudgetSnapshot> for BudgetSnapshotDto {
    fn from(s: BudgetSnapshot) -> Self {
        Self {
            machine_budget_download: s.machine_budget_download,
            machine_budget_upload: s.machine_budget_upload,
            per_account: s
                .per_account
                .into_iter()
                .map(|e| WsAccountBudget {
                    uid: e.uid.raw(),
                    vip_cap_download: e.vip_cap_download,
                    base_download: e.base_download,
                    used_download: e.used_download,
                    vip_cap_upload: e.vip_cap_upload,
                    base_upload: e.base_upload,
                    used_upload: e.used_upload,
                })
                .collect(),
        }
    }
}

/// `PUT /api/v1/accounts/:uid/custom_config` 的部分更新请求。
///
/// 与 `AccountConfig` 区别：所有字段均为 `Option<...>`，前端可以仅传需要修改的
/// 字段，未传字段保留旧值（merge 语义而非整体替换）。
#[derive(Debug, Default, Clone, Serialize, Deserialize)]
pub struct AccountConfigPartial {
    pub auto_apply_recommended: Option<bool>,
    pub download: Option<AccountDownloadConfigPartial>,
    pub upload: Option<AccountUploadConfigPartial>,
}

/// 单账号下载配置的部分更新字段。
#[derive(Debug, Default, Clone, Serialize, Deserialize)]
pub struct AccountDownloadConfigPartial {
    pub max_global_threads: Option<usize>,
    pub chunk_size_mb: Option<u64>,
    pub max_concurrent_tasks: Option<usize>,
    pub max_retries: Option<u32>,
}

/// 单账号上传配置的部分更新字段。
#[derive(Debug, Default, Clone, Serialize, Deserialize)]
pub struct AccountUploadConfigPartial {
    pub max_global_threads: Option<usize>,
    pub chunk_size_mb: Option<u64>,
    pub max_concurrent_tasks: Option<usize>,
    pub max_retries: Option<u32>,
    pub skip_hidden_files: Option<bool>,
}

// ============================================================================
// 错误映射 / 只读守卫
// ============================================================================

/// 只读保护：FFI 不经过 HTTP 只读中间件，写用例在这里统一兜底。
fn ensure_budget_writable(state: &AppState) -> CoreResult<()> {
    if state.readonly_mode.load(Ordering::SeqCst) {
        return Err(CoreError::readonly_mode());
    }
    Ok(())
}

/// 持久化失败映射：HTTP 适配器经 `ApiError::from(CoreError)` 的 Internal 分支
/// 取 `details` 作为旧响应的 `details`，因此这里保留 `anyhow::Error::to_string()`
/// 的原始文案（与旧 `map_err(ApiError::Internal)` 完全一致）。
fn save_error(err: anyhow::Error) -> CoreError {
    let message = err.to_string();
    CoreError::internal_with_details(message.clone(), message)
}

// ============================================================================
// 纯逻辑 helpers（便于单测）
// ============================================================================

fn validate_resolved_machine_budget(m_dl: usize, m_up: usize) -> CoreResult<()> {
    if m_dl == 0 || m_up == 0 {
        return Err(CoreError::invalid_argument("机器总上限必须 > 0"));
    }
    Ok(())
}

/// 校验机器预算配置并返回 `(解析后的下载上限, 解析后的上传上限, 权重表)`。
///
/// 校验顺序保持旧实现：先权重（任一为 0 → `"权重必须 > 0"`），再解析并校验
/// 机器总上限（`"机器总上限必须 > 0"`）。
fn validate_multi_account_budget(
    body: &MultiAccountBudgetConfig,
) -> CoreResult<(usize, usize, WeightTable)> {
    if body.weight_normal == 0 || body.weight_vip == 0 || body.weight_svip == 0 {
        return Err(CoreError::invalid_argument("权重必须 > 0"));
    }
    let m_dl = body.download_machine_budget.resolve();
    let m_up = body.upload_machine_budget.resolve();
    validate_resolved_machine_budget(m_dl, m_up)?;
    Ok((
        m_dl,
        m_up,
        WeightTable {
            normal: body.weight_normal,
            vip: body.weight_vip,
            svip: body.weight_svip,
        },
    ))
}

/// 校验 VIP 推荐表三档（普通/VIP/SVIP）的 `threads` / `chunk_size_mb` /
/// `max_concurrent_tasks` 均非 0。文案：`VIP 推荐表 {name} 项含 0 值`。
fn validate_vip_recommended(body: &MultiAccountVipRecommendedConfig) -> CoreResult<()> {
    for (name, entry) in [
        ("normal", &body.normal),
        ("vip", &body.vip),
        ("svip", &body.svip),
    ] {
        if entry.threads == 0 || entry.chunk_size_mb == 0 || entry.max_concurrent_tasks == 0 {
            return Err(CoreError::invalid_argument(format!(
                "VIP 推荐表 {name} 项含 0 值"
            )));
        }
    }
    Ok(())
}

/// 从 VIP 推荐配置构造调度器使用的档位表（仅 `threads` 进入预算重算）。
fn vip_recommended_table(body: &MultiAccountVipRecommendedConfig) -> VipRecommendedTable {
    VipRecommendedTable {
        normal_threads: body.normal.threads,
        vip_threads: body.vip.threads,
        svip_threads: body.svip.threads,
    }
}

/// 按账号 VIP 等级取推荐表对应档位的 `(threads, max_concurrent_tasks)`。
fn recommended_values_for_vip(
    body: &MultiAccountVipRecommendedConfig,
    vip: BsVipType,
) -> (usize, usize) {
    match vip {
        BsVipType::Normal => (body.normal.threads, body.normal.max_concurrent_tasks),
        BsVipType::Vip => (body.vip.threads, body.vip.max_concurrent_tasks),
        BsVipType::Svip => (body.svip.threads, body.svip.max_concurrent_tasks),
    }
}

/// 把部分更新字段合并进旧 `AccountConfig`（非 `None` 字段逐项覆写，含子结构子字段）。
fn merge_account_config(old: &AccountConfig, partial: &AccountConfigPartial) -> AccountConfig {
    let mut merged = old.clone();
    if let Some(v) = partial.auto_apply_recommended {
        merged.auto_apply_recommended = v;
    }
    if let Some(dl) = &partial.download {
        if let Some(v) = dl.max_global_threads {
            merged.download.max_global_threads = v;
        }
        if let Some(v) = dl.chunk_size_mb {
            merged.download.chunk_size_mb = v;
        }
        if let Some(v) = dl.max_concurrent_tasks {
            merged.download.max_concurrent_tasks = v;
        }
        if let Some(v) = dl.max_retries {
            merged.download.max_retries = v;
        }
    }
    if let Some(up) = &partial.upload {
        if let Some(v) = up.max_global_threads {
            merged.upload.max_global_threads = v;
        }
        if let Some(v) = up.chunk_size_mb {
            merged.upload.chunk_size_mb = v;
        }
        if let Some(v) = up.max_concurrent_tasks {
            merged.upload.max_concurrent_tasks = v;
        }
        if let Some(v) = up.max_retries {
            merged.upload.max_retries = v;
        }
        if let Some(v) = up.skip_hidden_files {
            merged.upload.skip_hidden_files = v;
        }
    }
    merged
}

fn validate_positive_usize(v: usize, field: &str) -> CoreResult<()> {
    if v == 0 {
        return Err(CoreError::invalid_argument(format!(
            "配置字段 {} 不能为 0（会导致调度阀门关闭）",
            field
        )));
    }
    Ok(())
}

fn validate_positive_u64(v: u64, field: &str) -> CoreResult<()> {
    if v == 0 {
        return Err(CoreError::invalid_argument(format!(
            "配置字段 {} 不能为 0（会导致调度阀门关闭）",
            field
        )));
    }
    Ok(())
}

/// 服务端硬校验 — 拒绝 0 值（避免 `Semaphore` 容量被设为 0 导致账号停摆）。
///
/// 校验顺序与旧实现一致：下载线程/分片/并发 → 上传线程/分片/并发。
/// `max_retries` 允许为 0（"不重试"是合法语义；不影响调度阀门）。
fn validate_account_config(cfg: &AccountConfig) -> CoreResult<()> {
    validate_positive_usize(
        cfg.download.max_global_threads,
        "download.max_global_threads",
    )?;
    validate_positive_u64(cfg.download.chunk_size_mb, "download.chunk_size_mb")?;
    validate_positive_usize(
        cfg.download.max_concurrent_tasks,
        "download.max_concurrent_tasks",
    )?;
    validate_positive_usize(cfg.upload.max_global_threads, "upload.max_global_threads")?;
    validate_positive_u64(cfg.upload.chunk_size_mb, "upload.chunk_size_mb")?;
    validate_positive_usize(
        cfg.upload.max_concurrent_tasks,
        "upload.max_concurrent_tasks",
    )?;
    Ok(())
}

/// 旧配置与新配置之间的差异标记（仅用于条件触发本地 manager 热更新与预算重算）。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
struct AccountConfigChanges {
    auto_changed: bool,
    dl_threads_changed: bool,
    up_threads_changed: bool,
    dl_concurrent_changed: bool,
    up_concurrent_changed: bool,
    up_retries_changed: bool,
}

impl AccountConfigChanges {
    fn between(old: &AccountConfig, new: &AccountConfig) -> Self {
        Self {
            auto_changed: old.auto_apply_recommended != new.auto_apply_recommended,
            dl_threads_changed: old.download.max_global_threads
                != new.download.max_global_threads,
            up_threads_changed: old.upload.max_global_threads != new.upload.max_global_threads,
            dl_concurrent_changed: old.download.max_concurrent_tasks
                != new.download.max_concurrent_tasks,
            up_concurrent_changed: old.upload.max_concurrent_tasks
                != new.upload.max_concurrent_tasks,
            up_retries_changed: old.upload.max_retries != new.upload.max_retries,
        }
    }

    /// `auto_apply_recommended` 切换时 effective threads 会从自定义值变成 VIP 推荐值
    /// （或反之），即使 `max_global_threads` 字段未变也必须刷新本地线程闸门。
    fn dl_effective_threads_changed(&self) -> bool {
        self.auto_changed || self.dl_threads_changed
    }

    fn up_effective_threads_changed(&self) -> bool {
        self.auto_changed || self.up_threads_changed
    }

    /// `max_concurrent_tasks` 在 auto 模式下跟随 VIP 推荐表 → auto 切换或自定义并发数
    /// 变化都需要触发本地热更新。
    fn dl_effective_concurrent_changed(&self) -> bool {
        self.auto_changed || self.dl_concurrent_changed
    }

    fn up_effective_concurrent_changed(&self) -> bool {
        self.auto_changed || self.up_concurrent_changed
    }

    /// 仅当线程预算相关字段（`auto_apply_recommended` / `*.max_global_threads`）
    /// 变化时才需要 `BudgetScheduler::update_account_request` + 广播。
    fn needs_budget_recompute(&self) -> bool {
        self.auto_changed || self.dl_threads_changed || self.up_threads_changed
    }
}

/// 找不到最新 `UserAuth` 时的兜底 effective 配置（与旧实现一致，取合并后的账号配置）。
fn merged_effective_config(merged: &AccountConfig) -> (usize, usize, u32, usize, usize, u32) {
    (
        merged.download.max_global_threads,
        merged.download.max_concurrent_tasks,
        merged.download.max_retries,
        merged.upload.max_global_threads,
        merged.upload.max_concurrent_tasks,
        merged.upload.max_retries,
    )
}

/// 仅保留 `used_download` / `used_upload` 的轻量用量快照条目。
fn usage_snapshot_entries(snapshot: &BudgetSnapshot) -> Vec<UsageSnapshotEntry> {
    snapshot
        .per_account
        .iter()
        .map(|e| UsageSnapshotEntry {
            uid: e.uid.raw(),
            used_download: e.used_download,
            used_upload: e.used_upload,
        })
        .collect()
}

// ============================================================================
// 公开工具：推送 BudgetRecomputed / UsageSnapshot
// ============================================================================

/// 从调度器拉一次快照并广播 `BudgetRecomputed`。
///
/// 任何修改了 base/vip_cap/M 的写接口都应该在调度器联动后调用本函数。
///
/// 持 `recompute_lock` 读取（避免读到 mutator 中间态）。
pub async fn broadcast_budget_recomputed(app_state: &AppState) {
    let snapshot = app_state.budget_scheduler.snapshot().await;
    let dto: BudgetSnapshotDto = snapshot.into();
    let event = BudgetEvent::BudgetRecomputed {
        machine_budget_download: dto.machine_budget_download,
        machine_budget_upload: dto.machine_budget_upload,
        per_account: dto.per_account,
    };
    app_state
        .ws_manager
        .broadcast(WsServerMessage::budget(event));
}

/// 仅推送 `used` 增量（高频，1s tick 用）。
///
/// 当前实现在写接口后不会触发，预留给后台 ticker。
#[allow(dead_code)]
pub async fn broadcast_usage_snapshot(app_state: &AppState) {
    let snapshot = app_state.budget_scheduler.snapshot().await;
    let per_account = usage_snapshot_entries(&snapshot);
    let event = BudgetEvent::UsageSnapshot { per_account };
    app_state
        .ws_manager
        .broadcast(WsServerMessage::budget(event));
}

// ============================================================================
// GET /api/v1/budget
// ============================================================================

/// 获取当前全量配额快照。
pub async fn get_budget(state: &AppState) -> CoreResult<BudgetSnapshotDto> {
    let snapshot = state.budget_scheduler.snapshot().await;
    Ok(snapshot.into())
}

// ============================================================================
// PUT /api/v1/config/multi_account_budget
// ============================================================================

/// 更新机器总上限 + VIP 权重。
///
/// 写入 `config/app.toml.[multi_account_budget]`，再调用
/// `BudgetScheduler::update_budget_config`（单次原子事务），最后广播
/// `BudgetRecomputed` 并返回新快照。
pub async fn update_multi_account_budget(
    state: &AppState,
    body: MultiAccountBudgetConfig,
) -> CoreResult<BudgetSnapshotDto> {
    ensure_budget_writable(state)?;
    let (m_dl, m_up, weights) = validate_multi_account_budget(&body)?;

    // 1) 落盘 + 内存 config 更新
    {
        let mut config = state.config.write().await;
        config.multi_account_budget = body.clone();
        config
            .save_to_file(APP_CONFIG_PATH)
            .await
            .map_err(save_error)?;
    }

    // 2) BudgetScheduler 热更新（合并到一次原子事务）
    //
    // 之前 update_machine_budget + update_weights 是两次独立 recompute 事务，
    // 中间窗口外部可观察到"新 M + 旧 weights"。`update_budget_config` 把两步
    // 在同一 `recompute_lock` 内完成，外部读快照不再有不一致瞬间。
    state
        .budget_scheduler
        .update_budget_config(Some(m_dl), Some(m_up), Some(weights.clone()), Some(weights))
        .await;
    info!(
        "更新 multi_account_budget: M_dl={}, M_up={}, weights={}/{}/{}",
        m_dl, m_up, body.weight_normal, body.weight_vip, body.weight_svip
    );

    // 3) 推送 BudgetRecomputed
    broadcast_budget_recomputed(state).await;

    // 4) 返回新快照
    let snapshot = state.budget_scheduler.snapshot().await;
    Ok(snapshot.into())
}

// ============================================================================
// PUT /api/v1/config/vip_recommended
// ============================================================================

/// 更新 VIP 推荐配置表（普通/VIP/SVIP 三档）。
///
/// 落盘 → `BudgetScheduler::update_recommended`（下载 + 上传共用同一档表）→
/// 对所有 `auto_apply_recommended=true` 的账号按 VIP 等级热更新 per-uid
/// manager 的本地线程/并发闸门 → 广播 `BudgetRecomputed` → 返回新快照。
pub async fn update_vip_recommended(
    state: &AppState,
    body: MultiAccountVipRecommendedConfig,
) -> CoreResult<BudgetSnapshotDto> {
    ensure_budget_writable(state)?;
    validate_vip_recommended(&body)?;

    // 1) 落盘 + 内存 config 更新
    {
        let mut config = state.config.write().await;
        config.multi_account_vip_recommended = body.clone();
        config
            .save_to_file(APP_CONFIG_PATH)
            .await
            .map_err(save_error)?;
    }

    // 2) BudgetScheduler 热更新（下载 + 上传共用同一档表）
    let table = vip_recommended_table(&body);
    state
        .budget_scheduler
        .update_recommended(Some(table.clone()), Some(table))
        .await;
    info!(
        "更新 vip_recommended: threads={}/{}/{}",
        body.normal.threads, body.vip.threads, body.svip.threads
    );

    // 2.5) 遍历所有 auto_apply_recommended=true 的账号，按其 vip 等级算出新的
    // effective threads / max_concurrent_tasks，调对应 per-uid manager 的
    // update_max_threads / update_max_concurrent_tasks 同步本地闸门。
    //
    // 之前只调 BudgetScheduler.update_recommended → 预算 base/vip_cap 重算了，
    // 但下载/上传 scheduler 自己的本地 max_global_threads 闸门还是旧值 → 预算
    // 面板上看到新 vip_cap，运行中的分片仍卡在旧本地闸门，必须重启或其它配置
    // 更新才生效。
    {
        let auto_users: Vec<(Uid, BsVipType)> = {
            let am = state.account_manager.lock().await;
            am.list_users()
                .iter()
                .filter(|u| u.custom_config.auto_apply_recommended)
                .map(|u| (Uid::new(u.uid), BsVipType::from_raw(u.vip_type)))
                .collect()
        };
        for (uid, vip) in auto_users {
            let (new_threads, new_max_concurrent) = recommended_values_for_vip(&body, vip);
            if let Some(dm) = state.download_manager_for(uid) {
                dm.update_max_threads(new_threads);
                dm.update_max_concurrent_tasks(new_max_concurrent).await;
                info!(
                    "✓ vip_recommended 热更新: DownloadManager uid={} max_global_threads={} max_concurrent_tasks={}",
                    uid.raw(),
                    new_threads,
                    new_max_concurrent
                );
            }
            if let Some(um) = state.upload_manager_for(uid) {
                um.update_max_threads(new_threads);
                um.update_max_concurrent_tasks(new_max_concurrent).await;
                info!(
                    "✓ vip_recommended 热更新: UploadManager uid={} max_global_threads={} max_concurrent_tasks={}",
                    uid.raw(),
                    new_threads,
                    new_max_concurrent
                );
            }
        }
    }

    // 3) 推送 + 返回
    broadcast_budget_recomputed(state).await;
    let snapshot = state.budget_scheduler.snapshot().await;
    Ok(snapshot.into())
}

// ============================================================================
// PUT /api/v1/accounts/:uid/custom_config
// ============================================================================

/// 更新单账号 `custom_config`（部分字段 merge 语义）。
///
/// 流程：
/// 1. 读取旧 `AccountConfig`（找不到账号 → 404），与请求体（部分字段）merge
/// 2. 服务端硬校验拒绝 0 值（`max_retries` 除外）
/// 3. `AccountManager::update_user_custom_config` 持久化到 `accounts.json`
/// 4. **per-uid manager 热更新**：
///    - `DownloadManager::update_max_concurrent_tasks` / `update_max_threads`
///    - `UploadManager::update_max_concurrent_tasks` / `update_max_threads` /
///      `update_max_retries`
///    （否则用户改了"最大任务数/重试次数"持久化但运行 manager 仍按旧值调度）
/// 5. 仅当线程预算相关字段（`auto_apply_recommended` / `*.max_global_threads`）
///    变化时调用 `BudgetScheduler::update_account_request` + 广播 `BudgetRecomputed`；
///    纯本地配置变化不进配额重算
pub async fn update_account_custom_config(
    state: &AppState,
    uid_raw: u64,
    body: AccountConfigPartial,
) -> CoreResult<BudgetSnapshotDto> {
    ensure_budget_writable(state)?;
    let uid = Uid::new(uid_raw);

    // 1) 读取旧配置（找不到账号 → 404）
    let old_cfg: AccountConfig = {
        let mgr = state.account_manager.lock().await;
        mgr.get_user(uid)
            .ok_or_else(|| CoreError::not_found(format!("账号不存在: uid={uid_raw}")))?
            .custom_config
            .clone()
    };

    // 2) merge：用 body 中非 None 的字段覆写 old_cfg
    let merged = merge_account_config(&old_cfg, &body);

    // 2.5) 服务端硬校验 — 拒绝 0 值
    //
    // 没有这个校验时，0 值会从 partial DTO 直接 merge → 持久化 → 热更新到本地
    // manager。`TaskSlotPool::resize(0)` / `update_max_threads(0)` 都不兜底，
    // `Semaphore` 容量被设为 0 后所有分片 acquire 永远阻塞 → 该账号下载/上传
    // 完全停摆。前端 `:min="1"` 不能作为安全边界。
    validate_account_config(&merged)?;

    // 3) 判定哪些字段实际发生变化（用于条件触发预算重算与本地 manager 热更新）
    let changes = AccountConfigChanges::between(&old_cfg, &merged);

    // 4) 持久化
    let updated = {
        let mut mgr = state.account_manager.lock().await;
        mgr.update_user_custom_config(uid, merged.clone())
            .await
            .map_err(save_error)?
    };
    if !updated {
        // 与 step 1 的检查竞态时（极小概率）也按 NotFound 返回
        return Err(CoreError::not_found(format!(
            "账号不存在: uid={uid_raw}"
        )));
    }

    // 5) per-uid manager 热更新
    //    线程槽位 `max_global_threads` 由 `BudgetScheduler::recompute_budget` 统筹计算
    //    全局水位线，但下载/上传 scheduler 自己还有本地 `max_global_threads` 闸门
    //    （`backend/src/downloader/scheduler.rs:542-546` / `backend/src/uploader/scheduler.rs:513-517`），
    //    必须同步调 `update_max_threads` 让本地闸门也跟随，否则预算给了 permit
    //    但本地 sem 还卡在旧值 → 调度不出去。
    //
    //    任务槽位 `max_concurrent_tasks` 与 `max_retries` 是本地 manager UX 字段，
    //    不进 BudgetScheduler。
    let dl_effective_threads_changed = changes.dl_effective_threads_changed();
    let up_effective_threads_changed = changes.up_effective_threads_changed();
    let dl_effective_concurrent_changed = changes.dl_effective_concurrent_changed();
    let up_effective_concurrent_changed = changes.up_effective_concurrent_changed();
    if dl_effective_concurrent_changed || dl_effective_threads_changed {
        if let Some(dm) = state.download_manager_for(uid) {
            // 取该账号 effective 配置（threads + concurrent，auto 模式 → VIP 推荐表）
            let user_for_uid: Option<crate::auth::UserAuth> = {
                let am = state.account_manager.lock().await;
                am.get_user(uid).cloned()
            };
            let cfg_guard = state.config.read().await;
            let (eff_dl_threads, eff_dl_concurrent, _, _, _, _) =
                if let Some(ref user) = user_for_uid {
                    crate::server::state::resolve_effective_account_config(user, &cfg_guard)
                } else {
                    merged_effective_config(&merged)
                };
            drop(cfg_guard);
            if dl_effective_threads_changed {
                dm.update_max_threads(eff_dl_threads);
                info!(
                    "✓ DownloadManager uid={} 本地线程闸门热更新: max_global_threads={} (auto={})",
                    uid.raw(),
                    eff_dl_threads,
                    merged.auto_apply_recommended
                );
            }
            if dl_effective_concurrent_changed {
                dm.update_max_concurrent_tasks(eff_dl_concurrent).await;
                info!(
                    "✓ DownloadManager uid={} 本地配置热更新: max_concurrent_tasks={} (auto={})",
                    uid.raw(),
                    eff_dl_concurrent,
                    merged.auto_apply_recommended
                );
            }
        }
    }
    if up_effective_concurrent_changed
        || changes.up_retries_changed
        || up_effective_threads_changed
    {
        if let Some(um) = state.upload_manager_for(uid) {
            let user_for_uid: Option<crate::auth::UserAuth> = {
                let am = state.account_manager.lock().await;
                am.get_user(uid).cloned()
            };
            let cfg_guard = state.config.read().await;
            let (_, _, _, eff_up_threads, eff_up_concurrent, _) =
                if let Some(ref user) = user_for_uid {
                    crate::server::state::resolve_effective_account_config(user, &cfg_guard)
                } else {
                    merged_effective_config(&merged)
                };
            drop(cfg_guard);
            if up_effective_threads_changed {
                um.update_max_threads(eff_up_threads);
                info!(
                    "✓ UploadManager uid={} 本地线程闸门热更新: max_global_threads={} (auto={})",
                    uid.raw(),
                    eff_up_threads,
                    merged.auto_apply_recommended
                );
            }
            if up_effective_concurrent_changed {
                um.update_max_concurrent_tasks(eff_up_concurrent).await;
            }
            if changes.up_retries_changed {
                um.update_max_retries(merged.upload.max_retries);
            }
            info!(
                "✓ UploadManager uid={} 本地配置热更新: max_concurrent_tasks={}, max_retries={}",
                uid.raw(),
                eff_up_concurrent,
                merged.upload.max_retries
            );
        }
    }

    // 6) BudgetScheduler 联动（仅当线程预算相关字段变化时）
    let needs_budget_recompute = changes.needs_budget_recompute();
    if needs_budget_recompute {
        let dl_req = if merged.auto_apply_recommended {
            RequestedSource::Auto
        } else {
            RequestedSource::User(merged.download.max_global_threads)
        };
        let up_req = if merged.auto_apply_recommended {
            RequestedSource::Auto
        } else {
            RequestedSource::User(merged.upload.max_global_threads)
        };
        let ok = state
            .budget_scheduler
            .update_account_request(uid, Some(dl_req), Some(up_req))
            .await;
        if !ok {
            warn!(
                "BudgetScheduler 未注册 uid={}（可能尚未登录到调度器），将仅做持久化",
                uid_raw
            );
        }
        broadcast_budget_recomputed(state).await;
    }

    info!(
        "更新账号 custom_config: uid={}, auto={}, dl_threads={}, up_threads={}, dl_concurrent={}, up_concurrent={}, up_retries={}, budget_recompute={}",
        uid_raw,
        merged.auto_apply_recommended,
        merged.download.max_global_threads,
        merged.upload.max_global_threads,
        merged.download.max_concurrent_tasks,
        merged.upload.max_concurrent_tasks,
        merged.upload.max_retries,
        needs_budget_recompute,
    );

    let snapshot = state.budget_scheduler.snapshot().await;
    Ok(snapshot.into())
}

// ============================================================================
// Core 门面（FFI / 后续宿主直接调用；均带 `ensure_running` 守卫）
// ============================================================================

impl Core {
    /// `GET /api/v1/budget`
    pub async fn get_budget(&self) -> CoreResult<BudgetSnapshotDto> {
        self.ensure_running()?;
        get_budget(self.state()).await
    }

    /// `PUT /api/v1/config/multi_account_budget`
    pub async fn update_multi_account_budget(
        &self,
        body: MultiAccountBudgetConfig,
    ) -> CoreResult<BudgetSnapshotDto> {
        self.ensure_running()?;
        update_multi_account_budget(self.state(), body).await
    }

    /// `PUT /api/v1/config/vip_recommended`
    pub async fn update_vip_recommended(
        &self,
        body: MultiAccountVipRecommendedConfig,
    ) -> CoreResult<BudgetSnapshotDto> {
        self.ensure_running()?;
        update_vip_recommended(self.state(), body).await
    }

    /// `PUT /api/v1/accounts/:uid/custom_config`
    pub async fn update_account_custom_config(
        &self,
        uid: u64,
        body: AccountConfigPartial,
    ) -> CoreResult<BudgetSnapshotDto> {
        self.ensure_running()?;
        update_account_custom_config(self.state(), uid, body).await
    }
}

// ============================================================================
// 单测（纯逻辑 / DTO / 错误映射）
// ============================================================================

#[cfg(test)]
mod tests {
    use super::*;
    use crate::auth::types::{AccountDownloadConfig, AccountUploadConfig};
    use crate::config::VipRecommendedEntry;
    use crate::downloader::budget_scheduler::AccountBudgetSnapshot;
    use crate::server::events::BudgetEvent;
    use serde_json::json;

    fn sample_snapshot() -> BudgetSnapshot {
        BudgetSnapshot {
            machine_budget_download: 64,
            machine_budget_upload: 32,
            per_account: vec![
                AccountBudgetSnapshot {
                    uid: Uid::new(1001),
                    vip_cap_download: 10,
                    base_download: 13,
                    used_download: 4,
                    vip_cap_upload: 5,
                    base_upload: 6,
                    used_upload: 1,
                },
                AccountBudgetSnapshot {
                    uid: Uid::new(1002),
                    vip_cap_download: 2,
                    base_download: 2,
                    used_download: 0,
                    vip_cap_upload: 2,
                    base_upload: 2,
                    used_upload: 0,
                },
            ],
        }
    }

    fn sample_account_config() -> AccountConfig {
        AccountConfig {
            auto_apply_recommended: false,
            download: AccountDownloadConfig {
                max_global_threads: 5,
                chunk_size_mb: 8,
                max_concurrent_tasks: 3,
                max_retries: 2,
            },
            upload: AccountUploadConfig {
                max_global_threads: 4,
                chunk_size_mb: 16,
                max_concurrent_tasks: 2,
                max_retries: 3,
                skip_hidden_files: false,
            },
        }
    }

    fn sample_vip_recommended() -> MultiAccountVipRecommendedConfig {
        MultiAccountVipRecommendedConfig {
            normal: VipRecommendedEntry {
                threads: 2,
                chunk_size_mb: 4,
                max_concurrent_tasks: 1,
            },
            vip: VipRecommendedEntry {
                threads: 10,
                chunk_size_mb: 8,
                max_concurrent_tasks: 3,
            },
            svip: VipRecommendedEntry {
                threads: 15,
                chunk_size_mb: 16,
                max_concurrent_tasks: 5,
            },
        }
    }

    // ------------------------------------------------------------------
    // DTO 线缆兼容
    // ------------------------------------------------------------------

    #[test]
    fn budget_snapshot_dto_maps_all_fields_and_roundtrips() {
        let dto: BudgetSnapshotDto = sample_snapshot().into();
        let value = serde_json::to_value(&dto).unwrap();
        assert_eq!(
            value,
            json!({
                "machine_budget_download": 64,
                "machine_budget_upload": 32,
                "per_account": [
                    {
                        "uid": 1001,
                        "vip_cap_download": 10,
                        "base_download": 13,
                        "used_download": 4,
                        "vip_cap_upload": 5,
                        "base_upload": 6,
                        "used_upload": 1
                    },
                    {
                        "uid": 1002,
                        "vip_cap_download": 2,
                        "base_download": 2,
                        "used_download": 0,
                        "vip_cap_upload": 2,
                        "base_upload": 2,
                        "used_upload": 0
                    }
                ]
            })
        );
        let roundtrip: BudgetSnapshotDto = serde_json::from_value(value).unwrap();
        assert_eq!(roundtrip.machine_budget_download, 64);
        assert_eq!(roundtrip.machine_budget_upload, 32);
        assert_eq!(roundtrip.per_account.len(), 2);
        assert_eq!(roundtrip.per_account[1].uid, 1002);
    }

    #[test]
    fn empty_snapshot_serializes_empty_per_account_array() {
        let dto: BudgetSnapshotDto = BudgetSnapshot {
            machine_budget_download: 8,
            machine_budget_upload: 8,
            per_account: vec![],
        }
        .into();
        assert_eq!(
            serde_json::to_value(&dto).unwrap(),
            json!({
                "machine_budget_download": 8,
                "machine_budget_upload": 8,
                "per_account": []
            })
        );
    }

    #[test]
    fn account_config_partial_deserializes_partial_fields_as_none() {
        let empty: AccountConfigPartial = serde_json::from_value(json!({})).unwrap();
        assert!(empty.auto_apply_recommended.is_none());
        assert!(empty.download.is_none());
        assert!(empty.upload.is_none());

        let partial: AccountConfigPartial = serde_json::from_value(json!({
            "auto_apply_recommended": false,
            "download": {"max_global_threads": 6, "max_retries": 0},
            "upload": {"skip_hidden_files": true}
        }))
        .unwrap();
        assert_eq!(partial.auto_apply_recommended, Some(false));
        let dl = partial.download.unwrap();
        assert_eq!(dl.max_global_threads, Some(6));
        assert_eq!(dl.max_retries, Some(0));
        assert_eq!(dl.chunk_size_mb, None);
        assert_eq!(dl.max_concurrent_tasks, None);
        let up = partial.upload.unwrap();
        assert_eq!(up.skip_hidden_files, Some(true));
        assert_eq!(up.max_global_threads, None);
        assert_eq!(up.chunk_size_mb, None);
        assert_eq!(up.max_concurrent_tasks, None);
        assert_eq!(up.max_retries, None);
    }

    #[test]
    fn account_config_partial_roundtrips_for_ffi() {
        let partial = AccountConfigPartial {
            auto_apply_recommended: Some(true),
            download: Some(AccountDownloadConfigPartial {
                max_global_threads: Some(3),
                chunk_size_mb: Some(4),
                max_concurrent_tasks: Some(2),
                max_retries: Some(1),
            }),
            upload: Some(AccountUploadConfigPartial {
                max_global_threads: Some(5),
                chunk_size_mb: Some(6),
                max_concurrent_tasks: Some(7),
                max_retries: Some(8),
                skip_hidden_files: Some(true),
            }),
        };
        let value = serde_json::to_value(&partial).unwrap();
        let back: AccountConfigPartial = serde_json::from_value(value).unwrap();
        assert_eq!(back.auto_apply_recommended, Some(true));
        assert_eq!(back.download.as_ref().unwrap().max_global_threads, Some(3));
        assert_eq!(back.upload.as_ref().unwrap().max_retries, Some(8));
        assert_eq!(back.upload.as_ref().unwrap().skip_hidden_files, Some(true));
    }

    // ------------------------------------------------------------------
    // 多账号预算 / VIP 推荐校验
    // ------------------------------------------------------------------

    #[test]
    fn multi_account_budget_rejects_zero_weights_before_machine_budget() {
        for mutate in [
            (|b: &mut MultiAccountBudgetConfig| b.weight_normal = 0) as fn(&mut _),
            |b: &mut MultiAccountBudgetConfig| b.weight_vip = 0,
            |b: &mut MultiAccountBudgetConfig| b.weight_svip = 0,
        ] {
            let mut body = MultiAccountBudgetConfig::default();
            mutate(&mut body);
            let err = validate_multi_account_budget(&body).unwrap_err();
            assert_eq!(err.code, crate::core::CoreErrorCode::InvalidArgument);
            assert_eq!(err.message, "权重必须 > 0");
        }
    }

    #[test]
    fn multi_account_budget_resolves_manual_values_and_weights() {
        let mut body = MultiAccountBudgetConfig::default();
        body.download_machine_budget = crate::config::MachineBudget::Manual(64);
        body.upload_machine_budget = crate::config::MachineBudget::Manual(32);
        body.weight_normal = 2;
        body.weight_vip = 4;
        body.weight_svip = 6;

        let (m_dl, m_up, weights) = validate_multi_account_budget(&body).unwrap();
        assert_eq!((m_dl, m_up), (64, 32));
        assert_eq!(weights.normal, 2);
        assert_eq!(weights.vip, 4);
        assert_eq!(weights.svip, 6);
    }

    #[test]
    fn machine_budget_zero_message_is_kept() {
        let err = validate_resolved_machine_budget(0, 8).unwrap_err();
        assert_eq!(err.code, crate::core::CoreErrorCode::InvalidArgument);
        assert_eq!(err.message, "机器总上限必须 > 0");
        let err = validate_resolved_machine_budget(8, 0).unwrap_err();
        assert_eq!(err.message, "机器总上限必须 > 0");
        assert!(validate_resolved_machine_budget(8, 8).is_ok());
    }

    #[test]
    fn vip_recommended_validation_reports_first_zero_entry() {
        for (mutate, name) in [
            (
                (|b: &mut MultiAccountVipRecommendedConfig| b.normal.threads = 0)
                    as fn(&mut MultiAccountVipRecommendedConfig),
                "normal",
            ),
            (
                |b: &mut MultiAccountVipRecommendedConfig| b.normal.chunk_size_mb = 0,
                "normal",
            ),
            (
                |b: &mut MultiAccountVipRecommendedConfig| b.normal.max_concurrent_tasks = 0,
                "normal",
            ),
            (
                |b: &mut MultiAccountVipRecommendedConfig| b.vip.threads = 0,
                "vip",
            ),
            (
                |b: &mut MultiAccountVipRecommendedConfig| b.vip.chunk_size_mb = 0,
                "vip",
            ),
            (
                |b: &mut MultiAccountVipRecommendedConfig| b.vip.max_concurrent_tasks = 0,
                "vip",
            ),
            (
                |b: &mut MultiAccountVipRecommendedConfig| b.svip.threads = 0,
                "svip",
            ),
            (
                |b: &mut MultiAccountVipRecommendedConfig| b.svip.chunk_size_mb = 0,
                "svip",
            ),
            (
                |b: &mut MultiAccountVipRecommendedConfig| b.svip.max_concurrent_tasks = 0,
                "svip",
            ),
        ] {
            let mut body = sample_vip_recommended();
            mutate(&mut body);
            let err = validate_vip_recommended(&body).unwrap_err();
            assert_eq!(err.code, crate::core::CoreErrorCode::InvalidArgument);
            assert_eq!(err.message, format!("VIP 推荐表 {name} 项含 0 值"));
        }
        assert!(validate_vip_recommended(&sample_vip_recommended()).is_ok());
    }

    #[test]
    fn vip_recommended_maps_table_and_per_level_values() {
        let body = sample_vip_recommended();
        let table = vip_recommended_table(&body);
        assert_eq!(table.normal_threads, 2);
        assert_eq!(table.vip_threads, 10);
        assert_eq!(table.svip_threads, 15);

        assert_eq!(
            recommended_values_for_vip(&body, BsVipType::Normal),
            (2, 1)
        );
        assert_eq!(recommended_values_for_vip(&body, BsVipType::Vip), (10, 3));
        assert_eq!(recommended_values_for_vip(&body, BsVipType::Svip), (15, 5));
        // 未知/缺失 vip_type 按 Normal 处理（与 VipType::from_raw 一致）
        assert_eq!(
            recommended_values_for_vip(&body, BsVipType::from_raw(Some(9))),
            (2, 1)
        );
        assert_eq!(
            recommended_values_for_vip(&body, BsVipType::from_raw(None)),
            (2, 1)
        );
    }

    // ------------------------------------------------------------------
    // 账号 custom_config merge / 校验 / diff 规则
    // ------------------------------------------------------------------

    #[test]
    fn merge_account_config_overwrites_only_present_fields() {
        let old = sample_account_config();
        let partial = AccountConfigPartial {
            auto_apply_recommended: None,
            download: Some(AccountDownloadConfigPartial {
                max_global_threads: Some(9),
                chunk_size_mb: None,
                max_concurrent_tasks: None,
                max_retries: Some(0),
            }),
            upload: Some(AccountUploadConfigPartial {
                max_global_threads: None,
                chunk_size_mb: None,
                max_concurrent_tasks: Some(4),
                max_retries: None,
                skip_hidden_files: Some(true),
            }),
        };
        let merged = merge_account_config(&old, &partial);
        assert!(!merged.auto_apply_recommended);
        assert_eq!(merged.download.max_global_threads, 9);
        assert_eq!(merged.download.chunk_size_mb, 8);
        assert_eq!(merged.download.max_concurrent_tasks, 3);
        assert_eq!(merged.download.max_retries, 0, "0 重试是合法值");
        assert_eq!(merged.upload.max_global_threads, 4);
        assert_eq!(merged.upload.chunk_size_mb, 16);
        assert_eq!(merged.upload.max_concurrent_tasks, 4);
        assert_eq!(merged.upload.max_retries, 3);
        assert!(merged.upload.skip_hidden_files);

        let auto_only = merge_account_config(
            &old,
            &AccountConfigPartial {
                auto_apply_recommended: Some(true),
                ..Default::default()
            },
        );
        assert!(auto_only.auto_apply_recommended);
        assert_eq!(auto_only.download.max_global_threads, 5);
    }

    #[test]
    fn validation_rejects_zero_values_in_legacy_order_with_legacy_messages() {
        let base = sample_account_config();
        let cases: [(&str, fn(&mut AccountConfig)); 6] = [
            ("download.max_global_threads", |c| {
                c.download.max_global_threads = 0
            }),
            ("download.chunk_size_mb", |c| c.download.chunk_size_mb = 0),
            ("download.max_concurrent_tasks", |c| {
                c.download.max_concurrent_tasks = 0
            }),
            ("upload.max_global_threads", |c| {
                c.upload.max_global_threads = 0
            }),
            ("upload.chunk_size_mb", |c| c.upload.chunk_size_mb = 0),
            ("upload.max_concurrent_tasks", |c| {
                c.upload.max_concurrent_tasks = 0
            }),
        ];
        for (field, mutate) in cases {
            let mut cfg = base.clone();
            mutate(&mut cfg);
            let err = validate_account_config(&cfg).unwrap_err();
            assert_eq!(err.code, crate::core::CoreErrorCode::InvalidArgument);
            assert_eq!(
                err.message,
                format!("配置字段 {field} 不能为 0（会导致调度阀门关闭）")
            );
        }

        // 校验顺序：同时非法时先报下载线程
        let mut cfg = base.clone();
        cfg.download.max_global_threads = 0;
        cfg.upload.max_concurrent_tasks = 0;
        assert!(validate_account_config(&cfg)
            .unwrap_err()
            .message
            .contains("download.max_global_threads"));

        // max_retries 允许为 0
        let mut zero_retries = base;
        zero_retries.download.max_retries = 0;
        zero_retries.upload.max_retries = 0;
        assert!(validate_account_config(&zero_retries).is_ok());
    }

    #[test]
    fn change_detection_drives_local_hot_update_and_budget_recompute() {
        let old = sample_account_config();

        // 无变化
        let same = AccountConfigChanges::between(&old, &old);
        assert_eq!(same, AccountConfigChanges::default());
        assert!(!same.dl_effective_threads_changed());
        assert!(!same.up_effective_threads_changed());
        assert!(!same.dl_effective_concurrent_changed());
        assert!(!same.up_effective_concurrent_changed());
        assert!(!same.needs_budget_recompute());

        // 仅 chunk_size 变化：不进预算重算，也不触发任何 manager 热更新
        let mut chunk_only = old.clone();
        chunk_only.download.chunk_size_mb = 32;
        chunk_only.upload.chunk_size_mb = 64;
        chunk_only.upload.skip_hidden_files = true;
        let changes = AccountConfigChanges::between(&old, &chunk_only);
        assert!(!changes.needs_budget_recompute());
        assert!(!changes.dl_effective_threads_changed());
        assert!(!changes.up_effective_threads_changed());
        assert!(!changes.dl_effective_concurrent_changed());
        assert!(!changes.up_effective_concurrent_changed());
        assert!(!changes.up_retries_changed);

        // 仅下载线程变化：触发下载线程热更新 + 预算重算，不触发上传
        let mut dl_threads = old.clone();
        dl_threads.download.max_global_threads = 6;
        let changes = AccountConfigChanges::between(&old, &dl_threads);
        assert!(changes.dl_effective_threads_changed());
        assert!(!changes.up_effective_threads_changed());
        assert!(!changes.dl_effective_concurrent_changed());
        assert!(!changes.up_effective_concurrent_changed());
        assert!(changes.needs_budget_recompute());

        // 仅上传线程变化
        let mut up_threads = old.clone();
        up_threads.upload.max_global_threads = 7;
        let changes = AccountConfigChanges::between(&old, &up_threads);
        assert!(!changes.dl_effective_threads_changed());
        assert!(changes.up_effective_threads_changed());
        assert!(changes.needs_budget_recompute());

        // 仅并发变化：两侧本地热更新，但预算不重算
        let mut concurrent = old.clone();
        concurrent.download.max_concurrent_tasks = 5;
        concurrent.upload.max_concurrent_tasks = 6;
        let changes = AccountConfigChanges::between(&old, &concurrent);
        assert!(changes.dl_effective_concurrent_changed());
        assert!(changes.up_effective_concurrent_changed());
        assert!(!changes.dl_effective_threads_changed());
        assert!(!changes.up_effective_threads_changed());
        assert!(!changes.needs_budget_recompute());

        // 仅上传重试变化：只触发上传本地热更新
        let mut retries = old.clone();
        retries.upload.max_retries = 5;
        let changes = AccountConfigChanges::between(&old, &retries);
        assert!(changes.up_retries_changed);
        assert!(!changes.dl_effective_threads_changed());
        assert!(!changes.up_effective_threads_changed());
        assert!(!changes.dl_effective_concurrent_changed());
        assert!(!changes.up_effective_concurrent_changed());
        assert!(!changes.needs_budget_recompute());

        // auto 切换：即使自定义字段全部不变，也触发下载/上传两侧线程+并发热更新与预算重算
        let mut auto = old.clone();
        auto.auto_apply_recommended = true;
        let changes = AccountConfigChanges::between(&old, &auto);
        assert!(changes.auto_changed);
        assert!(changes.dl_effective_threads_changed());
        assert!(changes.up_effective_threads_changed());
        assert!(changes.dl_effective_concurrent_changed());
        assert!(changes.up_effective_concurrent_changed());
        assert!(changes.needs_budget_recompute());
    }

    #[test]
    fn merged_effective_config_fallback_reads_merged_account_config() {
        let merged = sample_account_config();
        assert_eq!(merged_effective_config(&merged), (5, 3, 2, 4, 2, 3));
    }

    // ------------------------------------------------------------------
    // 事件映射 / 错误映射
    // ------------------------------------------------------------------

    #[test]
    fn usage_snapshot_entries_keep_only_used_counters() {
        let snapshot = sample_snapshot();
        let entries = usage_snapshot_entries(&snapshot);
        assert_eq!(entries.len(), 2);
        assert_eq!(entries[0].uid, 1001);
        assert_eq!(entries[0].used_download, 4);
        assert_eq!(entries[0].used_upload, 1);
        assert_eq!(entries[1].uid, 1002);
        assert_eq!(entries[1].used_download, 0);
        assert_eq!(entries[1].used_upload, 0);

        let event = BudgetEvent::UsageSnapshot {
            per_account: entries,
        };
        let value = serde_json::to_value(&event).unwrap();
        assert_eq!(value["event_type"], "usage_snapshot");
        assert_eq!(value["per_account"][0]["uid"], 1001);
        assert_eq!(value["per_account"][0]["used_download"], 4);
        assert_eq!(value["per_account"][0]["used_upload"], 1);
        assert!(value["per_account"][0].get("base_download").is_none());
    }

    #[test]
    fn budget_recomputed_event_matches_snapshot_dto() {
        let dto: BudgetSnapshotDto = sample_snapshot().into();
        let event = BudgetEvent::BudgetRecomputed {
            machine_budget_download: dto.machine_budget_download,
            machine_budget_upload: dto.machine_budget_upload,
            per_account: dto.per_account.clone(),
        };
        let value = serde_json::to_value(&event).unwrap();
        assert_eq!(value["event_type"], "budget_recomputed");
        assert_eq!(value["machine_budget_download"], 64);
        assert_eq!(value["machine_budget_upload"], 32);
        assert_eq!(value["per_account"][0]["vip_cap_download"], 10);
        assert_eq!(value["per_account"][0]["base_upload"], 6);
        assert_eq!(value["per_account"][0]["used_upload"], 1);
    }

    #[test]
    fn save_error_keeps_original_message_in_message_and_details() {
        let err = save_error(anyhow::anyhow!("磁盘已满"));
        assert_eq!(err.code, crate::core::CoreErrorCode::Internal);
        assert_eq!(err.message, "磁盘已满");
        assert_eq!(err.details.as_deref(), Some("磁盘已满"));
        assert!(!err.retryable);
    }
}
