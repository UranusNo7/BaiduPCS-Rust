//! 自动备份域 Core 用例（阶段 1 · 切片 16）。
//!
//! 由 `server/handlers/autobackup.rs` 的业务编排迁入；handler 只保留 Axum 提取与旧响应映射。
//! 约定：
//! - DTO 均可 `Serialize + Deserialize`，字段名/顺序/别名/省略规则与旧 HTTP 线缆一致；
//! - 有状态用例统一返回 `CoreResult<T>`；
//! - 在本文件内用 `impl Core { ... }` 暴露用例方法（内部通过 `self.state()` 访问引擎）。
//!
//! 迁移清单（对应旧 handler 共 32 个函数）：
//! - 配置：`list_backup_configs` / `get_backup_config` / `create_backup_config` /
//!   `update_backup_config` / `enable_backup_config` / `disable_backup_config` /
//!   `delete_backup_config`；
//! - 任务/子任务：`trigger_backup` / `get_backup_task` / `list_backup_tasks` /
//!   `cancel_backup_task` / `pause_backup_task` / `resume_backup_task` /
//!   `delete_backup_task` / `list_file_tasks` / `retry_file_task`；
//! - 加密密钥：`get_encryption_status` / `generate_encryption_key` /
//!   `import_encryption_key` / `export_encryption_key` / `delete_encryption_key` /
//!   `force_delete_encryption_key`（数据导出 ZIP/映射/密钥在 `core::encryption_export`）；
//! - 状态/统计：`get_manager_status` / `get_record_stats` / `cleanup_records`；
//! - 同步状态：`reset_sync_state` / `list_tombstones`；
//! - 全局触发配置：`get_trigger_config` / `update_trigger_config`；
//! - 系统/调试：`get_watch_capability` / 未注册路由的 `get_file_state`、`get_health_check`。
//!
//! 错误分类（HTTP 适配器经 `From<CoreError> for ApiError` 保持旧 `{code,message,details?}`）：
//! - `InvalidArgument` → 400 `BadRequest`：旧 handler 中所有 `bad_request_error(...)` 分支
//!   （manager 的创建/更新/删除/触发/任务操作/加密导入导出等 `anyhow::Error::to_string()`）；
//! - `NotFound` → 404：`配置不存在`、`任务不存在`；
//! - `Internal` → 500 `{code:500,message:"Internal server error",details:"<文案>"}`：
//!   `自动备份管理器未初始化`、保存触发配置失败、密钥生成/删除失败、记录统计/清理失败；
//! - `ReadonlyMode` → 503 `{code:503,message:"readonly_mode"}`：Core 写用例入口的只读兜底
//!   （HTTP 仍由全局只读中间件先拦截）。
//!
//! 多账号语义：管理器统一经 `AppState::autobackup_manager_for_active()` 获取
//! （活跃账号注册位 → 进程级单例池回退）；`create_backup_config` 按
//! `request.uid.or(state.active_uid)` 解析 owner，未显式传入且无活跃账号、或账号不存在
//! 均返回 400；其余资源按 id 直接访问，保持旧 handler 语义不变。

use std::sync::atomic::Ordering;
use std::sync::Arc;

use serde::{Deserialize, Serialize};

use crate::auth::Uid;
use crate::autobackup::manager::{
    EncryptionStatus, FileStateInfo, HealthCheckResult, ManagerStatus,
};
use crate::autobackup::record::RecordStats;
use crate::autobackup::AutoBackupManager;
use crate::config::{
    AutoBackupConfig, DownloadTriggerConfig, UploadTriggerConfig, APP_CONFIG_PATH,
};
use crate::core::{Core, CoreError, CoreResult};
use crate::server::AppState;

pub use crate::autobackup::sync::types::TombstoneInfo;
pub use crate::autobackup::{
    BackupConfig, BackupDirection, BackupFileTask, BackupTask, CreateBackupConfigRequest,
    EncryptionAlgorithm, SyncConflictStrategy, UpdateBackupConfigRequest,
};

// =====================================================
// 请求 / 响应 DTO（线缆字段名与顺序与旧 handler 完全一致）
// =====================================================

/// 手动触发备份响应（`POST /api/v1/autobackup/configs/:id/trigger` 的 `data`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TriggerBackupResponse {
    /// 新建备份任务的 ID
    pub task_id: String,
}

/// `create_backup_config` 用例结果：配置 + 旧响应的 `warnings`。
///
/// HTTP 适配器在 `warnings` 为空时使用 `ApiResponse::success(config)`（省略 `warnings`
/// 字段），非空时使用 `ApiResponse::success_with_warnings(config, warnings)`。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CreateBackupConfigOutcome {
    /// 已创建的备份配置
    pub config: BackupConfig,
    /// 非致命警告（Sync + Watch 的隐式 LocalWins 提示）
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub warnings: Vec<String>,
}

/// 加密状态响应（`GET /api/v1/autobackup/encryption/status` 的 `data`）。
///
/// `algorithm` 保持旧 handler 的 `format!("{:?}", EncryptionAlgorithm)`（如 `Aes256Gcm`、
/// `ChaCha20Poly1305`，与加密导出域的小写形式不同，属既有线缆契约）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct EncryptionStatusResponse {
    /// 是否已启用加密
    pub enabled: bool,
    /// 是否已配置密钥
    pub has_key: bool,
    /// 算法（Debug 名称，如 `Aes256Gcm` / `ChaCha20Poly1305`）
    pub algorithm: String,
    /// 密钥创建时间（RFC3339 字符串）
    pub key_created_at: Option<String>,
}

/// 生成加密密钥请求。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct GenerateKeyRequest {
    /// 算法：仅精确等于 `"ChaCha20-Poly1305"` 时选 ChaCha20Poly1305，其余（含缺失）默认 AES-256-GCM
    pub algorithm: Option<String>,
}

/// 生成加密密钥响应（`data.key`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct GenerateKeyResponse {
    /// Base64 编码的主密钥
    pub key: String,
}

/// 导入加密密钥请求。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ImportKeyRequest {
    /// Base64 编码的主密钥
    pub key: String,
    /// 算法：仅精确等于 `"ChaCha20-Poly1305"` 时选 ChaCha20Poly1305，其余（含缺失）默认 AES-256-GCM
    pub algorithm: Option<String>,
}

/// 导出加密密钥响应（`data.key`，高敏明文）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ExportKeyResponse {
    /// Base64 编码的主密钥
    pub key: String,
}

/// 管理器状态响应（`GET /api/v1/autobackup/status` 的 `data`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ManagerStatusResponse {
    pub config_count: usize,
    pub active_task_count: usize,
    pub watcher_running: bool,
    pub watched_path_count: usize,
    pub poll_schedule_count: usize,
    pub encryption_enabled: bool,
    pub scan_slots: String,
    pub encrypt_slots: String,
}

/// 记录统计响应（`GET /api/v1/autobackup/stats` 的 `data`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RecordStatsResponse {
    pub upload_count: usize,
    pub download_count: usize,
    pub snapshot_count: usize,
}

/// 清理过期记录请求。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct CleanupRecordsRequest {
    /// 保留天数；缺省 30 天
    pub days: Option<u32>,
}

/// 清理过期记录响应。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CleanupRecordsResponse {
    pub upload_deleted: usize,
    pub download_deleted: usize,
    pub snapshot_deleted: usize,
}

/// 配置任务列表分页查询参数（`GET /api/v1/autobackup/configs/:id/tasks`）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct BackupTasksQuery {
    /// 页码；缺省 1
    pub page: Option<usize>,
    /// 每页条数；缺省 20
    pub page_size: Option<usize>,
}

/// 配置任务列表响应。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct BackupTasksResponse {
    /// 已清理内部追踪大字段的任务列表
    pub tasks: Vec<BackupTask>,
    pub total: usize,
    pub page: usize,
    pub page_size: usize,
}

/// 子任务列表分页查询参数（`GET /api/v1/autobackup/tasks/:id/files`）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct FileTasksQuery {
    /// 页码；缺省 1
    pub page: Option<usize>,
    /// 每页条数；缺省 20
    pub page_size: Option<usize>,
}

/// 子任务列表响应。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FileTasksResponse {
    pub file_tasks: Vec<BackupFileTask>,
    pub total: usize,
    pub page: usize,
    pub page_size: usize,
}

/// 调试接口 `get_file_state` 查询参数。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct FileStateQuery {
    /// 文件路径
    pub path: String,
}

/// 文件状态历史记录。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct FileStateHistory {
    /// 状态名称
    pub state: String,
    /// 时间戳
    pub timestamp: String,
}

/// 文件状态追踪响应（未注册路由 `get_file_state` 的载荷）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct FileStateResponse {
    /// 文件路径
    pub path: String,
    /// 当前状态
    pub current_state: Option<String>,
    /// 状态历史
    pub state_history: Vec<FileStateHistory>,
    /// 去重结果
    pub dedup_result: Option<String>,
    /// 是否启用加密
    pub encryption_enabled: bool,
    /// 重试次数
    pub retry_count: u32,
    /// 关联的配置 ID
    pub config_id: Option<String>,
    /// 关联的任务 ID
    pub task_id: Option<String>,
}

/// 健康检查响应（未注册路由 `get_health_check` 的载荷）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct HealthCheckResponse {
    /// 数据库连接状态
    pub database_ok: bool,
    /// 加密密钥状态
    pub encryption_key_ok: bool,
    /// 文件监听状态
    pub file_watcher_ok: bool,
    /// 网络连接状态
    pub network_ok: bool,
    /// 磁盘空间状态
    pub disk_space_ok: bool,
    /// 整体健康状态（不含 `network_ok`，与旧实现一致）
    pub overall_healthy: bool,
    /// 检查时间（RFC3339）
    pub checked_at: String,
}

/// 文件监听能力检测响应（`GET /api/v1/system/watch-capability` 的 `data`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct WatchCapabilityResponse {
    /// 是否可用
    pub available: bool,
    /// 当前平台（`windows` / `macos` / `linux` / `unknown`）
    pub platform: String,
    /// 使用的后端
    pub backend: String,
    /// 不可用原因
    pub reason: Option<String>,
    /// 建议
    pub suggestion: Option<String>,
    /// 警告信息
    pub warnings: Vec<String>,
}

/// 全局触发配置响应（`GET/PUT /api/v1/config/autobackup/trigger` 的 `data`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct GlobalTriggerConfigResponse {
    /// 上传备份触发配置
    pub upload_trigger: UploadTriggerConfigResponse,
    /// 下载备份触发配置
    pub download_trigger: DownloadTriggerConfigResponse,
}

/// 上传触发配置响应。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct UploadTriggerConfigResponse {
    /// 是否启用文件系统监听
    pub watch_enabled: bool,
    /// 监听防抖时间（毫秒）
    pub watch_debounce_ms: u64,
    /// 是否递归监听子目录
    pub watch_recursive: bool,
    /// 是否启用间隔时间兜底
    pub fallback_interval_enabled: bool,
    /// 间隔兜底轮询时间（分钟）
    pub fallback_interval_minutes: u32,
    /// 是否启用指定时间全量扫描
    pub fallback_scheduled_enabled: bool,
    /// 指定时间全量扫描 - 小时（0-23）
    pub fallback_scheduled_hour: u8,
    /// 指定时间全量扫描 - 分钟（0-59）
    pub fallback_scheduled_minute: u8,
}

/// 下载触发配置响应。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DownloadTriggerConfigResponse {
    /// 轮询模式：interval 或 scheduled
    pub poll_mode: String,
    /// 间隔轮询时间（分钟）
    pub poll_interval_minutes: u32,
    /// 指定时间轮询 - 小时（0-23）
    pub poll_scheduled_hour: u8,
    /// 指定时间轮询 - 分钟（0-59）
    pub poll_scheduled_minute: u8,
}

/// 更新全局触发配置请求。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct UpdateTriggerConfigRequest {
    /// 上传备份触发配置（缺省不修改）
    pub upload_trigger: Option<UpdateUploadTriggerRequest>,
    /// 下载备份触发配置（缺省不修改）
    pub download_trigger: Option<UpdateDownloadTriggerRequest>,
}

