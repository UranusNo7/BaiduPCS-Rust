//! 暴露给 Dart 的 Core API（第一阶段：生命周期 + 账号域 + 事件流）。
//!
//! 约定：
//! - 这里只做参数/返回类型转换与错误包装，业务全部在 `baidu_netdisk_rust::core`；
//! - Dart 侧通过生成的 `RustLib` 调用，事件流通过 `StreamSink` 转发；
//! - 结构体字段保持简单标量/字符串，复杂负载先以 JSON 字符串承载，后续再逐步收紧为强类型。

use baidu_netdisk_rust::core as pcs_core;
use crate::frb_generated::StreamSink;
use flutter_rust_bridge::frb;
use std::sync::OnceLock;
use tokio::sync::Mutex;

static CORE: OnceLock<Mutex<Option<pcs_core::Core>>> = OnceLock::new();

fn core_cell() -> &'static Mutex<Option<pcs_core::Core>> {
    CORE.get_or_init(|| Mutex::new(None))
}

async fn require_core() -> Result<pcs_core::Core, BridgeError> {
    core_cell()
        .lock()
        .await
        .clone()
        .ok_or_else(BridgeError::not_ready)
}

// ============================================================================
// DTO：全部为 FFI 友好的简单类型
// ============================================================================

/// 跨 FFI 的错误对象。Dart 侧在捕获异常后可读取 code/message/retryable/details。
#[derive(Debug, Clone)]
pub struct BridgeError {
    pub code: String,
    pub message: String,
    pub retryable: bool,
    pub details: Option<String>,
}

impl BridgeError {
    fn not_ready() -> Self {
        Self {
            code: "not_ready".to_string(),
            message: "Core 尚未初始化".to_string(),
            retryable: true,
            details: None,
        }
    }
}

impl From<pcs_core::CoreError> for BridgeError {
    fn from(err: pcs_core::CoreError) -> Self {
        Self {
            code: err.code.as_str().to_string(),
            message: err.message,
            retryable: err.retryable,
            details: err.details,
        }
    }
}

impl std::fmt::Display for BridgeError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}: {}", self.code, self.message)
    }
}

impl std::error::Error for BridgeError {}

/// Core 状态快照。
#[derive(Debug, Clone)]
pub struct CoreStatusDto {
    pub version: String,
    pub home_dir: Option<String>,
    pub ready: bool,
    pub active_uid: Option<u64>,
    pub readonly: bool,
    pub readonly_reason: Option<String>,
    pub event_subscribers: u32,
    pub latest_event_seq: u64,
}

impl From<pcs_core::CoreStatus> for CoreStatusDto {
    fn from(s: pcs_core::CoreStatus) -> Self {
        Self {
            version: s.version,
            home_dir: s.home_dir,
            ready: s.ready,
            active_uid: s.active_uid,
            readonly: s.readonly,
            readonly_reason: s.readonly_reason,
            event_subscribers: s.event_subscribers as u32,
            latest_event_seq: s.latest_event_seq,
        }
    }
}

/// 账号脱敏摘要（UI 展示字段；自定义配额等配置后续补齐）。
#[derive(Debug, Clone)]
pub struct AccountInfoDto {
    pub uid: u64,
    pub username: String,
    pub nickname: Option<String>,
    pub avatar_url: Option<String>,
    pub vip_type: Option<u32>,
    pub vip_level: Option<u32>,
    pub is_active: bool,
    pub login_time: i64,
    pub total_space: Option<u64>,
    pub used_space: Option<u64>,
}

impl From<baidu_netdisk_rust::auth::AccountSummary> for AccountInfoDto {
    fn from(a: baidu_netdisk_rust::auth::AccountSummary) -> Self {
        Self {
            uid: a.uid,
            username: a.username,
            nickname: a.nickname,
            avatar_url: a.avatar_url,
            vip_type: a.vip_type,
            vip_level: a.vip_level,
            is_active: a.is_active,
            login_time: a.login_time,
            total_space: a.total_space,
            used_space: a.used_space,
        }
    }
}

/// 账号列表快照。
#[derive(Debug, Clone)]
pub struct AccountListDto {
    pub accounts: Vec<AccountInfoDto>,
    pub active_uid: Option<u64>,
}

/// 切换账号结果。
#[derive(Debug, Clone)]
pub struct SwitchAccountResultDto {
    pub active_uid: u64,
}

/// 删除账号结果。
#[derive(Debug, Clone)]
pub struct DeleteAccountResultDto {
    pub deleted_uid: u64,
    pub new_active_uid: Option<u64>,
}

