//! 认证域 Core 用例：二维码登录、扫码状态轮询（含整套登录编排）、当前用户、Cookie 登录。
//!
//! 由 `server/handlers/auth.rs` 的业务编排迁入；handler 只保留 Axum 提取与旧响应映射。
//! 约定：
//! - DTO 均 Serialize + Deserialize，可与 HTTP 线缆 / FFI JSON 互转；
//! - 统一返回 `CoreResult<T>`，错误 message 即旧 `ApiResponse.message`（HTTP 适配器按
//!   `CoreErrorCode` 还原 400/401/500 业务码，HTTP 状态仍为 200）；
//! - 在本文件内用 `impl Core { ... }` 暴露用例方法（内部通过 `self.state()` 访问引擎）。
//!
//! 迁移清单（与 handlers/auth.rs 对应）：generate_qrcode / qrcode_status /
//! get_current_user / cookie_login（logout 已在 core::accounts 中）。

use crate::auth::{CookieLoginAuth, QRCode, QRCodeStatus, UserAuth};
use crate::common::ProxyType;
use crate::core::accounts::add_account_and_activate;
use crate::core::{Core, CoreError, CoreResult};
use crate::server::AppState;
use crate::transfer::TransferManager;
use crate::uploader::UploadManager;
use serde::{Deserialize, Serialize};
use std::sync::Arc;
use tracing::{error, info, warn};

// ============================================================================
// DTO
// ============================================================================

/// 对外展示的用户信息（脱敏）。
///
/// 字段与 `crate::auth::PublicUserInfo` 完全一致，额外实现 `Deserialize` 以供 Core DTO
/// 往返 / FFI 映射使用（`PublicUserInfo` 目前仅 `Serialize`，本轮不改 `auth/types.rs`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AuthUserInfo {
    pub uid: u64,
    pub username: String,
    pub nickname: Option<String>,
    pub avatar_url: Option<String>,
    pub vip_type: Option<u32>,
    pub vip_level: Option<u32>,
    pub total_space: Option<u64>,
    pub used_space: Option<u64>,
    pub login_time: i64,
}

impl From<&UserAuth> for AuthUserInfo {
    fn from(user: &UserAuth) -> Self {
        Self {
            uid: user.uid,
            username: user.username.clone(),
            nickname: user.nickname.clone(),
            avatar_url: user.avatar_url.clone(),
            vip_type: user.vip_type,
            vip_level: user.vip_level,
            total_space: user.total_space,
            used_space: user.used_space,
            login_time: user.login_time,
        }
    }
}

impl From<&crate::auth::PublicUserInfo> for AuthUserInfo {
    fn from(user: &crate::auth::PublicUserInfo) -> Self {
        Self {
            uid: user.uid,
            username: user.username.clone(),
            nickname: user.nickname.clone(),
            avatar_url: user.avatar_url.clone(),
            vip_type: user.vip_type,
            vip_level: user.vip_level,
            total_space: user.total_space,
            used_space: user.used_space,
            login_time: user.login_time,
        }
    }
}

impl From<AuthUserInfo> for crate::auth::PublicUserInfo {
    fn from(user: AuthUserInfo) -> Self {
        Self {
            uid: user.uid,
            username: user.username,
            nickname: user.nickname,
            avatar_url: user.avatar_url,
            vip_type: user.vip_type,
            vip_level: user.vip_level,
            total_space: user.total_space,
            used_space: user.used_space,
            login_time: user.login_time,
        }
    }
}

impl From<&AuthUserInfo> for crate::auth::PublicUserInfo {
    fn from(user: &AuthUserInfo) -> Self {
        Self {
            uid: user.uid,
            username: user.username.clone(),
            nickname: user.nickname.clone(),
            avatar_url: user.avatar_url.clone(),
            vip_type: user.vip_type,
            vip_level: user.vip_level,
            total_space: user.total_space,
            used_space: user.used_space,
            login_time: user.login_time,
        }
    }
}

/// 生成登录二维码结果（线与 HTTP / FFI 均与 `crate::auth::QRCode` 一致）。
///
/// `image_base64` 是带前缀的 data URI：`data:image/png;base64,<PNG base64>`。
pub type GenerateQrCodeOutcome = QRCode;

/// 查询扫码状态结果（与旧 `QRCodeStatusResponse` 完全相同的 tagged JSON）。
///
/// 序列化形状：`{"status":"waiting"}` / `{"status":"scanned"}` /
/// `{"status":"success","user":{...}}` / `{"status":"expired"}` /
/// `{"status":"failed","reason":"..."}`。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "status", rename_all = "lowercase")]
pub enum QrCodePollOutcome {
    Waiting,
    Scanned,
    Success { user: AuthUserInfo },
    Expired,
    Failed { reason: String },
}