/// 更新上传触发配置请求（各字段缺省不修改）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct UpdateUploadTriggerRequest {
    pub watch_enabled: Option<bool>,
    pub watch_debounce_ms: Option<u64>,
    pub watch_recursive: Option<bool>,
    pub fallback_interval_enabled: Option<bool>,
    pub fallback_interval_minutes: Option<u32>,
    pub fallback_scheduled_enabled: Option<bool>,
    pub fallback_scheduled_hour: Option<u8>,
    pub fallback_scheduled_minute: Option<u8>,
}

/// 更新下载触发配置请求（各字段缺省不修改）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct UpdateDownloadTriggerRequest {
    pub poll_mode: Option<String>,
    pub poll_interval_minutes: Option<u32>,
    pub poll_scheduled_hour: Option<u8>,
    pub poll_scheduled_minute: Option<u8>,
}

/// 重置同步状态结果：被清除的同步记录数 + 旧响应的 `warnings`。
///
/// HTTP 适配器以 `ApiResponse::success_with_warnings((), outcome.warnings)` 返回
/// （`data` 为 `null`、`warnings` 为单元素数组）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ResetSyncStateOutcome {
    /// 被清除的 SyncState 记录数
    pub deleted: usize,
    /// 旧响应的 warnings（单元素）
    pub warnings: Vec<String>,
}

// =====================================================
// 内部 helpers（纯逻辑可单测）
// =====================================================

/// 只读保护：FFI 不经过 HTTP 只读中间件，写用例在这里统一兜底。
fn ensure_writable(state: &AppState) -> CoreResult<()> {
    if state.readonly_mode.load(Ordering::SeqCst) {
        return Err(CoreError::readonly_mode());
    }
    Ok(())
}

/// 获取 `AutoBackupManager` 的 Arc 克隆（先释放内部锁再 `.await`，避免死锁）。
async fn get_manager(state: &AppState) -> CoreResult<Arc<AutoBackupManager>> {
    match state.autobackup_manager_for_active().await {
        Some(manager) => Ok(manager),
        None => Err(CoreError::internal("自动备份管理器未初始化")),
    }
}

/// 收集 Sync 配置创建时的 warnings（与旧 handler 文案逐字一致）。
fn collect_sync_warnings(
    direction: BackupDirection,
    watch_enabled: bool,
    sync_strategy: Option<SyncConflictStrategy>,
) -> Vec<String> {
    let mut warnings = Vec::new();

    if direction == BackupDirection::Sync && watch_enabled {
        let strategy = sync_strategy.unwrap_or_default();
        if strategy != SyncConflictStrategy::LocalWins {
            let strategy_name = match strategy {
                SyncConflictStrategy::RemoteWins => "RemoteWins",
                SyncConflictStrategy::NewerWins => "NewerWins",
                SyncConflictStrategy::Skip => "Skip",
                SyncConflictStrategy::LocalWins => unreachable!(),
            };
            warnings.push(format!(
                "Watch 触发时使用隐式 LocalWins（不检查远端），\
                 仅 Poll/手动触发时使用 {} 策略。\
                 如果需要严格执行 {}，建议关闭 Watch、仅用轮询。",
                strategy_name, strategy_name
            ));
        }
    }

    warnings
}

/// 构造仅切换 `enabled` 的更新请求（enable/disable 路由使用）。
fn set_enabled_request(enabled: bool) -> UpdateBackupConfigRequest {
    UpdateBackupConfigRequest {
        name: None,
        local_path: None,
        remote_path: None,
        watch_config: None,
        poll_config: None,
        filter_config: None,
        enabled: Some(enabled),
        upload_conflict_strategy: None,
        download_conflict_strategy: None,
        sync_conflict_strategy: None,
        sync_init_mode: None,
    }
}

/// 旧加密密钥路由的算法字符串映射：仅精确等于 `"ChaCha20-Poly1305"`
/// 时选 ChaCha20Poly1305，其余（含 `None` 与未知字符串）默认 AES-256-GCM。
fn parse_encryption_algorithm(algorithm: Option<&str>) -> EncryptionAlgorithm {
    match algorithm {
        Some("ChaCha20-Poly1305") => EncryptionAlgorithm::ChaCha20Poly1305,
        _ => EncryptionAlgorithm::Aes256Gcm,
    }
}

/// 密钥状态 → 旧线缆 DTO（算法为 `Debug` 形式，时间转 RFC3339）。
fn map_encryption_status(status: EncryptionStatus) -> EncryptionStatusResponse {
    EncryptionStatusResponse {
        enabled: status.enabled,
        has_key: status.has_key,
        algorithm: format!("{:?}", status.algorithm),
        key_created_at: status.key_created_at.map(|t| t.to_rfc3339()),
    }
}

/// 管理器状态 → 旧线缆 DTO。
fn map_manager_status(status: ManagerStatus) -> ManagerStatusResponse {
    ManagerStatusResponse {
        config_count: status.config_count,
        active_task_count: status.active_task_count,
        watcher_running: status.watcher_running,
        watched_path_count: status.watched_path_count,
        poll_schedule_count: status.poll_schedule_count,
        encryption_enabled: status.encryption_enabled,
        scan_slots: status.scan_slots,
        encrypt_slots: status.encrypt_slots,
    }
}

/// 记录统计 → 旧线缆 DTO。
fn map_record_stats(stats: RecordStats) -> RecordStatsResponse {
    RecordStatsResponse {
        upload_count: stats.upload_count,
        download_count: stats.download_count,
        snapshot_count: stats.snapshot_count,
    }
}

/// 清除任务响应中的大型内部追踪字段（减少响应体积）。
///
/// 任务详情只清 `pending_upload_task_ids` / `pending_download_task_ids` /
/// `transfer_task_map`；任务列表额外清 `pending_files`（保持旧实现的差异）。
fn strip_task_internal_fields(task: &mut BackupTask, clear_pending_files: bool) {
    task.pending_upload_task_ids.clear();
    task.pending_download_task_ids.clear();
    task.transfer_task_map.clear();
    if clear_pending_files {
        task.pending_files.clear();
    }
}

/// 文件状态查询结果 → 旧线缆 DTO（无记录时返回全默认值）。
fn map_file_state(path: String, info: Option<FileStateInfo>) -> FileStateResponse {
    match info {
        Some(info) => FileStateResponse {
            path,
            current_state: Some(info.current_state),
            state_history: info
                .state_history
                .into_iter()
                .map(|(state, ts)| FileStateHistory {
                    state,
                    timestamp: ts,
                })
                .collect(),
            dedup_result: info.dedup_result,
            encryption_enabled: info.encryption_enabled,
            retry_count: info.retry_count,
            config_id: info.config_id,
            task_id: info.task_id,
        },
        None => FileStateResponse {
            path,
            current_state: None,
            state_history: vec![],
            dedup_result: None,
            encryption_enabled: false,
            retry_count: 0,
            config_id: None,
            task_id: None,
        },
    }
}

/// 健康检查整体状态：旧实现为 4 项与（`network_ok` 不参与）。
fn overall_healthy(health: &HealthCheckResult) -> bool {
    health.database_ok && health.encryption_key_ok && health.file_watcher_ok && health.disk_space_ok
}

/// 健康检查结果 → 旧线缆 DTO。
fn map_health_check(health: &HealthCheckResult, checked_at: String) -> HealthCheckResponse {
    HealthCheckResponse {
        database_ok: health.database_ok,
        encryption_key_ok: health.encryption_key_ok,
        file_watcher_ok: health.file_watcher_ok,
        network_ok: health.network_ok,
        disk_space_ok: health.disk_space_ok,
        overall_healthy: overall_healthy(health),
        checked_at,
    }
}

/// 文件监听能力探测的输入快照（把平台/IO 与纯决策分离，便于单测）。
#[derive(Debug, Clone, PartialEq, Eq)]
struct WatchProbe {
    platform: &'static str,
    backend: &'static str,
    /// Linux 的 inotify watch 上限；非 Linux 或读取/解析失败时为 None
    inotify_limit: Option<u64>,
    /// 临时 watcher 创建失败消息（`无法创建文件监听器: {e}`）
    watcher_error: Option<String>,
}

/// 当前平台与监听后端（与旧 handler 的 `cfg!` 链一致）。
fn detect_watch_platform() -> (&'static str, &'static str) {
    if cfg!(target_os = "windows") {
        ("windows", "ReadDirectoryChangesW")
    } else if cfg!(target_os = "macos") {
        ("macos", "FSEvents")
    } else if cfg!(target_os = "linux") {
        ("linux", "inotify")
    } else {
        ("unknown", "unknown")
    }
}

/// 读取 Linux inotify watch 上限（失败/不存在返回 None）。
fn read_inotify_watch_limit() -> Option<u64> {
    let content = std::fs::read_to_string("/proc/sys/fs/inotify/max_user_watches").ok()?;
    content.trim().parse::<u64>().ok()
}

/// 尝试创建临时 watcher 并返回失败消息（成功返回 None）。
fn probe_watcher_error() -> Option<String> {
    match notify::recommended_watcher(|_| {}) {
        Ok(_) => None,
        Err(e) => Some(format!("无法创建文件监听器: {}", e)),
    }
}

/// 纯决策：根据探测输入生成 `WatchCapabilityResponse`（文案/顺序与旧实现一致）。
fn evaluate_watch_capability(probe: WatchProbe) -> WatchCapabilityResponse {
    let mut warnings = Vec::new();
    let mut available = true;
    let mut reason: Option<String> = None;
    let mut suggestion: Option<String> = None;

    match probe.platform {
        "windows" => {
            warnings.push("Windows 文件监听可能不稳定，建议同时启用间隔轮询兜底".to_string());
        }
        "linux" => {
            if let Some(limit) = probe.inotify_limit {
                if limit < 65536 {
                    warnings.push(format!(
                        "inotify watch limit 较低 (当前: {})，可能无法监听大量文件",
                        limit
                    ));
                    suggestion = Some(
                        "建议执行: sudo sysctl fs.inotify.max_user_watches=524288".to_string(),
                    );
                }
            }
        }
        "macos" => {}
        _ => {
            available = false;
            reason = Some("不支持的操作系统".to_string());
        }
    }

    if let Some(err) = probe.watcher_error {
        available = false;
        reason = Some(err);
        if probe.platform == "linux" {
            suggestion = Some("可能是 inotify 资源不足，请检查系统限制".to_string());
        }
    }

    WatchCapabilityResponse {
        available,
        platform: probe.platform.to_string(),
        backend: probe.backend.to_string(),
        reason,
        suggestion,
        warnings,
    }
}

/// 上传触发配置 → 响应 DTO。
fn upload_trigger_response(trigger: &UploadTriggerConfig) -> UploadTriggerConfigResponse {
    UploadTriggerConfigResponse {
        watch_enabled: trigger.watch_enabled,
        watch_debounce_ms: trigger.watch_debounce_ms,
        watch_recursive: trigger.watch_recursive,
        fallback_interval_enabled: trigger.fallback_interval_enabled,
        fallback_interval_minutes: trigger.fallback_interval_minutes,
        fallback_scheduled_enabled: trigger.fallback_scheduled_enabled,
        fallback_scheduled_hour: trigger.fallback_scheduled_hour,
        fallback_scheduled_minute: trigger.fallback_scheduled_minute,
    }
}

/// 下载触发配置 → 响应 DTO。
fn download_trigger_response(trigger: &DownloadTriggerConfig) -> DownloadTriggerConfigResponse {
    DownloadTriggerConfigResponse {
        poll_mode: trigger.poll_mode.clone(),
        poll_interval_minutes: trigger.poll_interval_minutes,
        poll_scheduled_hour: trigger.poll_scheduled_hour,
        poll_scheduled_minute: trigger.poll_scheduled_minute,
    }
}

/// 全局触发配置 → 旧线缆 DTO。
fn trigger_config_response(config: &AutoBackupConfig) -> GlobalTriggerConfigResponse {
    GlobalTriggerConfigResponse {
        upload_trigger: upload_trigger_response(&config.upload_trigger),
        download_trigger: download_trigger_response(&config.download_trigger),
    }
}

