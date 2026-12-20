//! 配置与系统域 Core 用例（阶段 1 · 切片 4）。
//!
//! 由 `server/handlers/config.rs` 的业务编排迁入；handler 只保留 Axum 提取与旧响应映射。
//! 约定：
//! - DTO 可 Serialize/Deserialize，字段名与现有 HTTP 线缆兼容；
//! - 统一返回 `CoreResult<T>`；
//! - 在本文件内用 `impl Core { ... }` 暴露用例方法（内部通过 `self.state()` 访问引擎）。
//!
//! 迁移清单（与 handlers/config.rs 对应）：get_config / get_recommended_config /
//! reset_to_recommended / update_config / update_recent_dir / set_default_download_dir /
//! set_default_download_account / get_transfer_config / update_transfer_config /
//! get_proxy_status / get_notification_config / update_notification_config /
//! test_notification / test_proxy_connection。
//!
//! 错误类别与旧 HTTP 形状的对应关系（由 HTTP 适配器映射）：
//! - 参数/业务校验失败 → `InvalidArgument`（旧 `ApiError::BadRequest`，HTTP 400）；
//! - `get_transfer_config` 最近目录非空但当前未登录/无客户端 → `NotAuthenticated`，
//!   旧 handler 映射为 HTTP 200 `ApiResponse::error(401, "未登录或客户端未初始化")`；
//! - 持久化失败 → `Internal`（旧 `ApiError::Internal`，HTTP 500，details 为原始错误文案）；
//! - 只读保护模式下的写用例 → `ReadonlyMode`（旧响应 503 `readonly_mode`）。
//!
//! `test_proxy_connection` 探测失败不是错误：返回 `Ok(ProxyTestResponse { success: false, .. })`
//! 供 UI 展示延迟与错误文案；参数校验失败才是 `InvalidArgument`。

use crate::auth::Uid;
use crate::common::{ProxyConfig, ProxyRuntimeStatus, ProxyType};
use crate::config::{
    AppConfig, DownloadConfig, PathValidationResult, ShareSyncConfig, TransferConfig,
    VipRecommendedConfig, VipType, APP_CONFIG_PATH,
};
use crate::core::{Core, CoreError, CoreResult};
use crate::notification::{ChannelSendResult, NotificationConfig};
use crate::server::AppState;
use serde::{Deserialize, Serialize};
use std::path::PathBuf;
use std::sync::atomic::Ordering;
use std::sync::Arc;
use tracing::{info, warn};

// ============================================================================
// DTO（与旧 HTTP 线缆 JSON 字段/省略规则保持一致）
// ============================================================================

/// 推荐配置响应（`GET /api/v1/config/recommended`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RecommendedConfigResponse {
    /// 当前用户原始 VIP 数值（0 普通 / 1 会员 / 2 超级会员）
    pub vip_type: u32,
    /// 展示用会员名称
    pub vip_name: String,
    /// 该等级推荐配置
    pub recommended: VipRecommendedConfig,
    /// 当前配置相对推荐值的警告（不阻止保存）
    pub warnings: Vec<String>,
}

/// 配置更新响应（`PUT /api/v1/config`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ConfigUpdateResponse {
    pub message: String,
    pub path_validation: PathValidationResult,
}

/// 更新最近目录请求（`POST /api/v1/config/recent-dir`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UpdateRecentDirRequest {
    /// 目录类型: "download" 或 "upload"
    pub dir_type: String,
    /// 最近使用的目录路径
    pub path: String,
}

/// 设置默认下载目录请求（`POST /api/v1/config/default-download-dir`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SetDefaultDirRequest {
    /// 默认下载目录路径
    pub path: String,
}

/// 设置默认下载账号请求（`POST /api/v1/config/default-download-account`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SetDefaultDownloadAccountRequest {
    /// 账号 UID；`null` 表示取消默认
    pub uid: Option<u64>,
}

/// 转存配置响应（`GET /api/v1/config/transfer`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TransferConfigResponse {
    /// 默认行为
    pub default_behavior: String,
    /// 最近使用的网盘目录 fs_id
    pub recent_save_fs_id: Option<u64>,
    /// 最近使用的网盘目录路径
    pub recent_save_path: Option<String>,
}

/// 更新转存配置请求（`PUT /api/v1/config/transfer`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UpdateTransferConfigRequest {
    /// 默认行为: "transfer_only" 或 "transfer_and_download"
    pub default_behavior: Option<String>,
    /// 最近使用的网盘目录 fs_id
    pub recent_save_fs_id: Option<u64>,
    /// 最近使用的网盘目录路径
    pub recent_save_path: Option<String>,
}

/// 代理运行状态响应（`GET /api/v1/proxy/status`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ProxyStatusResponse {
    /// 当前运行状态
    pub status: ProxyRuntimeStatus,
    /// 抖动计数（代理切回后又快速失败的次数）
    pub flap_count: u32,
    /// 距下次探测的剩余秒数（仅在探测中有意义）
    pub next_probe_in_secs: Option<u64>,
}

/// 发送测试通知请求（`POST /api/v1/config/notification/test`；请求体可为 `{}`）。
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct NotificationTestRequest {
    /// 待测试的配置（设置页未保存的草稿）；缺省时使用已保存配置
    #[serde(default)]
    pub config: Option<NotificationConfig>,
}

/// 发送测试通知响应。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NotificationTestResponse {
    /// 所有已启用渠道均发送成功
    pub success: bool,
    pub results: Vec<ChannelSendResult>,
}

/// 代理测试连接响应（`POST /api/v1/proxy/test`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ProxyTestResponse {
    pub success: bool,
    pub latency_ms: Option<u64>,
    pub error: Option<String>,
}

// ============================================================================
// 纯逻辑 helpers（便于单测）
// ============================================================================

async fn current_vip_type(state: &AppState) -> (u32, VipType) {
    let current_user = state.current_user.read().await;
    let vip_type_value = current_user.as_ref().and_then(|u| u.vip_type).unwrap_or(0);
    (vip_type_value, VipType::from_u32(vip_type_value))
}

fn vip_display_name(vip_type: VipType) -> &'static str {
    match vip_type {
        VipType::Normal => "普通用户",
        VipType::Vip => "普通会员",
        VipType::Svip => "超级会员",
    }
}

fn build_recommended_config(
    vip_type_value: u32,
    current_download: &DownloadConfig,
) -> RecommendedConfigResponse {
    let vip_type = VipType::from_u32(vip_type_value);
    let recommended = DownloadConfig::recommended_for_vip(vip_type);
    let mut warnings = Vec::new();
    if let Err(err) = current_download.validate_for_vip(vip_type) {
        warnings.push(err);
    }
    RecommendedConfigResponse {
        vip_type: vip_type_value,
        vip_name: vip_display_name(vip_type).to_string(),
        recommended,
        warnings,
    }
}

/// 只读保护：FFI 不经过 HTTP 只读中间件，写用例在这里统一兜底。
fn ensure_config_writable(state: &AppState) -> CoreResult<()> {
    if state.readonly_mode.load(Ordering::SeqCst) {
        return Err(CoreError::readonly_mode());
    }
    Ok(())
}

fn parse_update_config(raw: &serde_json::Value) -> Result<AppConfig, String> {
    serde_json::from_value(raw.clone()).map_err(|e| format!("配置格式不合法: {}", e))
}

fn validate_required_limits(config: &AppConfig) -> Result<(), String> {
    if config.download.max_global_threads == 0 {
        return Err("download.max_global_threads 必须大于 0".to_string());
    }
    if config.download.chunk_size_mb == 0 {
        return Err("download.chunk_size_mb 必须大于 0".to_string());
    }
    if config.download.max_concurrent_tasks == 0 {
        return Err("download.max_concurrent_tasks 必须大于 0".to_string());
    }
    // 补齐 upload 侧校验（避免 upload 接受 0 会导致上传分片调度阀门关闭，所有上传永久阻塞）。
    if config.upload.max_global_threads == 0 {
        return Err("upload.max_global_threads 必须大于 0".to_string());
    }
    if config.upload.chunk_size_mb == 0 {
        return Err("upload.chunk_size_mb 必须大于 0".to_string());
    }
    if config.upload.max_concurrent_tasks == 0 {
        return Err("upload.max_concurrent_tasks 必须大于 0".to_string());
    }
    Ok(())
}

fn validate_proxy_for_update(proxy: &ProxyConfig) -> CoreResult<()> {
    proxy
        .validate()
        .map_err(|e| CoreError::invalid_argument(format!("代理配置验证失败: {}", e)))
}

