//! Core 运行时：宿主（Flutter FFI / HTTP server）通过这里启动与关闭应用核心。
//!
//! 目标：把原来只存在于 `main.rs` 的启动装配（AppState → 代理探测 → 会话加载 →
//! 预热 → 会员等级刷新）收敛为可嵌入、可重复验证的生命周期。
//!
//! 关于数据目录的过渡说明：
//! 现有引擎大量使用相对路径（`config/app.toml`、`config/baidu-pcs.db` 等）。
//! `CoreInitOptions.home_dir` 目前通过**进程级切换工作目录**注入数据根目录，
//! 让桌面/移动宿主不依赖启动时的偶然 CWD。这要求一个进程只运行一个 Core
//! （由 `ACTIVE` 守卫强制）。后续阶段会把相对路径替换为显式 `DataPaths`，
//! 届时该守卫与 CWD 依赖会被移除；headless/Docker 不传 `home_dir` 时行为不变。
//! 在过渡期间，`Core::shutdown()` 成功关闭后以及启动中途失败时会恢复启动前的
//! 工作目录（重复关闭幂等；未显式 shutdown 的 drop 不保证恢复）。

use crate::core::accounts::{AccountList, DeleteAccountOutcome, SwitchAccountOutcome};
use crate::core::event_bus::{CoreEventBus, CoreEventEnvelope};
use crate::core::{CoreError, CoreResult};
use crate::server::AppState;
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use tokio::sync::{broadcast, Mutex};
use tracing::{info, warn};

/// 进程内是否已有活跃 Core（一个进程只允许一个；见模块文档）。
static ACTIVE: AtomicBool = AtomicBool::new(false);

/// 嵌入宿主传入的初始化参数。
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct CoreInitOptions {
    /// 数据根目录（配置、SQLite、日志、临时目录等都相对它解析）。
    ///
    /// - `Some(path)`：目录不存在会自动创建，并把进程工作目录切换到它（过渡方案）；
    /// - `None`：沿用旧行为（相对当前工作目录）。
    pub home_dir: Option<String>,
}

/// Core 可观测状态（给 UI 的启动/就绪横幅与诊断页使用）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CoreStatus {
    /// 应用版本（与 Cargo 包版本一致）
    pub version: String,
    /// 实际使用的数据根目录（未显式注入时为 None）
    pub home_dir: Option<String>,
    /// Core 是否已就绪且尚未关闭
    pub ready: bool,
    /// 当前活跃账号 UID
    pub active_uid: Option<u64>,
    /// 是否处于全局只读保护模式
    pub readonly: bool,
    /// 进入只读模式的原因（仅诊断用）
    pub readonly_reason: Option<String>,
    /// 事件总线订阅者数量
    pub event_subscribers: usize,
    /// 已发布事件的最近序号
    pub latest_event_seq: u64,
}

struct CoreInner {
    state: AppState,
    home_dir: Option<PathBuf>,
    /// 启动前的工作目录：显式 home_dir 启动会切换 cwd，关闭/启动失败时恢复。
    previous_dir: Option<PathBuf>,
    cwd_restored: AtomicBool,
    shutting_down: AtomicBool,
    shutdown_lock: Mutex<()>,
}

/// 应用核心句柄：Clone 共享同一个底层核心。
///
/// 生命周期：`Core::start(options)` → 使用用例方法/事件流 → `Core::shutdown()`。
/// `shutdown` 幂等；关闭后所有用例方法返回 `CoreErrorCode::Internal`（未就绪）。
#[derive(Clone)]
pub struct Core {
    inner: Arc<CoreInner>,
    /// 事件总线（与 AppState.core_events 同一实例）
    events: Arc<CoreEventBus>,
}

impl Core {
    /// 启动 Core：创建数据目录（如指定）→ AppState 初始化 → 代理探测 →
    /// 加载会话与账号 → 不活跃账号客户端预热 → 启动会员等级定时刷新。
    pub async fn start(options: CoreInitOptions) -> CoreResult<Self> {
        if ACTIVE
            .compare_exchange(false, true, Ordering::SeqCst, Ordering::SeqCst)
            .is_err()
        {
            return Err(CoreError::conflict("Core 已在本进程启动，请勿重复初始化"));
        }

        match Self::start_inner(options).await {
            Ok(core) => Ok(core),
            Err(err) => {
                // 启动失败时释放守卫，允许宿主提示用户后重试（例如修复目录权限/网络）。
                ACTIVE.store(false, Ordering::SeqCst);
                Err(err)
            }
        }
    }