impl From<&QRCodeStatus> for QrCodePollOutcome {
    fn from(status: &QRCodeStatus) -> Self {
        match status {
            QRCodeStatus::Waiting => Self::Waiting,
            QRCodeStatus::Scanned => Self::Scanned,
            QRCodeStatus::Success { user, .. } => Self::Success {
                user: AuthUserInfo::from(user),
            },
            QRCodeStatus::Expired => Self::Expired,
            QRCodeStatus::Failed { reason } => Self::Failed {
                reason: reason.clone(),
            },
        }
    }
}

/// 当前活跃用户查询结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CurrentUserOutcome {
    pub user: AuthUserInfo,
}

/// Cookie 登录结果。
///
/// `warmup_ok` 表示最终内存用户的 `panpsc` 与 `csrf_token` 均已获得；`message` 为旧接口
/// 成功响应的提示文案。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CookieLoginOutcome {
    pub user: AuthUserInfo,
    pub message: String,
    pub warmup_ok: bool,
}

// ============================================================================
// 用例
// ============================================================================

/// 生成登录二维码。
pub async fn generate_qrcode(state: &AppState) -> CoreResult<GenerateQrCodeOutcome> {
    info!("API: 生成登录二维码");

    match state.qrcode_auth.read().await.generate_qrcode().await {
        Ok(qrcode) => {
            info!("二维码生成成功: sign={}", qrcode.sign);
            Ok(qrcode)
        }
        Err(e) => {
            error!("二维码生成失败: {}", e);
            Err(CoreError::internal(format!(
                "Failed to generate QR code: {}",
                e
            )))
        }
    }
}