/// 登录用户公开信息（脱敏，不含任何凭证）。
#[derive(Debug, Clone)]
pub struct AuthUserDto {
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

impl From<pcs_core::auth::AuthUserInfo> for AuthUserDto {
    fn from(u: pcs_core::auth::AuthUserInfo) -> Self {
        Self {
            uid: u.uid,
            username: u.username,
            nickname: u.nickname,
            avatar_url: u.avatar_url,
            vip_type: u.vip_type,
            vip_level: u.vip_level,
            total_space: u.total_space,
            used_space: u.used_space,
            login_time: u.login_time,
        }
    }
}

/// 登录二维码。`image_base64` 是带前缀的 data URI：`data:image/png;base64,<PNG>`。
#[derive(Debug, Clone)]
pub struct QrLoginSessionDto {
    /// 轮询用唯一标识
    pub sign: String,
    /// 可直接作为图片源的 data URI
    pub image_base64: String,
    /// 二维码内容 URL
    pub qrcode_url: String,
    /// 生成时间（Unix 秒）
    pub created_at: i64,
}

/// 扫码轮询结果。`status`: waiting / scanned / success / expired / failed。
#[derive(Debug, Clone)]
pub struct QrLoginStatusDto {
    pub status: String,
    /// 仅 `status=success` 时有值
    pub user: Option<AuthUserDto>,
    /// 仅 `status=failed` 时有值
    pub reason: Option<String>,
}

/// Cookie 登录结果。
#[derive(Debug, Clone)]
pub struct CookieLoginResultDto {
    pub user: AuthUserDto,
    /// 后端给出的登录提示（预热完成 / 未预热 / 预热失败）
    pub message: String,
    pub warmup_ok: bool,
}

/// 下载任务（UI 展示所需字段；完整任务模型后续按需扩展）。
#[derive(Debug, Clone)]
pub struct DownloadTaskDto {
    pub id: String,
    /// 展示用文件名（本地保存路径的文件名，回退到远端路径的文件名）
    pub file_name: String,
    pub owner_uid: u64,
    pub remote_path: String,
    pub local_path: String,
    pub total_size: u64,
    pub downloaded_size: u64,
    /// pending / downloading / decrypting / paused / completed / failed
    pub status: String,
    /// 下载速度（bytes/s）
    pub speed: u64,
    pub error: Option<String>,
    pub created_at: i64,
    pub completed_at: Option<i64>,
    pub group_id: Option<String>,
}

impl From<baidu_netdisk_rust::downloader::DownloadTask> for DownloadTaskDto {
    fn from(task: baidu_netdisk_rust::downloader::DownloadTask) -> Self {
        use baidu_netdisk_rust::downloader::TaskStatus;
        let status = match task.status {
            TaskStatus::Pending => "pending",
            TaskStatus::Downloading => "downloading",
            TaskStatus::Decrypting => "decrypting",
            TaskStatus::Paused => "paused",
            TaskStatus::Completed => "completed",
            TaskStatus::Failed => "failed",
        }
        .to_string();
        let file_name = task
            .local_path
            .file_name()
            .map(|n| n.to_string_lossy().to_string())
            .filter(|n| !n.is_empty())
            .unwrap_or_else(|| {
                task.remote_path
                    .trim_end_matches('/')
                    .rsplit('/')
                    .next()
                    .unwrap_or(&task.remote_path)
                    .to_string()
            });
        Self {
            id: task.id,
            file_name,
            owner_uid: task.owner_uid.raw(),
            remote_path: task.remote_path,
            local_path: task.local_path.to_string_lossy().to_string(),
            total_size: task.total_size,
            downloaded_size: task.downloaded_size,
            status,
            speed: task.speed,
            error: task.error,
            created_at: task.created_at,
            completed_at: task.completed_at,
            group_id: task.group_id,
        }
    }
}

/// 上传任务（UI 展示所需字段；完整任务模型后续按需扩展）。
#[derive(Debug, Clone)]
pub struct UploadTaskDto {
    pub id: String,
    /// 展示用文件名（本地源路径的文件名）
    pub file_name: String,
    pub local_path: String,
    pub remote_path: String,
    pub total_size: u64,
    pub uploaded_size: u64,
    /// pending / checking_rapid / encrypting / uploading / paused / completed / rapid_upload_success / failed
    pub status: String,
    /// 上传速度（bytes/s）
    pub speed: u64,
    pub error: Option<String>,
    pub created_at: i64,
    pub completed_at: Option<i64>,
    pub group_id: Option<String>,
    /// 是否为秒传任务
    pub is_rapid_upload: bool,
    pub encrypt_enabled: bool,
}

impl From<baidu_netdisk_rust::uploader::UploadTask> for UploadTaskDto {
    fn from(task: baidu_netdisk_rust::uploader::UploadTask) -> Self {
        use baidu_netdisk_rust::uploader::UploadTaskStatus;
        let status = match task.status {
            UploadTaskStatus::Pending => "pending",
            UploadTaskStatus::CheckingRapid => "checking_rapid",
            UploadTaskStatus::Encrypting => "encrypting",
            UploadTaskStatus::Uploading => "uploading",
            UploadTaskStatus::Paused => "paused",
            UploadTaskStatus::Completed => "completed",
            UploadTaskStatus::RapidUploadSuccess => "rapid_upload_success",
            UploadTaskStatus::Failed => "failed",
        }
        .to_string();
        let file_name = task
            .local_path
            .file_name()
            .map(|n| n.to_string_lossy().to_string())
            .filter(|n| !n.is_empty())
            .unwrap_or_else(|| {
                task.remote_path
                    .trim_end_matches('/')
                    .rsplit('/')
                    .next()
                    .unwrap_or(&task.remote_path)
                    .to_string()
            });
        Self {
            id: task.id,
            file_name,
            local_path: task.local_path.to_string_lossy().to_string(),
            remote_path: task.remote_path,
            total_size: task.total_size,
            uploaded_size: task.uploaded_size,
            status,
            speed: task.speed,
            error: task.error,
            created_at: task.created_at,
            completed_at: task.completed_at,
            group_id: task.group_id,
            is_rapid_upload: task.is_rapid_upload,
            encrypt_enabled: task.encrypt_enabled,
        }
    }
}

/// 批量上传的 (本地路径, 网盘目标路径) 映射项。
#[derive(Debug, Clone)]
pub struct UploadFilePairInput {
    pub local_path: String,
    pub remote_path: String,
}

/// 文件夹上传扫描已启动的结果。
#[derive(Debug, Clone)]
pub struct ScanStartDto {
    pub scan_task_id: String,
}

/// 文件夹上传扫描状态。
#[derive(Debug, Clone)]
pub struct ScanStatusDto {
    pub scan_task_id: String,
    pub status: String,
    pub scanned_files: u32,
    pub created_tasks: u32,
    pub skipped_duplicates: u32,
    pub total_size: u64,
    pub owner_uid: Option<u64>,
}

/// 批量上传操作单项结果。
#[derive(Debug, Clone)]
pub struct UploadBatchItemDto {
    pub task_id: String,
    pub success: bool,
    pub error: Option<String>,
}

/// 批量上传操作聚合结果。
#[derive(Debug, Clone)]
pub struct UploadBatchResultDto {
    pub total: u32,
    pub success_count: u32,
    pub failed_count: u32,
    pub results: Vec<UploadBatchItemDto>,
}

impl From<pcs_core::upload::BatchUploadOperationResponse> for UploadBatchResultDto {
    fn from(r: pcs_core::upload::BatchUploadOperationResponse) -> Self {
        Self {
            total: r.total as u32,
            success_count: r.success_count as u32,
            failed_count: r.failed_count as u32,
            results: r
                .results
                .into_iter()
                .map(|i| UploadBatchItemDto {
                    task_id: i.task_id,
                    success: i.success,
                    error: i.error,
                })
                .collect(),
        }
    }
}

/// 网盘文件 / 文件夹条目（已展开加密映射信息）。
#[derive(Debug, Clone)]
pub struct FileItemDto {
    pub fs_id: u64,
    /// 远端完整路径
    pub path: String,
    /// 展示名（服务端文件名）
    pub name: String,
    pub size: u64,
    pub is_dir: bool,
    pub category: i32,
    pub server_mtime: i64,
    pub is_encrypted: bool,
    pub is_encrypted_folder: bool,
    pub original_name: Option<String>,
    pub original_size: Option<u64>,
}

impl From<pcs_core::files::FileItemWithEncryption> for FileItemDto {
    fn from(item: pcs_core::files::FileItemWithEncryption) -> Self {
        let f = item.file;
        Self {
            fs_id: f.fs_id,
            is_dir: f.isdir == 1,
            path: f.path,
            name: f.server_filename,
            size: f.size,
            category: f.category,
            server_mtime: f.server_mtime,
            is_encrypted: item.is_encrypted,
            is_encrypted_folder: item.is_encrypted_folder,
            original_name: item.original_name,
            original_size: item.original_size,
        }
    }
}

/// 文件列表页结果。
#[derive(Debug, Clone)]
pub struct FileListDto {
    pub items: Vec<FileItemDto>,
    pub dir: String,
    pub page: u32,
    pub total: u32,
    pub has_more: bool,
}

/// 文件搜索结果。
#[derive(Debug, Clone)]
pub struct FileSearchDto {
    pub items: Vec<FileItemDto>,
    pub has_more: bool,
}

/// 新建文件夹结果。
#[derive(Debug, Clone)]
pub struct CreateFolderResultDto {
    pub fs_id: u64,
    pub path: String,
    pub is_dir: bool,
}

/// 删除文件结果。
#[derive(Debug, Clone)]
pub struct DeleteFilesResultDto {
    pub deleted_count: u32,
    pub failed_paths: Vec<String>,
}

/// copy / move / rename 的逐项失败明细（error_code=-8 表示同名冲突）。
#[derive(Debug, Clone)]
pub struct FileOperationFailedItemDto {
    pub from: String,
    pub to: String,
    pub error_code: i32,
    pub is_dir: bool,
}

/// copy / move / rename 的成功项。
#[derive(Debug, Clone)]
pub struct FileOperationItemRefDto {
    pub from: String,
    pub to: String,
}

/// copy / move / rename 的统一结果。`kind` 为 `success` 或 `failed`。
#[derive(Debug, Clone)]
pub struct FileOperationResultDto {
    pub kind: String,
    pub taskid: i64,
    pub total: u32,
    pub message: Option<String>,
    pub errno: Option<i32>,
    pub task_errno: Option<i32>,
    pub still_running: bool,
    pub failed_items: Vec<FileOperationFailedItemDto>,
    pub items: Vec<FileOperationItemRefDto>,
}

impl From<pcs_core::files::FileOperationResponse> for FileOperationResultDto {
    fn from(resp: pcs_core::files::FileOperationResponse) -> Self {
        use pcs_core::files::FileOperationResponse as R;
        match resp {
            R::Success {
                taskid,
                total,
                list,
            } => Self {
                kind: "success".to_string(),
                taskid,
                total,
                message: None,
                errno: None,
                task_errno: None,
                still_running: false,
                failed_items: Vec::new(),
                items: list
                    .into_iter()
                    .map(|i| FileOperationItemRefDto {
                        from: i.from,
                        to: i.to,
                    })
                    .collect(),
            },
            R::Failed {
                message,
                taskid,
                errno,
                task_errno,
                still_running,
                failed_items,
                ..
            } => Self {
                kind: "failed".to_string(),
                taskid,
                total: 0,
                message: Some(message),
                errno,
                task_errno,
                still_running,
                failed_items: failed_items
                    .into_iter()
                    .map(|f| FileOperationFailedItemDto {
                        from: f.from,
                        to: f.to,
                        error_code: f.error_code,
                        is_dir: f.isdir,
                    })
                    .collect(),
                items: Vec::new(),
            },
        }
    }
}

/// 推送给 Dart 的事件。`payload_json` 为现有 `TaskEvent` 的 JSON 序列化，
/// 是通往强类型事件 DTO 之前的过渡载体（结构稳定、可版本化）。
#[derive(Debug, Clone)]
pub struct CoreEventDto {
    /// 单调递增序号（从 1 开始）
    pub seq: u64,
    /// 事件大类：download / folder / upload / transfer / backup / cloud_dl / scan / account / share_sync
    pub category: String,
    /// 事件类型名，如 progress / completed / switched / list_changed
    pub event_type: String,
    /// 关联任务 ID（账号事件为 "account"）
    pub task_id: String,
    /// 是否属于高频活跃任务事件
    pub is_active: bool,
    /// 事件负载 JSON
    pub payload_json: String,
}

// ============================================================================
// 生命周期
// ============================================================================

/// 初始化 Core。重复调用且 Core 仍存活时直接返回当前状态（幂等）。
///
/// `home_dir` 为空时沿用进程当前工作目录（测试/兼容用）；桌面端应传入
/// 应用数据目录的绝对路径。
pub async fn init_core(home_dir: Option<String>) -> Result<CoreStatusDto, BridgeError> {
    let mut guard = core_cell().lock().await;
    if let Some(existing) = guard.as_ref() {
        if !existing.is_shutdown() {
            return existing.status().await.map(CoreStatusDto::from).map_err(Into::into);
        }
        // 已关闭的旧 Core 不再复用；释放后重新启动（依赖 Rust Core 的重复 init 支持，
        // 完整支持见 docs/architecture/audit-paths-platform.md 的全局状态清单）。
        *guard = None;
    }

    let core = pcs_core::Core::start(pcs_core::CoreInitOptions { home_dir }).await?;
    let status = core.status().await?;
    *guard = Some(core);
    Ok(status.into())
}

/// 优雅关闭 Core（幂等）。之后可再次调用 `init_core`（受 Rust Core 全局状态支持程度限制）。
pub async fn shutdown_core() -> Result<(), BridgeError> {
    let mut guard = core_cell().lock().await;
    if let Some(core) = guard.take() {
        core.shutdown().await?;
    }
    Ok(())
}

/// 读取 Core 当前状态（不触发初始化）。
pub async fn get_core_status() -> Result<CoreStatusDto, BridgeError> {
    let core = require_core().await?;
    core.status().await.map(CoreStatusDto::from).map_err(Into::into)
}

// ============================================================================
// 账号域用例
// ============================================================================

/// 列出所有账号（脱敏）与当前活跃 UID。
pub async fn list_accounts() -> Result<AccountListDto, BridgeError> {
    let core = require_core().await?;
    let list = core.list_accounts().await?;
    Ok(AccountListDto {
        accounts: list.accounts.into_iter().map(AccountInfoDto::from).collect(),
        active_uid: list.active_uid,
    })
}

/// 切换活跃账号。
pub async fn switch_account(uid: u64) -> Result<SwitchAccountResultDto, BridgeError> {
    let core = require_core().await?;
    let outcome = core.switch_account(uid).await?;
    Ok(SwitchAccountResultDto {
        active_uid: outcome.active_uid,
    })
}

/// 删除账号；`force=false` 时若存在运行中任务会返回 code=conflict。
pub async fn delete_account(
    uid: u64,
    force: bool,
) -> Result<DeleteAccountResultDto, BridgeError> {
    let core = require_core().await?;
    let outcome = core.delete_account(uid, force).await?;
    Ok(DeleteAccountResultDto {
        deleted_uid: outcome.deleted_uid,
        new_active_uid: outcome.new_active_uid,
    })
}

/// 登出当前活跃账号。
pub async fn logout() -> Result<(), BridgeError> {
    let core = require_core().await?;
    core.logout().await.map_err(Into::into)
}

// ============================================================================
// 认证域用例（二维码 / Cookie / 当前用户）
// ============================================================================

/// 生成登录二维码（需要访问百度接口）。
pub async fn generate_qr_login() -> Result<QrLoginSessionDto, BridgeError> {
    let core = require_core().await?;
    let qr = core.generate_qrcode().await?;
    Ok(QrLoginSessionDto {
        sign: qr.sign,
        image_base64: qr.image_base64,
        qrcode_url: qr.qrcode_url,
        created_at: qr.created_at,
    })
}

/// 轮询扫码状态。`add_account=true` 用于“添加账号”，跳过已有活跃账号的防呆短路。
/// 状态为 `success` 时 Core 已完成会话保存、预热与账号激活。
pub async fn poll_qr_login(
    sign: String,
    add_account: bool,
) -> Result<QrLoginStatusDto, BridgeError> {
    use pcs_core::auth::QrCodePollOutcome as P;
    let core = require_core().await?;
    let outcome = core.qrcode_status(&sign, add_account).await?;
    let dto = match outcome {
        P::Waiting => QrLoginStatusDto {
            status: "waiting".to_string(),
            user: None,
            reason: None,
        },
        P::Scanned => QrLoginStatusDto {
            status: "scanned".to_string(),
            user: None,
            reason: None,
        },
        P::Success { user } => QrLoginStatusDto {
            status: "success".to_string(),
            user: Some(AuthUserDto::from(user)),
            reason: None,
        },
        P::Expired => QrLoginStatusDto {
            status: "expired".to_string(),
            user: None,
            reason: None,
        },
        P::Failed { reason } => QrLoginStatusDto {
            status: "failed".to_string(),
            user: None,
            reason: Some(reason),
        },
    };
    Ok(dto)
}

/// 当前活跃用户（脱敏）。无活跃账号返回 `not_authenticated`，会话失效返回 `session_expired`。
pub async fn get_current_user() -> Result<AuthUserDto, BridgeError> {
    let core = require_core().await?;
    let outcome = core.get_current_user().await?;
    Ok(AuthUserDto::from(outcome.user))
}

/// Cookie 登录：接受从浏览器复制的完整 Cookie 字符串（含 BDUSS/PTOKEN/STOKEN 更完整）。
/// 成功时 Core 已完成账号注册、激活与初始化（失败细节见返回的 message）。
pub async fn cookie_login(cookies: String) -> Result<CookieLoginResultDto, BridgeError> {
    let core = require_core().await?;
    let outcome = core.cookie_login(&cookies).await?;
    Ok(CookieLoginResultDto {
        user: AuthUserDto::from(outcome.user),
        message: outcome.message,
        warmup_ok: outcome.warmup_ok,
    })
}

// ============================================================================
// 下载任务域用例
// ============================================================================

/// 列出下载任务；`uid` 为空时聚合所有账号（按任务 ID 去重）。
pub async fn list_downloads(uid: Option<u64>) -> Result<Vec<DownloadTaskDto>, BridgeError> {
    let core = require_core().await?;
    let tasks = core.get_all_downloads(uid).await?;
    Ok(tasks.into_iter().map(DownloadTaskDto::from).collect())
}

/// 查询单个下载任务。
pub async fn get_download(task_id: String) -> Result<DownloadTaskDto, BridgeError> {
    let core = require_core().await?;
    core.get_download(&task_id)
        .await
        .map(DownloadTaskDto::from)
        .map_err(Into::into)
}

/// 暂停下载任务并返回最新快照。
pub async fn pause_download(task_id: String) -> Result<DownloadTaskDto, BridgeError> {
    let core = require_core().await?;
    core.pause_download(&task_id).await?;
    core.get_download(&task_id)
        .await
        .map(DownloadTaskDto::from)
        .map_err(Into::into)
}

/// 继续下载任务并返回最新快照。
pub async fn resume_download(task_id: String) -> Result<DownloadTaskDto, BridgeError> {
    let core = require_core().await?;
    core.resume_download(&task_id).await?;
    core.get_download(&task_id)
        .await
        .map(DownloadTaskDto::from)
        .map_err(Into::into)
}

/// 删除下载任务；`delete_file=true` 时同时删除本地文件。
pub async fn delete_download(task_id: String, delete_file: bool) -> Result<(), BridgeError> {
    let core = require_core().await?;
    core.delete_download(&task_id, delete_file)
        .await
        .map_err(Into::into)
}

/// 创建单个下载任务的结果。
#[derive(Debug, Clone)]
pub struct CreateDownloadResultDto {
    /// 新任务 ID；命中跳过策略时为 `skipped`
    pub task_id: String,
    pub skipped: bool,
}

/// 批量下载单项输入。
#[derive(Debug, Clone)]
pub struct BatchDownloadItemInput {
    pub fs_id: u64,
    pub path: String,
    pub name: String,
    pub is_dir: bool,
    pub size: Option<u64>,
    pub original_name: Option<String>,
}

/// 批量下载的逐项失败。
#[derive(Debug, Clone)]
pub struct BatchDownloadFailedDto {
    pub path: String,
    pub reason: String,
}

/// 批量下载结果。
#[derive(Debug, Clone)]
pub struct BatchDownloadResultDto {
    pub task_ids: Vec<String>,
    pub folder_task_ids: Vec<String>,
    pub failed: Vec<BatchDownloadFailedDto>,
}

fn parse_conflict_strategy(
    raw: Option<String>,
) -> Result<Option<baidu_netdisk_rust::downloader::DownloadConflictStrategy>, BridgeError> {
    use baidu_netdisk_rust::downloader::DownloadConflictStrategy as S;
    match raw.as_deref() {
        None => Ok(None),
        Some("overwrite") => Ok(Some(S::Overwrite)),
        Some("skip") => Ok(Some(S::Skip)),
        Some("auto_rename") => Ok(Some(S::AutoRename)),
        Some(other) => Err(BridgeError {
            code: "invalid_argument".to_string(),
            message: format!("不支持的下载冲突策略: {other}"),
            retryable: false,
            details: None,
        }),
    }
}

/// 创建单个下载任务（`conflict_strategy`: overwrite / skip / auto_rename，空则用配置默认值）。
pub async fn create_download(
    fs_id: u64,
    remote_path: String,
    filename: String,
    total_size: u64,
    conflict_strategy: Option<String>,
    uid: Option<u64>,
) -> Result<CreateDownloadResultDto, BridgeError> {
    let core = require_core().await?;
    let req = pcs_core::downloads::CreateDownloadRequest {
        fs_id,
        remote_path,
        filename,
        total_size,
        conflict_strategy: parse_conflict_strategy(conflict_strategy)?,
        uid,
    };
    let outcome = core.create_download(req).await?;
    Ok(CreateDownloadResultDto {
        task_id: outcome.task_id,
        skipped: outcome.skipped,
    })
}

/// 批量创建下载任务（文件 + 文件夹；`target_dir` 为本地下载目录）。
pub async fn create_batch_download(
    items: Vec<BatchDownloadItemInput>,
    target_dir: String,
    conflict_strategy: Option<String>,
    uid: Option<u64>,
) -> Result<BatchDownloadResultDto, BridgeError> {
    let core = require_core().await?;
    let req = pcs_core::downloads::CreateBatchDownloadRequest {
        items: items
            .into_iter()
            .map(|i| pcs_core::downloads::BatchDownloadItem {
                fs_id: i.fs_id,
                path: i.path,
                name: i.name,
                is_dir: i.is_dir,
                size: i.size,
                original_name: i.original_name,
            })
            .collect(),
        target_dir,
        conflict_strategy: parse_conflict_strategy(conflict_strategy)?,
        uid,
    };
    let resp = core.create_batch_download(req).await?;
    Ok(BatchDownloadResultDto {
        task_ids: resp.task_ids,
        folder_task_ids: resp.folder_task_ids,
        failed: resp
            .failed
            .into_iter()
            .map(|f| BatchDownloadFailedDto {
                path: f.path,
                reason: f.reason,
            })
            .collect(),
    })
}

// ============================================================================
// 上传任务域用例
// ============================================================================

/// 列出上传任务；`uid` 为空时聚合所有账号（按任务 ID 去重）。
pub async fn list_uploads(uid: Option<u64>) -> Result<Vec<UploadTaskDto>, BridgeError> {
    let core = require_core().await?;
    let tasks = core.get_all_uploads(uid).await?;
    Ok(tasks.into_iter().map(UploadTaskDto::from).collect())
}

/// 查询单个上传任务。
pub async fn get_upload(task_id: String) -> Result<UploadTaskDto, BridgeError> {
    let core = require_core().await?;
    core.get_upload(&task_id)
        .await
        .map(UploadTaskDto::from)
        .map_err(Into::into)
}

/// 暂停上传任务并返回最新快照。
pub async fn pause_upload(task_id: String) -> Result<UploadTaskDto, BridgeError> {
    let core = require_core().await?;
    core.pause_upload(&task_id).await?;
    core.get_upload(&task_id)
        .await
        .map(UploadTaskDto::from)
        .map_err(Into::into)
}

/// 继续上传任务并返回最新快照。
pub async fn resume_upload(task_id: String) -> Result<UploadTaskDto, BridgeError> {
    let core = require_core().await?;
    core.resume_upload(&task_id).await?;
    core.get_upload(&task_id)
        .await
        .map(UploadTaskDto::from)
        .map_err(Into::into)
}

/// 删除上传任务（不会删除本地源文件）。
pub async fn delete_upload(task_id: String) -> Result<(), BridgeError> {
    let core = require_core().await?;
    core.delete_upload(&task_id).await.map_err(Into::into)
}

fn parse_upload_conflict_strategy(
    raw: Option<String>,
) -> Result<Option<baidu_netdisk_rust::uploader::UploadConflictStrategy>, BridgeError> {
    use baidu_netdisk_rust::uploader::UploadConflictStrategy as S;
    match raw.as_deref() {
        None => Ok(None),
        Some("smart_dedupe") => Ok(Some(S::SmartDedup)),
        Some("auto_rename") => Ok(Some(S::AutoRename)),
        Some("overwrite") => Ok(Some(S::Overwrite)),
        Some(other) => Err(BridgeError {
            code: "invalid_argument".to_string(),
            message: format!("不支持的上传冲突策略: {other}"),
            retryable: false,
            details: None,
        }),
    }
}

/// 创建单文件上传任务。`remote_path` 是网盘上的**完整目标文件路径**（如 `/目录/文件名.ext`），
/// 不是目标目录。返回新上传任务 ID；创建后 Core 自动开始上传。
pub async fn create_upload_file(
    local_path: String,
    remote_path: String,
    encrypt: bool,
    conflict_strategy: Option<String>,
    skip_rapid_upload: Option<bool>,
    uid: Option<u64>,
) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let req = pcs_core::upload::CreateUploadRequest {
        local_path,
        remote_path,
        encrypt,
        conflict_strategy: parse_upload_conflict_strategy(conflict_strategy)?,
        skip_rapid_upload,
        uid,
    };
    core.create_upload(req).await.map_err(Into::into)
}

