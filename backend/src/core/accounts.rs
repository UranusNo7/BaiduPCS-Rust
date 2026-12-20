//! 账号域 Core 用例：列表、切换、删除、登录后激活、登出。
//!
//! 这些逻辑原先散落在 `server/handlers/accounts.rs`、`auth.rs` 与 `server/helpers.rs`，
//! 现在集中到传输无关的 Core 层；HTTP handler 仅负责参数提取与响应映射。
//!
//! 不变式：`*state.active_uid.write().await = ...` 仍然只允许出现在本文件的
//! `set_active_uid` 中（与改造前 `server/helpers.rs` 的约束一致）。

use crate::auth::{AccountSummary, Uid, UserAuth};
use crate::core::{CoreError, CoreResult};
use crate::server::events::{AccountEvent, TaskEvent};
use crate::server::AppState;
use serde::{Deserialize, Serialize};
use tracing::{error, info, warn};

// ============================================================================
// DTO
// ============================================================================

/// 账号列表快照（脱敏摘要 + 当前活跃账号）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AccountList {
    pub accounts: Vec<AccountSummary>,
    pub active_uid: Option<u64>,
}

/// 切换账号结果。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SwitchAccountOutcome {
    pub active_uid: u64,
}

/// 删除账号结果。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DeleteAccountOutcome {
    pub deleted_uid: u64,
    pub new_active_uid: Option<u64>,
}

// ============================================================================
// 用例
// ============================================================================

/// 列出所有账号（脱敏）与当前活跃 UID。
pub async fn list_accounts(state: &AppState) -> CoreResult<AccountList> {
    let mgr = state.account_manager.lock().await;
    Ok(AccountList {
        accounts: mgr.list_accounts(),
        active_uid: mgr.active_uid().map(|u| u.raw()),
    })
}

/// 切换活跃账号；目标 UID 必须存在于 `AccountManager`。
pub async fn switch_account(state: &AppState, uid: u64) -> CoreResult<SwitchAccountOutcome> {
    let target_uid = Uid::new(uid);

    // 校验目标账号存在
    {
        let mgr = state.account_manager.lock().await;
        if mgr.get_user(target_uid).is_none() {
            return Err(CoreError::account_unavailable());
        }
    }

    // 切换前确保 NetdiskClient 在 client_pool 中已存在；
    // preheat 启动期可能失败，此处兜底懒加载，避免切换后 active_client() 返回 None 导致 401 误报。
    state.ensure_client_for_uid(target_uid).await.map_err(|e| {
        error!(
            "切换前懒加载 client 失败: uid={}, err={:?}",
            target_uid.raw(),
            e
        );
        CoreError::internal_with_details(
            "切换账号失败：无法初始化账号客户端",
            format!("切换账号失败: 无法构造目标账号客户端 ({e})"),
        )
    })?;

    // 切换前会话体检：非活跃账号从不预热（见 preheat_inactive_clients），
    // 陈旧会话直接上岗会在删除/列表等 Web 接口撞百度 errno=-6（issue #130）。
    // 预热数据缺失/过期的账号在这里先 verify_bduss + 重新预热；
    // 会话确定失效则拒绝切换并给出明确提示，引导用户重新登录该账号。
    if let Err(e) = state.ensure_session_for_switch(target_uid).await {
        warn!("切换前会话体检未通过: uid={}, err={}", target_uid.raw(), e);
        return Err(CoreError::invalid_argument(format!(
            "切换账号失败: {e}"
        )));
    }

    // 切换前补建/补齐 manager + 运行时依赖：
    //   - 三类 manager 全部缺失 → 走 `build_and_register_managers_for_account`（一致组）
    //   - 部分缺失 → 拒绝覆盖在用 manager（状态不一致，需要重启/修复）
    //   - 全部存在 → 仅注入/刷新运行时依赖
    {
        let dl_present = state.download_manager_for(target_uid).is_some();
        let up_present = state.upload_manager_for(target_uid).is_some();
        let tr_present = state.transfer_manager_for(target_uid).is_some();
        let all_present = dl_present && up_present && tr_present;
        let all_missing = !dl_present && !up_present && !tr_present;

        if !all_present && !all_missing {
            let detail = format!(
                "切换账号失败: uid={} manager 池处于部分缺失状态（download={} upload={} transfer={}）；不允许覆盖在用 manager，请重启服务或修复后重试",
                target_uid.raw(),
                dl_present,
                up_present,
                tr_present
            );
            error!("{detail}");
            return Err(CoreError::internal_with_details(
                "账号运行组件状态异常，请重启应用后重试",
                detail,
            ));
        }

        if all_missing {
            let user_auth: Option<UserAuth> = {
                let am = state.account_manager.lock().await;
                am.get_user(target_uid).cloned()
            };
            if let Some(user) = user_auth {
                let pm_arc = std::sync::Arc::clone(&state.persistence_manager);
                if let Err(e) = state
                    .build_and_register_managers_for_account(user, pm_arc)
                    .await
                {
                    error!(
                        "切换前 build_and_register_managers_for_account uid={} 失败: {:?}",
                        target_uid.raw(),
                        e
                    );
                    return Err(CoreError::internal_with_details(
                        "切换账号失败：无法初始化账号运行组件",
                        format!("切换账号失败: 无法构造目标账号 manager ({e})"),
                    ));
                }
            }
        }

        // 注入/刷新运行时依赖（幂等）；失败硬错误
        if let Err(e) = state.wire_manager_runtime_deps_for_uid(target_uid).await {
            error!(
                "切换前 wire_manager_runtime_deps_for_uid uid={} 失败: {:?}",
                target_uid.raw(),
                e
            );
            return Err(CoreError::internal_with_details(
                "切换账号失败：账号运行组件初始化失败",
                format!("切换账号失败: 目标账号 manager 运行时依赖注入失败 ({e})"),
            ));
        }
    }

    // 走唯一入口写入 active_uid（自动持久化 + 广播 Switched）
    set_active_uid(state, Some(target_uid)).await?;

    info!("switch_account: 已切换到 uid={}", target_uid.raw());
    Ok(SwitchAccountOutcome {
        active_uid: target_uid.raw(),
    })
}