/// 查询扫码状态；`add = true` 时跳过「已有活跃账号」防呆短路。
///
/// 扫码成功后的整套登录编排（会话保存、预热、Manager 构造与注册、后台服务启动、
/// 账号激活与广播）全部在本函数内完成；原实现中「不阻断登录」的失败仍只记日志并返回
/// 当前扫码状态。
pub async fn qrcode_status(
    state: &AppState,
    sign: &str,
    add: bool,
) -> CoreResult<QrCodePollOutcome> {
    info!("API: 查询扫码状态: sign={}", sign);

    // 防呆：检查是否已有有效的活跃账号会话
    // 从 active_uid → AccountManager 取，不再读 legacy session.json
    //
    // 注意：添加账号模式（add=true）下用户本就已有活跃账号，必须跳过此短路，
    // 否则会在尚未扫码时直接用旧账号返回 Success，误报"账号添加成功"。
    if !add {
        if let Some(user) = state.active_user_auth().await {
            info!(
                "检测到已有活跃账号: UID={}, 验证 BDUSS 有效性...",
                user.uid
            );

            match state.qrcode_auth.read().await.verify_bduss(&user.bduss).await {
                Ok(true) => {
                    info!("✅ BDUSS 仍然有效，直接返回登录成功状态");

                    // 确保活跃账号客户端已初始化
                    let client_initialized = state.active_client().await.is_some();
                    if !client_initialized {
                        info!("🔄 客户端未初始化，开始初始化用户资源...");
                        if let Err(e) = state.load_initial_session().await {
                            error!("❌ 初始化用户资源失败: {}", e);
                        } else {
                            info!("✅ 用户资源初始化成功");
                        }
                    }

                    // 直接返回 Success 状态（脱敏，不回传凭证）
                    return Ok(QrCodePollOutcome::Success {
                        user: AuthUserInfo::from(&user),
                    });
                }
                Ok(false) => {
                    warn!("⚠️ 持久化的 BDUSS 已失效，继续扫码流程");
                    // BDUSS 失效不再触发 session.json 清除：legacy session 已被
                    // accounts.json 取代，由 set_active_uid / force_delete 等专用路径
                    // 处理凭据失效。
                }
                Err(e) => {
                    warn!("⚠️ BDUSS 验证出错: {}，继续扫码流程", e);
                }
            }
        }
    }

    match state.qrcode_auth.read().await.poll_status(sign).await {
        Ok(status) => {
            // 如果登录成功，保存会话并初始化用户资源
            if let QRCodeStatus::Success { ref user, .. } = status {
                info!(
                    "检测到登录成功，准备保存会话: UID={}, 用户名={}",
                    user.uid, user.username
                );
                let mut session = state.session_manager.lock().await;

                // 先保存基本会话信息
                if let Err(e) = session.save_session(user).await {
                    error!("❌ 保存会话失败: {}", e);
                    return Ok((&status).into());
                }

                info!(
                    "✅ 会话保存成功: UID={}, BDUSS长度={}",
                    user.uid,
                    user.bduss.len()
                );

                // 初始化用户资源（网盘客户端和下载管理器）
                *state.current_user.write().await = Some(user.clone());

                // 初始化网盘客户端
                let config_guard = state.config.read().await;
                let proxy_config = if config_guard.network.proxy.proxy_type != ProxyType::None {
                    Some(config_guard.network.proxy.clone())
                } else {
                    None
                };
                drop(config_guard);

                // 设置代理回退管理器的用户代理配置
                state
                    .fallback_mgr
                    .set_user_proxy_config(proxy_config.clone())
                    .await;

                let fallback_for_client = if proxy_config.is_some() {
                    Some(Arc::clone(&state.fallback_mgr))
                } else {
                    None
                };
                let client = match crate::netdisk::NetdiskClient::new_with_proxy(
                    user.clone(),
                    proxy_config.as_ref(),
                    fallback_for_client.clone(),
                ) {
                    Ok(c) => c,
                    Err(e) => {
                        error!("初始化网盘客户端失败: {}", e);
                        return Ok((&status).into());
                    }
                };

                // 执行预热并保存预热 Cookie
                info!("登录成功,开始预热会话...");
                let mut updated_user = user.clone();
                match client.warmup_and_get_cookies().await {
                    Ok((panpsc, csrf_token, bdstoken, stoken)) => {
                        info!("预热成功,保存预热 Cookie 到 session.json");
                        if panpsc.is_some() {
                            updated_user.panpsc = panpsc;
                        }
                        if csrf_token.is_some() {
                            updated_user.csrf_token = csrf_token;
                        }
                        updated_user.bdstoken = bdstoken;
                        // 预热时下发的 STOKEN 优先于登录时获取的
                        if stoken.is_some() {
                            updated_user.stoken = stoken;
                        }

                        // 更新内存和持久化
                        *state.current_user.write().await = Some(updated_user.clone());
                        if let Err(e) = session.save_session(&updated_user).await {
                            error!("保存预热 Cookie 失败: {}", e);
                        }
                    }
                    Err(e) => {
                        warn!("预热失败(继续使用未预热的客户端): {}", e);
                    }
                }

                let client_arc = Arc::new(client.clone());
                *state.netdisk_client.write().await = Some(client.clone());

                // 初始化下载管理器
                //
                // 用账号 `custom_config` 推算 effective 配置覆盖全局值。
                let config = state.config.read().await;
                let download_dir = config.download.download_dir.clone();
                let cc = &updated_user.custom_config;
                let vip =
                    crate::downloader::budget_scheduler::VipType::from_raw(updated_user.vip_type);
                let recommended_threads = match vip {
                    crate::downloader::budget_scheduler::VipType::Normal => {
                        config.multi_account_vip_recommended.normal.threads
                    }
                    crate::downloader::budget_scheduler::VipType::Vip => {
                        config.multi_account_vip_recommended.vip.threads
                    }
                    crate::downloader::budget_scheduler::VipType::Svip => {
                        config.multi_account_vip_recommended.svip.threads
                    }
                };
                let max_global_threads = if cc.auto_apply_recommended {
                    recommended_threads
                } else {
                    cc.download.max_global_threads
                };
                let max_concurrent_tasks = cc.download.max_concurrent_tasks;
                let max_retries = cc.download.max_retries;
                let up_threads = if cc.auto_apply_recommended {
                    recommended_threads
                } else {
                    cc.upload.max_global_threads
                };
                let mut upload_config = config.upload.clone();
                upload_config.max_global_threads = up_threads;
                upload_config.max_concurrent_tasks = cc.upload.max_concurrent_tasks;
                upload_config.max_retries = cc.upload.max_retries;
                let transfer_config = config.transfer.clone();
                drop(config);

                // 获取持久化管理器引用
                let pm_arc = Arc::clone(&state.persistence_manager);

                // 🔥 BudgetScheduler + decrypt_semaphore 由 `new_for_account` 构造时直接注入。
                match crate::downloader::DownloadManager::new_for_account(
                    updated_user.clone(),
                    download_dir,
                    max_global_threads,
                    max_concurrent_tasks,
                    max_retries,
                    proxy_config.as_ref(),
                    fallback_for_client,
                    Arc::clone(&state.budget_scheduler),
                    Arc::clone(&state.decrypt_semaphore),
                ) {
                    Ok(mut manager) => {
                        // 设置持久化管理器
                        manager.set_persistence_manager(Arc::clone(&pm_arc));

                        // owner_uid 已在 `new_for_account` 构造时由 `updated_user.uid` 直接注入

                        // 🔥 多账号：将活跃账号 UID 写入持久化管理器，
                        // 使后续所有 register_* 写入的元数据自动带上 owner_uid。
                        pm_arc.lock().await.set_owner_uid(updated_user.uid);
                        info!("PersistenceManager owner_uid 已设置: {}", updated_user.uid);

                        // 设置 WebSocket 管理器
                        manager.set_ws_manager(Arc::clone(&state.ws_manager)).await;

                        // 🔥 SAFETY 断言（chunk-level）+ budget acquire 在 spawn_chunk_download 默认启用。

                        let manager_arc = Arc::new(manager);

                        // 🔥 启动 auto_requeue 消费循环
                        // （否则 scheduler 失败/抢占/重排时 requeue_rx 无人消费，任务卡住）
                        Arc::clone(&manager_arc).start_auto_requeue_consumer().await;

                        // 设置文件夹下载管理器的依赖
                        state
                            .folder_download_manager
                            .set_download_manager(Arc::clone(&manager_arc))
                            .await;
                        state
                            .folder_download_manager
                            .set_netdisk_client(client_arc)
                            .await;

                        // 设置文件夹下载管理器的 WAL 目录
                        let wal_dir = pm_arc.lock().await.wal_dir().clone();
                        state.folder_download_manager.set_wal_dir(wal_dir).await;

                        // 设置文件夹下载管理器的持久化管理器（用于加载历史文件夹）
                        state
                            .folder_download_manager
                            .set_persistence_manager(Arc::clone(&pm_arc))
                            .await;

                        // 设置文件夹下载管理器的 WebSocket 管理器
                        state
                            .folder_download_manager
                            .set_ws_manager(Arc::clone(&state.ws_manager))
                            .await;

                        // 设置下载管理器对文件夹管理器的引用（用于回收借调槽位）
                        manager_arc
                            .set_folder_manager(Arc::clone(&state.folder_download_manager))
                            .await;

                        info!("✅ 下载管理器初始化成功");

                        // 初始化上传管理器（使用配置参数）
                        // 🔥 BudgetScheduler 由 `new_for_account` 构造时直接注入。
                        let config_dir = std::path::Path::new("config");
                        let upload_manager = UploadManager::new_for_account(
                            client.clone(),
                            &updated_user,
                            &upload_config,
                            Arc::clone(&state.budget_scheduler),
                            config_dir,
                        );
                        let upload_manager_arc = Arc::new(upload_manager);

                        // 设置上传管理器的持久化管理器
                        upload_manager_arc
                            .set_persistence_manager(Arc::clone(&pm_arc))
                            .await;

                        // 设置上传管理器的 WebSocket 管理器
                        upload_manager_arc
                            .set_ws_manager(Arc::clone(&state.ws_manager))
                            .await;

                        // 🔥 SAFETY 断言 + budget acquire 在 spawn_chunk_upload 默认启用。

                        // 🔥 设置备份记录管理器（用于文件夹名加密映射）
                        upload_manager_arc
                            .set_backup_record_manager(Arc::clone(&state.backup_record_manager))
                            .await;

                        info!("✅ 上传管理器初始化成功");

                        // 初始化转存管理器
                        let mut transfer_manager = TransferManager::new(
                            Arc::new(std::sync::RwLock::new(client)),
                            transfer_config,
                            Arc::clone(&state.config),
                        );
                        // 🔥 多账号：注入 owner_uid，使后续所有 TransferTask::new(...)
                        // 链调 .with_owner_uid(self.owner_uid) 能写入正确归属（之前默认 0）
                        transfer_manager
                            .set_owner_uid(crate::auth::Uid::new(updated_user.uid));
                        let transfer_manager_arc = Arc::new(transfer_manager);

                        // 设置下载管理器（用于自动下载功能）
                        transfer_manager_arc
                            .set_download_manager(Arc::clone(&manager_arc))
                            .await;

                        // 设置文件夹下载管理器（用于自动下载文件夹）
                        transfer_manager_arc
                            .set_folder_download_manager(Arc::clone(
                                &state.folder_download_manager,
                            ))
                            .await;

                        // 设置转存管理器的持久化管理器
                        transfer_manager_arc
                            .set_persistence_manager(Arc::clone(&pm_arc))
                            .await;

                        // 设置转存管理器的 WebSocket 管理器
                        transfer_manager_arc
                            .set_ws_manager(Arc::clone(&state.ws_manager))
                            .await;

                        info!("✅ 转存管理器初始化成功");

                        // 🔥 多账号 per-uid Manager 池注入
                        // 登录后活跃账号的 3 个 Manager 同步插入 DashMap 池。
                        state.register_account_managers(
                            crate::auth::Uid::new(updated_user.uid),
                            Arc::clone(&manager_arc),
                            Arc::clone(&upload_manager_arc),
                            Arc::clone(&transfer_manager_arc),
                        );

                        // 🔥 把 per-uid manager 池注入到 FolderDownloadManager
                        // （否则 fresh login / 新账号场景 pool miss → fallback 到单例错误归并）。
                        // 同时初始化 ScanManager 并注入 upload manager 池
                        // （否则 fresh login 后 /uploads/folder 报"扫描管理器未初始化"）。
                        state
                            .folder_download_manager
                            .set_download_manager_pool(Arc::clone(&state.download_managers))
                            .await;
                        info!("✅ FolderDownloadManager per-uid 下载池已注入");

                        // 初始化扫描管理器（如尚未存在）+ 注入 upload manager 池
                        {
                            let scan_already_set = state.scan_manager.read().await.is_some();
                            if !scan_already_set {
                                let max_pending = state
                                    .config
                                    .read()
                                    .await
                                    .scan
                                    .max_pending_tasks;
                                let wal_dir = pm_arc.lock().await.wal_dir().clone();
                                let scan_mgr = crate::uploader::ScanManager::new_with_owner(
                                    Arc::clone(&upload_manager_arc),
                                    Arc::clone(&state.ws_manager),
                                    Arc::clone(&state.memory_monitor),
                                    wal_dir,
                                    max_pending,
                                    Some(crate::auth::Uid::new(updated_user.uid)),
                                );
                                scan_mgr
                                    .set_upload_manager_pool(Arc::clone(&state.upload_managers))
                                    .await;
                                *state.scan_manager.write().await = Some(Arc::new(scan_mgr));
                                info!("✅ 扫描管理器已初始化（含 per-uid upload 池）");
                            } else if let Some(scan_mgr) =
                                state.scan_manager.read().await.as_ref().cloned()
                            {
                                // 已存在 → 重新注入最新池（幂等）
                                scan_mgr
                                    .set_upload_manager_pool(Arc::clone(&state.upload_managers))
                                    .await;
                                info!("✅ ScanManager per-uid upload 池已刷新");
                            }
                        }

                        // 启动 WebSocket 批量发送器
                        Arc::clone(&state.ws_manager).start_batch_sender();
                        info!("✅ WebSocket 批量发送器已启动");

                        // 🔥 启动内存监控器
                        Arc::clone(&state.memory_monitor).start();
                        info!("✅ 内存监控器已启动");

                        // 🔥 初始化自动备份管理器
                        state.init_autobackup_manager().await;
                        info!("✅ 自动备份管理器初始化完成");

                        // 🔥 autobackup 提供 encryption_config_store 后，
                        // 统一为所有 per-uid manager 注入运行时依赖
                        // （folder_manager / snapshot / encryption_config_store / sender 共享）
                        let registered_uids: Vec<crate::auth::Uid> = state
                            .download_managers
                            .iter()
                            .map(|e| *e.key())
                            .collect();
                        for uid in registered_uids {
                            if let Err(e) = state.wire_manager_runtime_deps_for_uid(uid).await {
                                warn!(
                                    "登录后 uid={} wire_manager_runtime_deps 失败（继续）: {}",
                                    uid.raw(),
                                    e
                                );
                            }
                        }

                        // 🔥 初始化分享同步管理器
                        state.init_share_sync_manager().await;
                        info!("✅ 分享同步管理器初始化完成");

                        // 🔥 初始化离线下载监听服务
                        state.init_cloud_dl_monitor().await;
                        info!("✅ 离线下载监听服务初始化完成");

                        // 🔥 登录成功后激活账号 + 广播事件
                        if let Err(e) = add_account_and_activate(state, updated_user.clone()).await
                        {
                            error!("qrcode_status add_account_and_activate 失败: {}", e);
                        }
                    }
                    Err(e) => {
                        error!("❌ 初始化下载管理器失败: {}", e);
                    }
                }
            }

            Ok((&status).into())
        }
        Err(e) => {
            error!("查询扫码状态失败: {}", e);
            Err(CoreError::internal(format!(
                "Failed to poll status: {}",
                e
            )))
        }
    }
}