/// 校验触发配置更新请求（先下载后上传，字段内先模式/小时再分钟；与旧实现同序）。
fn validate_trigger_update(req: &UpdateTriggerConfigRequest) -> Result<(), String> {
    if let Some(ref download) = req.download_trigger {
        if let Some(ref mode) = download.poll_mode {
            if mode != "interval" && mode != "scheduled" {
                return Err("无效的轮询模式，必须是 'interval' 或 'scheduled'".to_string());
            }
        }
        if let Some(hour) = download.poll_scheduled_hour {
            if hour > 23 {
                return Err("小时必须在 0-23 之间".to_string());
            }
        }
        if let Some(minute) = download.poll_scheduled_minute {
            if minute > 59 {
                return Err("分钟必须在 0-59 之间".to_string());
            }
        }
    }

    if let Some(ref upload) = req.upload_trigger {
        if let Some(hour) = upload.fallback_scheduled_hour {
            if hour > 23 {
                return Err("小时必须在 0-23 之间".to_string());
            }
        }
        if let Some(minute) = upload.fallback_scheduled_minute {
            if minute > 59 {
                return Err("分钟必须在 0-59 之间".to_string());
            }
        }
    }

    Ok(())
}

/// 把请求中的 `Some` 字段覆盖到当前配置（缺省字段保持原值）。
fn apply_trigger_update(config: &mut AutoBackupConfig, req: &UpdateTriggerConfigRequest) {
    if let Some(ref upload) = req.upload_trigger {
        if let Some(v) = upload.watch_enabled {
            config.upload_trigger.watch_enabled = v;
        }
        if let Some(v) = upload.watch_debounce_ms {
            config.upload_trigger.watch_debounce_ms = v;
        }
        if let Some(v) = upload.watch_recursive {
            config.upload_trigger.watch_recursive = v;
        }
        if let Some(v) = upload.fallback_interval_enabled {
            config.upload_trigger.fallback_interval_enabled = v;
        }
        if let Some(v) = upload.fallback_interval_minutes {
            config.upload_trigger.fallback_interval_minutes = v;
        }
        if let Some(v) = upload.fallback_scheduled_enabled {
            config.upload_trigger.fallback_scheduled_enabled = v;
        }
        if let Some(v) = upload.fallback_scheduled_hour {
            config.upload_trigger.fallback_scheduled_hour = v;
        }
        if let Some(v) = upload.fallback_scheduled_minute {
            config.upload_trigger.fallback_scheduled_minute = v;
        }
    }

    if let Some(ref download) = req.download_trigger {
        if let Some(ref v) = download.poll_mode {
            config.download_trigger.poll_mode = v.clone();
        }
        if let Some(v) = download.poll_interval_minutes {
            config.download_trigger.poll_interval_minutes = v;
        }
        if let Some(v) = download.poll_scheduled_hour {
            config.download_trigger.poll_scheduled_hour = v;
        }
        if let Some(v) = download.poll_scheduled_minute {
            config.download_trigger.poll_scheduled_minute = v;
        }
    }
}

/// 重置同步状态后的 warning 文案（单元素）。
fn reset_sync_state_warning(deleted: usize) -> String {
    format!(
        "同步状态已重置（清除 {} 条记录），下次同步将重新建立基线。建议等待下一次完整同步自动完成后再编辑本地文件，或手动触发一次同步。",
        deleted
    )
}

// =====================================================
// 备份配置用例
// =====================================================

/// 获取所有备份配置（`GET /api/v1/autobackup/configs`）。
pub async fn list_backup_configs(state: &AppState) -> CoreResult<Vec<BackupConfig>> {
    let manager = get_manager(state).await?;
    Ok(manager.get_all_configs())
}

/// 获取单个备份配置（`GET /api/v1/autobackup/configs/:id`）。
pub async fn get_backup_config(state: &AppState, id: &str) -> CoreResult<BackupConfig> {
    let manager = get_manager(state).await?;
    if let Some(config) = manager.get_config(id) {
        Ok(config)
    } else {
        Err(CoreError::not_found("配置不存在"))
    }
}

/// 创建备份配置（`POST /api/v1/autobackup/configs`）。
///
/// owner 解析与校验顺序保持旧实现：
/// `request.uid` 显式值 → 活跃账号；都没有 → 400；解析后的 uid 必须存在于账号管理器，
/// 否则 400；随后计算 Sync+Watch warnings 并调用 manager 创建。
pub async fn create_backup_config(
    state: &AppState,
    request: CreateBackupConfigRequest,
) -> CoreResult<CreateBackupConfigOutcome> {
    ensure_writable(state)?;
    let manager = get_manager(state).await?;

    // 完整的 owner_uid 校验：
    //   - effective_uid = req.uid.or(active_uid)
    //   - 解析失败（None 且无 active）→ 400 拒绝
    //   - 解析后必须存在于 account_manager → 否则 400 拒绝
    let effective_uid_raw: u64 = match request.uid {
        Some(raw) => raw,
        None => match *state.active_uid.read().await {
            Some(active) => active.raw(),
            None => {
                return Err(CoreError::invalid_argument(
                    "无活跃账号且未显式传入 uid，无法创建备份配置（请先登录）",
                ));
            }
        },
    };

    // 校验账号存在
    {
        let mgr = state.account_manager.lock().await;
        if mgr.get_user(Uid::new(effective_uid_raw)).is_none() {
            return Err(CoreError::invalid_argument(format!(
                "账号 uid={} 不存在或已被删除，无法创建备份配置",
                effective_uid_raw
            )));
        }
    }

    let mut request = request;
    request.uid = Some(effective_uid_raw);

    // 收集 Sync 配置的 warnings
    let warnings = collect_sync_warnings(
        request.direction,
        request.watch_config.enabled,
        request.sync_conflict_strategy,
    );

    match manager.create_config(request).await {
        Ok(config) => Ok(CreateBackupConfigOutcome { config, warnings }),
        Err(e) => Err(CoreError::invalid_argument(e.to_string())),
    }
}

/// 更新备份配置（`PUT /api/v1/autobackup/configs/:id`）。
pub async fn update_backup_config(
    state: &AppState,
    id: &str,
    request: UpdateBackupConfigRequest,
) -> CoreResult<BackupConfig> {
    ensure_writable(state)?;
    let manager = get_manager(state).await?;
    match manager.update_config(id, request).await {
        Ok(config) => Ok(config),
        Err(e) => Err(CoreError::invalid_argument(e.to_string())),
    }
}

/// 启用备份配置（`POST /api/v1/autobackup/configs/:id/enable`）。
pub async fn enable_backup_config(state: &AppState, id: &str) -> CoreResult<BackupConfig> {
    ensure_writable(state)?;
    let manager = get_manager(state).await?;
    match manager.update_config(id, set_enabled_request(true)).await {
        Ok(config) => Ok(config),
        Err(e) => Err(CoreError::invalid_argument(e.to_string())),
    }
}

/// 禁用备份配置（`POST /api/v1/autobackup/configs/:id/disable`）。
pub async fn disable_backup_config(state: &AppState, id: &str) -> CoreResult<BackupConfig> {
    ensure_writable(state)?;
    let manager = get_manager(state).await?;
    match manager.update_config(id, set_enabled_request(false)).await {
        Ok(config) => Ok(config),
        Err(e) => Err(CoreError::invalid_argument(e.to_string())),
    }
}

/// 删除备份配置（`DELETE /api/v1/autobackup/configs/:id`）。
pub async fn delete_backup_config(state: &AppState, id: &str) -> CoreResult<()> {
    ensure_writable(state)?;
    let manager = get_manager(state).await?;
    match manager.delete_config(id).await {
        Ok(()) => Ok(()),
        Err(e) => Err(CoreError::invalid_argument(e.to_string())),
    }
}

// =====================================================
// 备份任务 / 子任务用例
// =====================================================

/// 手动触发备份（`POST /api/v1/autobackup/configs/:id/trigger`）。
pub async fn trigger_backup(
    state: &AppState,
    config_id: &str,
) -> CoreResult<TriggerBackupResponse> {
    ensure_writable(state)?;
    let manager = get_manager(state).await?;
    match manager.trigger_backup(config_id).await {
        Ok(task_id) => Ok(TriggerBackupResponse { task_id }),
        Err(e) => Err(CoreError::invalid_argument(e.to_string())),
    }
}

/// 获取备份任务（`GET /api/v1/autobackup/tasks/:id`）。
///
/// 仅清空 `pending_upload_task_ids` / `pending_download_task_ids` / `transfer_task_map`，
/// 保留 `pending_files`（与旧实现一致）。
pub async fn get_backup_task(state: &AppState, task_id: &str) -> CoreResult<BackupTask> {
    let manager = get_manager(state).await?;
    if let Some(mut task) = manager.get_task_async(task_id).await {
        strip_task_internal_fields(&mut task, false);
        Ok(task)
    } else {
        Err(CoreError::not_found("任务不存在"))
    }
}

/// 获取配置的任务列表（`GET /api/v1/autobackup/configs/:id/tasks`，支持分页）。
pub async fn list_backup_tasks(
    state: &AppState,
    config_id: &str,
    params: BackupTasksQuery,
) -> CoreResult<BackupTasksResponse> {
    let manager = get_manager(state).await?;
    let page = params.page.unwrap_or(1);
    let page_size = params.page_size.unwrap_or(20);

    let (mut tasks, total) = manager
        .list_tasks_by_config_async(config_id, page, page_size)
        .await;
    // 清除大型内部追踪字段，减少响应体积
    for task in &mut tasks {
        strip_task_internal_fields(task, true);
    }
    Ok(BackupTasksResponse {
        tasks,
        total,
        page,
        page_size,
    })
}

/// 取消备份任务（`POST /api/v1/autobackup/tasks/:id/cancel`）。
pub async fn cancel_backup_task(state: &AppState, task_id: &str) -> CoreResult<()> {
    ensure_writable(state)?;
    let manager = get_manager(state).await?;
    match manager.cancel_task(task_id).await {
        Ok(()) => Ok(()),
        Err(e) => Err(CoreError::invalid_argument(e.to_string())),
    }
}

/// 暂停备份任务（`POST /api/v1/autobackup/tasks/:id/pause`）。
pub async fn pause_backup_task(state: &AppState, task_id: &str) -> CoreResult<()> {
    ensure_writable(state)?;
    let manager = get_manager(state).await?;
    match manager.pause_task(task_id).await {
        Ok(()) => Ok(()),
        Err(e) => Err(CoreError::invalid_argument(e.to_string())),
    }
}

/// 恢复备份任务（`POST /api/v1/autobackup/tasks/:id/resume`）。
pub async fn resume_backup_task(state: &AppState, task_id: &str) -> CoreResult<()> {
    ensure_writable(state)?;
    let manager = get_manager(state).await?;
    match manager.resume_task(task_id).await {
        Ok(()) => Ok(()),
        Err(e) => Err(CoreError::invalid_argument(e.to_string())),
    }
}

/// 删除备份任务（`DELETE /api/v1/autobackup/tasks/:id`）。
pub async fn delete_backup_task(state: &AppState, task_id: &str) -> CoreResult<()> {
    ensure_writable(state)?;
    let manager = get_manager(state).await?;
    match manager.delete_task(task_id).await {
        Ok(()) => Ok(()),
        Err(e) => Err(CoreError::invalid_argument(e.to_string())),
    }
}

/// 获取任务的子任务列表（`GET /api/v1/autobackup/tasks/:id/files`，支持分页）。
pub async fn list_file_tasks(
    state: &AppState,
    task_id: &str,
    params: FileTasksQuery,
) -> CoreResult<FileTasksResponse> {
    let manager = get_manager(state).await?;
    let page = params.page.unwrap_or(1);
    let page_size = params.page_size.unwrap_or(20);

    match manager.get_file_tasks_async(task_id, page, page_size).await {
        Some((file_tasks, total)) => Ok(FileTasksResponse {
            file_tasks,
            total,
            page,
            page_size,
        }),
        None => Err(CoreError::not_found("任务不存在")),
    }
}

/// 重试单个文件任务
/// （`POST /api/v1/autobackup/tasks/:task_id/files/:file_task_id/retry`）。
pub async fn retry_file_task(
    state: &AppState,
    task_id: &str,
    file_task_id: &str,
) -> CoreResult<()> {
    ensure_writable(state)?;
    let manager = get_manager(state).await?;
    match manager.retry_file_task(task_id, file_task_id).await {
        Ok(()) => Ok(()),
        Err(e) => Err(CoreError::invalid_argument(e.to_string())),
    }
}