/// 创建文件夹上传任务（异步递归扫描后自动生成子任务）。`remote_folder` 是网盘目标文件夹路径。
/// 返回 `scan_task_id`，可用 `get_scan_status` 轮询扫描进度。
pub async fn create_folder_upload(
    local_folder: String,
    remote_folder: String,
    encrypt: bool,
    conflict_strategy: Option<String>,
    skip_rapid_upload: Option<bool>,
    uid: Option<u64>,
) -> Result<ScanStartDto, BridgeError> {
    let core = require_core().await?;
    let req = pcs_core::upload::CreateFolderUploadRequest {
        local_folder,
        remote_folder,
        scan_options: None,
        encrypt,
        conflict_strategy: parse_upload_conflict_strategy(conflict_strategy)?,
        skip_rapid_upload,
        uid,
    };
    let resp = core.create_folder_upload(req).await?;
    Ok(ScanStartDto {
        scan_task_id: resp.scan_task_id,
    })
}

/// 批量创建单文件上传任务；返回创建成功的上传任务 ID 列表（顺序与输入一致）。
pub async fn create_batch_upload(
    files: Vec<UploadFilePairInput>,
    encrypt: bool,
    conflict_strategy: Option<String>,
    skip_rapid_upload: Option<bool>,
    uid: Option<u64>,
) -> Result<Vec<String>, BridgeError> {
    let core = require_core().await?;
    let req = pcs_core::upload::CreateBatchUploadRequest {
        files: files
            .into_iter()
            .map(|f| (f.local_path, f.remote_path))
            .collect(),
        encrypt,
        conflict_strategy: parse_upload_conflict_strategy(conflict_strategy)?,
        skip_rapid_upload,
        uid,
    };
    core.create_batch_upload(req).await.map_err(Into::into)
}

/// 查询文件夹上传扫描状态。`status` 为字符串（参考后端 `ScanTaskStatus`）。
pub async fn get_scan_status(scan_task_id: String) -> Result<ScanStatusDto, BridgeError> {
    let core = require_core().await?;
    let s = core.get_scan_status(&scan_task_id).await?;
    Ok(ScanStatusDto {
        scan_task_id: s.scan_task_id,
        status: s.status,
        scanned_files: s.scanned_files as u32,
        created_tasks: s.created_tasks as u32,
        skipped_duplicates: s.skipped_duplicates as u32,
        total_size: s.total_size,
        owner_uid: s.owner_uid,
    })
}

/// 取消文件夹上传扫描。
pub async fn cancel_scan(scan_task_id: String) -> Result<(), BridgeError> {
    let core = require_core().await?;
    core.cancel_scan(&scan_task_id).await.map_err(Into::into)
}

/// 清理已完成的上传任务，返回清理数量。
pub async fn clear_completed_uploads(uid: Option<u64>) -> Result<u32, BridgeError> {
    let core = require_core().await?;
    core.clear_completed_uploads(uid)
        .await
        .map(|n| n as u32)
        .map_err(Into::into)
}

/// 清理失败的上传任务，返回清理数量。
pub async fn clear_failed_uploads(uid: Option<u64>) -> Result<u32, BridgeError> {
    let core = require_core().await?;
    core.clear_failed_uploads(uid)
        .await
        .map(|n| n as u32)
        .map_err(Into::into)
}

async fn batch_upload_operation(
    kind: &str,
    task_ids: Option<Vec<String>>,
    all: Option<bool>,
    uid: Option<u64>,
) -> Result<UploadBatchResultDto, BridgeError> {
    let core = require_core().await?;
    let req = pcs_core::upload::BatchUploadOperationRequest {
        task_ids,
        all,
        delete_files: None,
        uid,
    };
    let resp = match kind {
        "pause" => core.batch_pause_uploads(req).await?,
        "resume" => core.batch_resume_uploads(req).await?,
        "delete" => core.batch_delete_uploads(req).await?,
        _ => return Err(BridgeError {
            code: "internal".to_string(),
            message: format!("未知批量上传操作: {kind}"),
            retryable: false,
            details: None,
        }),
    };
    Ok(resp.into())
}

/// 批量暂停上传任务（`task_ids` 与 `all=true` 二选一，均空时后端返回错误）。
pub async fn batch_pause_uploads(
    task_ids: Option<Vec<String>>,
    all: Option<bool>,
    uid: Option<u64>,
) -> Result<UploadBatchResultDto, BridgeError> {
    batch_upload_operation("pause", task_ids, all, uid).await
}

/// 批量继续上传任务。
pub async fn batch_resume_uploads(
    task_ids: Option<Vec<String>>,
    all: Option<bool>,
    uid: Option<u64>,
) -> Result<UploadBatchResultDto, BridgeError> {
    batch_upload_operation("resume", task_ids, all, uid).await
}

/// 批量删除上传任务（不删除本地源文件）。
pub async fn batch_delete_uploads(
    task_ids: Option<Vec<String>>,
    all: Option<bool>,
    uid: Option<u64>,
) -> Result<UploadBatchResultDto, BridgeError> {
    batch_upload_operation("delete", task_ids, all, uid).await
}

/// 批量下载操作单项结果。
#[derive(Debug, Clone)]
pub struct DownloadBatchItemDto {
    pub task_id: String,
    pub success: bool,
    pub error: Option<String>,
}

/// 批量下载操作聚合结果。
#[derive(Debug, Clone)]
pub struct DownloadBatchResultDto {
    pub total: u32,
    pub success_count: u32,
    pub failed_count: u32,
    pub results: Vec<DownloadBatchItemDto>,
}

impl From<pcs_core::downloads::BatchOperationResponse> for DownloadBatchResultDto {
    fn from(r: pcs_core::downloads::BatchOperationResponse) -> Self {
        Self {
            total: r.total as u32,
            success_count: r.success_count as u32,
            failed_count: r.failed_count as u32,
            results: r
                .results
                .into_iter()
                .map(|i| DownloadBatchItemDto {
                    task_id: i.task_id,
                    success: i.success,
                    error: i.error,
                })
                .collect(),
        }
    }
}

async fn batch_download_operation(
    kind: &str,
    task_ids: Option<Vec<String>>,
    all: Option<bool>,
    delete_files: Option<bool>,
    uid: Option<u64>,
) -> Result<DownloadBatchResultDto, BridgeError> {
    let core = require_core().await?;
    let req = pcs_core::downloads::BatchDownloadOperationRequest {
        task_ids,
        all,
        delete_files,
        uid,
    };
    let resp = match kind {
        "pause" => core.batch_pause_downloads(req).await?,
        "resume" => core.batch_resume_downloads(req).await?,
        "delete" => core.batch_delete_downloads(req).await?,
        _ => {
            return Err(BridgeError {
                code: "internal".to_string(),
                message: format!("未知批量下载操作: {kind}"),
                retryable: false,
                details: None,
            })
        }
    };
    Ok(resp.into())
}

/// 批量暂停下载任务（`task_ids` 与 `all=true` 二选一，均空时由后端校验报错）。
pub async fn batch_pause_downloads(
    task_ids: Option<Vec<String>>,
    all: Option<bool>,
    uid: Option<u64>,
) -> Result<DownloadBatchResultDto, BridgeError> {
    batch_download_operation("pause", task_ids, all, None, uid).await
}