/// 获取当前活跃用户信息（脱敏）。
///
/// - 无活跃账号 → `NotAuthenticated`（旧 API code=401, "Not logged in"）；
/// - BDUSS 明确失效 → `SessionExpired`（旧 API code=401, "Session expired, please login again"）；
/// - BDUSS 校验出错（可能网络问题）→ 与旧实现一致，暂时允许通过并返回用户信息；
/// - 客户端未初始化时尝试 `load_initial_session`，失败只记日志、不影响返回。
pub async fn get_current_user(state: &AppState) -> CoreResult<CurrentUserOutcome> {
    info!("🔍 API: 获取当前用户信息");

    // 从 active_uid → AccountManager 取活跃账号
    let user = match state.active_user_auth().await {
        Some(u) => u,
        None => {
            warn!("❌ 未找到活跃账号，用户未登录");
            return Err(CoreError::not_authenticated("Not logged in"));
        }
    };

    info!(
        "✅ 找到活跃账号: UID={}, 用户名={}",
        user.uid, user.username
    );

    // 验证 BDUSS 是否仍然有效
    match state
        .qrcode_auth
        .read()
        .await
        .verify_bduss(&user.bduss)
        .await
    {
        Ok(true) => {
            // BDUSS 有效，检查活跃账号客户端是否已初始化
            info!("BDUSS 验证通过");

            let client_initialized = state.active_client().await.is_some();
            if !client_initialized {
                info!("🔄 检测到客户端未初始化，开始初始化用户资源...");
                if let Err(e) = state.load_initial_session().await {
                    error!("❌ 初始化用户资源失败: {}", e);
                    // 初始化失败不影响返回用户信息
                } else {
                    info!("✅ 用户资源初始化成功");
                }
            }

            Ok(CurrentUserOutcome {
                user: AuthUserInfo::from(&user),
            })
        }
        Ok(false) => {
            // BDUSS 已失效。这里只标记会话过期，账号删除/切换由调用方按需触发。
            warn!("BDUSS 已失效 uid={}", user.uid);
            Err(CoreError::session_expired(
                "Session expired, please login again",
            ))
        }
        Err(e) => {
            // 验证失败（可能是网络问题），暂时允许通过
            warn!("BDUSS 验证失败: {}，暂时允许通过", e);
            Ok(CurrentUserOutcome {
                user: AuthUserInfo::from(&user),
            })
        }
    }
}