// =====================================================
// 加密密钥用例（数据导出见 core::encryption_export）
// =====================================================

/// 获取加密状态（`GET /api/v1/autobackup/encryption/status`）。
pub async fn get_encryption_status(state: &AppState) -> CoreResult<EncryptionStatusResponse> {
    let manager = get_manager(state).await?;
    let status = manager.get_encryption_status_nonblocking();
    Ok(map_encryption_status(status))
}

/// 生成加密密钥（`POST /api/v1/autobackup/encryption/key/generate`）。
///
/// 失败经旧 `internal_error`（HTTP 500），算法映射见 [`parse_encryption_algorithm`]。
pub async fn generate_encryption_key(
    state: &AppState,
    request: GenerateKeyRequest,
) -> CoreResult<GenerateKeyResponse> {
    ensure_writable(state)?;
    let manager = get_manager(state).await?;
    let algorithm = parse_encryption_algorithm(request.algorithm.as_deref());

    match manager.generate_encryption_key(algorithm) {
        Ok(key) => Ok(GenerateKeyResponse { key }),
        Err(e) => Err(CoreError::internal(e.to_string())),
    }
}

/// 导入加密密钥（`POST /api/v1/autobackup/encryption/key/import`）。
///
/// 失败经旧 `bad_request_error`（HTTP 400）。
pub async fn import_encryption_key(state: &AppState, request: ImportKeyRequest) -> CoreResult<()> {
    ensure_writable(state)?;
    let manager = get_manager(state).await?;
    let algorithm = parse_encryption_algorithm(request.algorithm.as_deref());

    match manager.configure_encryption(&request.key, algorithm) {
        Ok(()) => Ok(()),
        Err(e) => Err(CoreError::invalid_argument(e.to_string())),
    }
}

/// 导出加密密钥（`GET /api/v1/autobackup/encryption/key/export`，高敏明文）。
///
/// 失败经旧 `bad_request_error`（HTTP 400；未配置时为 `加密密钥未配置`）。
pub async fn export_encryption_key(state: &AppState) -> CoreResult<ExportKeyResponse> {
    let manager = get_manager(state).await?;
    match manager.export_encryption_key() {
        Ok(key) => Ok(ExportKeyResponse { key }),
        Err(e) => Err(CoreError::invalid_argument(e.to_string())),
    }
}

/// 删除加密密钥（`DELETE /api/v1/autobackup/encryption/key`，保留历史密钥）。
///
/// 失败经旧 `internal_error`（HTTP 500）。
pub async fn delete_encryption_key(state: &AppState) -> CoreResult<()> {
    ensure_writable(state)?;
    let manager = get_manager(state).await?;
    match manager.delete_encryption_key() {
        Ok(()) => Ok(()),
        Err(e) => Err(CoreError::internal(e.to_string())),
    }
}

/// 强制删除所有加密密钥（含历史）（`DELETE /api/v1/autobackup/encryption/key/force`）。
///
/// 警告：这将导致无法解密任何已加密的文件。失败经旧 `internal_error`（HTTP 500）。
pub async fn force_delete_encryption_key(state: &AppState) -> CoreResult<()> {
    ensure_writable(state)?;
    let manager = get_manager(state).await?;
    match manager.force_delete_encryption_key() {
        Ok(()) => Ok(()),
        Err(e) => Err(CoreError::internal(e.to_string())),
    }
}

// =====================================================
// 状态 / 统计 / 清理用例
// =====================================================

/// 获取管理器状态（`GET /api/v1/autobackup/status`）。
pub async fn get_manager_status(state: &AppState) -> CoreResult<ManagerStatusResponse> {
    let manager = get_manager(state).await?;
    Ok(map_manager_status(manager.get_status_nonblocking()))
}

/// 获取记录统计（`GET /api/v1/autobackup/stats`）。
pub async fn get_record_stats(state: &AppState) -> CoreResult<RecordStatsResponse> {
    let manager = get_manager(state).await?;
    match manager.get_record_stats() {
        Ok(stats) => Ok(map_record_stats(stats)),
        Err(e) => Err(CoreError::internal(e.to_string())),
    }
}

/// 清理过期记录（`POST /api/v1/autobackup/cleanup`，`days` 缺省 30）。
pub async fn cleanup_records(
    state: &AppState,
    request: CleanupRecordsRequest,
) -> CoreResult<CleanupRecordsResponse> {
    ensure_writable(state)?;
    let manager = get_manager(state).await?;
    let days = request.days.unwrap_or(30);
    match manager.cleanup_old_records(days) {
        Ok((upload, download, snapshot)) => Ok(CleanupRecordsResponse {
            upload_deleted: upload,
            download_deleted: download,
            snapshot_deleted: snapshot,
        }),
        Err(e) => Err(CoreError::internal(e.to_string())),
    }
}

// =====================================================
// 同步状态 / tombstone 用例
// =====================================================

/// 重置指定 Sync 配置的同步状态
/// （`POST /api/v1/autobackup/configs/:config_id/sync-state/reset`）。
///
/// 校验顺序：配置存在（400）→ 方向为 Sync（400）→ 无活跃任务（400）→
/// 无暂停/排队任务（400）→ 重置并返回 deleted + 旧 warning 文案。
pub async fn reset_sync_state(
    state: &AppState,
    config_id: &str,
) -> CoreResult<ResetSyncStateOutcome> {
    ensure_writable(state)?;
    let manager = get_manager(state).await?;

    // 校验配置存在且方向为 Sync（旧实现为 400 而非 404）
    let config = manager
        .get_config(config_id)
        .ok_or_else(|| CoreError::invalid_argument("配置不存在"))?;

    if config.direction != BackupDirection::Sync {
        return Err(CoreError::invalid_argument(
            "仅 Sync 方向的配置可以重置同步状态",
        ));
    }

    // 检查是否有正在运行或暂停/排队的同步任务：恢复暂停的任务会在已清空的
    // SyncState 上执行旧的传输计划，因此必须排除 Paused 和 Queued。
    if manager.has_active_tasks(config_id) {
        return Err(CoreError::invalid_argument(
            "该配置有正在运行的同步任务，请等待完成后再重置",
        ));
    }
    if manager.has_incomplete_sync_tasks(config_id) {
        return Err(CoreError::invalid_argument(
            "该配置有暂停或排队中的同步任务，请先取消这些任务后再重置",
        ));
    }

    // 重置 SyncState 并标记 needs_full_sync
    let deleted = manager
        .reset_sync_state(config_id)
        .await
        .map_err(|e| CoreError::invalid_argument(format!("重置同步状态失败: {}", e)))?;

    let warnings = vec![reset_sync_state_warning(deleted)];
    Ok(ResetSyncStateOutcome { deleted, warnings })
}

/// 查询 Sync 配置的 tombstone 列表
/// （`GET /api/v1/autobackup/configs/:config_id/sync-state/tombstones`）。
pub async fn list_tombstones(state: &AppState, config_id: &str) -> CoreResult<Vec<TombstoneInfo>> {
    let manager = get_manager(state).await?;

    // 旧实现：配置不存在/方向不对均返回 400（而非 404）
    let config = manager
        .get_config(config_id)
        .ok_or_else(|| CoreError::invalid_argument("配置不存在"))?;

    if config.direction != BackupDirection::Sync {
        return Err(CoreError::invalid_argument(
            "仅 Sync 方向的配置有 tombstone 信息",
        ));
    }

    manager
        .list_sync_tombstones(config_id)
        .map_err(|e| CoreError::invalid_argument(format!("查询 tombstone 列表失败: {}", e)))
}

// =====================================================
// 系统 / 调试用例
// =====================================================

/// 获取文件状态追踪信息（未注册路由 `get_file_state`，仅保留为诊断能力）。
pub async fn get_file_state(
    state: &AppState,
    params: FileStateQuery,
) -> CoreResult<FileStateResponse> {
    let manager = get_manager(state).await?;
    let file_state = manager.get_file_state(&params.path);
    Ok(map_file_state(params.path, file_state))
}

/// 获取系统健康检查状态（未注册路由 `get_health_check`，仅保留为诊断能力）。
pub async fn get_health_check(state: &AppState) -> CoreResult<HealthCheckResponse> {
    let manager = get_manager(state).await?;
    let health = manager.health_check().await;
    Ok(map_health_check(&health, chrono::Utc::now().to_rfc3339()))
}

/// 检测当前环境的文件监听能力（`GET /api/v1/system/watch-capability`）。
///
/// 纯平台探测 + 临时 watcher 创建校验；不依赖账号/备份管理器，但仍受 Core 运行守卫约束。
pub async fn get_watch_capability() -> CoreResult<WatchCapabilityResponse> {
    let (platform, backend) = detect_watch_platform();
    let inotify_limit = if platform == "linux" {
        read_inotify_watch_limit()
    } else {
        None
    };
    let watcher_error = probe_watcher_error();
    Ok(evaluate_watch_capability(WatchProbe {
        platform,
        backend,
        inotify_limit,
        watcher_error,
    }))
}

// =====================================================
// 全局触发配置用例
// =====================================================

/// 获取全局自动备份触发配置（`GET /api/v1/config/autobackup/trigger`）。
pub async fn get_trigger_config(state: &AppState) -> CoreResult<GlobalTriggerConfigResponse> {
    let config = state.config.read().await;
    Ok(trigger_config_response(&config.autobackup))
}

/// 更新全局自动备份触发配置（`PUT /api/v1/config/autobackup/trigger`）。
///
/// 顺序保持旧实现：参数校验（InvalidArgument）→ 持配置写锁克隆/覆盖/落盘/回写 →
/// 释放锁 → 尽力通知自动备份管理器刷新调度器（管理器不存在时忽略）→ 返回更新后的配置。
pub async fn update_trigger_config(
    state: &AppState,
    req: UpdateTriggerConfigRequest,
) -> CoreResult<GlobalTriggerConfigResponse> {
    ensure_writable(state)?;
    tracing::info!("更新自动备份触发配置");

    // 验证请求参数（先下载后上传，顺序影响多字段同时非法的报错文案）
    validate_trigger_update(&req).map_err(CoreError::invalid_argument)?;

    // 获取当前配置并更新（持写锁直到回写内存，避免与其他保存交错丢更新）
    let autobackup = {
        let mut config_guard = state.config.write().await;
        let mut config = config_guard.clone();

        apply_trigger_update(&mut config.autobackup, &req);

        // 保存到文件
        config
            .save_to_file(APP_CONFIG_PATH)
            .await
            .map_err(|e| CoreError::internal(e.to_string()))?;

        // 更新内存中的配置
        *config_guard = config.clone();
        config.autobackup
    };

    let response = trigger_config_response(&autobackup);

    // 通知自动备份管理器更新调度器配置（失败忽略，保持旧语义）
    if let Ok(manager) = get_manager(state).await {
        manager
            .update_trigger_config(
                autobackup.upload_trigger.clone(),
                autobackup.download_trigger.clone(),
            )
            .await;
        tracing::info!("✓ 自动备份管理器触发配置已更新");
    }

    tracing::info!("自动备份触发配置更新成功");

    Ok(response)
}

// =====================================================
// Core 门面（FFI / HTTP 统一入口；均带 `ensure_running` 守卫）
// =====================================================

impl Core {
    /// 获取所有备份配置。
    pub async fn list_backup_configs(&self) -> CoreResult<Vec<BackupConfig>> {
        self.ensure_running()?;
        list_backup_configs(self.state()).await
    }

    /// 获取单个备份配置。
    pub async fn get_backup_config(&self, id: &str) -> CoreResult<BackupConfig> {
        self.ensure_running()?;
        get_backup_config(self.state(), id).await
    }

    /// 创建备份配置（含 owner_uid 校验与 Sync+Watch warnings）。
    pub async fn create_backup_config(
        &self,
        request: CreateBackupConfigRequest,
    ) -> CoreResult<CreateBackupConfigOutcome> {
        self.ensure_running()?;
        create_backup_config(self.state(), request).await
    }

    /// 更新备份配置。
    pub async fn update_backup_config(
        &self,
        id: &str,
        request: UpdateBackupConfigRequest,
    ) -> CoreResult<BackupConfig> {
        self.ensure_running()?;
        update_backup_config(self.state(), id, request).await
    }