fn validate_notification_config(config: &NotificationConfig) -> CoreResult<()> {
    config
        .validate()
        .map_err(|e| CoreError::invalid_argument(format!("消息通知配置校验失败: {}", e)))
}

fn validate_test_notification(config: &NotificationConfig) -> CoreResult<()> {
    if !config.has_active_channel() {
        return Err(CoreError::invalid_argument(
            "请至少启用一个通知渠道（Webhook 或 Gotify）",
        ));
    }
    validate_notification_config(config)
}

fn notification_test_success(results: &[ChannelSendResult]) -> bool {
    !results.is_empty() && results.iter().all(|r| r.success)
}

fn validate_transfer_behavior(behavior: &str) -> Result<(), String> {
    if behavior != "transfer_only" && behavior != "transfer_and_download" {
        return Err(format!(
            "无效的默认行为: {}，必须是 'transfer_only' 或 'transfer_and_download'",
            behavior
        ));
    }
    Ok(())
}

fn apply_transfer_update(config: &mut TransferConfig, req: &UpdateTransferConfigRequest) {
    if let Some(ref behavior) = req.default_behavior {
        config.default_behavior = behavior.clone();
    }
    if let Some(fs_id) = req.recent_save_fs_id {
        config.recent_save_fs_id = Some(fs_id);
    }
    if let Some(ref path) = req.recent_save_path {
        config.recent_save_path = Some(path.clone());
    }
}

fn validate_absolute_path(raw: &str) -> Result<PathBuf, String> {
    let path = PathBuf::from(raw);
    if !path.is_absolute() {
        return Err("路径必须是绝对路径".to_string());
    }
    Ok(path)
}

/// 保存配置失败映射：HTTP 适配器经 `ApiError::from(CoreError)` 的 Internal 分支
/// 取 `details` 作为旧响应的 `details`，因此这里保留 `anyhow::Error::to_string()`
/// 的原始文案（与旧 `map_err(ApiError::Internal)` 完全一致）。
fn save_error(err: anyhow::Error) -> CoreError {
    let message = err.to_string();
    CoreError::internal_with_details(message.clone(), message)
}

fn fallback_effective_config(config: &AppConfig) -> (usize, usize, u32, usize, usize, u32) {
    (
        config.download.max_global_threads,
        config.download.max_concurrent_tasks,
        config.download.max_retries,
        config.upload.max_global_threads,
        config.upload.max_concurrent_tasks,
        config.upload.max_retries,
    )
}

async fn effective_config_for_uid(
    state: &AppState,
    uid: Uid,
    config: &AppConfig,
) -> (usize, usize, u32, usize, usize, u32) {
    let user_for_uid: Option<crate::auth::UserAuth> = {
        let am = state.account_manager.lock().await;
        am.get_user(uid).cloned()
    };
    if let Some(ref user) = user_for_uid {
        crate::server::state::resolve_effective_account_config(user, config)
    } else {
        fallback_effective_config(config)
    }
}

/// 检查原始 JSON 以区分「字段缺失」与「显式空列表」（字段默认值为空），缺失时保留已存词表。
fn preserve_missing_regex_presets(
    raw: &serde_json::Value,
    incoming: &mut AppConfig,
    stored: &ShareSyncConfig,
) {
    let present = raw
        .get("share_sync")
        .and_then(|v| v.get("exclude_regex_preset_rules"))
        .is_some();
    if !present {
        incoming.share_sync.exclude_regex_preset_rules = stored.exclude_regex_preset_rules.clone();
    }
}

/// 在写锁内把请求配置与服务端保留字段合并并校验：
/// 1. `web_auth` 只能经 `/web-auth/config` 修改（issue #177）；
/// 2. 旧客户端未提交的 `share_sync.exclude_regex_preset_rules` 保留已存词表；
/// 3. 旧版前端整份提交未含 `notification` 段时保留服务端当前值；
/// 4. 通知配置、分享同步排除规则校验失败返回 `InvalidArgument`（旧 400 文案）。
fn prepare_incoming_config(
    raw: &serde_json::Value,
    mut incoming: AppConfig,
    stored: &AppConfig,
) -> CoreResult<AppConfig> {
    // Web 认证开关只能经 /web-auth/config 修改（需校验密码 / TOTP 已设置）。
    // 设置页会把 GET /config 拿到的整份配置原样提交回来，这里一律以服务端
    // 当前值为准，防止旧值或伪造值关闭认证（issue #177）
    incoming.web_auth = stored.web_auth.clone();
    preserve_missing_regex_presets(raw, &mut incoming, &stored.share_sync);
    // 旧版前端提交的整份配置不含 notification 段：保留服务端当前值，避免被默认值覆盖
    if raw.get("notification").is_none() {
        incoming.notification = stored.notification.clone();
    }
    validate_notification_config(&incoming.notification)?;
    incoming
        .share_sync
        .validate()
        .map_err(|e| CoreError::invalid_argument(format!("分享同步排除规则校验失败: {}", e)))?;
    Ok(incoming)
}

// ============================================================================
// 配置热应用 helpers（严格保留旧 update_config 的调用顺序与日志）
// ============================================================================

async fn apply_download_manager_updates(state: &AppState, config: &AppConfig) {
    let dms = state.list_download_managers();
    if dms.is_empty() {
        info!("下载管理器未初始化，配置将在下次登录时生效");
        return;
    }
    for (uid, manager) in dms {
        let (eff_dl_threads, eff_dl_concurrent, _eff_dl_retries, _, _, _) =
            effective_config_for_uid(state, uid, config).await;
        manager.update_max_threads(eff_dl_threads);
        manager.update_max_concurrent_tasks(eff_dl_concurrent).await;
        manager
            .update_download_dir(config.download.download_dir.clone())
            .await;
        info!(
            "✓ 下载管理器配置已动态更新 (uid={}): 线程数={}, 最大任务数={}, 下载目录={:?}",
            uid.raw(),
            eff_dl_threads,
            eff_dl_concurrent,
            config.download.download_dir
        );
    }
}

async fn apply_upload_manager_updates(state: &AppState, config: &AppConfig) {
    let ums = state.list_upload_managers();
    if ums.is_empty() {
        info!("上传管理器未初始化，配置将在下次登录时生效");
        return;
    }
    for (uid, upload_manager) in ums {
        let (_, _, _, eff_up_threads, eff_up_concurrent, eff_up_retries) =
            effective_config_for_uid(state, uid, config).await;
        upload_manager.update_max_threads(eff_up_threads);
        upload_manager
            .update_max_concurrent_tasks(eff_up_concurrent)
            .await;
        upload_manager.update_max_retries(eff_up_retries);
        upload_manager.update_skip_rapid_upload(config.upload.skip_rapid_upload);
        info!(
            "✓ 上传管理器配置已动态更新 (uid={}): 线程数={}, 最大任务数={}, 最大重试={}",
            uid.raw(),
            eff_up_threads,
            eff_up_concurrent,
            eff_up_retries
        );
    }
}