/// 批量继续下载任务。
pub async fn batch_resume_downloads(
    task_ids: Option<Vec<String>>,
    all: Option<bool>,
    uid: Option<u64>,
) -> Result<DownloadBatchResultDto, BridgeError> {
    batch_download_operation("resume", task_ids, all, None, uid).await
}

/// 批量删除下载任务。`delete_files` 为 `Some(true)` 时按 Core 语义同时删除本地已下载文件；
/// 缺省/`false` 仅删除任务记录并保留本地文件；不会删除网盘远端文件。
pub async fn batch_delete_downloads(
    task_ids: Option<Vec<String>>,
    all: Option<bool>,
    delete_files: Option<bool>,
    uid: Option<u64>,
) -> Result<DownloadBatchResultDto, BridgeError> {
    batch_download_operation("delete", task_ids, all, delete_files, uid).await
}

// ============================================================================
// 文件与网盘域用例
// ============================================================================

// ============================================================================
// 离线下载域（Core: backend/src/core/cloud_dl.rs）
// ============================================================================

/// 离线下载任务详情（脱敏字段镜像 Core DTO）。
#[derive(Debug, Clone)]
pub struct CloudDlTaskDto {
    pub task_id: i64,
    pub status: i32,
    pub status_text: String,
    pub file_size: u64,
    pub finished_size: u64,
    pub create_time: u64,
    pub start_time: u64,
    pub finish_time: u64,
    pub save_path: String,
    pub source_url: String,
    pub task_name: String,
    pub od_type: i32,
    pub result: i32,
    pub owner_uid: Option<u64>,
}

impl From<pcs_core::cloud_dl::CloudDlTaskInfo> for CloudDlTaskDto {
    fn from(t: pcs_core::cloud_dl::CloudDlTaskInfo) -> Self {
        Self {
            task_id: t.task_id,
            status: t.status,
            status_text: t.status_text,
            file_size: t.file_size.max(0) as u64,
            finished_size: t.finished_size.max(0) as u64,
            create_time: t.create_time.max(0) as u64,
            start_time: t.start_time.max(0) as u64,
            finish_time: t.finish_time.max(0) as u64,
            save_path: t.save_path,
            source_url: t.source_url,
            task_name: t.task_name,
            od_type: t.od_type,
            result: t.result,
            owner_uid: t.owner_uid,
        }
    }
}

/// 添加离线下载任务的结果。
#[derive(Debug, Clone)]
pub struct CloudDlAddResultDto {
    pub task_id: i64,
}

/// 取消/删除离线下载任务的结果。
#[derive(Debug, Clone)]
pub struct CloudDlOperationDto {
    pub success: bool,
    pub message: Option<String>,
}

/// 添加离线下载任务。返回新任务 ID；可能因自动下载监控注册失败返回半成功错误。
pub async fn add_cloud_dl_task(
    source_url: String,
    save_path: String,
    auto_download: bool,
    local_download_path: Option<String>,
    ask_download_path: bool,
    uid: Option<u64>,
) -> Result<CloudDlAddResultDto, BridgeError> {
    let core = require_core().await?;
    let req = pcs_core::cloud_dl::AddTaskRequest {
        source_url,
        save_path,
        auto_download,
        local_download_path,
        ask_download_path,
        uid,
    };
    let resp = core.add_cloud_dl_task(req).await?;
    Ok(CloudDlAddResultDto {
        task_id: resp.task_id,
    })
}

/// 列出当前活跃账号的离线下载任务（读取远端任务列表）。
pub async fn list_cloud_dl_tasks() -> Result<Vec<CloudDlTaskDto>, BridgeError> {
    let core = require_core().await?;
    let resp = core.list_cloud_dl_tasks().await?;
    Ok(resp.tasks.into_iter().map(CloudDlTaskDto::from).collect())
}

/// 刷新离线下载任务列表（Core 的 refresh 语义）。
pub async fn refresh_cloud_dl_tasks() -> Result<Vec<CloudDlTaskDto>, BridgeError> {
    let core = require_core().await?;
    let resp = core.refresh_cloud_dl_tasks().await?;
    Ok(resp.tasks.into_iter().map(CloudDlTaskDto::from).collect())
}

/// 清空离线下载任务记录，返回清理数量。
pub async fn clear_cloud_dl_tasks() -> Result<u32, BridgeError> {
    let core = require_core().await?;
    let resp = core.clear_cloud_dl_tasks().await?;
    Ok(resp.total.max(0) as u32)
}

/// 查询单个离线下载任务；任务不存在时 Core 返回 code=not_found。
pub async fn query_cloud_dl_task(task_id: i64) -> Result<CloudDlTaskDto, BridgeError> {
    let core = require_core().await?;
    let info = core.query_cloud_dl_task(task_id).await?;
    Ok(info.into())
}

/// 删除离线下载任务记录（不删除网盘文件）。
pub async fn delete_cloud_dl_task(task_id: i64) -> Result<CloudDlOperationDto, BridgeError> {
    let core = require_core().await?;
    let resp = core.delete_cloud_dl_task(task_id).await?;
    Ok(CloudDlOperationDto {
        success: resp.success,
        message: resp.message,
    })
}

/// 取消正在进行的离线下载任务。
pub async fn cancel_cloud_dl_task(task_id: i64) -> Result<CloudDlOperationDto, BridgeError> {
    let core = require_core().await?;
    let resp = core.cancel_cloud_dl_task(task_id).await?;
    Ok(CloudDlOperationDto {
        success: resp.success,
        message: resp.message,
    })
}

// ============================================================================
// 文件夹下载域（Core: backend/src/core/folder_download.rs）
// ============================================================================

/// 混合下载列表项（文件任务或文件夹任务），字段按类型填充可空部分。
///
/// - `kind = "file"`：`status` 为 `pending|downloading|decrypting|paused|completed|failed`；
/// - `kind = "folder"`：`status` 为 `scanning|downloading|paused|completed|failed|cancelled`，
///   额外带 `total_files / completed_files / created_count / scan_completed / scan_progress /
///   failure_reason / started_at / transfer_task_id`；`downloaded_size` 来自文件夹累计进度。
#[derive(Debug, Clone)]
pub struct MixedDownloadItemDto {
    pub kind: String,
    pub id: String,
    pub name: String,
    pub owner_uid: u64,
    pub remote_path: String,
    pub local_path: String,
    pub total_size: u64,
    pub downloaded_size: u64,
    pub status: String,
    pub speed: u64,
    pub error: Option<String>,
    pub created_at: i64,
    pub completed_at: Option<i64>,
    pub group_id: Option<String>,
    pub total_files: Option<u64>,
    pub completed_files: Option<u64>,
    pub created_count: Option<u64>,
    pub scan_completed: Option<bool>,
    pub scan_progress: Option<String>,
    pub failure_reason: Option<String>,
    pub started_at: Option<i64>,
    pub transfer_task_id: Option<String>,
}

fn folder_status_str(status: baidu_netdisk_rust::downloader::FolderStatus) -> &'static str {
    use baidu_netdisk_rust::downloader::FolderStatus;
    match status {
        FolderStatus::Scanning => "scanning",
        FolderStatus::Downloading => "downloading",
        FolderStatus::Paused => "paused",
        FolderStatus::Completed => "completed",
        FolderStatus::Failed => "failed",
        FolderStatus::Cancelled => "cancelled",
    }
}

impl From<pcs_core::folder_download::DownloadItem> for MixedDownloadItemDto {
    fn from(item: pcs_core::folder_download::DownloadItem) -> Self {
        match item {
            pcs_core::folder_download::DownloadItem::File { task } => {
                let dto = DownloadTaskDto::from(task);
                Self {
                    kind: "file".to_string(),
                    id: dto.id,
                    name: dto.file_name,
                    owner_uid: dto.owner_uid,
                    remote_path: dto.remote_path,
                    local_path: dto.local_path,
                    total_size: dto.total_size,
                    downloaded_size: dto.downloaded_size,
                    status: dto.status,
                    speed: dto.speed,
                    error: dto.error,
                    created_at: dto.created_at,
                    completed_at: dto.completed_at,
                    group_id: dto.group_id,
                    total_files: None,
                    completed_files: None,
                    created_count: None,
                    scan_completed: None,
                    scan_progress: None,
                    failure_reason: None,
                    started_at: None,
                    transfer_task_id: None,
                }
            }
            pcs_core::folder_download::DownloadItem::Folder {
                folder,
                speed,
                completed_files,
            } => {
                let status = folder_status_str(folder.status).to_string();
                let total_files = Some(folder.total_files);
                let created_count = Some(folder.created_count);
                let scan_completed = Some(folder.scan_completed);
                let completed_files = Some(completed_files);
                let scan_progress = folder.scan_progress.clone();
                let failure_reason = folder.failure_reason.clone();
                let started_at = folder.started_at;
                let transfer_task_id = folder.transfer_task_id.clone();
                let error = folder.error.clone();
                let completed_at = folder.completed_at;
                let created_at = folder.created_at;
                let owner_uid = folder.owner_uid.raw();
                let local_path = folder.local_root.to_string_lossy().to_string();
                Self {
                    kind: "folder".to_string(),
                    id: folder.id,
                    name: folder.name,
                    owner_uid,
                    remote_path: folder.remote_root,
                    local_path,
                    total_size: folder.total_size,
                    downloaded_size: folder.downloaded_size,
                    status,
                    speed,
                    error,
                    created_at,
                    completed_at,
                    group_id: None,
                    total_files,
                    completed_files,
                    created_count,
                    scan_completed,
                    scan_progress,
                    failure_reason,
                    started_at,
                    transfer_task_id,
                }
            }
        }
    }
}

/// 统一混合下载列表（文件任务 + 文件夹任务），按创建时间倒序；可按 owner uid 过滤。
/// 文件与文件夹项按其 `id` 分别调用对应控制函数。
pub async fn get_all_downloads_mixed(
    filter_uid: Option<u64>,
) -> Result<Vec<MixedDownloadItemDto>, BridgeError> {
    let core = require_core().await?;
    let items = core.get_all_downloads_mixed(filter_uid).await?;
    Ok(items.into_iter().map(MixedDownloadItemDto::from).collect())
}

/// 暂停文件夹下载任务；底层错误（含不存在/状态不正确）统一映射为 `internal`（HTTP 500 旧语义）。
pub async fn pause_folder_download(folder_id: String) -> Result<(), BridgeError> {
    let core = require_core().await?;
    core.pause_folder_download(&folder_id).await.map_err(Into::into)
}

/// 继续文件夹下载任务。
pub async fn resume_folder_download(folder_id: String) -> Result<(), BridgeError> {
    let core = require_core().await?;
    core.resume_folder_download(&folder_id).await.map_err(Into::into)
}

/// 取消文件夹下载任务；`delete_files=true` 时尝试删除已下载本地文件（由上层明确询问用户）。
/// 成功后会尽力清理文件夹记录（列表刷新后消失）；失败映射为 `internal`。
pub async fn cancel_folder_download(
    folder_id: String,
    delete_files: bool,
) -> Result<(), BridgeError> {
    let core = require_core().await?;
    core.cancel_folder_download(&folder_id, delete_files)
        .await
        .map_err(Into::into)
}

// ============================================================================
// 分享管理域（Core: backend/src/core/share.rs）
// ============================================================================

/// 分享记录。
#[derive(Debug, Clone)]
pub struct ShareRecordDto {
    pub share_id: u64,
    pub fs_ids: Vec<i64>,
    pub shortlink: String,
    pub status: i32,
    pub public: i32,
    pub typical_category: i32,
    pub typical_path: String,
    pub expired_type: i32,
    pub expired_time: i64,
    pub view_count: i32,
    pub download_count: Option<i64>,
    pub transfer_count: Option<i64>,
}

impl From<pcs_core::share::ShareRecordData> for ShareRecordDto {
    fn from(r: pcs_core::share::ShareRecordData) -> Self {
        Self {
            share_id: r.share_id,
            fs_ids: r.fs_ids,
            shortlink: r.shortlink,
            status: r.status,
            public: r.public,
            typical_category: r.typical_category,
            typical_path: r.typical_path,
            expired_type: r.expired_type,
            expired_time: r.expired_time,
            view_count: r.view_count,
            download_count: r.download_count,
            transfer_count: r.transfer_count,
        }
    }
}

/// 分享列表分页数据。
#[derive(Debug, Clone)]
pub struct ShareListDto {
    pub list: Vec<ShareRecordDto>,
    pub total: u32,
    pub count: u32,
    pub has_more: bool,
    pub nextpage: i64,
    pub page: u32,
}

/// 创建分享成功结果。
#[derive(Debug, Clone)]
pub struct ShareCreatedDto {
    pub link: String,
    pub pwd: String,
    pub shareid: u64,
}

/// 取消分享结果。
#[derive(Debug, Clone)]
pub struct ShareCancelDto {
    pub success: bool,
}