    /// 启用备份配置。
    pub async fn enable_backup_config(&self, id: &str) -> CoreResult<BackupConfig> {
        self.ensure_running()?;
        enable_backup_config(self.state(), id).await
    }

    /// 禁用备份配置。
    pub async fn disable_backup_config(&self, id: &str) -> CoreResult<BackupConfig> {
        self.ensure_running()?;
        disable_backup_config(self.state(), id).await
    }

    /// 删除备份配置。
    pub async fn delete_backup_config(&self, id: &str) -> CoreResult<()> {
        self.ensure_running()?;
        delete_backup_config(self.state(), id).await
    }

    /// 手动触发备份。
    pub async fn trigger_backup(&self, config_id: &str) -> CoreResult<TriggerBackupResponse> {
        self.ensure_running()?;
        trigger_backup(self.state(), config_id).await
    }

    /// 获取备份任务详情（已清理内部追踪字段）。
    pub async fn get_backup_task(&self, task_id: &str) -> CoreResult<BackupTask> {
        self.ensure_running()?;
        get_backup_task(self.state(), task_id).await
    }

    /// 获取配置的任务列表（分页，缺省 page=1/page_size=20）。
    pub async fn list_backup_tasks(
        &self,
        config_id: &str,
        query: BackupTasksQuery,
    ) -> CoreResult<BackupTasksResponse> {
        self.ensure_running()?;
        list_backup_tasks(self.state(), config_id, query).await
    }

    /// 取消备份任务。
    pub async fn cancel_backup_task(&self, task_id: &str) -> CoreResult<()> {
        self.ensure_running()?;
        cancel_backup_task(self.state(), task_id).await
    }

    /// 暂停备份任务。
    pub async fn pause_backup_task(&self, task_id: &str) -> CoreResult<()> {
        self.ensure_running()?;
        pause_backup_task(self.state(), task_id).await
    }

    /// 恢复备份任务。
    pub async fn resume_backup_task(&self, task_id: &str) -> CoreResult<()> {
        self.ensure_running()?;
        resume_backup_task(self.state(), task_id).await
    }

    /// 删除备份任务。
    pub async fn delete_backup_task(&self, task_id: &str) -> CoreResult<()> {
        self.ensure_running()?;
        delete_backup_task(self.state(), task_id).await
    }

    /// 获取任务的子任务列表（分页，缺省 page=1/page_size=20）。
    pub async fn list_file_tasks(
        &self,
        task_id: &str,
        query: FileTasksQuery,
    ) -> CoreResult<FileTasksResponse> {
        self.ensure_running()?;
        list_file_tasks(self.state(), task_id, query).await
    }

    /// 重试单个文件任务。
    pub async fn retry_file_task(&self, task_id: &str, file_task_id: &str) -> CoreResult<()> {
        self.ensure_running()?;
        retry_file_task(self.state(), task_id, file_task_id).await
    }

    /// 获取加密状态。
    pub async fn get_encryption_status(&self) -> CoreResult<EncryptionStatusResponse> {
        self.ensure_running()?;
        get_encryption_status(self.state()).await
    }

    /// 生成加密密钥。
    pub async fn generate_encryption_key(
        &self,
        request: GenerateKeyRequest,
    ) -> CoreResult<GenerateKeyResponse> {
        self.ensure_running()?;
        generate_encryption_key(self.state(), request).await
    }

    /// 导入加密密钥。
    pub async fn import_encryption_key(&self, request: ImportKeyRequest) -> CoreResult<()> {
        self.ensure_running()?;
        import_encryption_key(self.state(), request).await
    }

    /// 导出加密密钥（高敏明文）。
    pub async fn export_encryption_key(&self) -> CoreResult<ExportKeyResponse> {
        self.ensure_running()?;
        export_encryption_key(self.state()).await
    }

    /// 删除当前加密密钥（保留历史密钥）。
    pub async fn delete_encryption_key(&self) -> CoreResult<()> {
        self.ensure_running()?;
        delete_encryption_key(self.state()).await
    }

    /// 强制删除所有加密密钥（包括历史）。
    pub async fn force_delete_encryption_key(&self) -> CoreResult<()> {
        self.ensure_running()?;
        force_delete_encryption_key(self.state()).await
    }

    /// 获取管理器状态。
    pub async fn get_manager_status(&self) -> CoreResult<ManagerStatusResponse> {
        self.ensure_running()?;
        get_manager_status(self.state()).await
    }

    /// 获取记录统计。
    pub async fn get_record_stats(&self) -> CoreResult<RecordStatsResponse> {
        self.ensure_running()?;
        get_record_stats(self.state()).await
    }

    /// 清理过期记录（`days` 缺省 30）。
    pub async fn cleanup_records(
        &self,
        request: CleanupRecordsRequest,
    ) -> CoreResult<CleanupRecordsResponse> {
        self.ensure_running()?;
        cleanup_records(self.state(), request).await
    }

    /// 重置 Sync 配置的同步状态。
    pub async fn reset_sync_state(&self, config_id: &str) -> CoreResult<ResetSyncStateOutcome> {
        self.ensure_running()?;
        reset_sync_state(self.state(), config_id).await
    }

    /// 查询 Sync 配置的 tombstone 列表。
    pub async fn list_tombstones(&self, config_id: &str) -> CoreResult<Vec<TombstoneInfo>> {
        self.ensure_running()?;
        list_tombstones(self.state(), config_id).await
    }

    /// 查询文件状态追踪信息（未注册路由的诊断能力）。
    pub async fn get_file_state(&self, query: FileStateQuery) -> CoreResult<FileStateResponse> {
        self.ensure_running()?;
        get_file_state(self.state(), query).await
    }

    /// 获取系统健康检查状态（未注册路由的诊断能力）。
    pub async fn get_health_check(&self) -> CoreResult<HealthCheckResponse> {
        self.ensure_running()?;
        get_health_check(self.state()).await
    }

    /// 检测当前环境的文件监听能力。
    pub async fn get_watch_capability(&self) -> CoreResult<WatchCapabilityResponse> {
        self.ensure_running()?;
        get_watch_capability().await
    }

    /// 获取全局自动备份触发配置。
    pub async fn get_trigger_config(&self) -> CoreResult<GlobalTriggerConfigResponse> {
        self.ensure_running()?;
        get_trigger_config(self.state()).await
    }