/// 代理配置变更后的 0–8 步热更新级联（原 `update_config` 内联逻辑原样迁入）。
async fn apply_proxy_config_change(state: &AppState, proxy: &ProxyConfig) {
    info!("代理配置已变更，执行热更新...");

    // 0. 通知 FallbackManager 用户手动修改了代理配置（取消探测、重置状态）
    let new_proxy_config = if proxy.proxy_type != ProxyType::None {
        Some(proxy.clone())
    } else {
        None
    };
    state
        .fallback_mgr
        .on_user_config_change(new_proxy_config.as_ref())
        .await;

    // 准备代理参数（QRCodeAuth、NetdiskClient、DownloadEngine 共用）
    let proxy_for_client = if proxy.proxy_type != ProxyType::None {
        Some(proxy)
    } else {
        None
    };
    let fallback_for_client = if proxy.proxy_type != ProxyType::None {
        Some(Arc::clone(&state.fallback_mgr))
    } else {
        None
    };

    // 1. 重建 QRCodeAuth
    match crate::auth::QRCodeAuth::new_with_proxy(proxy_for_client) {
        Ok(new_auth) => {
            *state.qrcode_auth.write().await = new_auth;
            info!("✓ QRCodeAuth 已热更新");
        }
        Err(e) => warn!("QRCodeAuth 热更新失败: {}", e),
    }

    // 2. 重建 NetdiskClient（如果已登录）
    // 按 active_uid → AccountManager 取，不再读 current_user
    let user_auth = state.active_user_auth().await;
    if let Some(user) = user_auth {
        match crate::netdisk::NetdiskClient::new_with_proxy(
            user,
            proxy_for_client,
            fallback_for_client.clone(),
        ) {
            Ok(new_client) => {
                *state.netdisk_client.write().await = Some(new_client);
                info!("✓ NetdiskClient 已热更新");
            }
            Err(e) => warn!("NetdiskClient 热更新失败: {}", e),
        }
    }

    // 3. 更新 DownloadEngine 代理配置和共享客户端
    //
    // 遍历全部已登录 per-uid DownloadManager（按 `Arc::ptr_eq` 去重，per-uid
    // 独立实例下每个 Arc 只出现一次）。代理是机器级配置，所有账号
    // 的 DownloadEngine 都应该走同一代理。
    for (uid, dm) in state.list_download_managers() {
        dm.update_proxy_config(proxy_for_client);
        info!(
            "✓ DownloadEngine uid={} 代理配置和共享客户端已热更新",
            uid.raw()
        );
    }

    // 4. 更新 UploadManager 共享 NetdiskClient（已调度的上传任务在下次重试时自动生效）
    //
    // 遍历所有 per-uid UploadManager，并按各自
    // `UserAuth` 重建 client（每账号 cookies/bduss 不同，不能共用一个 user）。
    for (uid, um) in state.list_upload_managers() {
        let user_for_uid: Option<crate::auth::UserAuth> = {
            let am = state.account_manager.lock().await;
            am.get_user(uid).cloned()
        };
        let Some(user) = user_for_uid else {
            warn!(
                "UploadManager uid={} 代理热更新跳过：无法取到 UserAuth",
                uid.raw()
            );
            continue;
        };
        match crate::netdisk::NetdiskClient::new_with_proxy(
            user,
            proxy_for_client,
            fallback_for_client.clone(),
        ) {
            Ok(new_client) => {
                um.update_netdisk_client(new_client);
                info!("✓ UploadManager uid={} NetdiskClient 已热更新", uid.raw());
            }
            Err(e) => warn!(
                "UploadManager uid={} NetdiskClient 热更新失败: {}",
                uid.raw(),
                e
            ),
        }
    }

    // 5. 更新 TransferManager 共享 NetdiskClient
    //
    // 遍历所有 per-uid TransferManager，按各自 `UserAuth` 重建 client。
    for (uid, tm) in state.list_transfer_managers() {
        let user_for_uid: Option<crate::auth::UserAuth> = {
            let am = state.account_manager.lock().await;
            am.get_user(uid).cloned()
        };
        let Some(user) = user_for_uid else {
            warn!(
                "TransferManager uid={} 代理热更新跳过：无法取到 UserAuth",
                uid.raw()
            );
            continue;
        };
        match crate::netdisk::NetdiskClient::new_with_proxy(
            user,
            proxy_for_client,
            fallback_for_client.clone(),
        ) {
            Ok(new_client) => {
                tm.update_netdisk_client(new_client);
                info!("✓ TransferManager uid={} NetdiskClient 已热更新", uid.raw());
            }
            Err(e) => warn!(
                "TransferManager uid={} NetdiskClient 热更新失败: {}",
                uid.raw(),
                e
            ),
        }
    }

    // 5.5) 同步刷新 client_pool，让后续按 uid 取 client 的代码路径
    //      （e.g. 各 manager `new_for_account` / 创建任务时按 uid 取 client）
    //      也使用新代理后的客户端。
    {
        let am = state.account_manager.lock().await;
        let users = am.list_users().to_vec();
        drop(am);
        for user in users {
            let uid = Uid::new(user.uid);
            match crate::netdisk::NetdiskClient::new_with_proxy(
                user,
                proxy_for_client,
                fallback_for_client.clone(),
            ) {
                Ok(new_client) => {
                    let mut pool = state.client_pool.write().await;
                    pool.add_client(uid, Arc::new(new_client));
                    info!("✓ ClientPool uid={} NetdiskClient 已热更新", uid.raw());
                }
                Err(e) => warn!(
                    "ClientPool uid={} NetdiskClient 热更新失败: {}",
                    uid.raw(),
                    e
                ),
            }
        }
    }

    // 6. 更新 CloudDlMonitor 共享 NetdiskClient（遍历所有账号）
    // 严格按 monitor 的 uid 取该账号 UserAuth；不再 fallback
    // 到 current_user（活跃账号），否则会把 uid=A 的 cookie 注入 uid=B 的 monitor
    // 导致后续轮询/事件串账号。
    for (uid, monitor) in state.iter_cloud_dl_monitors() {
        let user_auth: Option<crate::auth::UserAuth> = {
            let am = state.account_manager.lock().await;
            am.get_user(uid).cloned()
        };

        let Some(user) = user_auth else {
            warn!(
                "CloudDlMonitor uid={} 代理热更新跳过：AccountManager 中无该账号（已删除？）",
                uid.raw()
            );
            continue;
        };

        match crate::netdisk::NetdiskClient::new_with_proxy(
            user,
            proxy_for_client,
            fallback_for_client.clone(),
        ) {
            Ok(new_client) => {
                monitor.update_client(new_client);
                info!("✓ CloudDlMonitor uid={} NetdiskClient 已热更新", uid.raw());
            }
            Err(e) => warn!(
                "CloudDlMonitor uid={} NetdiskClient 热更新失败: {}",
                uid.raw(),
                e
            ),
        }
    }

    // 7. 更新 FolderDownloadManager 共享 NetdiskClient
    // 按 active_uid → AccountManager 取，不再读 current_user
    {
        let user_auth = state.active_user_auth().await;
        if let Some(user) = user_auth {
            match crate::netdisk::NetdiskClient::new_with_proxy(
                user,
                proxy_for_client,
                fallback_for_client.clone(),
            ) {
                Ok(new_client) => {
                    state
                        .folder_download_manager
                        .set_netdisk_client(Arc::new(new_client))
                        .await;
                    info!("✓ FolderDownloadManager NetdiskClient 已热更新");
                }
                Err(e) => warn!("FolderDownloadManager NetdiskClient 热更新失败: {}", e),
            }
        }
    }

    // 8. 主动探测代理连通性，避免无效代理显示为 Normal
    if let Some(ref proxy_cfg) = new_proxy_config {
        match crate::common::probe_proxy(proxy_cfg).await {
            Ok(()) => {
                info!("✓ 代理连通性探测成功");
                // on_user_config_change 已设为 Normal，无需再改
            }
            Err(e) => {
                warn!("✗ 代理连通性探测失败: {}，标记为不可用", e);
                if proxy_cfg.allow_fallback {
                    // 允许回退：直接触发回退流程
                    state.fallback_mgr.execute_fallback().await;
                } else {
                    // 不允许回退：仅标记状态为异常，不切直连
                    state
                        .fallback_mgr
                        .set_runtime_status(ProxyRuntimeStatus::FallenBackToDirect)
                        .await;
                }
            }
        }
    }
}

// ============================================================================
// 用例自由函数（HTTP 适配器与 Core 方法共用）
// ============================================================================

/// `GET /api/v1/config`：获取当前配置。
pub async fn get_config(state: &AppState) -> CoreResult<AppConfig> {
    let config = state.config.read().await.clone();
    Ok(config)
}

/// `GET /api/v1/config/recommended`：获取当前用户的推荐配置与警告。
pub async fn get_recommended_config(state: &AppState) -> CoreResult<RecommendedConfigResponse> {
    let (vip_type_value, _vip_type) = current_vip_type(state).await;
    let current_download = state.config.read().await.download.clone();
    let response = build_recommended_config(vip_type_value, &current_download);
    info!(
        "获取推荐配置: VIP类型={}, 推荐线程数={}",
        response.vip_name, response.recommended.threads
    );
    Ok(response)
}