/// 删除账号（force 契约）。
///
/// - `force = false`：扫描该账号下运行中的任务，存在则返回 `Conflict`（HTTP 409）。
/// - `force = true`：强制关闭所有 per-uid Manager 并删除账号。
pub async fn delete_account(
    state: &AppState,
    uid: u64,
    force: bool,
) -> CoreResult<DeleteAccountOutcome> {
    let target_uid = Uid::new(uid);

    // 校验目标账号存在
    {
        let mgr = state.account_manager.lock().await;
        if mgr.get_user(target_uid).is_none() {
            return Err(CoreError::account_unavailable());
        }
    }

    if !force {
        if let Some(reason) = scan_running_tasks_for_uid(state, target_uid).await {
            return Err(CoreError::conflict(format!(
                "账号 uid={} 存在运行中任务（{}），删除前请先停止或重试时附 ?force=true",
                target_uid.raw(),
                reason
            )));
        }
    }

    // `force_delete_account` 内部已经通过 `set_active_uid` 写入 active_uid、
    // 持久化并广播 Switched；这里不再补广播，避免重复事件。
    state
        .force_delete_account(target_uid)
        .await
        .map_err(|e| CoreError::internal_with_details("删除账号失败", format!("{e:#}")))?;

    clear_default_download_account(state, target_uid).await;

    let new_active = {
        let mgr = state.account_manager.lock().await;
        mgr.active_uid().map(|u| u.raw())
    };

    // 广播 ListChanged（账号列表变更，独立于 Switched）
    broadcast_account_list_changed(state).await;

    info!(
        "delete_account: uid={} 已删除，new_active_uid={:?}",
        target_uid.raw(),
        new_active
    );

    Ok(DeleteAccountOutcome {
        deleted_uid: target_uid.raw(),
        new_active_uid: new_active,
    })
}

/// 登录成功后注册账号并激活。
///
/// 顺序：持久化账号 → 注册预算调度器 → `set_active_uid`（持久化先行 + 广播 Switched）
/// → 广播账号列表变更 → 推送预算重算 → 后台刷新会员成长等级。
pub async fn add_account_and_activate(state: &AppState, user: UserAuth) -> CoreResult<()> {
    let uid = Uid::new(user.uid);

    // 提前提取 budget 注册参数（与 `state.rs::seed_budget_scheduler` 同款逻辑）
    let vip = crate::downloader::budget_scheduler::VipType::from_raw(user.vip_type);
    let auto = user.custom_config.auto_apply_recommended;
    let dl_threads = user.custom_config.download.max_global_threads;
    let up_threads = user.custom_config.upload.max_global_threads;
    let dl_req = if auto {
        crate::downloader::budget_scheduler::RequestedSource::Auto
    } else {
        crate::downloader::budget_scheduler::RequestedSource::User(dl_threads)
    };
    let up_req = if auto {
        crate::downloader::budget_scheduler::RequestedSource::Auto
    } else {
        crate::downloader::budget_scheduler::RequestedSource::User(up_threads)
    };

    // Step 1: 写入 AccountManager（持久化到 accounts.json）
    {
        let mut mgr = state.account_manager.lock().await;
        mgr.add_user(user).await?;
    }

    // Step 2: 注册到 BudgetScheduler
    state
        .budget_scheduler
        .add_account(uid, vip, dl_req, up_req)
        .await;
    info!(
        "add_account_and_activate: uid={} 已注册到 BudgetScheduler (vip={:?}, auto={}, dl_req={:?}, up_req={:?})",
        uid.raw(),
        vip,
        auto,
        dl_req,
        up_req
    );

    // Step 3: 切换活跃账号（唯一入口 → 持久化镜像 + 广播 Switched）
    set_active_uid(state, Some(uid)).await?;

    // Step 4: 广播账号列表变更
    broadcast_account_list_changed(state).await;

    // Step 5: 推送 BudgetRecomputed
    state.broadcast_budget_recomputed().await;

    // Step 6: 后台补齐会员成长等级（登录接口不返回）
    {
        let state = state.clone();
        tokio::spawn(async move { state.refresh_vip_levels().await });
    }

    info!("add_account_and_activate: uid={} 已激活", uid.raw());
    Ok(())
}