const COOKIE_LOGIN_MSG_WARMUP_OK: &str = "登录成功，预热完成";
const COOKIE_LOGIN_MSG_WARMUP_FAILED: &str = "登录成功（预热失败，可能为网络问题）。文件浏览和下载正常；创建文件夹、上传等操作可能受影响，可尝试重新登录";
const COOKIE_LOGIN_MSG_NO_PTOKEN: &str = "登录成功（未预热）。文件浏览和下载可正常使用；创建文件夹、上传、转存到新目录等操作需要预热（bdstoken），可能失败。建议从浏览器 Network 请求头复制包含 PTOKEN 的完整 Cookie 以获得完整功能";

/// Cookie 登录：解析/校验 Cookie → 保存会话 → 注册并激活账号 → `load_initial_session`
/// → 组装成功/预热提示消息。
///
/// - 空 Cookie → `InvalidArgument`（旧 API code=400, "cookies 字段不能为空"）；
/// - 客户端创建失败 → `Internal`（旧 API code=500, "创建客户端失败: {e}"）；
/// - Cookie 解析/BDUSS 校验失败 → `InvalidArgument`（旧 API code=400, "{e}"）；
/// - 保存会话失败 → `Internal`（旧 API code=500, "保存会话失败: {e}"）；
/// - `add_account_and_activate` / `load_initial_session` 失败只记日志、不阻断登录。
pub async fn cookie_login(state: &AppState, cookies: &str) -> CoreResult<CookieLoginOutcome> {
    info!("API: Cookie 登录");

    if cookies.trim().is_empty() {
        return Err(CoreError::invalid_argument("cookies 字段不能为空"));
    }

    // 读取当前代理配置
    let proxy_config = {
        let config_guard = state.config.read().await;
        if config_guard.network.proxy.proxy_type != ProxyType::None {
            Some(config_guard.network.proxy.clone())
        } else {
            None
        }
    };

    // 创建 Cookie 登录客户端（复用代理配置）
    let cookie_auth = match CookieLoginAuth::new_with_proxy(proxy_config.as_ref()) {
        Ok(a) => a,
        Err(e) => {
            error!("创建 Cookie 登录客户端失败: {}", e);
            return Err(CoreError::internal(format!("创建客户端失败: {}", e)));
        }
    };

    // 解析 Cookie 并验证 BDUSS
    let user = match cookie_auth.login_with_cookies(cookies).await {
        Ok(u) => u,
        Err(e) => {
            error!("Cookie 登录失败: {}", e);
            return Err(CoreError::invalid_argument(format!("{}", e)));
        }
    };

    info!(
        "Cookie 验证成功: UID={}, 用户名={}，开始初始化会话...",
        user.uid, user.username
    );

    // 保存会话（先释放锁再调用 load_initial_session，避免死锁）
    {
        let mut session = state.session_manager.lock().await;
        if let Err(e) = session.save_session(&user).await {
            error!("保存会话失败: {}", e);
            return Err(CoreError::internal(format!("保存会话失败: {}", e)));
        }
        *state.current_user.write().await = Some(user.clone());
        info!("✅ 会话保存成功");
    } // session 锁在此释放

    // 记录 PTOKEN 是否存在（用于后续判断预热是否可能成功）
    let has_ptoken = user.ptoken.is_some();

    if !has_ptoken {
        warn!("Cookie 中缺少 PTOKEN，预热将被跳过 → panpsc/csrf_token/bdstoken 无法获取，转存等功能不可用");
    }

    // 🔥 登录成功后注册到 AccountManager + 切换活跃账号 + 广播事件
    if let Err(e) = add_account_and_activate(state, user.clone()).await {
        error!("add_account_and_activate 失败: {}", e);
    }

    // 复用 load_initial_session 完成完整初始化：
    //   - 创建 NetdiskClient（含代理）
    //   - 执行预热（获取 PANPSC / csrfToken / bdstoken）
    //   - 初始化下载/上传/转存管理器
    //   - 恢复持久化任务
    //   - 启动 WebSocket / 内存监控 / 自动备份 / 离线下载监听
    if let Err(e) = state.load_initial_session().await {
        error!("初始化用户资源失败: {}", e);
        // 不阻断登录——会话已保存，用户可重试或刷新页面
    } else {
        info!("✅ Cookie 登录后初始化完成");
    }

    // 返回最新内存中的用户信息（包含预热后更新的字段）
    let final_user = state
        .current_user
        .read()
        .await
        .clone()
        .unwrap_or(user);

    // 根据预热结果决定响应 message
    let warmup_ok = final_user.panpsc.is_some() && final_user.csrf_token.is_some();
    let message = cookie_login_message(has_ptoken, warmup_ok).to_string();

    if warmup_ok {
        info!("✅ Cookie 登录完成，预热成功: UID={}", final_user.uid);
    } else {
        warn!(
            "⚠️ Cookie 登录完成，但预热未成功: ptoken={}, panpsc={}",
            has_ptoken,
            final_user.panpsc.is_some()
        );
    }

    Ok(CookieLoginOutcome {
        user: AuthUserInfo::from(&final_user),
        message,
        warmup_ok,
    })
}