/// 单条修改分享有效期结果。
#[derive(Debug, Clone)]
pub struct ShareExpireItemDto {
    pub share_id: u64,
    pub success: bool,
    pub expired_type: Option<i32>,
    pub expired_time: Option<i64>,
    pub expire_date: Option<String>,
    pub error: Option<String>,
}

/// 批量修改分享有效期结果。
#[derive(Debug, Clone)]
pub struct ShareModifyExpireDto {
    pub results: Vec<ShareExpireItemDto>,
    pub success_count: u32,
    pub failed_count: u32,
}

/// 分享详情（提取码与短链）。
#[derive(Debug, Clone)]
pub struct ShareDetailDto {
    pub pwd: String,
    pub shorturl: String,
}

/// 把分享域的旧业务信封 `{code,message,data?}` 解包：`code==0` 取 data，否则转为结构化 `BridgeError`
/// （`details` 保留旧业务码便于诊断；百度负 errno 归为 `internal` 且不重试）。
fn unpack_share<T>(
    resp: pcs_core::share::ShareApiResponse<T>,
) -> Result<T, BridgeError> {
    let code = resp.code;
    if code == 0 {
        return resp.data.ok_or_else(|| BridgeError {
            code: "internal".to_string(),
            message: "分享接口返回成功但缺少数据".to_string(),
            retryable: false,
            details: Some("share_code=0,data=null".to_string()),
        });
    }
    let mapped = match code {
        400 => "invalid_argument",
        401 => "not_authenticated",
        403 => "account_unavailable",
        404 => "not_found",
        409 => "conflict",
        _ => "internal",
    };
    Err(BridgeError {
        code: mapped.to_string(),
        message: resp.message,
        retryable: false,
        details: Some(format!("share_code={code}")),
    })
}

/// 创建文件分享。`paths` 为网盘绝对路径列表；`period` 为 `0=永久 | 1=1天 | 7=7天 | 30=30天`；
/// `pwd` 可选 4 位提取码（缺省由 Core 生成/百度规则，空字符串按旧接口校验处理）。
/// 业务失败（含参数校验/未登录/百度 errno）以 `BridgeError` 返回且保留旧 message。
pub async fn create_share(
    paths: Vec<String>,
    period: i32,
    pwd: Option<String>,
) -> Result<ShareCreatedDto, BridgeError> {
    let core = require_core().await?;
    let resp = core
        .create_share(pcs_core::share::CreateShareRequest { paths, period, pwd })
        .await?;
    let data = unpack_share(resp)?;
    Ok(ShareCreatedDto {
        link: data.link,
        pwd: data.pwd,
        shareid: data.shareid,
    })
}

/// 取消分享（单条或批量 share_id）。
pub async fn cancel_share(share_ids: Vec<u64>) -> Result<ShareCancelDto, BridgeError> {
    let core = require_core().await?;
    let resp = core
        .cancel_share(pcs_core::share::CancelShareRequest { share_ids })
        .await?;
    let data = unpack_share(resp)?;
    Ok(ShareCancelDto {
        success: data.success,
    })
}

/// 修改分享有效期；`days` 为新的有效天数（0=永久）。逐条结果在 `results` 中，
/// 部分失败仍整体成功返回，由 UI 根据 `failed_count`/各项 `error` 提示。
pub async fn modify_share_expire(
    share_ids: Vec<u64>,
    days: i32,
) -> Result<ShareModifyExpireDto, BridgeError> {
    let core = require_core().await?;
    let resp = core
        .modify_share_expire(pcs_core::share::ModifyShareExpireRequest { share_ids, days })
        .await?;
    let data = unpack_share(resp)?;
    Ok(ShareModifyExpireDto {
        results: data
            .results
            .into_iter()
            .map(|r| ShareExpireItemDto {
                share_id: r.share_id,
                success: r.success,
                expired_type: r.expired_type,
                expired_time: r.expired_time,
                expire_date: r.expire_date,
                error: r.error,
            })
            .collect(),
        success_count: data.success_count as u32,
        failed_count: data.failed_count as u32,
    })
}

/// 获取分享列表（`page` 从 1 开始；旧接口无 page_size 固定）。分页信息见 `has_more/nextpage`。
pub async fn get_share_list(page: u32) -> Result<ShareListDto, BridgeError> {
    let core = require_core().await?;
    let resp = core
        .get_share_list(pcs_core::share::ShareListQuery { page })
        .await?;
    let data = unpack_share(resp)?;
    Ok(ShareListDto {
        list: data.list.into_iter().map(ShareRecordDto::from).collect(),
        total: data.total,
        count: data.count as u32,
        has_more: data.has_more,
        nextpage: data.nextpage,
        page: data.page,
    })
}

/// 获取单个分享详情（提取码与短链）。
pub async fn get_share_detail(share_id: u64) -> Result<ShareDetailDto, BridgeError> {
    let core = require_core().await?;
    let resp = core.get_share_detail(share_id).await?;
    let data = unpack_share(resp)?;
    Ok(ShareDetailDto {
        pwd: data.pwd,
        shorturl: data.shorturl,
    })
}

// ============================================================================
// 配置域（Core: backend/src/core/config.rs）
// ============================================================================

/// 配置保存后的路径校验摘要（镜像 Core `PathValidationResult`）。
#[derive(Debug, Clone)]
pub struct ConfigUpdateResultDto {
    /// 后端返回的更新消息
    pub message: String,
    /// 下载目录路径是否可用（true 为完全可用，false 仅告警不阻止保存）
    pub valid: bool,
    pub exists: bool,
    pub is_writable: bool,
    pub is_directory: bool,
    pub is_mount: bool,
    /// 路径校验消息
    pub validation_message: String,
    /// 详细错误（如有）
    pub details: Option<String>,
}

/// 读取当前完整应用配置（JSON 字符串，字段形状与 `AppConfig` 一致；敏感字段由 Core 决定是否包含）。
/// 使用 JSON 透传是为了保留 Core 全部字段/缺省规则并避免在 FFI 重复一套超大配置 DTO；
/// 设置页只修改关心的字段后回写完整 JSON，未识别字段原样保留。
pub async fn get_config_json() -> Result<String, BridgeError> {
    let core = require_core().await?;
    let cfg = core.get_config().await?;
    serde_json::to_string(&cfg).map_err(|e| BridgeError {
        code: "internal".to_string(),
        message: format!("序列化配置失败: {e}"),
        retryable: false,
        details: None,
    })
}

/// 以完整 JSON 更新配置（对应旧 `PUT /api/v1/config`，保留字段缺省/缺失语义与全部校验）。
/// 仅接受 JSON 对象；非法 JSON 返回 `invalid_argument`；Core 校验错误（如线程数越界/只读/落盘失败）
/// 以 `BridgeError` 保留原 message。成功后 Core 执行热应用级联。
pub async fn update_config_json(
    config_json: String,
) -> Result<ConfigUpdateResultDto, BridgeError> {
    let core = require_core().await?;
    let raw: serde_json::Value = serde_json::from_str(&config_json).map_err(|e| BridgeError {
        code: "invalid_argument".to_string(),
        message: format!("配置 JSON 解析失败: {e}"),
        retryable: false,
        details: None,
    })?;
    if !raw.is_object() {
        return Err(BridgeError {
            code: "invalid_argument".to_string(),
            message: "配置必须是 JSON 对象".to_string(),
            retryable: false,
            details: None,
        });
    }
    let resp = core.update_config(raw).await?;
    Ok(ConfigUpdateResultDto {
        message: resp.message,
        valid: resp.path_validation.valid,
        exists: resp.path_validation.exists,
        is_writable: resp.path_validation.is_writable,
        is_directory: resp.path_validation.is_directory,
        is_mount: resp.path_validation.is_mount,
        validation_message: resp.path_validation.message,
        details: resp.path_validation.details,
    })
}

/// 重置配置为推荐配置（保留 Core 旧语义/校验与文案），返回 Core 结果消息。
pub async fn reset_config_to_recommended() -> Result<String, BridgeError> {
    let core = require_core().await?;
    core.reset_to_recommended().await.map_err(Into::into)
}

// ============================================================================
// 转存域（Core: backend/src/core/transfer.rs）
// ============================================================================

/// 分享中的文件/目录条目（预览与转存任务共用）。
#[derive(Debug, Clone)]
pub struct SharedFileDto {
    pub fs_id: u64,
    pub is_dir: bool,
    pub path: String,
    pub size: u64,
    pub name: String,
}

impl From<baidu_netdisk_rust::transfer::SharedFileInfo> for SharedFileDto {
    fn from(f: baidu_netdisk_rust::transfer::SharedFileInfo) -> Self {
        Self {
            fs_id: f.fs_id,
            is_dir: f.is_dir,
            path: f.path,
            size: f.size,
            name: f.name,
        }
    }
}

/// 分享页面鉴权信息（浏览子目录/转存时原样回传，属敏感凭据，勿打日志）。
#[derive(Debug, Clone)]
pub struct PreviewShareInfoDto {
    pub short_key: String,
    pub shareid: String,
    pub uk: String,
    pub bdstoken: String,
    /// `personal` 或 `apaas`
    pub kind: String,
    pub token: Option<String>,
}

/// 预览分享根目录或子目录的结果。
#[derive(Debug, Clone)]
pub struct PreviewShareResultDto {
    pub files: Vec<SharedFileDto>,
    pub share_info: Option<PreviewShareInfoDto>,
}

fn transfer_share_kind_str(kind: baidu_netdisk_rust::transfer::ShareKind) -> &'static str {
    use baidu_netdisk_rust::transfer::ShareKind;
    match kind {
        ShareKind::Personal => "personal",
        ShareKind::Apaas => "apaas",
    }
}

fn parse_share_kind(
    raw: Option<String>,
) -> Result<baidu_netdisk_rust::transfer::ShareKind, BridgeError> {
    use baidu_netdisk_rust::transfer::ShareKind;
    match raw.as_deref().map(str::trim).map(str::to_ascii_lowercase).as_deref() {
        None | Some("") | Some("personal") => Ok(ShareKind::Personal),
        Some("apaas") => Ok(ShareKind::Apaas),
        Some(other) => Err(BridgeError {
            code: "invalid_argument".to_string(),
            message: format!("不支持的分享类型: {other}"),
            retryable: false,
            details: None,
        }),
    }
}

fn transfer_status_str(status: baidu_netdisk_rust::transfer::TransferStatus) -> &'static str {
    use baidu_netdisk_rust::transfer::TransferStatus::*;
    match status {
        Queued => "queued",
        CheckingShare => "checking_share",
        Transferring => "transferring",
        TransferFailed => "transfer_failed",
        Transferred => "transferred",
        Downloading => "downloading",
        DownloadFailed => "download_failed",
        Cleaning => "cleaning",
        Completed => "completed",
    }
}

/// 转存任务（展示与进度所需字段；分享凭据 randsk 不导出）。
#[derive(Debug, Clone)]
pub struct TransferTaskDto {
    pub id: String,
    pub share_url: String,
    pub password: Option<String>,
    pub save_path: String,
    pub save_fs_id: u64,
    pub auto_download: bool,
    pub local_download_path: Option<String>,
    pub status: String,
    pub error: Option<String>,
    pub download_task_ids: Vec<String>,
    pub files: Vec<SharedFileDto>,
    pub transferred_count: u32,
    pub total_count: u32,
    pub created_at: i64,
    pub updated_at: i64,
    pub failed_download_ids: Vec<String>,
    pub completed_download_ids: Vec<String>,
    pub download_started_at: Option<i64>,
    pub file_name: Option<String>,
    pub is_share_direct_download: bool,
    pub temp_dir: Option<String>,
    pub selected_fs_ids: Vec<u64>,
    pub owner_uid: u64,
    pub share_root_path: Option<String>,
    pub is_internal: bool,
    pub backup_config_id: Option<String>,
}

impl From<baidu_netdisk_rust::transfer::TransferTask> for TransferTaskDto {
    fn from(t: baidu_netdisk_rust::transfer::TransferTask) -> Self {
        Self {
            id: t.id,
            share_url: t.share_url,
            password: t.password,
            save_path: t.save_path,
            save_fs_id: t.save_fs_id,
            auto_download: t.auto_download,
            local_download_path: t.local_download_path,
            status: transfer_status_str(t.status).to_string(),
            error: t.error,
            download_task_ids: t.download_task_ids,
            files: t.file_list.into_iter().map(SharedFileDto::from).collect(),
            transferred_count: t.transferred_count as u32,
            total_count: t.total_count as u32,
            created_at: t.created_at,
            updated_at: t.updated_at,
            failed_download_ids: t.failed_download_ids,
            completed_download_ids: t.completed_download_ids,
            download_started_at: t.download_started_at,
            file_name: t.file_name,
            is_share_direct_download: t.is_share_direct_download,
            temp_dir: t.temp_dir,
            selected_fs_ids: t.selected_fs_ids.unwrap_or_default(),
            owner_uid: t.owner_uid.raw(),
            share_root_path: t.share_root_path,
            is_internal: t.is_internal,
            backup_config_id: t.backup_config_id,
        }
    }
}