/// 登出：清理 legacy 会话字段并强制删除当前活跃账号。
///
/// 与旧实现行为一致：force-delete 失败只记日志，不把登出判为失败；
/// 只有清空持久化 session 失败才返回错误。
pub async fn logout(state: &AppState) -> CoreResult<()> {
    // 1. 清除持久化 session（文件 + 内存缓存）— legacy 字段保留
    let clear_result = {
        let mut session = state.session_manager.lock().await;
        session.clear_session().await
    };

    // 2. 清除内存中的当前用户，确保下次登录时不携带旧状态
    *state.current_user.write().await = None;

    // 3. 清除网盘客户端（含旧 Cookie Jar），下次登录时重新创建
    *state.netdisk_client.write().await = None;

    if let Some(active) = *state.active_uid.read().await {
        if let Err(e) = delete_account_helper(state, Some(active), true).await {
            error!("delete_account_helper(active) 失败: {}", e);
        }
    } else {
        info!("登出：当前无活跃账号，跳过 force-delete 编排");
    }

    info!("已清除 current_user / netdisk_client / per-uid Managers");

    clear_result.map_err(|e| {
        CoreError::internal_with_details("登出失败", format!("Failed to logout: {e}"))
    })?;
    Ok(())
}

/// 登出 / 删除账号（force 契约）：删除当前或指定账号并广播列表变更。
///
/// `uid_to_delete = None` 表示使用当前 `active_uid`；无活跃账号时返回错误。
pub async fn delete_account_helper(
    state: &AppState,
    uid_to_delete: Option<Uid>,
    _force: bool,
) -> CoreResult<Option<Uid>> {
    let target = match uid_to_delete {
        Some(uid) => uid,
        None => state
            .active_uid
            .read()
            .await
            .ok_or_else(|| CoreError::not_authenticated("无活跃账号，无法登出"))?,
    };

    // `force_delete_account` 内部已通过 `set_active_uid` 写入并广播 Switched
    state
        .force_delete_account(target)
        .await
        .map_err(|e| CoreError::internal_with_details("删除账号失败", format!("{e:#}")))?;

    let new_active = state.account_manager.lock().await.active_uid();

    // 只补 ListChanged，避免重复广播 Switched
    broadcast_account_list_changed(state).await;

    Ok(new_active)
}

// ============================================================================
// 账号状态唯一写入口与事件
// ============================================================================

/// 切换活跃账号 — **唯一允许写入 `AppState.active_uid` 的入口**。
///
/// `new_uid = None` 表示删除最后一个账号、进入未登录状态。
///
/// **持久化先行**：落盘成功后再翻转运行态，避免"前端见到错误但 active_uid 已变"
/// 的半切换状态；随后同步 legacy 字段、重绑 CloudDl 订阅并广播 `Switched`。
pub async fn set_active_uid(state: &AppState, new_uid: Option<Uid>) -> CoreResult<()> {
    // Step 1（持久化先行）：把目标 active_uid 写入 accounts.json。
    // 失败 → 直接返回错误，不动运行态，不发广播。
    {
        let mut mgr = state.account_manager.lock().await;
        mgr.set_active_persisted(new_uid).await?;
    }

    // Step 2: 翻转运行态真源 active_uid（持久化已成功，此步无 I/O 不会失败）
    *state.active_uid.write().await = new_uid;

    // Step 3: 同步 legacy 字段（current_user / netdisk_client）。
    // 失败（uid 不在 client_pool / AccountManager）只 warn，不回滚 active_uid。
    match new_uid {
        Some(uid) => {
            let user_opt: Option<UserAuth> = {
                let am = state.account_manager.lock().await;
                am.get_user(uid).cloned()
            };
            let client_opt = state.client_pool.read().await.get_client(uid);

            *state.current_user.write().await = user_opt;
            *state.netdisk_client.write().await = client_opt.map(|arc| (*arc).clone());
        }
        None => {
            *state.current_user.write().await = None;
            *state.netdisk_client.write().await = None;
        }
    }

    // Step 4: CloudDl 订阅按账号重绑（必须在 active_uid 写入之后、广播之前）
    state.rebind_cloud_dl_ws_subscribers(new_uid).await;

    // Step 5: 发射 AccountEvent::Switched（进入 Core 事件总线 + WebSocket）
    let event = TaskEvent::Account(AccountEvent::Switched {
        new_active_uid: new_uid.map(|u| u.raw()),
    });
    state.ws_manager.send_if_subscribed(event, None);

    info!(
        "set_active_uid: 活跃账号已切换 → {:?}（持久化先行 + legacy 同步 + cloud_dl 重绑 + 广播 Switched）",
        new_uid
    );
    Ok(())
}