/// `POST /api/v1/config/reset`：恢复为推荐的默认配置，并同步所有下载/上传管理器。
pub async fn reset_to_recommended(state: &AppState) -> CoreResult<String> {
    ensure_config_writable(state)?;
    info!("恢复推荐配置");

    // 获取当前用户的 VIP 类型
    let (_vip_type_value, vip_type) = current_vip_type(state).await;

    // 应用推荐配置：持写锁完成「改 → 落盘 → 回写内存」，避免与其他保存交错丢更新
    let config = {
        let mut guard = state.config.write().await;
        let mut config = guard.clone();
        config.download.apply_recommended(vip_type);

        config
            .save_to_file(APP_CONFIG_PATH)
            .await
            .map_err(save_error)?;

        *guard = config.clone();
        config
    };

    // 🔧 动态更新下载管理器配置
    //
    // 按每账号 effective 配置（基于 custom_config + auto_apply_recommended）更新，
    // 避免覆盖账号级配置。
    for (uid, manager) in state.list_download_managers() {
        let (eff_dl_threads, eff_dl_concurrent, _eff_dl_retries, _, _, _) =
            effective_config_for_uid(state, uid, &config).await;
        manager.update_max_threads(eff_dl_threads);
        manager.update_max_concurrent_tasks(eff_dl_concurrent).await;
        manager
            .update_download_dir(config.download.download_dir.clone())
            .await;
        info!(
            "✓ 下载管理器已更新为推荐配置 (uid={}): 线程数={}, 最大任务数={}, 下载目录={:?}",
            uid.raw(),
            eff_dl_threads,
            eff_dl_concurrent,
            config.download.download_dir
        );
    }

    // 🔧 动态更新文件夹下载管理器的下载目录
    state
        .folder_download_manager
        .update_download_dir(config.download.download_dir.clone())
        .await;

    // 🔧 动态更新上传管理器配置（按每账号 effective 配置）
    for (uid, upload_manager) in state.list_upload_managers() {
        let (_, _, _, eff_up_threads, eff_up_concurrent, eff_up_retries) =
            effective_config_for_uid(state, uid, &config).await;
        upload_manager.update_max_threads(eff_up_threads);
        upload_manager
            .update_max_concurrent_tasks(eff_up_concurrent)
            .await;
        upload_manager.update_max_retries(eff_up_retries);
        upload_manager.update_skip_rapid_upload(config.upload.skip_rapid_upload);
        info!(
            "✓ 上传管理器已更新为推荐配置 (uid={}): 线程数={}, 最大任务数={}, 最大重试={}",
            uid.raw(),
            eff_up_threads,
            eff_up_concurrent,
            eff_up_retries
        );
    }

    info!("已恢复为推荐配置: VIP类型={:?}", vip_type);
    Ok("已恢复为推荐配置".to_string())
}

/// `PUT /api/v1/config`：更新配置并执行全部热应用级联。
///
/// 入参保持原始 JSON：需要区分 `notification` / `share_sync.exclude_regex_preset_rules`
/// 字段「缺失」与「显式提交默认值/空列表」以保留服务端已存配置。
pub async fn update_config(
    state: &AppState,
    raw: serde_json::Value,
) -> CoreResult<ConfigUpdateResponse> {
    ensure_config_writable(state)?;
    info!("更新应用配置");

    let mut new_config = parse_update_config(&raw).map_err(CoreError::invalid_argument)?;
    validate_required_limits(&new_config).map_err(CoreError::invalid_argument)?;

    // 获取当前用户的 VIP 类型并验证
    let (_vip_type_value, vip_type) = current_vip_type(state).await;

    // 验证配置安全性（生成警告但不阻止）
    if let Err(warning) = new_config.download.validate_for_vip(vip_type) {
        warn!("配置验证警告: {}", warning);
        // 注意：这里只是警告，不阻止用户设置，因为用户可能有特殊需求
    }

    // 代理配置验证
    validate_proxy_for_update(&new_config.network.proxy)?;

    let (validation_result, proxy_changed) = {
        let mut guard = state.config.write().await;

        // ⚠️ 时序关键：在覆盖配置之前读取旧代理配置，用于变更检测
        let proxy_changed = guard.network.proxy != new_config.network.proxy;

        new_config = prepare_incoming_config(&raw, new_config, &guard)?;

        // 保存到文件（包含完整的路径验证）
        let validation_result = new_config
            .save_to_file(APP_CONFIG_PATH)
            .await
            .map_err(save_error)?;

        // 更新内存中的配置
        *guard = new_config.clone();
        crate::notification::apply_config(&new_config.notification);
        (validation_result, proxy_changed)
    };

    // 🔧 动态更新下载/上传管理器配置
    //
    // 按每账号 `UserAuth.custom_config` 重新计算 effective 配置后，用每账号自己的值更新 manager。
    //
    // 全局变量：仅 `download_dir` 是真正"机器级"配置（用户希望全账号一致），保留
    // 原行为对所有 manager 生效；线程数 / 最大任务数 / 重试次数三个均按账号 effective
    // 走 — 这等价于"全局配置仅影响那些 `auto_apply_recommended=false` 且未设自定义
    // 字段的账号"（因为它们 effective 仍走 custom_config 默认值）。
    apply_download_manager_updates(state, &new_config).await;

    // 🔧 动态更新文件夹下载管理器的下载目录
    state
        .folder_download_manager
        .update_download_dir(new_config.download.download_dir.clone())
        .await;
    info!(
        "✓ 文件夹下载管理器下载目录已更新: {:?}",
        new_config.download.download_dir
    );

    // 🔧 动态更新上传管理器配置（按账号 effective 配置）
    apply_upload_manager_updates(state, &new_config).await;

    // 🔧 代理配置热更新（如果代理配置发生变更）
    if proxy_changed {
        apply_proxy_config_change(state, &new_config.network.proxy).await;
    }

    info!("配置更新成功");

    Ok(ConfigUpdateResponse {
        message: "配置已更新".to_string(),
        path_validation: validation_result,
    })
}

/// `POST /api/v1/config/recent-dir`：更新最近使用的下载/上传目录。
pub async fn update_recent_dir(
    state: &AppState,
    req: UpdateRecentDirRequest,
) -> CoreResult<String> {
    ensure_config_writable(state)?;
    info!("更新最近目录: type={}, path={}", req.dir_type, req.path);

    // 验证路径
    let path = validate_absolute_path(&req.path).map_err(CoreError::invalid_argument)?;

    // 获取当前配置（持写锁直到回写内存，避免与其他保存交错丢更新）
    let mut guard = state.config.write().await;
    let mut config = guard.clone();

    // 根据类型更新对应的最近目录
    match req.dir_type.as_str() {
        "download" => {
            config.download.recent_directory = Some(path);
            info!("已更新下载最近目录: {:?}", config.download.recent_directory);
        }
        "upload" => {
            config.upload.recent_directory = Some(path);
            info!("已更新上传最近目录: {:?}", config.upload.recent_directory);
        }
        _ => {
            return Err(CoreError::invalid_argument(format!(
                "无效的目录类型: {}，必须是 'download' 或 'upload'",
                req.dir_type
            )));
        }
    }

    // 保存到文件
    config
        .save_to_file(APP_CONFIG_PATH)
        .await
        .map_err(save_error)?;

    // 更新内存中的配置
    *guard = config;

    Ok("最近目录已更新".to_string())
}

/// `POST /api/v1/config/default-download-dir`：设置默认下载目录并同步管理器。
pub async fn set_default_download_dir(
    state: &AppState,
    req: SetDefaultDirRequest,
) -> CoreResult<String> {
    ensure_config_writable(state)?;
    info!("设置默认下载目录: {}", req.path);

    // 验证路径
    let path = validate_absolute_path(&req.path).map_err(CoreError::invalid_argument)?;

    // 验证路径存在
    if !path.exists() {
        return Err(CoreError::invalid_argument(format!(
            "目录不存在: {}",
            req.path
        )));
    }

    // 持写锁完成「改 → 落盘 → 回写内存」，避免与其他保存交错丢更新
    let config = {
        let mut guard = state.config.write().await;
        let mut config = guard.clone();
        config.download.default_directory = Some(path.clone());

        // 同时更新 download_dir（主下载目录）
        config.download.download_dir = path;

        // 保存到文件
        config
            .save_to_file(APP_CONFIG_PATH)
            .await
            .map_err(save_error)?;

        // 更新内存中的配置
        *guard = config.clone();
        config
    };

    // 同步更新下载管理器的下载目录
    //
    // 遍历所有 per-uid manager。
    for (uid, manager) in state.list_download_managers() {
        manager
            .update_download_dir(config.download.download_dir.clone())
            .await;
        info!("✓ 下载管理器下载目录已更新 (uid={})", uid.raw());
    }

    // 同步更新文件夹下载管理器的下载目录
    state
        .folder_download_manager
        .update_download_dir(config.download.download_dir.clone())
        .await;

    Ok("默认下载目录已设置".to_string())
}