    async fn start_inner(options: CoreInitOptions) -> CoreResult<Self> {
        let (home_dir, previous_dir) = match options.home_dir.as_deref().map(str::trim) {
            Some(raw) if !raw.is_empty() => {
                let (home, previous) = prepare_home_dir(Path::new(raw))?;
                (Some(home), Some(previous))
            }
            _ => (None, None),
        };

        // 先创建 AppState（会加载配置/SQLite/账号并启动持久化管理器）。
        let app_state = match AppState::new().await {
            Ok(app_state) => app_state,
            Err(e) => {
                // AppState 初始化失败时还没有 CoreInner 负责恢复 cwd。
                restore_previous_dir(&previous_dir);
                return Err(CoreError::internal_with_details(
                    "Core 初始化失败",
                    format!("{e:#}"),
                ));
            }
        };

        match Self::finish_start(app_state.clone(), home_dir, previous_dir.clone()).await {
            Ok(core) => Ok(core),
            Err(err) => {
                // 启动中途失败（如配置/会话加载失败）：`ACTIVE` 释放前先回收已创建的
                // 持久化管理器与后台循环，避免残留任务继续运行、占用旧 home 的文件锁。
                app_state.shutdown().await;
                restore_previous_dir(&previous_dir);
                Err(err)
            }
        }
    }

    /// 在已创建的 AppState 上完成剩余启动步骤（下载目录检查、代理探测、会话加载、
    /// 预热、后台任务登记）。失败时由 [`Self::start_inner`] 负责关闭 AppState。
    async fn finish_start(
        app_state: AppState,
        home_dir: Option<PathBuf>,
        previous_dir: Option<PathBuf>,
    ) -> CoreResult<Self> {
        // 下载目录可访问性检查：桌面/移动宿主需要得到可展示的错误，而不是 30 秒后退出进程。
        {
            let config = app_state.config.read().await;
            let download_dir = config.download.download_dir.clone();
            drop(config);
            ensure_download_dir_ready(&download_dir).await?;
        }

        // 代理故障回退管理器注入热更新执行器。
        app_state
            .fallback_mgr
            .set_updater(Arc::new(app_state.clone()) as Arc<dyn crate::common::ProxyHotUpdater>)
            .await;

        // 启动时探测代理连通性，失败则回退直连（必须在加载会话之前）。
        {
            let cfg = app_state.config.read().await;
            let proxy = cfg.network.proxy.clone();
            if proxy.proxy_type != crate::common::ProxyType::None {
                let allow_fallback = proxy.allow_fallback;
                drop(cfg);

                app_state
                    .fallback_mgr
                    .set_user_proxy_config(Some(proxy.clone()))
                    .await;

                match crate::common::probe_proxy(&proxy).await {
                    Ok(()) => {
                        info!("✓ 启动代理探测成功");
                        app_state
                            .fallback_mgr
                            .set_runtime_status(crate::common::ProxyRuntimeStatus::Normal)
                            .await;
                    }
                    Err(e) => {
                        warn!("✗ 启动代理探测失败: {}，触发回退", e);
                        if allow_fallback {
                            app_state.fallback_mgr.execute_fallback().await;
                        } else {
                            app_state
                                .fallback_mgr
                                .set_runtime_status(
                                    crate::common::ProxyRuntimeStatus::FallenBackToDirect,
                                )
                                .await;
                        }
                    }
                }
            }
        }

        // 加载活跃账号会话并初始化所有管理器。
        app_state.load_initial_session().await.map_err(|e| {
            CoreError::internal_with_details("加载账号会话失败", format!("{e:#}"))
        })?;
        info!("应用状态初始化完成");

        // 非活跃账号客户端预热（非致命）。
        if let Err(e) = app_state.preheat_inactive_clients().await {
            warn!("ClientPool 预热出现非致命错误: {}", e);
        }

        // 会员成长等级刷新：启动后一次，之后每 6 小时一次。
        //
        // 由 AppState 的 shutdown_token 驱动退出，并把句柄登记到 AppState：shutdown 时
        // 取消 + 等待/中止，不再无句柄地永久持有旧 AppState（否则同进程重启会累积
        // 永不退出的 ticker，旧状态也无法释放）。
        {
            let state = app_state.clone();
            let shutdown = app_state.shutdown_token.clone();
            let handle = tokio::spawn(async move {
                let mut ticker = tokio::time::interval(std::time::Duration::from_secs(6 * 3600));
                ticker.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
                loop {
                    tokio::select! {
                        biased;
                        _ = shutdown.cancelled() => break,
                        _ = ticker.tick() => {
                            if shutdown.is_cancelled() {
                                break;
                            }
                            state.refresh_vip_levels().await;
                        }
                    }
                }
            });
            app_state.register_background_task(handle);
        }

        let events = Arc::clone(&app_state.core_events);
        if let Some(dir) = &home_dir {
            info!("Core 已启动，数据目录: {}", dir.display());
        } else {
            info!("Core 已启动（沿用当前工作目录作为数据根目录）");
        }

        Ok(Self {
            inner: Arc::new(CoreInner {
                state: app_state,
                home_dir,
                previous_dir,
                cwd_restored: AtomicBool::new(false),
                shutting_down: AtomicBool::new(false),
                shutdown_lock: Mutex::new(()),
            }),
            events,
        })
    }