/// 创建转存任务结果。
#[derive(Debug, Clone)]
pub struct CreateTransferResultDto {
    pub task_id: Option<String>,
    pub status: Option<String>,
    pub need_password: bool,
}

/// 清理孤儿临时目录的结果。
#[derive(Debug, Clone)]
pub struct CleanupOrphanedResultDto {
    pub deleted_count: u32,
    pub failed_paths: Vec<String>,
    pub foreign_namespace_skipped: u32,
}

/// 把转存域旧业务信封 `{code,message,data?}` 解包为结构化错误。
///
/// 业务码映射（`details="transfer_code=<旧码>"`）：1001→`need_password`、1002→`invalid_password`、
/// 1003→`share_expired`、1004→`share_not_found`、1005→`manager_not_ready`、
/// 1006→`not_found`、1007→`insufficient_space`、1008→`transfer_failed`、
/// 1009→`download_failed`，其他/负码→`internal`；message 保留 Core/旧文案。
fn unpack_transfer<T>(
    resp: pcs_core::transfer::TransferApiResponse<T>,
) -> Result<T, BridgeError> {
    let code = resp.code;
    if code == 0 {
        return resp.data.ok_or_else(|| BridgeError {
            code: "internal".to_string(),
            message: "转存接口返回成功但缺少数据".to_string(),
            retryable: false,
            details: Some("transfer_code=0,data=null".to_string()),
        });
    }
    let mapped = match code {
        1001 => "need_password",
        1002 => "invalid_password",
        1003 => "share_expired",
        1004 => "share_not_found",
        1005 => "manager_not_ready",
        1006 => "not_found",
        1007 => "insufficient_space",
        1008 => "transfer_failed",
        1009 => "download_failed",
        _ => "internal",
    };
    Err(BridgeError {
        code: mapped.to_string(),
        message: resp.message,
        retryable: false,
        details: Some(format!("transfer_code={code}")),
    })
}

/// 预览分享根目录文件列表（`share_url` 可含或透传提取码参数）。`password` 可选。
/// 返回 `files` 与用于子目录导航/创建转存的 `share_info`（含敏感 token，UI 仅保存在内存）。
pub async fn preview_share_files(
    share_url: String,
    password: Option<String>,
    page: Option<u32>,
    num: Option<u32>,
) -> Result<PreviewShareResultDto, BridgeError> {
    let core = require_core().await?;
    let resp = core
        .preview_share_files(pcs_core::transfer::PreviewShareRequest {
            share_url,
            password,
            page,
            num,
        })
        .await?;
    let data = unpack_transfer(resp)?;
    Ok(PreviewShareResultDto {
        files: data.files.into_iter().map(SharedFileDto::from).collect(),
        share_info: data.share_info.map(|i| PreviewShareInfoDto {
            short_key: i.short_key,
            shareid: i.shareid,
            uk: i.uk,
            bdstoken: i.bdstoken,
            kind: transfer_share_kind_str(i.kind).to_string(),
            token: i.token,
        }),
    })
}

/// 浏览分享子目录（参数来自上一次预览返回的 `share_info`）。`kind` 缺省 `personal`。
pub async fn preview_share_dir(
    short_key: String,
    shareid: String,
    uk: String,
    bdstoken: String,
    dir: String,
    page: Option<u32>,
    num: Option<u32>,
    kind: Option<String>,
    token: Option<String>,
) -> Result<PreviewShareResultDto, BridgeError> {
    let core = require_core().await?;
    let resp = core
        .preview_share_dir(pcs_core::transfer::PreviewShareDirRequest {
            short_key,
            shareid,
            uk,
            bdstoken,
            dir,
            page,
            num,
            kind: parse_share_kind(kind)?,
            token,
        })
        .await?;
    let data = unpack_transfer(resp)?;
    Ok(PreviewShareResultDto {
        files: data.files.into_iter().map(SharedFileDto::from).collect(),
        share_info: data.share_info.map(|i| PreviewShareInfoDto {
            short_key: i.short_key,
            shareid: i.shareid,
            uk: i.uk,
            bdstoken: i.bdstoken,
            kind: transfer_share_kind_str(i.kind).to_string(),
            token: i.token,
        }),
    })
}

/// 创建转存（把分享内容保存到自己的网盘）。`save_path` 为网盘目标目录（如 `/` 或 `/目录`），
/// `save_fs_id` 为目标目录 fs_id（0 表示根/由 Core 兼容处理，按旧前端默认 0）。
/// `selected_fs_ids` 为要转存的分享条目 fs_id 列表（`None` = 全部）；`auto_download` 可覆盖默认行为。
/// 需要提取码/提取码错误/空间不足等以 `BridgeError` 结构化返回。
pub async fn create_transfer(
    share_url: String,
    password: Option<String>,
    save_path: String,
    save_fs_id: u64,
    auto_download: Option<bool>,
    local_download_path: Option<String>,
    is_share_direct_download: bool,
    selected_fs_ids: Option<Vec<u64>>,
    uid: Option<u64>,
) -> Result<CreateTransferResultDto, BridgeError> {
    let core = require_core().await?;
    let resp = core
        .create_transfer(pcs_core::transfer::CreateTransferRequest {
            share_url,
            password,
            save_path,
            save_fs_id,
            auto_download,
            local_download_path,
            is_share_direct_download,
            selected_fs_ids,
            selected_files: None,
            uid,
        })
        .await?;
    let data = unpack_transfer(resp)?;
    Ok(CreateTransferResultDto {
        task_id: data.task_id,
        status: data.status.map(|s| transfer_status_str(s).to_string()),
        need_password: data.need_password,
    })
}

/// 列出转存任务（跨账号聚合，或按 `uid` 过滤；可按是否分享直下过滤）。保持 Core 顺序。
pub async fn get_all_transfers(
    is_share_direct_download: Option<bool>,
    uid: Option<u64>,
) -> Result<Vec<TransferTaskDto>, BridgeError> {
    let core = require_core().await?;
    let resp = core
        .get_all_transfers(pcs_core::transfer::TransferListQuery {
            is_share_direct_download,
            uid,
        })
        .await?;
    let data = unpack_transfer(resp)?;
    Ok(data.tasks.into_iter().map(TransferTaskDto::from).collect())
}

/// 获取单个转存任务详情。
pub async fn get_transfer(task_id: String) -> Result<TransferTaskDto, BridgeError> {
    let core = require_core().await?;
    let resp = core.get_transfer(&task_id).await?;
    let data = unpack_transfer(resp)?;
    Ok(data.into())
}

/// 删除转存任务记录（不删除已转存网盘文件/本地下载文件，按 Core 语义）。
pub async fn delete_transfer(task_id: String) -> Result<(), BridgeError> {
    let core = require_core().await?;
    let resp = core.delete_transfer(&task_id).await?;
    unpack_transfer(resp).map(|_| ())
}

/// 取消进行中的转存任务。
pub async fn cancel_transfer(task_id: String) -> Result<(), BridgeError> {
    let core = require_core().await?;
    let resp = core.cancel_transfer(&task_id).await?;
    unpack_transfer(resp).map(|_| ())
}

/// 清理孤儿临时目录（`include_foreign=false` 仅当前实例命名空间）。
pub async fn cleanup_orphaned_temp_dirs(
    include_foreign: bool,
) -> Result<CleanupOrphanedResultDto, BridgeError> {
    let core = require_core().await?;
    let resp = core
        .cleanup_orphaned_temp_dirs(pcs_core::transfer::CleanupOrphanedQuery { include_foreign })
        .await?;
    let data = unpack_transfer(resp)?;
    Ok(CleanupOrphanedResultDto {
        deleted_count: data.deleted_count as u32,
        failed_paths: data.failed_paths,
        foreign_namespace_skipped: data.foreign_namespace_skipped as u32,
    })
}

// ============================================================================
// 自动备份域（Core: backend/src/core/autobackup.rs）——配置/任务复杂嵌套结构走 JSON 透传
// ============================================================================

fn autobackup_json<T: serde::Serialize>(value: &T, what: &str) -> Result<String, BridgeError> {
    serde_json::to_string(value).map_err(|e| BridgeError {
        code: "internal".to_string(),
        message: format!("序列化{what}失败: {e}"),
        retryable: false,
        details: None,
    })
}

fn autobackup_parse<T: serde::de::DeserializeOwned>(
    raw: &str,
    what: &str,
) -> Result<T, BridgeError> {
    serde_json::from_str::<T>(raw).map_err(|e| BridgeError {
        code: "invalid_argument".to_string(),
        message: format!("{what} JSON 解析失败: {e}"),
        retryable: false,
        details: None,
    })
}

/// 手动触发备份的结果。
#[derive(Debug, Clone)]
pub struct TriggerBackupResultDto {
    pub task_id: String,
}

/// 备份管理器运行状态摘要。
#[derive(Debug, Clone)]
pub struct BackupManagerStatusDto {
    pub config_count: u32,
    pub active_task_count: u32,
    pub watcher_running: bool,
    pub watched_path_count: u32,
    pub poll_schedule_count: u32,
    pub encryption_enabled: bool,
}

/// 备份加密状态（密钥状态，不含密钥明文）。
#[derive(Debug, Clone)]
pub struct BackupEncryptionStatusDto {
    pub enabled: bool,
    pub has_key: bool,
    pub algorithm: String,
    pub key_created_at: Option<String>,
}

/// 列出全部备份配置（JSON 数组，元素为引擎 `BackupConfig`；含 id/name/local_path/remote_path/
/// direction/watch_config/poll_config/filter_config/enabled/encrypt_enabled/owner_uid 等）。
pub async fn list_backup_configs_json() -> Result<String, BridgeError> {
    let core = require_core().await?;
    let configs = core.list_backup_configs().await?;
    autobackup_json(&configs, "备份配置列表")
}

/// 获取单个备份配置 JSON；不存在返回 `not_found`。
pub async fn get_backup_config_json(config_id: String) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let cfg = core.get_backup_config(&config_id).await?;
    autobackup_json(&cfg, "备份配置")
}

/// 创建备份配置：请求为 `CreateBackupConfigRequest` JSON（字段含 name/local_path/remote_path/
/// direction/watch_config/poll_config/filter_config/encrypt_enabled/...）；返回
/// `{ "config": BackupConfig, "warnings": [..] }` JSON。参数校验/只读/落盘错误经 `guardFfi` 映射。
pub async fn create_backup_config_json(request_json: String) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let req: pcs_core::autobackup::CreateBackupConfigRequest =
        autobackup_parse(&request_json, "创建备份配置请求")?;
    let outcome = core.create_backup_config(req).await?;
    autobackup_json(&outcome, "创建备份配置结果")
}

/// 更新备份配置（部分更新请求 JSON `UpdateBackupConfigRequest`），返回更新后的 `BackupConfig` JSON。
pub async fn update_backup_config_json(
    config_id: String,
    request_json: String,
) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let req: pcs_core::autobackup::UpdateBackupConfigRequest =
        autobackup_parse(&request_json, "更新备份配置请求")?;
    let cfg = core.update_backup_config(&config_id, req).await?;
    autobackup_json(&cfg, "备份配置")
}

/// 启用备份配置，返回更新后的 `BackupConfig` JSON。
pub async fn enable_backup_config_json(config_id: String) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let cfg = core.enable_backup_config(&config_id).await?;
    autobackup_json(&cfg, "备份配置")
}

/// 禁用备份配置，返回更新后的 `BackupConfig` JSON。
pub async fn disable_backup_config_json(config_id: String) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let cfg = core.disable_backup_config(&config_id).await?;
    autobackup_json(&cfg, "备份配置")
}

/// 删除备份配置（仅允许无运行任务等由 Core 校验，错误保留原 message）。
pub async fn delete_backup_config(config_id: String) -> Result<(), BridgeError> {
    let core = require_core().await?;
    core.delete_backup_config(&config_id).await.map_err(Into::into)
}

/// 手动触发备份；成功返回新任务 id。业务失败（配置不存在/已有运行任务/非法参数等）为 BridgeError。
pub async fn trigger_backup(config_id: String) -> Result<TriggerBackupResultDto, BridgeError> {
    let core = require_core().await?;
    let resp = core.trigger_backup(&config_id).await?;
    Ok(TriggerBackupResultDto {
        task_id: resp.task_id,
    })
}