/// `POST /api/v1/config/default-download-account`：设置默认下载账号。
pub async fn set_default_download_account(
    state: &AppState,
    req: SetDefaultDownloadAccountRequest,
) -> CoreResult<String> {
    ensure_config_writable(state)?;
    info!("设置默认下载账号: {:?}", req.uid);

    if let Some(uid) = req.uid {
        let mgr = state.account_manager.lock().await;
        if mgr.get_user(Uid::new(uid)).is_none() {
            return Err(CoreError::invalid_argument(format!(
                "账号不存在或已移除: UID {}",
                uid
            )));
        }
    }

    let mut guard = state.config.write().await;
    let mut config = guard.clone();
    config.download.default_download_account_uid = req.uid;

    config
        .save_to_file(APP_CONFIG_PATH)
        .await
        .map_err(save_error)?;

    *guard = config;

    Ok("默认下载账号已设置".to_string())
}

// ============================================
// 转存配置 API
// ============================================

/// `GET /api/v1/config/transfer`：获取转存配置；最近目录非空时校验路径，
/// 文件列表失败会自动清空最近目录并持久化（旧副作用保留）。
pub async fn get_transfer_config(state: &AppState) -> CoreResult<TransferConfigResponse> {
    // ========== 第一段：只读 ==========
    let (default_behavior, recent_save_fs_id, recent_save_path) = {
        let config = state.config.read().await;
        let t = &config.transfer;

        (
            t.default_behavior.clone(),
            t.recent_save_fs_id,
            t.recent_save_path.clone(),
        )
    };

    let path_str = recent_save_path.as_deref().unwrap_or("");

    if path_str.is_empty() || path_str == "/" {
        return Ok(TransferConfigResponse {
            default_behavior,
            recent_save_fs_id,
            recent_save_path,
        });
    }

    // 多账号路由：按 active_uid 取客户端
    let client = match state.active_client().await {
        Some(c) => c,
        None => {
            return Err(CoreError::not_authenticated("未登录或客户端未初始化"));
        }
    };
    // 获取文件列表
    match client.get_file_list(path_str, 1, 1).await {
        Ok(_) => Ok(TransferConfigResponse {
            default_behavior,
            recent_save_fs_id,
            recent_save_path,
        }),
        Err(_) => {
            info!("转存获取文件列表失败，路径不存在，清空");
            let mut write_config = state.config.write().await;

            write_config.transfer.recent_save_fs_id = None;
            write_config.transfer.recent_save_path = None;

            // 保存到文件
            write_config
                .save_to_file(APP_CONFIG_PATH)
                .await
                .map_err(save_error)?;

            Ok(TransferConfigResponse {
                default_behavior,
                recent_save_fs_id: None,
                recent_save_path: None,
            })
        }
    }
}

/// `PUT /api/v1/config/transfer`：更新转存配置并同步所有转存管理器。
pub async fn update_transfer_config(
    state: &AppState,
    req: UpdateTransferConfigRequest,
) -> CoreResult<String> {
    ensure_config_writable(state)?;
    info!("更新转存配置: {:?}", req);

    // 验证 default_behavior
    if let Some(ref behavior) = req.default_behavior {
        validate_transfer_behavior(behavior).map_err(CoreError::invalid_argument)?;
    }

    // 持写锁完成「改 → 落盘 → 回写内存」，避免与其他保存交错丢更新
    let config = {
        let mut guard = state.config.write().await;
        let mut config = guard.clone();

        // 更新转存配置
        apply_transfer_update(&mut config.transfer, &req);

        // 保存到文件
        config
            .save_to_file(APP_CONFIG_PATH)
            .await
            .map_err(save_error)?;

        // 更新内存中的配置
        *guard = config.clone();
        config
    };

    // 同步更新转存管理器的配置
    //
    // 遍历所有 per-uid manager。
    for (uid, transfer_manager) in state.list_transfer_managers() {
        transfer_manager
            .update_config(config.transfer.clone())
            .await;
        info!("✓ 转存管理器配置已更新 (uid={})", uid.raw());
    }

    Ok("转存配置已更新".to_string())
}

// ============================================
// 代理运行状态 API
// ============================================

/// `GET /api/v1/proxy/status`：查询代理运行状态。
pub async fn get_proxy_status(state: &AppState) -> CoreResult<ProxyStatusResponse> {
    let status = state.fallback_mgr.runtime_status().await;
    let flap_count = state.fallback_mgr.flap_count();
    let next_probe_in_secs = state.fallback_mgr.next_probe_in_secs().await;

    Ok(ProxyStatusResponse {
        status,
        flap_count,
        next_probe_in_secs,
    })
}

// ============================================
// 消息通知配置 API
// ============================================

/// `GET /api/v1/config/notification`：获取消息通知配置。
pub async fn get_notification_config(state: &AppState) -> CoreResult<NotificationConfig> {
    let cfg = state.config.read().await.notification.clone();
    Ok(cfg)
}

/// `PUT /api/v1/config/notification`：只改 notification 段，立即热生效。
pub async fn update_notification_config(
    state: &AppState,
    req: NotificationConfig,
) -> CoreResult<NotificationConfig> {
    ensure_config_writable(state)?;
    // 注意：不打印请求体（含 Gotify Token / Webhook 请求头等敏感信息）
    info!(
        "更新消息通知配置: enabled={}, webhook={}, gotify={}",
        req.enabled, req.webhook.enabled, req.gotify.enabled
    );
    validate_notification_config(&req)?;

    // 持写锁完成「改 → 落盘 → 回写内存」，避免与其他保存交错丢更新
    {
        let mut guard = state.config.write().await;
        let mut config = guard.clone();
        config.notification = req.clone();
        config
            .save_to_file(APP_CONFIG_PATH)
            .await
            .map_err(save_error)?;
        *guard = config;
        crate::notification::apply_config(&req);
    }

    Ok(req)
}

/// `POST /api/v1/config/notification/test`：发送测试通知。
///
/// 同步等待各渠道结果；只看渠道开关，不受总开关 / 事件开关影响。
/// 纯无副作用：不修改已保存配置。
pub async fn test_notification(
    state: &AppState,
    req: NotificationTestRequest,
) -> CoreResult<NotificationTestResponse> {
    let cfg = match req.config {
        Some(cfg) => cfg,
        None => state.config.read().await.notification.clone(),
    };
    validate_test_notification(&cfg)?;

    let results = crate::notification::send_test(&cfg).await;
    let success = notification_test_success(&results);
    for r in &results {
        if r.success {
            info!("测试通知发送成功: {}", r.channel);
        } else {
            warn!(
                "测试通知发送失败: {}: {}",
                r.channel,
                r.error.as_deref().unwrap_or("unknown")
            );
        }
    }
    Ok(NotificationTestResponse { success, results })
}

/// `POST /api/v1/proxy/test`：测试代理连接。
///
/// 纯无副作用：不修改 AppState，不影响当前代理状态。
pub async fn test_proxy_connection(proxy: ProxyConfig) -> CoreResult<ProxyTestResponse> {
    // 验证配置
    if let Err(e) = proxy.validate() {
        return Err(CoreError::invalid_argument(format!(
            "代理配置验证失败: {}",
            e
        )));
    }
    if proxy.proxy_type == ProxyType::None {
        return Err(CoreError::invalid_argument("代理类型不能为 none"));
    }

    let start = std::time::Instant::now();
    match crate::common::probe_proxy(&proxy).await {
        Ok(()) => {
            let latency_ms = start.elapsed().as_millis() as u64;
            info!("代理测试连接成功，延迟 {}ms", latency_ms);
            Ok(ProxyTestResponse {
                success: true,
                latency_ms: Some(latency_ms),
                error: None,
            })
        }
        Err(e) => {
            let latency_ms = start.elapsed().as_millis() as u64;
            warn!("代理测试连接失败: {}", e);
            Ok(ProxyTestResponse {
                success: false,
                latency_ms: Some(latency_ms),
                error: Some(e.to_string()),
            })
        }
    }
}

// ============================================================================
// Core 门面（FFI / 后续宿主直接调用；均带 `ensure_running` 守卫）
// ============================================================================

impl Core {
    /// `GET /api/v1/config`
    pub async fn get_config(&self) -> CoreResult<AppConfig> {
        self.ensure_running()?;
        get_config(self.state()).await
    }

    /// `GET /api/v1/config/recommended`
    pub async fn get_recommended_config(&self) -> CoreResult<RecommendedConfigResponse> {
        self.ensure_running()?;
        get_recommended_config(self.state()).await
    }