/// 广播账号列表变更事件（同时进入 Core 事件总线与 WebSocket）。
pub async fn broadcast_account_list_changed(state: &AppState) {
    let (accounts, active) = {
        let mgr = state.account_manager.lock().await;
        (mgr.list_accounts(), mgr.active_uid())
    };
    let event = TaskEvent::Account(AccountEvent::ListChanged {
        accounts,
        active_uid: active.map(|u| u.raw()),
    });
    state.ws_manager.send_if_subscribed(event, None);
    info!("broadcast_account_list_changed: 已广播 ListChanged");
}

// ============================================================================
// 内部 helpers
// ============================================================================

/// 被删账号是「用其他账号下载」的默认账号时清掉该配置；账号已删除，失败只记日志。
async fn clear_default_download_account(state: &AppState, uid: Uid) {
    let mut guard = state.config.write().await;
    if guard.download.default_download_account_uid != Some(uid.raw()) {
        return;
    }
    let mut config = guard.clone();
    config.download.default_download_account_uid = None;
    match config.save_to_file(crate::config::APP_CONFIG_PATH).await {
        Ok(_) => *guard = config,
        Err(e) => warn!("清除默认下载账号失败: uid={}, error={:#}", uid.raw(), e),
    }
}

/// 扫描指定 uid 是否有运行中（非终态）任务。
///
/// 返回 `Some(reason)` 表示有运行任务，`reason` 是给用户看的简短描述。
/// 覆盖下载、上传、转存、文件夹下载、自动备份五类任务。
async fn scan_running_tasks_for_uid(state: &AppState, target_uid: Uid) -> Option<String> {
    use crate::downloader::folder::FolderStatus;
    use crate::downloader::TaskStatus as DlStatus;
    use crate::uploader::UploadTaskStatus as UpStatus;

    // 下载任务
    let mut dl_running = 0usize;
    for (_uid, dm) in state.list_download_managers() {
        for t in dm.get_all_tasks().await {
            if t.owner_uid == target_uid
                && matches!(
                    t.status,
                    DlStatus::Pending | DlStatus::Downloading | DlStatus::Decrypting
                )
            {
                dl_running += 1;
            }
        }
    }

    // 上传任务
    let mut up_running = 0usize;
    for (_uid, um) in state.list_upload_managers() {
        for t in um.get_all_tasks().await {
            if t.owner_uid == target_uid
                && !matches!(
                    t.status,
                    UpStatus::Completed | UpStatus::Failed | UpStatus::Paused
                )
            {
                up_running += 1;
            }
        }
    }

    // 转存任务
    let mut tr_running = 0usize;
    for (_uid, tm) in state.list_transfer_managers() {
        for t in tm.get_all_tasks().await {
            if t.owner_uid == target_uid && !t.status.is_terminal() {
                tr_running += 1;
            }
        }
    }

    // 文件夹下载（共享单例，按 owner_uid 过滤）
    let mut fd_running = 0usize;
    for f in state.folder_download_manager.get_all_folders().await {
        if f.owner_uid == target_uid
            && matches!(f.status, FolderStatus::Scanning | FolderStatus::Downloading)
        {
            fd_running += 1;
        }
    }

    // 自动备份（进程级单例按 owner_uid 计数）
    let ab_running = state
        .autobackup_manager_for(target_uid)
        .map(|m| m.count_running_tasks_for_owner(target_uid.raw()))
        .unwrap_or(0);

    if dl_running == 0 && up_running == 0 && tr_running == 0 && fd_running == 0 && ab_running == 0 {
        return None;
    }

    let mut parts = Vec::with_capacity(5);
    if dl_running > 0 {
        parts.push(format!("{} 个下载任务", dl_running));
    }
    if up_running > 0 {
        parts.push(format!("{} 个上传任务", up_running));
    }
    if tr_running > 0 {
        parts.push(format!("{} 个转存任务", tr_running));
    }
    if fd_running > 0 {
        parts.push(format!("{} 个文件夹下载", fd_running));
    }
    if ab_running > 0 {
        parts.push(format!("{} 个自动备份任务", ab_running));
    }
    Some(parts.join(" + "))
}