/// 列出某配置的备份任务（JSON：`{tasks,total,page,page_size}`；`page`/`page_size` 缺省 1/20）。
pub async fn list_backup_tasks_json(
    config_id: String,
    page: Option<u32>,
    page_size: Option<u32>,
) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let query = pcs_core::autobackup::BackupTasksQuery {
        page: page.map(|v| v as usize),
        page_size: page_size.map(|v| v as usize),
    };
    let resp = core.list_backup_tasks(&config_id, query).await?;
    autobackup_json(&resp, "备份任务列表")
}

/// 获取单个备份任务 JSON（Core 已裁剪内部追踪字段）。
pub async fn get_backup_task_json(task_id: String) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let task = core.get_backup_task(&task_id).await?;
    autobackup_json(&task, "备份任务")
}

/// 取消备份任务。
pub async fn cancel_backup_task(task_id: String) -> Result<(), BridgeError> {
    let core = require_core().await?;
    core.cancel_backup_task(&task_id).await.map_err(Into::into)
}

/// 暂停备份任务。
pub async fn pause_backup_task(task_id: String) -> Result<(), BridgeError> {
    let core = require_core().await?;
    core.pause_backup_task(&task_id).await.map_err(Into::into)
}

/// 恢复备份任务。
pub async fn resume_backup_task(task_id: String) -> Result<(), BridgeError> {
    let core = require_core().await?;
    core.resume_backup_task(&task_id).await.map_err(Into::into)
}

/// 删除备份任务记录。
pub async fn delete_backup_task(task_id: String) -> Result<(), BridgeError> {
    let core = require_core().await?;
    core.delete_backup_task(&task_id).await.map_err(Into::into)
}

/// 备份管理器状态摘要（配置数、活跃任务数、监听状态等）。
pub async fn get_backup_manager_status() -> Result<BackupManagerStatusDto, BridgeError> {
    let core = require_core().await?;
    let s = core.get_manager_status().await?;
    Ok(BackupManagerStatusDto {
        config_count: s.config_count as u32,
        active_task_count: s.active_task_count as u32,
        watcher_running: s.watcher_running,
        watched_path_count: s.watched_path_count as u32,
        poll_schedule_count: s.poll_schedule_count as u32,
        encryption_enabled: s.encryption_enabled,
    })
}

/// 备份加密状态（不含密钥明文）。
pub async fn get_backup_encryption_status() -> Result<BackupEncryptionStatusDto, BridgeError> {
    let core = require_core().await?;
    let s = core.get_encryption_status().await?;
    Ok(BackupEncryptionStatusDto {
        enabled: s.enabled,
        has_key: s.has_key,
        algorithm: s.algorithm,
        key_created_at: s.key_created_at,
    })
}

/// 自动备份密钥明文（生成/导出返回）。Debug 输出永久脱敏，避免日志/异常转储泄露。
#[derive(Clone)]
pub struct BackupKeyMaterialDto {
    pub key: String,
}

impl std::fmt::Debug for BackupKeyMaterialDto {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("BackupKeyMaterialDto")
            .field("key", &"[REDACTED]")
            .finish()
    }
}

/// 生成并配置新的自动备份加密主密钥；`algorithm` 可传 `"ChaCha20-Poly1305"` 或其它（Core 缺省/回退
/// AES-256-GCM）。若已有当前密钥，Core 会把旧密钥转入历史（仅用于解密旧文件）。返回值含明文密钥（高敏）：
/// 仅在内存交付 UI 展示/复制，不写日志/偏好。只读模式/无活跃账号等错误经 `guardFfi` 保留。
pub async fn generate_backup_encryption_key(
    algorithm: Option<String>,
) -> Result<BackupKeyMaterialDto, BridgeError> {
    let core = require_core().await?;
    let resp = core
        .generate_encryption_key(pcs_core::autobackup::GenerateKeyRequest { algorithm })
        .await?;
    Ok(BackupKeyMaterialDto { key: resp.key })
}

/// 导入（替换为）指定 base64 主密钥并设为当前；旧当前密钥按 Core 逻辑转入历史。
/// 空/空白密钥在桥接层直接拒绝（invalid_argument），不调用 Core；密钥格式/算法错误保留 Core message。
/// 注意：Base64 密钥内容不得写入日志/错误详情。
pub async fn import_backup_encryption_key(
    key: String,
    algorithm: Option<String>,
) -> Result<(), BridgeError> {
    if key.trim().is_empty() {
        return Err(BridgeError {
            code: "invalid_argument".to_string(),
            message: "请输入要导入的加密密钥".to_string(),
            retryable: false,
            details: None,
        });
    }
    let core = require_core().await?;
    core.import_encryption_key(pcs_core::autobackup::ImportKeyRequest {
        key: key.trim().to_string(),
        algorithm,
    })
    .await
    .map_err(Into::into)
}

/// 导出当前自动备份加密主密钥（明文，高敏）。未配置密钥时 Core 返回 invalid_argument
/// （如「加密密钥未配置」）；返回对象 Debug 脱敏，不得写入日志/偏好/错误详情。
pub async fn export_backup_encryption_key() -> Result<BackupKeyMaterialDto, BridgeError> {
    let core = require_core().await?;
    let resp = core.export_encryption_key().await?;
    Ok(BackupKeyMaterialDto { key: resp.key })
}

/// 删除（废弃）当前自动备份加密密钥：Core 停用加密、把当前密钥移入历史用于解密旧文件；
/// 不删除历史密钥（完全清除用 `force_delete_backup_encryption_key`）。
pub async fn delete_backup_encryption_key() -> Result<(), BridgeError> {
    let core = require_core().await?;
    core.delete_encryption_key().await.map_err(Into::into)
}

/// 强制删除所有自动备份加密密钥（包括历史）——**不可逆**，旧加密文件将无法解密；
/// UI 必须强确认；Core 只读/管理器错误原样返回。
pub async fn force_delete_backup_encryption_key() -> Result<(), BridgeError> {
    let core = require_core().await?;
    core.force_delete_encryption_key()
        .await
        .map_err(Into::into)
}

/// 自动备份历史记录统计（上传/下载记录与加密快照总数）。
#[derive(Debug, Clone)]
pub struct BackupRecordStatsDto {
    pub upload_count: u32,
    pub download_count: u32,
    pub snapshot_count: u32,
}

/// 清理过期自动备份记录的结果（删除条数）。
#[derive(Debug, Clone)]
pub struct BackupCleanupResultDto {
    pub upload_deleted: u32,
    pub download_deleted: u32,
    pub snapshot_deleted: u32,
}

/// 获取自动备份记录统计（管理器未初始化/无活跃账号时返回 Core 错误）。
pub async fn get_backup_record_stats() -> Result<BackupRecordStatsDto, BridgeError> {
    let core = require_core().await?;
    let stats = core.get_record_stats().await?;
    Ok(BackupRecordStatsDto {
        upload_count: stats.upload_count as u32,
        download_count: stats.download_count as u32,
        snapshot_count: stats.snapshot_count as u32,
    })
}

/// 清理早于 `days` 天的自动备份上传/下载记录，以及已完成的加密快照映射；未完成快照保留。
/// `days` 缺省时 Core 默认 30；桥接层拒绝 `Some(0)`（会删除当前之前的所有已完成记录/快照，属误触风险）。
/// 只清理记录数据库，不删除本地文件、云盘文件、备份配置或任务。只读/管理器错误原样返回。
pub async fn cleanup_backup_records(
    days: Option<u32>,
) -> Result<BackupCleanupResultDto, BridgeError> {
    if days == Some(0) {
        return Err(BridgeError {
            code: "invalid_argument".to_string(),
            message: "清理天数必须至少为 1 天".to_string(),
            retryable: false,
            details: None,
        });
    }
    let core = require_core().await?;
    let result = core
        .cleanup_records(pcs_core::autobackup::CleanupRecordsRequest { days })
        .await?;
    Ok(BackupCleanupResultDto {
        upload_deleted: result.upload_deleted as u32,
        download_deleted: result.download_deleted as u32,
        snapshot_deleted: result.snapshot_deleted as u32,
    })
}

/// 本机文件管理器打开文件夹的能力（宿主桌面能力；Android/无图形环境为 false 并带原因）。
#[derive(Debug, Clone)]
pub struct OpenFolderCapabilityDto {
    pub supported: bool,
    pub reason: Option<String>,
}

/// 查询宿主是否支持唤起系统文件管理器（与 HTTP 来源校验无关，供 FFI/桌面端直调）。
pub fn get_open_folder_capability() -> OpenFolderCapabilityDto {
    let capability = pcs_core::system::host_open_folder_capability();
    OpenFolderCapabilityDto {
        supported: capability.supported,
        reason: capability.reason,
    }
}

/// 在系统文件管理器中打开本地目录，或选中指定文件（Core `open_local_folder` 宿主直调语义）。
/// 仅接受本地已存在路径：空路径/不存在/不支持的桌面环境/启动失败分别映射为
/// `invalid_argument`/`not_found`/`forbidden`/`internal`，消息保留 Core 原文；不经过网络/HTTP。
pub async fn open_local_folder(path: String) -> Result<(), BridgeError> {
    match pcs_core::system::open_local_folder(pcs_core::system::OpenFolderRequest { path }).await {
        Ok(()) => Ok(()),
        Err(err) => {
            let code = match err.code {
                400 => "invalid_argument",
                403 => "forbidden",
                404 => "not_found",
                _ => "internal",
            };
            Err(BridgeError {
                code: code.to_string(),
                message: err.message,
                retryable: false,
                details: Some(format!("status_code={}", err.code)),
            })
        }
    }
}

// ============================================================================
// 分享同步域（Core: backend/src/core/share_sync.rs）——复杂 DTO 走 JSON 透传
// ============================================================================

fn share_sync_collect<T: serde::Serialize>(value: &T, what: &str) -> Result<String, BridgeError> {
    autobackup_json(value, what)
}

/// 列出分享同步订阅（JSON 数组；`uid` 缺省跨账号聚合）。元素为 `ShareSubscription`：
/// id/owner_uid/name/share_url/password?/include_paths/exclude_patterns/exclude_regex_patterns/
/// include_patterns/include_regex_patterns/exclude_paths/targets/conflict_strategy/delete_missing/
/// poll_config/enabled/max_concurrent_transfers?/link_invalid/link_invalid_reason?/created_at/updated_at 等。
pub async fn list_share_sync_subscriptions_json(
    uid: Option<u64>,
) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let subs = core
        .list_subscriptions(pcs_core::share_sync::ListQuery { uid })
        .await?;
    share_sync_collect(&subs, "分享同步订阅列表")
}

/// 获取单个分享同步订阅 JSON；不存在返回 `not_found`。
pub async fn get_share_sync_subscription_json(id: String) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let sub = core.get_subscription(&id).await?;
    share_sync_collect(&sub, "分享同步订阅")
}

/// 创建分享同步订阅：请求为 `CreateShareSubscriptionRequest` JSON
/// （name/share_url 必填；password?/include_paths/exclude_patterns/targets/conflict_strategy?/
/// delete_missing?/poll_config?/uid? 等按 Core 默认与校验）；返回 `ShareSubscription` JSON。
pub async fn create_share_sync_subscription_json(
    request_json: String,
) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let req: pcs_core::share_sync::CreateShareSubscriptionRequest =
        autobackup_parse(&request_json, "创建分享同步订阅请求")?;
    let sub = core.create_subscription(req).await?;
    share_sync_collect(&sub, "分享同步订阅")
}

/// 更新分享同步订阅（部分更新 JSON `UpdateShareSubscriptionRequest`）；返回更新后的 `ShareSubscription` JSON。
pub async fn update_share_sync_subscription_json(
    id: String,
    request_json: String,
) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let req: pcs_core::share_sync::UpdateShareSubscriptionRequest =
        autobackup_parse(&request_json, "更新分享同步订阅请求")?;
    let sub = core.update_subscription(&id, req).await?;
    share_sync_collect(&sub, "分享同步订阅")
}

/// 删除分享同步订阅：返回 `{ "deleted": "<id>" }` JSON。
pub async fn delete_share_sync_subscription_json(id: String) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let resp = core.delete_subscription(&id).await?;
    share_sync_collect(&resp, "删除分享同步订阅结果")
}

/// 启用/禁用分享同步订阅；返回启用后的状态。配置不存在等错误为 BridgeError。
pub async fn set_share_sync_subscription_enabled(
    id: String,
    enabled: bool,
) -> Result<bool, BridgeError> {
    let core = require_core().await?;
    let resp = if enabled {
        core.enable_subscription(&id).await?
    } else {
        core.disable_subscription(&id).await?
    };
    Ok(resp.enabled)
}

/// 恢复因分享链接失效/连续失败而暂停的订阅；返回 `{subscription_id,resumed}` JSON。
pub async fn resume_share_sync_subscription_json(id: String) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let resp = core.resume_subscription(&id).await?;
    share_sync_collect(&resp, "恢复分享同步订阅结果")
}