    /// `POST /api/v1/config/reset`
    pub async fn reset_to_recommended(&self) -> CoreResult<String> {
        self.ensure_running()?;
        reset_to_recommended(self.state()).await
    }

    /// `PUT /api/v1/config`
    pub async fn update_config(&self, raw: serde_json::Value) -> CoreResult<ConfigUpdateResponse> {
        self.ensure_running()?;
        update_config(self.state(), raw).await
    }

    /// `POST /api/v1/config/recent-dir`
    pub async fn update_recent_dir(&self, req: UpdateRecentDirRequest) -> CoreResult<String> {
        self.ensure_running()?;
        update_recent_dir(self.state(), req).await
    }

    /// `POST /api/v1/config/default-download-dir`
    pub async fn set_default_download_dir(&self, req: SetDefaultDirRequest) -> CoreResult<String> {
        self.ensure_running()?;
        set_default_download_dir(self.state(), req).await
    }

    /// `POST /api/v1/config/default-download-account`
    pub async fn set_default_download_account(
        &self,
        req: SetDefaultDownloadAccountRequest,
    ) -> CoreResult<String> {
        self.ensure_running()?;
        set_default_download_account(self.state(), req).await
    }

    /// `GET /api/v1/config/transfer`
    pub async fn get_transfer_config(&self) -> CoreResult<TransferConfigResponse> {
        self.ensure_running()?;
        get_transfer_config(self.state()).await
    }

    /// `PUT /api/v1/config/transfer`
    pub async fn update_transfer_config(
        &self,
        req: UpdateTransferConfigRequest,
    ) -> CoreResult<String> {
        self.ensure_running()?;
        update_transfer_config(self.state(), req).await
    }

    /// `GET /api/v1/proxy/status`
    pub async fn get_proxy_status(&self) -> CoreResult<ProxyStatusResponse> {
        self.ensure_running()?;
        get_proxy_status(self.state()).await
    }

    /// `GET /api/v1/config/notification`
    pub async fn get_notification_config(&self) -> CoreResult<NotificationConfig> {
        self.ensure_running()?;
        get_notification_config(self.state()).await
    }

    /// `PUT /api/v1/config/notification`
    pub async fn update_notification_config(
        &self,
        req: NotificationConfig,
    ) -> CoreResult<NotificationConfig> {
        self.ensure_running()?;
        update_notification_config(self.state(), req).await
    }

    /// `POST /api/v1/config/notification/test`
    pub async fn test_notification(
        &self,
        req: NotificationTestRequest,
    ) -> CoreResult<NotificationTestResponse> {
        self.ensure_running()?;
        test_notification(self.state(), req).await
    }

    /// `POST /api/v1/proxy/test`
    pub async fn test_proxy_connection(&self, proxy: ProxyConfig) -> CoreResult<ProxyTestResponse> {
        self.ensure_running()?;
        test_proxy_connection(proxy).await
    }
}