/// 旧 `cookie_login` 的三段式提示文案（纯函数，便于单测）。
fn cookie_login_message(has_ptoken: bool, warmup_ok: bool) -> &'static str {
    if warmup_ok {
        COOKIE_LOGIN_MSG_WARMUP_OK
    } else if !has_ptoken {
        COOKIE_LOGIN_MSG_NO_PTOKEN
    } else {
        COOKIE_LOGIN_MSG_WARMUP_FAILED
    }
}

// ============================================================================
// Core 门面（FFI / 后续宿主直接调用；均带 `ensure_running` 守卫）
// ============================================================================

impl Core {
    /// `POST /api/v1/auth/qrcode/generate`
    pub async fn generate_qrcode(&self) -> CoreResult<GenerateQrCodeOutcome> {
        self.ensure_running()?;
        generate_qrcode(self.state()).await
    }

    /// `GET /api/v1/auth/qrcode/status?sign=...&add=...`
    pub async fn qrcode_status(&self, sign: &str, add: bool) -> CoreResult<QrCodePollOutcome> {
        self.ensure_running()?;
        qrcode_status(self.state(), sign, add).await
    }

    /// `GET /api/v1/auth/user`
    pub async fn get_current_user(&self) -> CoreResult<CurrentUserOutcome> {
        self.ensure_running()?;
        get_current_user(self.state()).await
    }