    /// 优雅关闭 Core（幂等）。停止持久化管理器、分享同步、离线监听等后台任务。
    pub async fn shutdown(&self) -> CoreResult<()> {
        let _guard = self.inner.shutdown_lock.lock().await;
        if self.inner.shutting_down.swap(true, Ordering::SeqCst) {
            return Ok(());
        }
        info!("正在关闭 Core...");
        self.inner.state.shutdown().await;
        // cwd 由本实例启动时切换，关闭时恢复宿主启动前的工作目录；重复关闭不会再次切换。
        // 注意：并发第二个 Core 的启动会被 ACTIVE 拒绝，因此这里恢复的必然是本实例保存的目录。
        if !self.inner.cwd_restored.swap(true, Ordering::SeqCst) {
            restore_previous_dir(&self.inner.previous_dir);
        }
        ACTIVE.store(false, Ordering::SeqCst);
        info!("Core 已关闭");
        Ok(())
    }

    /// Core 是否已关闭。
    pub fn is_shutdown(&self) -> bool {
        self.inner.shutting_down.load(Ordering::SeqCst)
    }

    pub(crate) fn ensure_running(&self) -> CoreResult<()> {
        if self.is_shutdown() {
            return Err(CoreError::internal("Core 已关闭"));
        }
        Ok(())
    }

    /// 当前状态快照（给 UI 启动横幅/诊断页）。
    pub async fn status(&self) -> CoreResult<CoreStatus> {
        let state = &self.inner.state;
        let active_uid = *state.active_uid.read().await;
        let readonly = state.readonly_mode.load(Ordering::SeqCst);
        let readonly_reason = state
            .readonly_reason
            .read()
            .await
            .as_ref()
            .map(|r| format!("{}: {}", r.failed_step, r.last_error));
        Ok(CoreStatus {
            version: env!("CARGO_PKG_VERSION").to_string(),
            home_dir: self
                .inner
                .home_dir
                .as_ref()
                .map(|p| p.to_string_lossy().to_string()),
            ready: !self.is_shutdown(),
            active_uid: active_uid.map(|u| u.raw()),
            readonly,
            readonly_reason,
            event_subscribers: self.events.subscriber_count(),
            latest_event_seq: self.events.latest_seq(),
        })
    }

    /// 订阅 Core 事件流。`RecvError::Lagged` 表示事件缓冲区溢出，调用方应重拉快照。
    pub fn subscribe_events(&self) -> broadcast::Receiver<CoreEventEnvelope> {
        self.events.subscribe()
    }

    /// 已发布事件的最近序号。
    pub fn latest_event_seq(&self) -> u64 {
        self.events.latest_seq()
    }