    /// 更新全局自动备份触发配置（校验 → 落盘 → 内存 → 通知管理器）。
    pub async fn update_trigger_config(
        &self,
        request: UpdateTriggerConfigRequest,
    ) -> CoreResult<GlobalTriggerConfigResponse> {
        self.ensure_running()?;
        update_trigger_config(self.state(), request).await
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::autobackup::task::{BackupFileStatus, BackupTaskStatus, TriggerType};
    use crate::config::UploadTriggerConfig;
    use chrono::TimeZone;
    use serde_json::json;
    use std::collections::{HashMap, HashSet};
    use std::path::PathBuf;

    // ------------------------------------------------------------------
    // 测试样本
    // ------------------------------------------------------------------

    fn sample_config() -> BackupConfig {
        BackupConfig {
            id: "cfg-1".to_string(),
            name: "测试配置".to_string(),
            local_path: PathBuf::from("/tmp/local"),
            remote_path: "/backup".to_string(),
            direction: BackupDirection::Sync,
            watch_config: Default::default(),
            poll_config: Default::default(),
            filter_config: Default::default(),
            encrypt_enabled: false,
            upload_conflict_strategy: None,
            download_conflict_strategy: None,
            sync_conflict_strategy: Some(SyncConflictStrategy::NewerWins),
            sync_init_mode: None,
            needs_full_sync: false,
            enabled: true,
            created_at: chrono::Utc
                .with_ymd_and_hms(2026, 1, 2, 3, 4, 5)
                .single()
                .unwrap(),
            updated_at: chrono::Utc
                .with_ymd_and_hms(2026, 1, 2, 3, 4, 5)
                .single()
                .unwrap(),
            owner_uid: Some(1001),
        }
    }

    fn sample_file_task() -> BackupFileTask {
        let now = chrono::Utc
            .with_ymd_and_hms(2026, 1, 2, 3, 4, 5)
            .single()
            .unwrap();
        BackupFileTask {
            id: "f-1".to_string(),
            parent_task_id: "t-1".to_string(),
            local_path: PathBuf::from("/tmp/local/a.txt"),
            remote_path: "/backup/a.txt".to_string(),
            file_size: 3,
            head_md5: None,
            fs_id: None,
            status: BackupFileStatus::Pending,
            sub_phase: None,
            skip_reason: None,
            encrypted: false,
            encrypted_name: None,
            temp_encrypted_path: None,
            transferred_bytes: 0,
            decrypt_progress: None,
            error_message: None,
            retry_count: 0,
            related_task_id: None,
            backup_operation_type: None,
            sync_remote_mtime: None,
            sync_remote_size: None,
            sync_remote_fs_id: None,
            created_at: now,
            updated_at: now,
        }
    }

    fn sample_task() -> BackupTask {
        BackupTask {
            id: "t-1".to_string(),
            config_id: "cfg-1".to_string(),
            status: BackupTaskStatus::Queued,
            sub_phase: None,
            trigger_type: TriggerType::Manual,
            pending_files: vec![sample_file_task()],
            completed_count: 0,
            failed_count: 0,
            skipped_count: 0,
            total_count: 1,
            transferred_bytes: 0,
            total_bytes: 3,
            scan_progress: None,
            created_at: chrono::Utc
                .with_ymd_and_hms(2026, 1, 2, 3, 4, 5)
                .single()
                .unwrap(),
            started_at: None,
            completed_at: None,
            error_message: None,
            pending_upload_task_ids: HashSet::from(["up-1".to_string()]),
            pending_download_task_ids: HashSet::from(["down-1".to_string()]),
            transfer_task_map: HashMap::from([("tr-1".to_string(), "f-1".to_string())]),
            owner_uid: Some(1001),
        }
    }

    fn sample_upload_trigger() -> UploadTriggerConfig {
        UploadTriggerConfig {
            watch_enabled: true,
            watch_debounce_ms: 3000,
            watch_recursive: true,
            fallback_interval_enabled: true,
            fallback_interval_minutes: 30,
            fallback_scheduled_enabled: true,
            fallback_scheduled_hour: 2,
            fallback_scheduled_minute: 0,
        }
    }

    // ------------------------------------------------------------------
    // DTO：线缆字段/默认值/省略规则 + 双向 serde
    // ------------------------------------------------------------------

    #[test]
    fn trigger_backup_and_key_dtos_keep_wire_shape_and_roundtrip() {
        let resp = TriggerBackupResponse {
            task_id: "task-1".to_string(),
        };
        let json_v = serde_json::to_value(&resp).unwrap();
        assert_eq!(json_v, json!({"task_id": "task-1"}));
        assert_eq!(
            serde_json::from_value::<TriggerBackupResponse>(json_v).unwrap(),
            resp
        );

        let gen = GenerateKeyResponse {
            key: "base64key".to_string(),
        };
        assert_eq!(
            serde_json::to_value(&gen).unwrap(),
            json!({"key": "base64key"})
        );
        assert_eq!(
            serde_json::from_value::<GenerateKeyResponse>(json!({"key": "base64key"})).unwrap(),
            gen
        );

        let export = ExportKeyResponse {
            key: "base64key".to_string(),
        };
        assert_eq!(
            serde_json::to_value(&export).unwrap(),
            json!({"key": "base64key"})
        );
        assert_eq!(
            serde_json::from_value::<ExportKeyResponse>(json!({"key": "base64key"})).unwrap(),
            export
        );
    }

    #[test]
    fn generate_and_import_key_requests_accept_missing_algorithm() {
        let gen: GenerateKeyRequest = serde_json::from_value(json!({})).unwrap();
        assert_eq!(gen.algorithm, None);
        let gen: GenerateKeyRequest =
            serde_json::from_value(json!({"algorithm": "ChaCha20-Poly1305"})).unwrap();
        assert_eq!(gen.algorithm.as_deref(), Some("ChaCha20-Poly1305"));
        assert_eq!(
            serde_json::to_value(&gen).unwrap(),
            json!({"algorithm": "ChaCha20-Poly1305"})
        );
        assert_eq!(
            serde_json::from_value::<GenerateKeyRequest>(
                serde_json::to_value(GenerateKeyRequest::default()).unwrap()
            )
            .unwrap(),
            GenerateKeyRequest::default()
        );

        let import: ImportKeyRequest = serde_json::from_value(json!({"key": "k"})).unwrap();
        assert_eq!(import.key, "k");
        assert_eq!(import.algorithm, None);
        let import: ImportKeyRequest =
            serde_json::from_value(json!({"key": "k", "algorithm": "ChaCha20-Poly1305"})).unwrap();
        assert_eq!(import.algorithm.as_deref(), Some("ChaCha20-Poly1305"));
        let back: ImportKeyRequest =
            serde_json::from_value(serde_json::to_value(&import).unwrap()).unwrap();
        assert_eq!(back, import);

        // 必填 key 缺失时仍应反序列化失败
        assert!(serde_json::from_value::<ImportKeyRequest>(json!({})).is_err());
    }

    #[test]
    fn encryption_status_response_serializes_debug_algorithm_and_roundtrips() {
        let resp = EncryptionStatusResponse {
            enabled: true,
            has_key: true,
            algorithm: "Aes256Gcm".to_string(),
            key_created_at: Some("2026-01-02T03:04:05+00:00".to_string()),
        };
        let value = serde_json::to_value(&resp).unwrap();
        assert_eq!(
            value,
            json!({
                "enabled": true,
                "has_key": true,
                "algorithm": "Aes256Gcm",
                "key_created_at": "2026-01-02T03:04:05+00:00"
            })
        );
        let back: EncryptionStatusResponse = serde_json::from_value(value).unwrap();
        assert_eq!(back, resp);

        let resp = EncryptionStatusResponse {
            enabled: false,
            has_key: false,
            algorithm: "ChaCha20Poly1305".to_string(),
            key_created_at: None,
        };
        let value = serde_json::to_value(&resp).unwrap();
        assert_eq!(value["key_created_at"], serde_json::Value::Null);
        assert_eq!(value["algorithm"], "ChaCha20Poly1305");
    }

    #[test]
    fn manager_status_record_stats_and_cleanup_dtos_keep_fields() {
        let status = ManagerStatusResponse {
            config_count: 2,
            active_task_count: 1,
            watcher_running: true,
            watched_path_count: 3,
            poll_schedule_count: 4,
            encryption_enabled: false,
            scan_slots: "0/2".to_string(),
            encrypt_slots: "0/2".to_string(),
        };
        let value = serde_json::to_value(&status).unwrap();
        assert_eq!(
            value,
            json!({
                "config_count": 2,
                "active_task_count": 1,
                "watcher_running": true,
                "watched_path_count": 3,
                "poll_schedule_count": 4,
                "encryption_enabled": false,
                "scan_slots": "0/2",
                "encrypt_slots": "0/2"
            })
        );
        assert_eq!(
            serde_json::from_value::<ManagerStatusResponse>(value).unwrap(),
            status
        );

        let stats = RecordStatsResponse {
            upload_count: 5,
            download_count: 6,
            snapshot_count: 7,
        };
        let value = serde_json::to_value(&stats).unwrap();
        assert_eq!(
            value,
            json!({"upload_count": 5, "download_count": 6, "snapshot_count": 7})
        );
        assert_eq!(
            serde_json::from_value::<RecordStatsResponse>(value).unwrap(),
            stats
        );

        // `days` 缺省 → None（Core 侧再 unwrap_or(30)）
        let req: CleanupRecordsRequest = serde_json::from_value(json!({})).unwrap();
        assert_eq!(req.days, None);
        let req: CleanupRecordsRequest = serde_json::from_value(json!({"days": 7})).unwrap();
        assert_eq!(req.days, Some(7));
        assert_eq!(
            serde_json::from_value::<CleanupRecordsRequest>(serde_json::to_value(&req).unwrap())
                .unwrap(),
            req
        );

        let cleanup = CleanupRecordsResponse {
            upload_deleted: 1,
            download_deleted: 2,
            snapshot_deleted: 3,
        };
        let value = serde_json::to_value(&cleanup).unwrap();
        assert_eq!(
            value,
            json!({"upload_deleted": 1, "download_deleted": 2, "snapshot_deleted": 3})
        );
        assert_eq!(
            serde_json::from_value::<CleanupRecordsResponse>(value).unwrap(),
            cleanup
        );
    }

    #[test]
    fn task_queries_and_responses_keep_field_names_and_defaults() {
        let q: BackupTasksQuery = serde_json::from_value(json!({})).unwrap();
        assert_eq!(q, BackupTasksQuery::default());
        assert_eq!((q.page, q.page_size), (None, None));
        let q: BackupTasksQuery =
            serde_json::from_value(json!({"page": 2, "page_size": 50})).unwrap();
        assert_eq!((q.page, q.page_size), (Some(2), Some(50)));
        assert_eq!(
            serde_json::to_value(&q).unwrap(),
            json!({"page": 2, "page_size": 50})
        );

        let q: FileTasksQuery = serde_json::from_value(json!({})).unwrap();
        assert_eq!(q, FileTasksQuery::default());
        let q: FileTasksQuery = serde_json::from_value(json!({"page": 3})).unwrap();
        assert_eq!((q.page, q.page_size), (Some(3), None));

        let resp = BackupTasksResponse {
            tasks: vec![],
            total: 0,
            page: 1,
            page_size: 20,
        };
        let value = serde_json::to_value(&resp).unwrap();
        assert_eq!(
            value,
            json!({"tasks": [], "total": 0, "page": 1, "page_size": 20})
        );
        let back: BackupTasksResponse = serde_json::from_value(value).unwrap();
        assert!(back.tasks.is_empty());
        assert_eq!((back.total, back.page, back.page_size), (0, 1, 20));

        let resp = FileTasksResponse {
            file_tasks: vec![sample_file_task()],
            total: 1,
            page: 2,
            page_size: 10,
        };
        let value = serde_json::to_value(&resp).unwrap();
        assert_eq!(value["total"], 1);
        assert_eq!(value["page"], 2);
        assert_eq!(value["page_size"], 10);
        assert_eq!(value["file_tasks"][0]["id"], "f-1");
        let back: FileTasksResponse = serde_json::from_value(value).unwrap();
        assert_eq!(back.file_tasks.len(), 1);
        assert_eq!(back.file_tasks[0].id, "f-1");
    }

    #[test]
    fn file_state_and_health_check_dtos_keep_wire_shape() {
        let q: FileStateQuery = serde_json::from_value(json!({"path": "/a/b"})).unwrap();
        assert_eq!(q.path, "/a/b");
        assert_eq!(serde_json::to_value(&q).unwrap(), json!({"path": "/a/b"}));

        let resp = FileStateResponse {
            path: "/a/b".to_string(),
            current_state: Some("Completed".to_string()),
            state_history: vec![FileStateHistory {
                state: "Pending".to_string(),
                timestamp: "2026-01-02T03:04:05Z".to_string(),
            }],
            dedup_result: Some("skip".to_string()),
            encryption_enabled: true,
            retry_count: 2,
            config_id: Some("cfg-1".to_string()),
            task_id: Some("t-1".to_string()),
        };
        let value = serde_json::to_value(&resp).unwrap();
        assert_eq!(
            value,
            json!({
                "path": "/a/b",
                "current_state": "Completed",
                "state_history": [{"state": "Pending", "timestamp": "2026-01-02T03:04:05Z"}],
                "dedup_result": "skip",
                "encryption_enabled": true,
                "retry_count": 2,
                "config_id": "cfg-1",
                "task_id": "t-1"
            })
        );
        assert_eq!(
            serde_json::from_value::<FileStateResponse>(value).unwrap(),
            resp
        );

        let health = HealthCheckResponse {
            database_ok: true,
            encryption_key_ok: false,
            file_watcher_ok: true,
            network_ok: true,
            disk_space_ok: false,
            overall_healthy: false,
            checked_at: "2026-01-02T03:04:05+00:00".to_string(),
        };
        let value = serde_json::to_value(&health).unwrap();
        assert_eq!(
            value,
            json!({
                "database_ok": true,
                "encryption_key_ok": false,
                "file_watcher_ok": true,
                "network_ok": true,
                "disk_space_ok": false,
                "overall_healthy": false,
                "checked_at": "2026-01-02T03:04:05+00:00"
            })
        );
        assert_eq!(
            serde_json::from_value::<HealthCheckResponse>(value).unwrap(),
            health
        );
    }

    #[test]
    fn watch_capability_dto_roundtrips() {
        let resp = WatchCapabilityResponse {
            available: false,
            platform: "linux".to_string(),
            backend: "inotify".to_string(),
            reason: Some("无法创建文件监听器: boom".to_string()),
            suggestion: Some("可能是 inotify 资源不足，请检查系统限制".to_string()),
            warnings: vec!["w".to_string()],
        };
        let value = serde_json::to_value(&resp).unwrap();
        assert_eq!(
            value,
            json!({
                "available": false,
                "platform": "linux",
                "backend": "inotify",
                "reason": "无法创建文件监听器: boom",
                "suggestion": "可能是 inotify 资源不足，请检查系统限制",
                "warnings": ["w"]
            })
        );
        assert_eq!(
            serde_json::from_value::<WatchCapabilityResponse>(value).unwrap(),
            resp
        );
    }

    #[test]
    fn trigger_config_dtos_serialize_and_partial_requests_deserialize() {
        let mut autobackup = AutoBackupConfig::default();
        autobackup.upload_trigger = sample_upload_trigger();
        autobackup.upload_trigger.fallback_interval_minutes = 17;
        autobackup.upload_trigger.fallback_scheduled_hour = 23;
        autobackup.upload_trigger.fallback_scheduled_minute = 59;
        autobackup.download_trigger.poll_mode = "interval".to_string();
        autobackup.download_trigger.poll_interval_minutes = 15;
        autobackup.download_trigger.poll_scheduled_hour = 4;
        autobackup.download_trigger.poll_scheduled_minute = 5;
        let resp = trigger_config_response(&autobackup);
        let value = serde_json::to_value(&resp).unwrap();
        assert_eq!(
            value,
            json!({
                "upload_trigger": {
                    "watch_enabled": true,
                    "watch_debounce_ms": 3000,
                    "watch_recursive": true,
                    "fallback_interval_enabled": true,
                    "fallback_interval_minutes": 17,
                    "fallback_scheduled_enabled": true,
                    "fallback_scheduled_hour": 23,
                    "fallback_scheduled_minute": 59
                },
                "download_trigger": {
                    "poll_mode": "interval",
                    "poll_interval_minutes": 15,
                    "poll_scheduled_hour": 4,
                    "poll_scheduled_minute": 5
                }
            })
        );
        assert_eq!(
            serde_json::from_value::<GlobalTriggerConfigResponse>(value).unwrap(),
            resp
        );

        let req: UpdateTriggerConfigRequest = serde_json::from_value(json!({})).unwrap();
        assert_eq!(req, UpdateTriggerConfigRequest::default());
        assert_eq!(req.upload_trigger, None);
        assert_eq!(req.download_trigger, None);

        let req: UpdateTriggerConfigRequest = serde_json::from_value(json!({
            "upload_trigger": {"watch_enabled": false, "fallback_scheduled_hour": 5},
            "download_trigger": {"poll_mode": "interval", "poll_scheduled_minute": 59}
        }))
        .unwrap();
        let upload = req.upload_trigger.unwrap();
        assert_eq!(upload.watch_enabled, Some(false));
        assert_eq!(upload.fallback_scheduled_hour, Some(5));
        assert_eq!(upload.watch_debounce_ms, None);
        assert_eq!(upload.fallback_scheduled_minute, None);
        let download = req.download_trigger.unwrap();
        assert_eq!(download.poll_mode.as_deref(), Some("interval"));
        assert_eq!(download.poll_scheduled_minute, Some(59));
        assert_eq!(download.poll_interval_minutes, None);
        assert_eq!(download.poll_scheduled_hour, None);
    }

    #[test]
    fn create_config_outcome_roundtrips_and_omits_empty_warnings() {
        let outcome = CreateBackupConfigOutcome {
            config: sample_config(),
            warnings: Vec::new(),
        };
        let value = serde_json::to_value(&outcome).unwrap();
        assert_eq!(value["config"]["id"], "cfg-1");
        assert_eq!(value["config"]["owner_uid"], 1001);
        assert!(
            value.get("warnings").is_none(),
            "空 warnings 不应序列化（与旧 ApiResponse 省略规则一致）"
        );
        let back: CreateBackupConfigOutcome = serde_json::from_value(value).unwrap();
        assert_eq!(back.config.id, "cfg-1");
        assert!(back.warnings.is_empty());

        let outcome = CreateBackupConfigOutcome {
            config: sample_config(),
            warnings: vec!["警告".to_string()],
        };
        let value = serde_json::to_value(&outcome).unwrap();
        assert_eq!(value["warnings"], json!(["警告"]));
        let back: CreateBackupConfigOutcome = serde_json::from_value(value).unwrap();
        assert_eq!(back.warnings, vec!["警告".to_string()]);
    }

    #[test]
    fn create_config_request_keeps_owner_uid_alias_and_defaults() {
        let req: CreateBackupConfigRequest = serde_json::from_value(json!({
            "name": "n",
            "local_path": "/local",
            "remote_path": "/remote",
            "direction": "upload",
            "owner_uid": 7
        }))
        .unwrap();
        assert_eq!(req.uid, Some(7));
        assert_eq!(req.direction, BackupDirection::Upload);
        assert!(req.watch_config.enabled);
        assert_eq!(req.watch_config.debounce_ms, 3000);
        assert!(req.poll_config.enabled);
        assert_eq!(
            req.poll_config.mode,
            crate::autobackup::config::PollMode::Interval
        );
        assert_eq!(req.poll_config.interval_minutes, 30);
        assert!(!req.encrypt_enabled);
        assert_eq!(req.sync_conflict_strategy, None);
        assert_eq!(req.sync_init_mode, None);

        let req: CreateBackupConfigRequest = serde_json::from_value(json!({
            "name": "n",
            "local_path": "/local",
            "remote_path": "/remote",
            "direction": "sync",
            "uid": 8
        }))
        .unwrap();
        assert_eq!(req.uid, Some(8));
    }

    #[test]
    fn reset_sync_state_outcome_roundtrips() {
        let outcome = ResetSyncStateOutcome {
            deleted: 3,
            warnings: vec![reset_sync_state_warning(3)],
        };
        let value = serde_json::to_value(&outcome).unwrap();
        assert_eq!(value["deleted"], 3);
        assert_eq!(value["warnings"][0], outcome.warnings[0]);
        let back: ResetSyncStateOutcome = serde_json::from_value(value).unwrap();
        assert_eq!(back, outcome);
    }

    // ------------------------------------------------------------------
    // 纯逻辑：warnings / 算法映射 / 启停请求
    // ------------------------------------------------------------------

    #[test]
    fn collect_sync_warnings_matches_legacy_wording() {
        let newer = collect_sync_warnings(BackupDirection::Sync, true, None);
        assert_eq!(newer.len(), 1);
        assert_eq!(
            newer[0],
            "Watch 触发时使用隐式 LocalWins（不检查远端），仅 Poll/手动触发时使用 NewerWins 策略。如果需要严格执行 NewerWins，建议关闭 Watch、仅用轮询。"
        );

        let remote = collect_sync_warnings(
            BackupDirection::Sync,
            true,
            Some(SyncConflictStrategy::RemoteWins),
        );
        assert_eq!(
            remote,
            vec![
                "Watch 触发时使用隐式 LocalWins（不检查远端），仅 Poll/手动触发时使用 RemoteWins 策略。如果需要严格执行 RemoteWins，建议关闭 Watch、仅用轮询。"
                    .to_string()
            ]
        );

        let skip = collect_sync_warnings(
            BackupDirection::Sync,
            true,
            Some(SyncConflictStrategy::Skip),
        );
        assert_eq!(
            skip,
            vec![
                "Watch 触发时使用隐式 LocalWins（不检查远端），仅 Poll/手动触发时使用 Skip 策略。如果需要严格执行 Skip，建议关闭 Watch、仅用轮询。"
                    .to_string()
            ]
        );

        // LocalWins / 非 Sync / 未启用 Watch → 无警告
        assert!(collect_sync_warnings(
            BackupDirection::Sync,
            true,
            Some(SyncConflictStrategy::LocalWins)
        )
        .is_empty());
        assert!(collect_sync_warnings(
            BackupDirection::Sync,
            false,
            Some(SyncConflictStrategy::RemoteWins)
        )
        .is_empty());
        assert!(collect_sync_warnings(
            BackupDirection::Upload,
            true,
            Some(SyncConflictStrategy::RemoteWins)
        )
        .is_empty());
        assert!(collect_sync_warnings(
            BackupDirection::Download,
            true,
            Some(SyncConflictStrategy::Skip)
        )
        .is_empty());
    }

    #[test]
    fn encryption_algorithm_mapping_only_accepts_exact_chacha_name() {
        assert_eq!(
            parse_encryption_algorithm(Some("ChaCha20-Poly1305")),
            EncryptionAlgorithm::ChaCha20Poly1305
        );
        for other in [
            None,
            Some("Aes256Gcm"),
            Some("aes-256-gcm"),
            Some("chacha20-poly1305"),
            Some("ChaCha20Poly1305"),
            Some(""),
            Some("unknown"),
        ] {
            assert_eq!(
                parse_encryption_algorithm(other),
                EncryptionAlgorithm::Aes256Gcm,
                "input={other:?}"
            );
        }
    }

    #[test]
    fn set_enabled_request_only_sets_enabled() {
        let req = set_enabled_request(true);
        assert_eq!(req.enabled, Some(true));
        assert!(req.name.is_none());
        assert!(req.local_path.is_none());
        assert!(req.remote_path.is_none());
        assert!(req.watch_config.is_none());
        assert!(req.poll_config.is_none());
        assert!(req.filter_config.is_none());
        assert!(req.upload_conflict_strategy.is_none());
        assert!(req.download_conflict_strategy.is_none());
        assert!(req.sync_conflict_strategy.is_none());
        assert!(req.sync_init_mode.is_none());

        let req = set_enabled_request(false);
        assert_eq!(req.enabled, Some(false));
        assert!(req.name.is_none());
        assert!(req.watch_config.is_none());
    }

    // ------------------------------------------------------------------
    // 纯逻辑：任务瘦身 / 状态映射 / 调试映射
    // ------------------------------------------------------------------

    #[test]
    fn task_detail_only_clears_tracking_sets_and_map() {
        let mut task = sample_task();
        strip_task_internal_fields(&mut task, false);
        assert!(task.pending_upload_task_ids.is_empty());
        assert!(task.pending_download_task_ids.is_empty());
        assert!(task.transfer_task_map.is_empty());
        assert_eq!(task.pending_files.len(), 1, "详情接口保留 pending_files");
        assert_eq!(task.id, "t-1");
        assert_eq!(task.owner_uid, Some(1001));

        let mut task = sample_task();
        strip_task_internal_fields(&mut task, true);
        assert!(task.pending_upload_task_ids.is_empty());
        assert!(task.pending_download_task_ids.is_empty());
        assert!(task.transfer_task_map.is_empty());
        assert!(
            task.pending_files.is_empty(),
            "列表接口额外清空 pending_files"
        );
    }

    #[test]
    fn manager_and_record_stats_mapping_preserves_fields() {
        let mapped = map_manager_status(ManagerStatus {
            config_count: 1,
            active_task_count: 2,
            watcher_running: true,
            watched_path_count: 3,
            poll_schedule_count: 4,
            encryption_enabled: true,
            scan_slots: "1/2".to_string(),
            encrypt_slots: "2/2".to_string(),
        });
        assert_eq!(
            mapped,
            ManagerStatusResponse {
                config_count: 1,
                active_task_count: 2,
                watcher_running: true,
                watched_path_count: 3,
                poll_schedule_count: 4,
                encryption_enabled: true,
                scan_slots: "1/2".to_string(),
                encrypt_slots: "2/2".to_string(),
            }
        );

        let stats = map_record_stats(RecordStats {
            upload_count: 11,
            download_count: 12,
            snapshot_count: 13,
        });
        assert_eq!(
            stats,
            RecordStatsResponse {
                upload_count: 11,
                download_count: 12,
                snapshot_count: 13,
            }
        );
    }

    #[test]
    fn encryption_status_mapping_keeps_debug_name_and_rfc3339_time() {
        let created = chrono::Utc
            .with_ymd_and_hms(2026, 1, 2, 3, 4, 5)
            .single()
            .unwrap();
        let mapped = map_encryption_status(EncryptionStatus {
            enabled: true,
            has_key: true,
            algorithm: EncryptionAlgorithm::ChaCha20Poly1305,
            key_created_at: Some(created),
        });
        assert!(mapped.enabled);
        assert!(mapped.has_key);
        assert_eq!(mapped.algorithm, "ChaCha20Poly1305");
        assert_eq!(mapped.key_created_at, Some(created.to_rfc3339()));
        assert!(mapped
            .key_created_at
            .as_deref()
            .unwrap()
            .starts_with("2026-01-02T03:04:05"));

        let mapped = map_encryption_status(EncryptionStatus {
            enabled: false,
            has_key: false,
            algorithm: EncryptionAlgorithm::Aes256Gcm,
            key_created_at: None,
        });
        assert!(!mapped.enabled);
        assert!(!mapped.has_key);
        assert_eq!(mapped.algorithm, "Aes256Gcm");
        assert_eq!(mapped.key_created_at, None);
    }

    #[test]
    fn file_state_mapping_handles_found_and_missing_records() {
        let mapped = map_file_state(
            "/a/b".to_string(),
            Some(FileStateInfo {
                current_state: "Completed".to_string(),
                state_history: vec![
                    ("Pending".to_string(), "t1".to_string()),
                    ("Completed".to_string(), "t2".to_string()),
                ],
                dedup_result: Some("skipped: md5".to_string()),
                encryption_enabled: true,
                retry_count: 2,
                config_id: Some("cfg-1".to_string()),
                task_id: Some("t-1".to_string()),
            }),
        );
        assert_eq!(mapped.path, "/a/b");
        assert_eq!(mapped.current_state.as_deref(), Some("Completed"));
        assert_eq!(
            mapped.state_history,
            vec![
                FileStateHistory {
                    state: "Pending".to_string(),
                    timestamp: "t1".to_string()
                },
                FileStateHistory {
                    state: "Completed".to_string(),
                    timestamp: "t2".to_string()
                }
            ]
        );
        assert_eq!(mapped.dedup_result.as_deref(), Some("skipped: md5"));
        assert!(mapped.encryption_enabled);
        assert_eq!(mapped.retry_count, 2);
        assert_eq!(mapped.config_id.as_deref(), Some("cfg-1"));
        assert_eq!(mapped.task_id.as_deref(), Some("t-1"));

        let mapped = map_file_state("/missing".to_string(), None);
        assert_eq!(mapped.path, "/missing");
        assert_eq!(mapped.current_state, None);
        assert!(mapped.state_history.is_empty());
        assert_eq!(mapped.dedup_result, None);
        assert!(!mapped.encryption_enabled);
        assert_eq!(mapped.retry_count, 0);
        assert_eq!(mapped.config_id, None);
        assert_eq!(mapped.task_id, None);
    }

    #[test]
    fn health_overall_excludes_network_flag_and_maps_all_fields() {
        let base = HealthCheckResult {
            database_ok: true,
            encryption_key_ok: true,
            file_watcher_ok: true,
            network_ok: true,
            disk_space_ok: true,
        };
        assert!(overall_healthy(&base));
        assert_eq!(
            map_health_check(&base, "ts".to_string()),
            HealthCheckResponse {
                database_ok: true,
                encryption_key_ok: true,
                file_watcher_ok: true,
                network_ok: true,
                disk_space_ok: true,
                overall_healthy: true,
                checked_at: "ts".to_string(),
            }
        );

        // network_ok=false 不参与 overall_healthy（旧实现如此）
        let no_network = HealthCheckResult {
            network_ok: false,
            ..base.clone()
        };
        assert!(overall_healthy(&no_network));
        let mapped = map_health_check(&no_network, "ts".to_string());
        assert!(!mapped.network_ok);
        assert!(mapped.overall_healthy);

        for health in [
            HealthCheckResult {
                database_ok: false,
                ..base.clone()
            },
            HealthCheckResult {
                encryption_key_ok: false,
                ..base.clone()
            },
            HealthCheckResult {
                file_watcher_ok: false,
                ..base.clone()
            },
            HealthCheckResult {
                disk_space_ok: false,
                ..base.clone()
            },
        ] {
            assert!(!overall_healthy(&health), "health={health:?}");
            assert!(!map_health_check(&health, "ts".to_string()).overall_healthy);
        }
    }

    // ------------------------------------------------------------------
    // 纯逻辑：文件监听能力评估
    // ------------------------------------------------------------------

    #[test]
    fn watch_capability_windows_warns_but_available() {
        let resp = evaluate_watch_capability(WatchProbe {
            platform: "windows",
            backend: "ReadDirectoryChangesW",
            inotify_limit: None,
            watcher_error: None,
        });
        assert!(resp.available);
        assert_eq!(resp.platform, "windows");
        assert_eq!(resp.backend, "ReadDirectoryChangesW");
        assert_eq!(resp.reason, None);
        assert_eq!(resp.suggestion, None);
        assert_eq!(
            resp.warnings,
            vec!["Windows 文件监听可能不稳定，建议同时启用间隔轮询兜底".to_string()]
        );

        let resp = evaluate_watch_capability(WatchProbe {
            platform: "windows",
            backend: "ReadDirectoryChangesW",
            inotify_limit: None,
            watcher_error: Some("无法创建文件监听器: denied".to_string()),
        });
        assert!(!resp.available);
        assert_eq!(resp.reason.as_deref(), Some("无法创建文件监听器: denied"));
        assert_eq!(resp.suggestion, None, "非 Linux 不覆盖为 inotify 提示");
    }

    #[test]
    fn watch_capability_linux_uses_inotify_limit_threshold() {
        let probe = |limit| WatchProbe {
            platform: "linux",
            backend: "inotify",
            inotify_limit: limit,
            watcher_error: None,
        };
        let resp = evaluate_watch_capability(probe(Some(65536)));
        assert!(resp.available);
        assert!(resp.warnings.is_empty());
        assert_eq!(resp.suggestion, None);

        let resp = evaluate_watch_capability(probe(Some(65535)));
        assert!(resp.available, "low limit 只是警告，不置为不可用");
        assert_eq!(
            resp.warnings,
            vec!["inotify watch limit 较低 (当前: 65535)，可能无法监听大量文件".to_string()]
        );
        assert_eq!(
            resp.suggestion.as_deref(),
            Some("建议执行: sudo sysctl fs.inotify.max_user_watches=524288")
        );
        assert_eq!(resp.reason, None);

        let resp = evaluate_watch_capability(probe(None));
        assert!(resp.available);
        assert!(resp.warnings.is_empty());

        // watcher 创建失败：available=false，原因覆盖，suggestion 覆盖为 inotify 提示
        let resp = evaluate_watch_capability(WatchProbe {
            platform: "linux",
            backend: "inotify",
            inotify_limit: Some(100),
            watcher_error: Some("无法创建文件监听器: too many open files".to_string()),
        });
        assert!(!resp.available);
        assert_eq!(
            resp.reason.as_deref(),
            Some("无法创建文件监听器: too many open files")
        );
        assert_eq!(
            resp.suggestion.as_deref(),
            Some("可能是 inotify 资源不足，请检查系统限制")
        );
        assert_eq!(resp.warnings.len(), 1);
    }

    #[test]
    fn watch_capability_macos_and_unknown_platform() {
        let resp = evaluate_watch_capability(WatchProbe {
            platform: "macos",
            backend: "FSEvents",
            inotify_limit: None,
            watcher_error: None,
        });
        assert!(resp.available);
        assert_eq!(resp.platform, "macos");
        assert_eq!(resp.backend, "FSEvents");
        assert!(resp.warnings.is_empty());
        assert_eq!(resp.reason, None);
        assert_eq!(resp.suggestion, None);

        let resp = evaluate_watch_capability(WatchProbe {
            platform: "unknown",
            backend: "unknown",
            inotify_limit: None,
            watcher_error: None,
        });
        assert!(!resp.available);
        assert_eq!(resp.platform, "unknown");
        assert_eq!(resp.backend, "unknown");
        assert_eq!(resp.reason.as_deref(), Some("不支持的操作系统"));
        assert_eq!(resp.suggestion, None);
        assert!(resp.warnings.is_empty());
    }

    // ------------------------------------------------------------------
    // 纯逻辑：触发配置校验 / 覆盖 / 响应映射
    // ------------------------------------------------------------------

    #[test]
    fn trigger_update_validation_accepts_boundaries_and_none() {
        assert!(validate_trigger_update(&UpdateTriggerConfigRequest::default()).is_ok());
        assert!(validate_trigger_update(&UpdateTriggerConfigRequest {
            upload_trigger: Some(UpdateUploadTriggerRequest {
                fallback_scheduled_hour: Some(23),
                fallback_scheduled_minute: Some(59),
                ..Default::default()
            }),
            download_trigger: Some(UpdateDownloadTriggerRequest {
                poll_mode: Some("scheduled".to_string()),
                poll_scheduled_hour: Some(23),
                poll_scheduled_minute: Some(59),
                ..Default::default()
            }),
        })
        .is_ok());
        assert!(validate_trigger_update(&UpdateTriggerConfigRequest {
            upload_trigger: None,
            download_trigger: Some(UpdateDownloadTriggerRequest {
                poll_mode: Some("interval".to_string()),
                poll_scheduled_hour: Some(0),
                poll_scheduled_minute: Some(0),
                ..Default::default()
            }),
        })
        .is_ok());
    }

    #[test]
    fn trigger_update_validation_rejects_each_invalid_field_with_legacy_text() {
        let cases = [
            (
                UpdateDownloadTriggerRequest {
                    poll_mode: Some("cron".to_string()),
                    ..Default::default()
                },
                "无效的轮询模式，必须是 'interval' 或 'scheduled'",
            ),
            (
                UpdateDownloadTriggerRequest {
                    poll_scheduled_hour: Some(24),
                    ..Default::default()
                },
                "小时必须在 0-23 之间",
            ),
            (
                UpdateDownloadTriggerRequest {
                    poll_scheduled_minute: Some(60),
                    ..Default::default()
                },
                "分钟必须在 0-59 之间",
            ),
        ];
        for (download, expected) in cases {
            let err = validate_trigger_update(&UpdateTriggerConfigRequest {
                upload_trigger: None,
                download_trigger: Some(download),
            })
            .unwrap_err();
            assert_eq!(err, expected);
        }

        let upload_cases = [
            (
                UpdateUploadTriggerRequest {
                    fallback_scheduled_hour: Some(24),
                    ..Default::default()
                },
                "小时必须在 0-23 之间",
            ),
            (
                UpdateUploadTriggerRequest {
                    fallback_scheduled_minute: Some(60),
                    ..Default::default()
                },
                "分钟必须在 0-59 之间",
            ),
        ];
        for (upload, expected) in upload_cases {
            let err = validate_trigger_update(&UpdateTriggerConfigRequest {
                upload_trigger: Some(upload),
                download_trigger: None,
            })
            .unwrap_err();
            assert_eq!(err, expected);
        }
    }

    #[test]
    fn trigger_update_validation_order_is_download_then_upload_and_mode_hour_minute() {
        // 下载模式非法 + 上传小时非法 → 先报下载模式
        let err = validate_trigger_update(&UpdateTriggerConfigRequest {
            upload_trigger: Some(UpdateUploadTriggerRequest {
                fallback_scheduled_hour: Some(99),
                ..Default::default()
            }),
            download_trigger: Some(UpdateDownloadTriggerRequest {
                poll_mode: Some("bad".to_string()),
                ..Default::default()
            }),
        })
        .unwrap_err();
        assert_eq!(err, "无效的轮询模式，必须是 'interval' 或 'scheduled'");

        // 下载小时非法 + 上传分钟非法 → 先报下载小时
        let err = validate_trigger_update(&UpdateTriggerConfigRequest {
            upload_trigger: Some(UpdateUploadTriggerRequest {
                fallback_scheduled_minute: Some(99),
                ..Default::default()
            }),
            download_trigger: Some(UpdateDownloadTriggerRequest {
                poll_scheduled_hour: Some(24),
                ..Default::default()
            }),
        })
        .unwrap_err();
        assert_eq!(err, "小时必须在 0-23 之间");

        // 下载分钟非法 + 上传小时非法 → 下载分钟先于上传小时
        let err = validate_trigger_update(&UpdateTriggerConfigRequest {
            upload_trigger: Some(UpdateUploadTriggerRequest {
                fallback_scheduled_hour: Some(99),
                ..Default::default()
            }),
            download_trigger: Some(UpdateDownloadTriggerRequest {
                poll_scheduled_minute: Some(60),
                ..Default::default()
            }),
        })
        .unwrap_err();
        assert_eq!(err, "分钟必须在 0-59 之间");

        // 上传小时先于上传分钟
        let err = validate_trigger_update(&UpdateTriggerConfigRequest {
            upload_trigger: Some(UpdateUploadTriggerRequest {
                fallback_scheduled_hour: Some(24),
                fallback_scheduled_minute: Some(60),
                ..Default::default()
            }),
            download_trigger: None,
        })
        .unwrap_err();
        assert_eq!(err, "小时必须在 0-23 之间");
    }

    #[test]
    fn apply_trigger_update_only_overwrites_present_fields() {
        let mut config = AutoBackupConfig::default();
        config.upload_trigger = sample_upload_trigger();
        let original_download_hour = config.download_trigger.poll_scheduled_hour;
        let original_download_minute = config.download_trigger.poll_scheduled_minute;

        apply_trigger_update(
            &mut config,
            &UpdateTriggerConfigRequest {
                upload_trigger: Some(UpdateUploadTriggerRequest {
                    watch_enabled: Some(false),
                    watch_debounce_ms: Some(1500),
                    watch_recursive: None,
                    fallback_interval_enabled: Some(false),
                    fallback_interval_minutes: Some(15),
                    fallback_scheduled_enabled: None,
                    fallback_scheduled_hour: Some(5),
                    fallback_scheduled_minute: Some(6),
                }),
                download_trigger: Some(UpdateDownloadTriggerRequest {
                    poll_mode: Some("interval".to_string()),
                    poll_interval_minutes: Some(10),
                    poll_scheduled_hour: None,
                    poll_scheduled_minute: None,
                }),
            },
        );

        assert!(!config.upload_trigger.watch_enabled);
        assert_eq!(config.upload_trigger.watch_debounce_ms, 1500);
        assert!(config.upload_trigger.watch_recursive, "缺省字段保持原值");
        assert!(!config.upload_trigger.fallback_interval_enabled);
        assert_eq!(config.upload_trigger.fallback_interval_minutes, 15);
        assert!(config.upload_trigger.fallback_scheduled_enabled);
        assert_eq!(config.upload_trigger.fallback_scheduled_hour, 5);
        assert_eq!(config.upload_trigger.fallback_scheduled_minute, 6);

        assert_eq!(config.download_trigger.poll_mode, "interval");
        assert_eq!(config.download_trigger.poll_interval_minutes, 10);
        assert_eq!(
            config.download_trigger.poll_scheduled_hour,
            original_download_hour
        );
        assert_eq!(
            config.download_trigger.poll_scheduled_minute,
            original_download_minute
        );
        // 默认下载轮询为 scheduled/60 分钟，这里被明确覆盖为 interval/10 分钟
        assert_eq!(config.download_trigger.poll_mode, "interval");
        assert_eq!(config.download_trigger.poll_interval_minutes, 10);

        // 空请求不修改任何字段
        let snapshot = serde_json::to_value(&config).unwrap();
        apply_trigger_update(&mut config, &UpdateTriggerConfigRequest::default());
        assert_eq!(serde_json::to_value(&config).unwrap(), snapshot);
    }

    #[test]
    fn reset_sync_state_warning_interpolates_deleted_count() {
        assert_eq!(
            reset_sync_state_warning(0),
            "同步状态已重置（清除 0 条记录），下次同步将重新建立基线。建议等待下一次完整同步自动完成后再编辑本地文件，或手动触发一次同步。"
        );
        assert!(reset_sync_state_warning(42).contains("清除 42 条记录"));
    }
}