    /// `POST /api/v1/auth/cookie/login`
    pub async fn cookie_login(&self, cookies: &str) -> CoreResult<CookieLoginOutcome> {
        self.ensure_running()?;
        cookie_login(self.state(), cookies).await
    }
}

// ============================================================================
// 单测（DTO 线缆兼容 + 纯逻辑）
// ============================================================================

#[cfg(test)]
mod tests {
    use super::*;
    use crate::auth::{CookieLoginApiRequest, PublicUserInfo, QRCodeStatusResponse};

    fn sample_user() -> UserAuth {
        let mut user = UserAuth::new_with_details(
            10001,
            "tester".to_string(),
            "SECRET_BDUSS".to_string(),
            Some("昵称".to_string()),
            Some("https://example.invalid/avatar.png".to_string()),
            Some(2),
            Some(1_000_000),
            Some(123_456),
        );
        user.vip_level = Some(7);
        user.stoken = Some("SECRET_STOKEN".to_string());
        user.ptoken = Some("SECRET_PTOKEN".to_string());
        user.panpsc = Some("SECRET_PANPSC".to_string());
        user.csrf_token = Some("SECRET_CSRF".to_string());
        user.bdstoken = Some("SECRET_BDSTOKEN".to_string());
        user.cookies = Some("BDUSS=SECRET_BDUSS".to_string());
        user.login_time = 1_700_000_000;
        user
    }

    #[test]
    fn qr_poll_outcome_matches_legacy_response_wire_shape_for_all_states() {
        let user = sample_user();
        let statuses = vec![
            QRCodeStatus::Waiting,
            QRCodeStatus::Scanned,
            QRCodeStatus::Expired,
            QRCodeStatus::Failed {
                reason: "二维码已失效".to_string(),
            },
            QRCodeStatus::Success {
                user: user.clone(),
                token: "SECRET_TOKEN".to_string(),
            },
        ];
        for status in &statuses {
            let outcome = QrCodePollOutcome::from(status);
            let legacy = QRCodeStatusResponse::from(status);
            let outcome_json = serde_json::to_value(&outcome).unwrap();
            let legacy_json = serde_json::to_value(&legacy).unwrap();
            assert_eq!(
                outcome_json, legacy_json,
                "Core DTO 必须与旧 QRCodeStatusResponse 线缆 JSON 完全一致: {status:?}"
            );
            let text = serde_json::to_string(&outcome).unwrap();
            assert!(!text.contains("SECRET"), "不得泄露凭证: {text}");
        }
    }

    #[test]
    fn qr_poll_outcome_tag_values_are_lowercase() {
        let json = |o: QrCodePollOutcome| serde_json::to_value(o).unwrap();
        assert_eq!(json(QrCodePollOutcome::Waiting), serde_json::json!({"status": "waiting"}));
        assert_eq!(json(QrCodePollOutcome::Scanned), serde_json::json!({"status": "scanned"}));
        assert_eq!(json(QrCodePollOutcome::Expired), serde_json::json!({"status": "expired"}));
        assert_eq!(
            json(QrCodePollOutcome::Failed {
                reason: "boom".to_string()
            }),
            serde_json::json!({"status": "failed", "reason": "boom"})
        );
        let user = sample_user();
        let success = json(QrCodePollOutcome::Success {
            user: AuthUserInfo::from(&user),
        });
        assert_eq!(success["status"], "success");
        assert_eq!(success["user"]["uid"], 10001);
        assert_eq!(success["user"]["username"], "tester");
        assert!(success.get("token").is_none());
        assert!(!success.to_string().contains("SECRET"));
    }