/// 手动触发一次分享同步扫描；返回 `{subscription_id,triggered,run_id?,resumed_existing,pending_resume}` JSON。
pub async fn trigger_share_sync_subscription_json(id: String) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let resp = core.trigger_subscription(&id).await?;
    share_sync_collect(&resp, "触发分享同步结果")
}

/// 取消订阅当前扫描；`run_id` 可选（缺省取消当前运行）。返回 `{subscription_id,run_id,cancelled}` JSON。
pub async fn cancel_share_sync_scan_json(
    id: String,
    run_id: Option<String>,
) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let resp = core
        .cancel_subscription_scan(&id, pcs_core::share_sync::CancelScanRequest { run_id })
        .await?;
    share_sync_collect(&resp, "取消分享同步扫描结果")
}

/// 列出某订阅的运行历史（JSON 数组 `RunRecord`；`page`/`page_size` 缺省 1/20 按 Core）。
pub async fn list_share_sync_runs_json(
    id: String,
    page: Option<u32>,
    page_size: Option<u32>,
) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let q = pcs_core::share_sync::RunsQuery {
        page: page.map(|v| v as usize),
        page_size: page_size.map(|v| v as usize),
    };
    let runs = core.list_runs(&id, q).await?;
    share_sync_collect(&runs, "分享同步运行历史")
}

fn run_items_query(
    page: Option<u32>,
    page_size: Option<u32>,
    status: Option<String>,
    action: Option<String>,
    q: Option<String>,
) -> pcs_core::share_sync::RunItemsQuery {
    pcs_core::share_sync::RunItemsQuery {
        page: page.map(|v| v as usize),
        page_size: page_size.map(|v| v as usize),
        status,
        action,
        q,
    }
}

/// 获取运行详情（`RunDetailDto` JSON：`{run,items,item_total_count,item_page,item_page_size,item_facets}`）。
pub async fn get_share_sync_run_json(
    id: String,
    page: Option<u32>,
    page_size: Option<u32>,
    status: Option<String>,
    action: Option<String>,
    q: Option<String>,
) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let detail = core
        .get_run(&id, run_items_query(page, page_size, status, action, q))
        .await?;
    share_sync_collect(&detail, "分享同步运行详情")
}

/// 列出运行条目（`RunItemsPageDto` JSON：`{items,total,page,page_size,facets}`）；
/// `status`/`action`/`q` 可选筛选（只读预览，不触发网络）。
pub async fn list_share_sync_run_items_json(
    id: String,
    page: Option<u32>,
    page_size: Option<u32>,
    status: Option<String>,
    action: Option<String>,
    q: Option<String>,
) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let items = core
        .list_run_items(&id, run_items_query(page, page_size, status, action, q))
        .await?;
    share_sync_collect(&items, "分享同步运行条目")
}

/// 列出订阅活动子任务（JSON 数组 `ShareSyncSubtask`）。
pub async fn list_share_sync_subtasks_json(id: String) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let items = core.list_subtasks(&id).await?;
    share_sync_collect(&items, "分享同步子任务")
}

/// 获取订阅最近一次快照 JSON（`ShareSnapshot`）。
pub async fn latest_share_sync_snapshot_json(id: String) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let snap = core.latest_snapshot(&id).await?;
    share_sync_collect(&snap, "分享同步快照")
}

/// 预览分享目录树（只读网络操作，需登录/活跃账号；`depth` 由调用方控制，建议 1–3）；
/// 返回 `PreviewTreeResponse` JSON（`{root,short_key,shareid,...}`）。
pub async fn preview_share_sync_tree_json(
    share_url: String,
    password: Option<String>,
    owner_uid: Option<u64>,
    depth: u32,
) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let resp = core
        .preview_tree(pcs_core::share_sync::PreviewTreeRequest {
            share_url,
            password,
            owner_uid,
            depth,
        })
        .await?;
    share_sync_collect(&resp, "分享目录树预览")
}

/// 本地预览 cron 表达式（不触发网络）；`count` 缺省按 Core 默认，返回 `CronPreviewResponse` JSON
/// （`{valid,description?,error?,next_runs,utc_offset_minutes}`）。
pub async fn preview_share_sync_cron_json(
    expr: String,
    count: Option<u32>,
) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let resp = core.preview_cron(pcs_core::share_sync::CronPreviewRequest {
        expr,
        count: count.map(|v| v as usize),
    })?;
    share_sync_collect(&resp, "cron 预览")
}

/// 排除规则能力/限制（JSON `ExcludeRuleCapabilities`）。
pub async fn get_share_sync_exclude_rule_capabilities_json() -> Result<String, BridgeError> {
    let core = require_core().await?;
    let caps = core.exclude_rule_capabilities()?;
    share_sync_collect(&caps, "排除规则能力")
}

/// 校验/试匹配排除规则：请求为 `ValidateExcludeRulesRequest` JSON
/// （`{exclude_patterns,exclude_regex_patterns,test_path?}`）；返回 `ValidateExcludeRulesResponse` JSON。
pub async fn validate_share_sync_exclude_rules_json(
    request_json: String,
) -> Result<String, BridgeError> {
    let core = require_core().await?;
    let req: pcs_core::share_sync::ValidateExcludeRulesRequest =
        autobackup_parse(&request_json, "排除规则校验请求")?;
    let resp = core.validate_exclude_rules(req)?;
    share_sync_collect(&resp, "排除规则校验结果")
}

/// 列出网盘目录。
pub async fn list_files(
    dir: String,
    page: Option<u32>,
    page_size: Option<u32>,
    order: Option<String>,
    desc: Option<bool>,
    uid: Option<u64>,
) -> Result<FileListDto, BridgeError> {
    let core = require_core().await?;
    let req = pcs_core::files::FileListRequest {
        dir,
        page: page.unwrap_or(1),
        page_size: page_size.unwrap_or(50),
        order: order.unwrap_or_else(|| "name".to_string()),
        desc: desc.unwrap_or(false),
        uid,
    };
    let resp = core.get_file_list(req).await?;
    Ok(FileListDto {
        items: resp.list.into_iter().map(FileItemDto::from).collect(),
        dir: resp.dir,
        page: resp.page,
        total: resp.total as u32,
        has_more: resp.has_more,
    })
}

/// 关键词搜索（只走当前活跃账号）。
pub async fn search_files(
    key: String,
    page: Option<u32>,
    num: Option<u32>,
    recursion: Option<i32>,
) -> Result<FileSearchDto, BridgeError> {
    let core = require_core().await?;
    let req = pcs_core::files::SearchFilesRequest {
        key,
        page: page.unwrap_or(1),
        num: num.unwrap_or(100),
        recursion: recursion.unwrap_or(1),
    };
    let resp = core.search_files(req).await?;
    Ok(FileSearchDto {
        items: resp.list.into_iter().map(FileItemDto::from).collect(),
        has_more: resp.has_more,
    })
}

/// 新建文件夹（`path` 必须以 `/` 开头）。
pub async fn create_folder(
    path: String,
    uid: Option<u64>,
) -> Result<CreateFolderResultDto, BridgeError> {
    let core = require_core().await?;
    let resp = core
        .create_folder(pcs_core::files::CreateFolderRequest { path, uid })
        .await?;
    Ok(CreateFolderResultDto {
        fs_id: resp.fs_id,
        path: resp.path,
        is_dir: resp.isdir == 1,
    })
}

/// 删除文件 / 文件夹。
pub async fn delete_files(paths: Vec<String>) -> Result<DeleteFilesResultDto, BridgeError> {
    let core = require_core().await?;
    let resp = core
        .delete_files(pcs_core::files::DeleteFilesRequest { paths })
        .await?;
    Ok(DeleteFilesResultDto {
        deleted_count: resp.deleted_count as u32,
        failed_paths: resp.failed_paths,
    })
}

/// 重命名单个文件 / 文件夹。
pub async fn rename_file(
    path: String,
    newname: String,
    id: u64,
) -> Result<FileOperationResultDto, BridgeError> {
    let core = require_core().await?;
    let req = pcs_core::files::RenameFileRequest {
        item: baidu_netdisk_rust::netdisk::RenameItem {
            path,
            newname,
            id,
        },
    };
    let resp = core.rename_file(req).await?;
    Ok(resp.into())
}

/// 复制文件 / 文件夹。
pub async fn copy_files(
    items: Vec<FileOperationItemInput>,
    ondup: Option<String>,
) -> Result<FileOperationResultDto, BridgeError> {
    let core = require_core().await?;
    let req = pcs_core::files::FileOperationRequest {
        items: items.into_iter().map(Into::into).collect(),
        ondup: parse_ondup(ondup.as_deref())?,
    };
    let resp = core.copy_files(req).await?;
    Ok(resp.into())
}

/// 移动文件 / 文件夹。
pub async fn move_files(
    items: Vec<FileOperationItemInput>,
    ondup: Option<String>,
) -> Result<FileOperationResultDto, BridgeError> {
    let core = require_core().await?;
    let req = pcs_core::files::FileOperationRequest {
        items: items.into_iter().map(Into::into).collect(),
        ondup: parse_ondup(ondup.as_deref())?,
    };
    let resp = core.move_files(req).await?;
    Ok(resp.into())
}

/// copy / move 的单项输入（`path` 源绝对路径，`dest` 目标父目录，`newname` 目标名）。
#[derive(Debug, Clone)]
pub struct FileOperationItemInput {
    pub path: String,
    pub dest: String,
    pub newname: String,
}

impl From<FileOperationItemInput> for baidu_netdisk_rust::netdisk::FileOperationItem {
    fn from(i: FileOperationItemInput) -> Self {
        Self {
            path: i.path,
            dest: i.dest,
            newname: i.newname,
        }
    }
}

fn parse_ondup(raw: Option<&str>) -> Result<Option<baidu_netdisk_rust::netdisk::OnDup>, BridgeError> {
    use baidu_netdisk_rust::netdisk::OnDup;
    match raw {
        None => Ok(None),
        Some("fail") => Ok(Some(OnDup::Fail)),
        Some("newcopy") => Ok(Some(OnDup::Newcopy)),
        Some("overwrite") => Ok(Some(OnDup::Overwrite)),
        Some(other) => Err(BridgeError {
            code: "invalid_argument".to_string(),
            message: format!("不支持的冲突策略: {other}"),
            retryable: false,
            details: None,
        }),
    }
}

// ============================================================================
// 事件流
// ============================================================================

/// 订阅 Core 事件流（长生命周期流）。
///
/// 取消语义：Dart 侧 `cancel()` 后，Rust 只会在下一次 `sink.add` 时才感知到流已关闭；
/// 如果一直等 `rx.recv().await`，在没有事件时取消会永久挂起。因此这里用 2 秒心跳
/// 驱动 `sink.add` 探活——心跳事件为 `category=core, event_type=heartbeat`，UI 应忽略。
/// 取消最迟在下一个心跳被感知（≤ ~2 秒），随后循环退出、future 完成。
#[frb]
pub async fn subscribe_core_events(sink: StreamSink<CoreEventDto>) -> Result<(), BridgeError> {
    let core = require_core().await?;
    let mut rx = core.subscribe_events();
    let mut ticker = tokio::time::interval(std::time::Duration::from_secs(2));
    ticker.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
    loop {
        tokio::select! {
            received = rx.recv() => match received {
            Ok(envelope) => {
                let event = &envelope.event;
                let payload = serde_json::to_string(event).unwrap_or_else(|e| {
                    serde_json::json!({ "serialize_error": e.to_string() }).to_string()
                });
                let dto = CoreEventDto {
                    seq: envelope.seq,
                    category: event.category().to_string(),
                    event_type: event.event_type().to_string(),
                    task_id: event.task_id_string(),
                    is_active: event.is_active(),
                    payload_json: payload,
                };
                if sink.add(dto).is_err() {
                    break;
                }
            },
            Err(tokio::sync::broadcast::error::RecvError::Lagged(skipped)) => {
                let dto = CoreEventDto {
                    seq: 0,
                    category: "core".to_string(),
                    event_type: "lagged".to_string(),
                    task_id: String::new(),
                    is_active: false,
                    payload_json: serde_json::json!({ "skipped": skipped }).to_string(),
                };
                if sink.add(dto).is_err() {
                    break;
                }
            }
            Err(tokio::sync::broadcast::error::RecvError::Closed) => break,
            },
            _ = ticker.tick() => {
                // 心跳：仅用于让 Rust 侧感知 Dart 取消；Dart 侧应忽略。
                let dto = CoreEventDto {
                    seq: core.latest_event_seq(),
                    category: "core".to_string(),
                    event_type: "heartbeat".to_string(),
                    task_id: String::new(),
                    is_active: false,
                    payload_json: "{}".to_string(),
                };
                if sink.add(dto).is_err() {
                    break;
                }
            }
        }
    }
    Ok(())
}