// ============================================================================
// 单测（原 handler 内联测试迁入 + 纯逻辑补充）
// ============================================================================

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn test_config_validation() {
        let config = AppConfig::default();
        // 默认配置应该有效
        assert!(config.download.max_global_threads > 0);
        assert!(config.download.chunk_size_mb > 0);
    }

    // ------------------------------------------------------------------
    // 推荐配置
    // ------------------------------------------------------------------

    #[test]
    fn recommended_config_matches_vip_levels_and_names() {
        let mut dl = AppConfig::default().download;

        dl.max_global_threads = 1;
        let normal = build_recommended_config(0, &dl);
        assert_eq!(normal.vip_type, 0);
        assert_eq!(normal.vip_name, "普通用户");
        assert_eq!(normal.recommended.threads, 1);
        assert_eq!(normal.recommended.chunk_size, 4);
        assert_eq!(normal.recommended.max_tasks, 1);
        assert_eq!(normal.recommended.file_size_limit_gb, 4);
        assert!(normal.warnings.is_empty());

        dl.max_global_threads = 2;
        let warned = build_recommended_config(0, &dl);
        assert_eq!(warned.warnings.len(), 1);
        assert!(
            warned.warnings[0].contains("普通用户线程数超过推荐值"),
            "{}",
            warned.warnings[0]
        );

        dl.max_global_threads = 10;
        let vip = build_recommended_config(1, &dl);
        assert_eq!(vip.vip_name, "普通会员");
        assert_eq!(vip.recommended.threads, 10);
        assert_eq!(vip.recommended.chunk_size, 4);
        assert_eq!(vip.recommended.max_tasks, 3);
        assert_eq!(vip.recommended.file_size_limit_gb, 10);
        assert!(vip.warnings.is_empty());

        dl.max_global_threads = 11;
        let vip_warned = build_recommended_config(1, &dl);
        assert_eq!(vip_warned.warnings.len(), 1);
        assert!(
            vip_warned.warnings[0].contains("会员用户线程数较高"),
            "{}",
            vip_warned.warnings[0]
        );

        dl.max_global_threads = 20;
        let svip = build_recommended_config(2, &dl);
        assert_eq!(svip.vip_name, "超级会员");
        assert_eq!(svip.recommended.threads, 15);
        assert_eq!(svip.recommended.chunk_size, 5);
        assert_eq!(svip.recommended.max_tasks, 5);
        assert_eq!(svip.recommended.file_size_limit_gb, 20);
        assert!(svip.warnings.is_empty());

        dl.max_global_threads = 21;
        let svip_warned = build_recommended_config(2, &dl);
        assert!(
            svip_warned.warnings[0].contains("SVIP 线程数过高"),
            "{}",
            svip_warned.warnings[0]
        );
    }

    #[test]
    fn unknown_vip_raw_value_is_preserved_but_treated_as_normal() {
        let mut dl = AppConfig::default().download;
        dl.max_global_threads = 1;
        let resp = build_recommended_config(9, &dl);
        assert_eq!(resp.vip_type, 9);
        assert_eq!(resp.vip_name, "普通用户");
        assert_eq!(resp.recommended.threads, 1);
        assert!(resp.warnings.is_empty());
    }

    #[test]
    fn recommended_config_response_serializes_all_legacy_fields() {
        let mut dl = AppConfig::default().download;
        dl.max_global_threads = 1;
        let value = serde_json::to_value(build_recommended_config(2, &dl)).unwrap();
        assert_eq!(value["vip_type"], 2);
        assert_eq!(value["vip_name"], "超级会员");
        assert_eq!(value["recommended"]["threads"], 15);
        assert_eq!(value["recommended"]["chunk_size"], 5);
        assert_eq!(value["recommended"]["max_tasks"], 5);
        assert_eq!(value["recommended"]["file_size_limit_gb"], 20);
        assert_eq!(value["warnings"], json!([]));
        let roundtrip: RecommendedConfigResponse = serde_json::from_value(value).unwrap();
        assert_eq!(roundtrip.vip_type, 2);
    }

    // ------------------------------------------------------------------
    // update_config 校验 / 合并
    // ------------------------------------------------------------------

    #[test]
    fn required_limits_are_validated_with_legacy_messages_and_order() {
        let mut config = AppConfig::default();
        config.download.max_global_threads = 0;
        config.download.chunk_size_mb = 0;
        config.download.max_concurrent_tasks = 0;
        config.upload.max_global_threads = 0;
        config.upload.chunk_size_mb = 0;
        config.upload.max_concurrent_tasks = 0;

        assert_eq!(
            validate_required_limits(&config).unwrap_err(),
            "download.max_global_threads 必须大于 0"
        );
        config.download.max_global_threads = 1;
        assert_eq!(
            validate_required_limits(&config).unwrap_err(),
            "download.chunk_size_mb 必须大于 0"
        );
        config.download.chunk_size_mb = 1;
        assert_eq!(
            validate_required_limits(&config).unwrap_err(),
            "download.max_concurrent_tasks 必须大于 0"
        );
        config.download.max_concurrent_tasks = 1;
        assert_eq!(
            validate_required_limits(&config).unwrap_err(),
            "upload.max_global_threads 必须大于 0"
        );
        config.upload.max_global_threads = 1;
        assert_eq!(
            validate_required_limits(&config).unwrap_err(),
            "upload.chunk_size_mb 必须大于 0"
        );
        config.upload.chunk_size_mb = 1;
        assert_eq!(
            validate_required_limits(&config).unwrap_err(),
            "upload.max_concurrent_tasks 必须大于 0"
        );
        config.upload.max_concurrent_tasks = 1;
        assert!(validate_required_limits(&config).is_ok());
    }

    #[test]
    fn parse_update_config_rejects_invalid_shape_and_accepts_full_config() {
        let err = parse_update_config(&json!({})).unwrap_err();
        assert!(err.starts_with("配置格式不合法: "), "{err}");

        let raw = serde_json::to_value(AppConfig::default()).unwrap();
        let parsed = parse_update_config(&raw).unwrap();
        assert_eq!(
            parsed.download.max_global_threads,
            AppConfig::default().download.max_global_threads
        );
    }

    #[test]
    fn proxy_validation_messages_keep_legacy_prefix() {
        let mut proxy = ProxyConfig::default();
        assert!(validate_proxy_for_update(&proxy).is_ok());

        proxy.proxy_type = ProxyType::Http;
        let err = validate_proxy_for_update(&proxy).unwrap_err();
        assert_eq!(err.code, crate::core::CoreErrorCode::InvalidArgument);
        assert_eq!(err.message, "代理配置验证失败: 代理主机地址不能为空");

        proxy.host = "127.0.0.1".to_string();
        let err = validate_proxy_for_update(&proxy).unwrap_err();
        assert_eq!(err.message, "代理配置验证失败: 代理端口不能为 0");
    }

    #[test]
    fn update_notification_validation_messages_keep_legacy_prefix() {
        let mut cfg = NotificationConfig::default();
        assert!(validate_notification_config(&cfg).is_ok());

        cfg.share_sync_file_list_limit = 51;
        let err = validate_notification_config(&cfg).unwrap_err();
        assert_eq!(err.code, crate::core::CoreErrorCode::InvalidArgument);
        assert!(
            err.message.starts_with("消息通知配置校验失败: "),
            "{}",
            err.message
        );

        cfg.share_sync_file_list_limit = 5;
        cfg.webhook.enabled = true;
        cfg.webhook.url = "ftp://example.com/hook".to_string();
        let err = validate_notification_config(&cfg).unwrap_err();
        assert!(
            err.message
                .contains("Webhook 地址必须以 http:// 或 https:// 开头"),
            "{}",
            err.message
        );

        cfg.webhook.url = "https://example.com/hook".to_string();
        assert!(validate_notification_config(&cfg).is_ok());
    }

    #[test]
    fn prepare_incoming_config_preserves_server_owned_sections() {
        let mut stored = AppConfig::default();
        stored.web_auth.enabled = true;
        stored.web_auth.mode = crate::web_auth::AuthMode::Password;
        stored.notification.enabled = true;
        stored.notification.share_sync_file_list_limit = 9;
        stored.share_sync.exclude_preset_rules = vec!["*.nfo".to_string()];
        stored.share_sync.exclude_regex_preset_rules = vec!["^/stored/.*$".to_string()];
        stored.notification.webhook.enabled = false;

        // 模拟旧版前端：完整配置 JSON，但缺少 notification 段与新正则词表字段
        let mut raw = serde_json::to_value(AppConfig::default()).unwrap();
        raw.as_object_mut().unwrap().remove("notification");
        raw["web_auth"]["enabled"] = json!(false);
        raw["web_auth"]["mode"] = json!("none");
        raw["share_sync"]["exclude_preset_rules"] = json!(["*.tmp"]);
        raw["share_sync"]
            .as_object_mut()
            .unwrap()
            .remove("exclude_regex_preset_rules");

        let incoming = parse_update_config(&raw).unwrap();
        let merged = prepare_incoming_config(&raw, incoming, &stored).unwrap();
        assert!(merged.web_auth.enabled);
        assert_eq!(merged.web_auth.mode, crate::web_auth::AuthMode::Password);
        assert!(merged.notification.enabled);
        assert_eq!(merged.notification.share_sync_file_list_limit, 9);
        assert_eq!(merged.share_sync.exclude_preset_rules, vec!["*.tmp"]);
        assert_eq!(
            merged.share_sync.exclude_regex_preset_rules,
            vec!["^/stored/.*$".to_string()]
        );
    }

    #[test]
    fn prepare_incoming_config_uses_explicit_notification_section() {
        let mut stored = AppConfig::default();
        stored.notification.enabled = true;
        stored.notification.share_sync_file_list_limit = 9;

        let mut raw = serde_json::to_value(AppConfig::default()).unwrap();
        raw["notification"] = json!({
            "enabled": false,
            "share_sync_file_list_limit": 3
        });
        let incoming = parse_update_config(&raw).unwrap();
        let merged = prepare_incoming_config(&raw, incoming, &stored).unwrap();
        assert!(!merged.notification.enabled);
        assert_eq!(merged.notification.share_sync_file_list_limit, 3);
    }

    #[test]
    fn prepare_incoming_config_rejects_invalid_notification_and_regex() {
        let stored = AppConfig::default();

        let mut raw = serde_json::to_value(AppConfig::default()).unwrap();
        raw["notification"] = json!({
            "enabled": true,
            "webhook": {"enabled": true, "url": "not-a-url"}
        });
        let incoming = parse_update_config(&raw).unwrap();
        let err = prepare_incoming_config(&raw, incoming, &stored).unwrap_err();
        assert_eq!(err.code, crate::core::CoreErrorCode::InvalidArgument);
        assert!(
            err.message.starts_with("消息通知配置校验失败: "),
            "{}",
            err.message
        );

        let mut raw = serde_json::to_value(AppConfig::default()).unwrap();
        raw["share_sync"]["exclude_regex_preset_rules"] = json!(["("]);
        let incoming = parse_update_config(&raw).unwrap();
        let err = prepare_incoming_config(&raw, incoming, &stored).unwrap_err();
        assert_eq!(err.code, crate::core::CoreErrorCode::InvalidArgument);
        assert!(
            err.message.starts_with("分享同步排除规则校验失败: "),
            "{}",
            err.message
        );
    }

    // ------------------------------------------------------------------
    // 请求/响应 DTO 线缆兼容
    // ------------------------------------------------------------------

    #[test]
    fn request_dtos_keep_legacy_deserialization_defaults() {
        let req: UpdateRecentDirRequest =
            serde_json::from_value(json!({"dir_type":"download","path":"/tmp"})).unwrap();
        assert_eq!(req.dir_type, "download");
        assert_eq!(req.path, "/tmp");
        assert!(serde_json::from_value::<UpdateRecentDirRequest>(json!({"path":"/tmp"})).is_err());

        let req: SetDefaultDirRequest = serde_json::from_value(json!({"path":"/tmp"})).unwrap();
        assert_eq!(req.path, "/tmp");

        let req: SetDefaultDownloadAccountRequest = serde_json::from_value(json!({})).unwrap();
        assert_eq!(req.uid, None);
        let req: SetDefaultDownloadAccountRequest =
            serde_json::from_value(json!({"uid": 42})).unwrap();
        assert_eq!(req.uid, Some(42));

        let req: UpdateTransferConfigRequest = serde_json::from_value(json!({})).unwrap();
        assert_eq!(req.default_behavior, None);
        assert_eq!(req.recent_save_fs_id, None);
        assert_eq!(req.recent_save_path, None);
        let req: UpdateTransferConfigRequest = serde_json::from_value(json!({
            "default_behavior":"transfer_and_download",
            "recent_save_fs_id": 7,
            "recent_save_path": "/movies"
        }))
        .unwrap();
        assert_eq!(
            req.default_behavior.as_deref(),
            Some("transfer_and_download")
        );
        assert_eq!(req.recent_save_fs_id, Some(7));
        assert_eq!(req.recent_save_path.as_deref(), Some("/movies"));

        let req: NotificationTestRequest = serde_json::from_value(json!({})).unwrap();
        assert_eq!(req.config, None);
        let req: NotificationTestRequest =
            serde_json::from_value(json!({"config": {"enabled": true}})).unwrap();
        assert!(req.config.unwrap().enabled);
    }

    #[test]
    fn response_dtos_serialize_legacy_null_fields_without_skipping() {
        let resp = TransferConfigResponse {
            default_behavior: "transfer_only".to_string(),
            recent_save_fs_id: None,
            recent_save_path: None,
        };
        let value = serde_json::to_value(&resp).unwrap();
        assert_eq!(
            value,
            json!({
                "default_behavior": "transfer_only",
                "recent_save_fs_id": null,
                "recent_save_path": null
            })
        );

        let resp = ProxyTestResponse {
            success: false,
            latency_ms: Some(123),
            error: Some("boom".to_string()),
        };
        let value = serde_json::to_value(&resp).unwrap();
        assert_eq!(
            value,
            json!({
                "success": false,
                "latency_ms": 123,
                "error": "boom"
            })
        );
        let roundtrip: ProxyTestResponse = serde_json::from_value(value).unwrap();
        assert_eq!(roundtrip.error.as_deref(), Some("boom"));

        let resp = ProxyStatusResponse {
            status: ProxyRuntimeStatus::NoProxy,
            flap_count: 2,
            next_probe_in_secs: None,
        };
        let value = serde_json::to_value(&resp).unwrap();
        assert_eq!(value["status"], "no_proxy");
        assert_eq!(value["flap_count"], 2);
        assert!(value["next_probe_in_secs"].is_null());
    }

    // ------------------------------------------------------------------
    // 转存配置 / 通知测试 / 路径校验纯逻辑
    // ------------------------------------------------------------------

    #[test]
    fn transfer_behavior_validation_and_partial_update() {
        assert!(validate_transfer_behavior("transfer_only").is_ok());
        assert!(validate_transfer_behavior("transfer_and_download").is_ok());
        assert_eq!(
            validate_transfer_behavior("other").unwrap_err(),
            "无效的默认行为: other，必须是 'transfer_only' 或 'transfer_and_download'"
        );

        let mut cfg = TransferConfig::default();
        assert_eq!(cfg.default_behavior, "transfer_only");
        apply_transfer_update(
            &mut cfg,
            &UpdateTransferConfigRequest {
                default_behavior: Some("transfer_and_download".to_string()),
                recent_save_fs_id: Some(10),
                recent_save_path: Some("/save".to_string()),
            },
        );
        assert_eq!(cfg.default_behavior, "transfer_and_download");
        assert_eq!(cfg.recent_save_fs_id, Some(10));
        assert_eq!(cfg.recent_save_path.as_deref(), Some("/save"));

        apply_transfer_update(
            &mut cfg,
            &UpdateTransferConfigRequest {
                default_behavior: None,
                recent_save_fs_id: None,
                recent_save_path: None,
            },
        );
        assert_eq!(cfg.default_behavior, "transfer_and_download");
        assert_eq!(cfg.recent_save_fs_id, Some(10));
        assert_eq!(cfg.recent_save_path.as_deref(), Some("/save"));
    }

    #[test]
    fn notification_test_requires_active_channel_before_validation() {
        let cfg = NotificationConfig::default();
        let err = validate_test_notification(&cfg).unwrap_err();
        assert_eq!(err.code, crate::core::CoreErrorCode::InvalidArgument);
        assert_eq!(err.message, "请至少启用一个通知渠道（Webhook 或 Gotify）");

        let mut cfg = NotificationConfig::default();
        cfg.webhook.enabled = true;
        cfg.webhook.url = "bad".to_string();
        let err = validate_test_notification(&cfg).unwrap_err();
        assert!(
            err.message.starts_with("消息通知配置校验失败: "),
            "{}",
            err.message
        );

        cfg.webhook.url = "http://127.0.0.1:1/hook".to_string();
        assert!(validate_test_notification(&cfg).is_ok());
    }

    #[test]
    fn notification_test_success_requires_non_empty_all_success() {
        let ok = ChannelSendResult {
            channel: "webhook".to_string(),
            success: true,
            error: None,
        };
        let bad = ChannelSendResult {
            channel: "gotify".to_string(),
            success: false,
            error: Some("denied".to_string()),
        };
        assert!(!notification_test_success(&[]));
        assert!(notification_test_success(&[ok.clone()]));
        assert!(!notification_test_success(&[ok, bad]));
    }

    #[test]
    fn absolute_path_validation_rejects_relative_paths() {
        assert_eq!(
            validate_absolute_path("relative/dir").unwrap_err(),
            "路径必须是绝对路径"
        );
        let base = std::env::current_dir().unwrap();
        assert_eq!(
            validate_absolute_path(&base.to_string_lossy()).unwrap(),
            base
        );
    }

    #[test]
    fn fallback_effective_config_reads_global_download_and_upload_fields() {
        let mut cfg = AppConfig::default();
        cfg.download.max_global_threads = 3;
        cfg.download.max_concurrent_tasks = 4;
        cfg.download.max_retries = 5;
        cfg.upload.max_global_threads = 6;
        cfg.upload.max_concurrent_tasks = 7;
        cfg.upload.max_retries = 8;
        assert_eq!(fallback_effective_config(&cfg), (3, 4, 5, 6, 7, 8));
    }

    #[tokio::test]
    async fn proxy_test_connection_validates_before_network_probe() {
        let err = test_proxy_connection(ProxyConfig::default())
            .await
            .unwrap_err();
        assert_eq!(err.code, crate::core::CoreErrorCode::InvalidArgument);
        assert_eq!(err.message, "代理类型不能为 none");

        let mut proxy = ProxyConfig::default();
        proxy.proxy_type = ProxyType::Http;
        let err = test_proxy_connection(proxy).await.unwrap_err();
        assert_eq!(err.message, "代理配置验证失败: 代理主机地址不能为空");
    }
}