    #[test]
    fn qr_poll_outcome_roundtrips_through_serde() {
        let user = sample_user();
        let cases = vec![
            QrCodePollOutcome::Waiting,
            QrCodePollOutcome::Scanned,
            QrCodePollOutcome::Expired,
            QrCodePollOutcome::Failed {
                reason: "网络错误".to_string(),
            },
            QrCodePollOutcome::Success {
                user: AuthUserInfo::from(&user),
            },
        ];
        for case in cases {
            let json = serde_json::to_string(&case).unwrap();
            let back: QrCodePollOutcome = serde_json::from_str(&json).unwrap();
            assert_eq!(back, case);
        }
    }

    #[test]
    fn auth_user_info_roundtrips_and_maps_to_public_wire_type() {
        let user = sample_user();
        let info = AuthUserInfo::from(&user);
        let json = serde_json::to_string(&info).unwrap();
        assert!(!json.contains("SECRET"), "不得包含凭证: {json}");
        let back: AuthUserInfo = serde_json::from_str(&json).unwrap();
        assert_eq!(back, info);

        // 与旧 PublicUserInfo 线缆 JSON 完全一致
        let legacy = PublicUserInfo::from(&user);
        assert_eq!(
            serde_json::to_value(&info).unwrap(),
            serde_json::to_value(&legacy).unwrap()
        );
        // 双向转换保持字段
        let wire: PublicUserInfo = info.clone().into();
        assert_eq!(AuthUserInfo::from(&wire), info);
        let back_from_ref = AuthUserInfo::from(&PublicUserInfo::from(&user));
        assert_eq!(back_from_ref, info);
        assert_eq!(info.uid, 10001);
        assert_eq!(info.vip_level, Some(7));
        assert_eq!(info.total_space, Some(1_000_000));
        assert_eq!(info.used_space, Some(123_456));
        assert_eq!(info.login_time, 1_700_000_000);
    }

    #[test]
    fn cookie_login_message_matches_legacy_three_branches() {
        assert_eq!(cookie_login_message(true, true), "登录成功，预热完成");
        assert_eq!(cookie_login_message(false, true), "登录成功，预热完成");
        assert_eq!(
            cookie_login_message(false, false),
            "登录成功（未预热）。文件浏览和下载可正常使用；创建文件夹、上传、转存到新目录等操作需要预热（bdstoken），可能失败。建议从浏览器 Network 请求头复制包含 PTOKEN 的完整 Cookie 以获得完整功能"
        );
        assert_eq!(
            cookie_login_message(true, false),
            "登录成功（预热失败，可能为网络问题）。文件浏览和下载正常；创建文件夹、上传等操作可能受影响，可尝试重新登录"
        );
    }

    #[test]
    fn cookie_login_outcome_roundtrips() {
        let user = sample_user();
        let outcome = CookieLoginOutcome {
            user: AuthUserInfo::from(&user),
            message: cookie_login_message(true, true).to_string(),
            warmup_ok: true,
        };
        let json = serde_json::to_string(&outcome).unwrap();
        let back: CookieLoginOutcome = serde_json::from_str(&json).unwrap();
        assert_eq!(back, outcome);
        assert_eq!(serde_json::to_value(&outcome).unwrap()["warmup_ok"], true);
        assert!(!json.contains("SECRET"));
    }

    #[test]
    fn current_user_outcome_roundtrips() {
        let user = sample_user();
        let outcome = CurrentUserOutcome {
            user: AuthUserInfo::from(&user),
        };
        let json = serde_json::to_string(&outcome).unwrap();
        let back: CurrentUserOutcome = serde_json::from_str(&json).unwrap();
        assert_eq!(back, outcome);
    }

    #[test]
    fn generate_qr_outcome_keeps_legacy_qrcode_fields() {
        let qrcode = GenerateQrCodeOutcome {
            sign: "sign-123".to_string(),
            image_base64: "data:image/png;base64,AAAA".to_string(),
            qrcode_url: "https://example.invalid/qr?sign=sign-123".to_string(),
            created_at: 1_700_000_000,
        };
        let json = serde_json::to_value(&qrcode).unwrap();
        assert_eq!(json["sign"], "sign-123");
        assert_eq!(json["image_base64"], "data:image/png;base64,AAAA");
        assert_eq!(json["qrcode_url"], "https://example.invalid/qr?sign=sign-123");
        assert_eq!(json["created_at"], 1_700_000_000);
        let back: QRCode = serde_json::from_value(json).unwrap();
        assert_eq!(back.sign, qrcode.sign);
    }

    #[test]
    fn cookie_login_api_request_still_deserializes_cookies_field() {
        let req: CookieLoginApiRequest =
            serde_json::from_str(r#"{"cookies":"BDUSS=x; PTOKEN=y"}"#).unwrap();
        assert_eq!(req.cookies, "BDUSS=x; PTOKEN=y");
    }
}