    // ------------------------------------------------------------------
    // 账号域用例
    // ------------------------------------------------------------------

    pub async fn list_accounts(&self) -> CoreResult<AccountList> {
        self.ensure_running()?;
        crate::core::accounts::list_accounts(&self.inner.state).await
    }

    pub async fn switch_account(&self, uid: u64) -> CoreResult<SwitchAccountOutcome> {
        self.ensure_running()?;
        crate::core::accounts::switch_account(&self.inner.state, uid).await
    }

    pub async fn delete_account(
        &self,
        uid: u64,
        force: bool,
    ) -> CoreResult<DeleteAccountOutcome> {
        self.ensure_running()?;
        crate::core::accounts::delete_account(&self.inner.state, uid, force).await
    }

    pub async fn logout(&self) -> CoreResult<()> {
        self.ensure_running()?;
        crate::core::accounts::logout(&self.inner.state).await
    }

    /// 过渡期访问器：供尚未迁移的 HTTP 适配器与后续域服务使用。
    /// 新用例不应直接把 `AppState` 泄漏给 UI/FFI；优先添加上面的用例方法。
    pub fn state(&self) -> &AppState {
        &self.inner.state
    }
}

/// 恢复显式 home_dir 启动前的工作目录；未切换过（headless）时为无操作。
/// 失败仅记录警告：恢复 cwd 是清理动作，不应覆盖 Core 关闭/启动失败的原始结果。
fn restore_previous_dir(previous: &Option<PathBuf>) {
    if let Some(dir) = previous {
        match std::env::set_current_dir(dir) {
            Ok(()) => info!("已恢复 Core 启动前的工作目录: {}", dir.display()),
            Err(e) => tracing::warn!(
                "恢复 Core 启动前的工作目录失败 ({}): {e}",
                dir.display()
            ),
        }
    }
}

/// 把相对路径数据根目录变成绝对路径并切换过去（过渡方案，见模块文档）。
/// 返回 `(规范化的 home 目录, 切换前的原工作目录)`；切换失败时不改变 cwd。
fn prepare_home_dir(raw: &Path) -> CoreResult<(PathBuf, PathBuf)> {
    let previous = std::env::current_dir().map_err(|e| {
        CoreError::internal_with_details("无法读取当前工作目录", format!("{e}"))
    })?;
    std::fs::create_dir_all(raw).map_err(|e| {
        CoreError::internal_with_details(
            "无法创建数据目录",
            format!("目录 {} 创建失败: {e}", raw.display()),
        )
    })?;
    let absolute = std::path::absolute(raw).map_err(|e| {
        CoreError::internal_with_details("无效的数据目录", format!("{}: {e}", raw.display()))
    })?;
    let canonical = absolute.canonicalize().unwrap_or(absolute);
    std::env::set_current_dir(&canonical).map_err(|e| {
        CoreError::internal_with_details(
            "无法进入数据目录",
            format!("切换到 {} 失败: {e}", canonical.display()),
        )
    })?;
    Ok((canonical, previous))
}

/// 检查下载目录存在且可读写。失败返回可展示的 CoreError（不会退出进程/长时间阻塞）。
async fn ensure_download_dir_ready(download_dir: &Path) -> CoreResult<()> {
    if !download_dir.exists() {
        tokio::fs::create_dir_all(download_dir).await.map_err(|e| {
            CoreError::internal_with_details(
                "无法创建下载目录",
                format!(
                    "无法创建下载目录 {}: {e}。请在设置中改用存在且有读写权限的目录。",
                    download_dir.display()
                ),
            )
        })?;
        info!("✓ 下载目录已创建: {:?}", download_dir);
        return Ok(());
    }

    let test_file = download_dir.join(".baidu_write_test");
    match std::fs::write(&test_file, b"permission_test") {
        Ok(()) => {
            let _ = std::fs::remove_file(&test_file);
            info!("✓ 下载目录权限验证通过: {:?}", download_dir);
            Ok(())
        }
        Err(e) => Err(CoreError::internal_with_details(
            "下载目录不可写",
            format!(
                "下载目录 {} 没有写入权限: {e}。请在设置中改用一个可写目录。",
                download_dir.display()
            ),
        )),
    }
}