#[cfg(test)]
mod regex_preset_update_tests {
    use super::*;

    fn stored() -> ShareSyncConfig {
        ShareSyncConfig {
            exclude_preset_rules: vec!["*.nfo".into()],
            exclude_regex_preset_rules: vec!["^/股票/按月归档/2025.*$".into()],
        }
    }

    /// 按旧客户端的方式构造请求：完整配置 JSON 但删掉新字段。
    fn raw_without_regex_field() -> serde_json::Value {
        let mut raw = serde_json::to_value(AppConfig::default()).unwrap();
        raw.get_mut("share_sync")
            .and_then(|v| v.as_object_mut())
            .expect("share_sync 必须存在")
            .remove("exclude_regex_preset_rules");
        raw
    }

    fn set_regex_presets(raw: &mut serde_json::Value, value: serde_json::Value) {
        raw["share_sync"]["exclude_regex_preset_rules"] = value;
    }

    fn parse(raw: &serde_json::Value) -> AppConfig {
        serde_json::from_value(raw.clone()).unwrap()
    }

    #[test]
    fn missing_field_preserves_stored_regex_presets() {
        let raw = raw_without_regex_field();
        let mut cfg = parse(&raw);
        preserve_missing_regex_presets(&raw, &mut cfg, &stored());
        assert_eq!(
            cfg.share_sync.exclude_regex_preset_rules,
            vec!["^/股票/按月归档/2025.*$".to_string()]
        );
    }

    #[test]
    fn missing_field_keeps_glob_presets_from_request() {
        let mut raw = raw_without_regex_field();
        raw["share_sync"]["exclude_preset_rules"] = serde_json::json!(["*.tmp"]);
        let mut cfg = parse(&raw);
        preserve_missing_regex_presets(&raw, &mut cfg, &stored());
        assert_eq!(
            cfg.share_sync.exclude_preset_rules,
            vec!["*.tmp".to_string()]
        );
        assert_eq!(cfg.share_sync.exclude_regex_preset_rules.len(), 1);
    }

    #[test]
    fn explicit_empty_list_clears_regex_presets() {
        let mut raw = raw_without_regex_field();
        set_regex_presets(&mut raw, serde_json::json!([]));
        let mut cfg = parse(&raw);
        preserve_missing_regex_presets(&raw, &mut cfg, &stored());
        assert!(cfg.share_sync.exclude_regex_preset_rules.is_empty());
    }

    #[test]
    fn explicit_list_replaces_regex_presets() {
        let mut raw = raw_without_regex_field();
        set_regex_presets(&mut raw, serde_json::json!(["^/基金/.*$"]));
        let mut cfg = parse(&raw);
        preserve_missing_regex_presets(&raw, &mut cfg, &stored());
        assert_eq!(
            cfg.share_sync.exclude_regex_preset_rules,
            vec!["^/基金/.*$".to_string()]
        );
    }

    #[test]
    fn invalid_regex_presets_are_rejected_before_save() {
        let mut raw = raw_without_regex_field();
        set_regex_presets(&mut raw, serde_json::json!(["("]));
        let mut cfg = parse(&raw);
        preserve_missing_regex_presets(&raw, &mut cfg, &stored());
        let err = cfg.share_sync.validate().unwrap_err();
        assert!(err.contains("正则"), "{err}");
    }
}
