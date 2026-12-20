//! 上传任务域 Core 用例（阶段 1 · 切片 6）。
//!
//! 由 `server/handlers/upload.rs` 的业务编排迁入；handler 只保留 Axum 提取与旧响应映射。
//! 约定：
//! - DTO 可 Serialize/Deserialize，字段名与现有 HTTP 线缆兼容；
//! - 统一返回 `CoreResult<T>`；
//! - 在本文件内用 `impl Core { ... }` 暴露用例方法（内部通过 `self.state()` 访问引擎）。
//!
//! 迁移清单（与 handlers/upload.rs 对应）：create_upload / create_folder_upload /
//! create_batch_upload / get_all_uploads / get_upload / pause_upload / resume_upload /
//! delete_upload / clear_completed_uploads / clear_failed_uploads / get_scan_status /
//! cancel_scan / batch_pause_uploads / batch_resume_uploads / batch_delete_uploads。
//!
//! 错误类别与旧 HTTP 的对应关系（由 HTTP 适配器映射）：
//! - `NotAuthenticated` → 401：create_upload / create_batch_upload / clear / 批量控制
//!   未提供显式 uid 且无活跃账号（旧 `ApiError::Unauthorized` 或裸 401）。
//! - `AccountUnavailable` → 400：显式 uid 无对应上传 manager；文件夹扫描显式 uid
//!   不在 `account_manager` 中；文件夹扫描无活跃账号（旧均为 `ApiError::BadRequest`，
//!   文案分别为“账号 uid={} 不存在”“账号 uid={} 不存在或已被删除”
//!   “无活跃账号，无法启动文件夹扫描”）。
//! - `InvalidArgument` → 400：上传源文件/目录路径校验失败（`PathGuard` 规范化错误或
//!   路径不存在/类型不符）。
//! - `NotFound` → 404：单任务查询/暂停/恢复/删除时任务不存在；扫描状态/取消失败。
//! - `Conflict` → 409：任务仅存于历史库（不在内存）或当前状态不支持暂停/恢复。
//! - `Internal` → 500：创建/批量创建/启动扫描失败、扫描管理器未初始化、clear 与批量
//!   控制找不到显式 uid 的 manager（历史不对称语义：这些接口不做 uid 存在性校验）、
//!   删除任务失败。
//!
//! 说明：只读模式目前仍由 HTTP 只读中间件在路由入口拦截；本模块不改变该既有语义。

use crate::auth::Uid;
use crate::core::{Core, CoreError, CoreErrorCode, CoreResult};
use crate::filesystem::{FilesystemConfig, PathGuard};
use crate::server::AppState;
use crate::uploader::{
    ScanOptions, ScanTaskInfo, ScanTaskStatus, UploadConflictStrategy, UploadTask,
};
use serde::{Deserialize, Serialize};
use std::path::PathBuf;
use tracing::{error, info};

// ============================================================================
// DTO
// ============================================================================

/// 创建单文件上传任务请求（`POST /api/v1/uploads`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CreateUploadRequest {
    /// 本地文件路径
    pub local_path: String,
    /// 网盘目标路径
    pub remote_path: String,
    /// 是否启用加密（可选，默认 false）
    #[serde(default)]
    pub encrypt: bool,
    /// 冲突策略（可选，未指定则使用配置中的默认上传策略）
    #[serde(default)]
    pub conflict_strategy: Option<UploadConflictStrategy>,
    /// 是否跳过秒传（可选，对应 BaiduPCS-Go `upload --norapid`）
    ///
    /// 未指定（null/缺省）= 跟随全局设置 `upload.skip_rapid_upload`。
    #[serde(default)]
    pub skip_rapid_upload: Option<bool>,
    /// 显式指定 owner_uid
    ///
    /// **字段名兼容**：同时接受 `uid` 和 `owner_uid` 两个字段名。前端 `upload.ts` 传 `owner_uid`。
    #[serde(default, alias = "owner_uid")]
    pub uid: Option<u64>,
}

/// 创建文件夹上传任务请求（`POST /api/v1/uploads/folder`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CreateFolderUploadRequest {
    /// 本地文件夹路径
    pub local_folder: String,
    /// 网盘目标文件夹路径
    pub remote_folder: String,
    /// 扫描选项（可选）
    #[serde(default)]
    pub scan_options: Option<FolderScanOptions>,
    /// 是否启用加密（可选，默认 false）
    #[serde(default)]
    pub encrypt: bool,
    /// 冲突策略（可选，未指定则使用配置中的默认上传策略）
    #[serde(default)]
    pub conflict_strategy: Option<UploadConflictStrategy>,
    /// 是否跳过秒传（可选，对应 BaiduPCS-Go `upload --norapid`）
    ///
    /// 未指定（null/缺省）= 跟随全局设置 `upload.skip_rapid_upload`。
    #[serde(default)]
    pub skip_rapid_upload: Option<bool>,
    /// 显式指定 owner_uid
    ///
    /// **字段名兼容**：同时接受 `uid` 和 `owner_uid` 两个字段名。
    #[serde(default, alias = "owner_uid")]
    pub uid: Option<u64>,
}

fn default_skip_hidden() -> bool {
    true
}

/// 文件夹扫描选项（序列化友好版本）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct FolderScanOptions {
    /// 是否跟随符号链接
    #[serde(default)]
    pub follow_symlinks: bool,
    /// 最大文件大小（字节）
    pub max_file_size: Option<u64>,
    /// 最大文件数量
    pub max_files: Option<usize>,
    /// 跳过隐藏文件
    #[serde(default = "default_skip_hidden")]
    pub skip_hidden: bool,
}

impl From<FolderScanOptions> for ScanOptions {
    fn from(options: FolderScanOptions) -> Self {
        Self {
            follow_symlinks: options.follow_symlinks,
            max_file_size: options.max_file_size,
            max_files: options.max_files,
            skip_hidden: options.skip_hidden,
            allowed_paths: vec![],
        }
    }
}

/// 批量创建上传任务请求（`POST /api/v1/uploads/batch`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CreateBatchUploadRequest {
    /// 文件列表 [(本地路径, 远程路径)]
    pub files: Vec<(String, String)>,
    /// 是否启用加密（可选，默认 false）
    #[serde(default)]
    pub encrypt: bool,
    /// 冲突策略（可选，未指定则使用配置中的默认上传策略）
    #[serde(default)]
    pub conflict_strategy: Option<UploadConflictStrategy>,
    /// 是否跳过秒传（可选，对应 BaiduPCS-Go `upload --norapid`）
    ///
    /// 未指定（null/缺省）= 跟随全局设置 `upload.skip_rapid_upload`。
    #[serde(default)]
    pub skip_rapid_upload: Option<bool>,
    /// 显式指定 owner_uid
    ///
    /// **字段名兼容**：同时接受 `uid` 和 `owner_uid` 两个字段名。
    #[serde(default, alias = "owner_uid")]
    pub uid: Option<u64>,
}

/// 扫描启动响应（`data` 形状：`{ "scan_task_id": "scan_..." }`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ScanStartResponse {
    pub scan_task_id: String,
}

/// 扫描状态响应（`GET /api/v1/uploads/scan/:id`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ScanStatusResponse {
    pub scan_task_id: String,
    pub status: String,
    pub scanned_files: usize,
    pub created_tasks: usize,
    pub skipped_duplicates: usize,
    pub total_size: u64,
    /// 扫描归属账号
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub owner_uid: Option<u64>,
}

/// upload clear 路由的 owner_uid 过滤参数。
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct UploadClearScopeQuery {
    /// 显式指定 owner_uid；缺省时使用当前 active_uid
    #[serde(default, alias = "owner_uid")]
    pub uid: Option<u64>,
}

/// 批量控制请求（`POST /api/v1/uploads/batch/{pause,resume,delete}`）。
///
/// 线缆格式与 `server::handlers::common::BatchOperationRequest` 完全一致。
/// 注意：`delete_files` 仅为线缆兼容保留，上传批量删除旧实现忽略该字段。
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct BatchUploadOperationRequest {
    #[serde(default)]
    pub task_ids: Option<Vec<String>>,
    #[serde(default)]
    pub all: Option<bool>,
    #[serde(default)]
    pub delete_files: Option<bool>,
    /// 批量操作的归属 UID（强制过滤）；同时接受 `uid` 与 `owner_uid` 字段名。
    #[serde(default, alias = "owner_uid")]
    pub uid: Option<u64>,
}

/// 批量控制单项结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BatchUploadOperationItem {
    pub task_id: String,
    pub success: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

/// 批量控制聚合结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BatchUploadOperationResponse {
    pub total: usize,
    pub success_count: usize,
    pub failed_count: usize,
    pub results: Vec<BatchUploadOperationItem>,
}

impl BatchUploadOperationResponse {
    pub fn from_results(results: Vec<BatchUploadOperationItem>) -> Self {
        let total = results.len();
        let success_count = results.iter().filter(|r| r.success).count();
        Self {
            total,
            success_count,
            failed_count: total - success_count,
            results,
        }
    }
}

// ============================================================================
// 内部 helpers
// ============================================================================

/// 解析 owner_uid：显式 uid 优先（不校验存在性），否则回退 active_uid；
/// 两者都缺失返回 `NotAuthenticated`（旧 401）。
async fn resolve_owner_uid(state: &AppState, explicit: Option<u64>) -> CoreResult<Uid> {
    if let Some(raw) = explicit {
        return Ok(Uid::new(raw));
    }
    (*state.active_uid.read().await)
        .ok_or_else(|| CoreError::not_authenticated("无活跃账号"))
}

/// 构造带旧业务文案的账号不可用错误（适配器映射为旧 400 `ApiError::BadRequest`）。
fn account_unavailable_message(message: impl Into<String>) -> CoreError {
    CoreError {
        code: CoreErrorCode::AccountUnavailable,
        message: message.into(),
        retryable: false,
        details: None,
    }
}

/// 显式 uid 无对应上传 manager（创建类接口旧 400）。
fn upload_manager_missing(uid: Uid) -> CoreError {
    account_unavailable_message(format!("账号 uid={} 不存在", uid.raw()))
        .with_details(format!("uid={} 未注册上传管理器", uid.raw()))
}

/// clear / 批量控制接口找不到 manager 时的内部错误（旧 HTTP 500）。
fn upload_manager_unavailable(uid: Uid) -> CoreError {
    CoreError::internal_with_details(
        "上传管理器不可用",
        format!("uid={} 未注册上传管理器", uid.raw()),
    )
}

/// 未指定冲突策略时回退配置默认上传策略（旧逻辑始终得到 `Some(...)`）。
fn effective_conflict_strategy(
    explicit: Option<UploadConflictStrategy>,
    default_strategy: UploadConflictStrategy,
) -> Option<UploadConflictStrategy> {
    Some(explicit.unwrap_or(default_strategy))
}

fn create_path_guard(config: &FilesystemConfig) -> PathGuard {
    PathGuard::new(config.clone())
}

/// 校验本地上传源文件：`PathGuard` 规范化 + 必须是已存在的普通文件（旧 400 文案保留）。
fn validate_upload_file_path(guard: &PathGuard, path: &str) -> CoreResult<PathBuf> {
    let normalized = guard
        .normalize(path)
        .map_err(|e| CoreError::invalid_argument(e.to_string()))?;

    if !normalized.is_file() {
        return Err(CoreError::invalid_argument(format!(
            "上传源文件不存在或不是文件: {}",
            path
        )));
    }

    Ok(normalized)
}

/// 校验本地上传源目录：`PathGuard` 规范化 + 必须是已存在的目录（旧 400 文案保留）。
fn validate_upload_directory_path(guard: &PathGuard, path: &str) -> CoreResult<PathBuf> {
    let normalized = guard
        .normalize(path)
        .map_err(|e| CoreError::invalid_argument(e.to_string()))?;

    if !normalized.is_dir() {
        return Err(CoreError::invalid_argument(format!(
            "上传源目录不存在或不是目录: {}",
            path
        )));
    }

    Ok(normalized)
}

/// 按 `?uid=` 过滤条件收集上传任务。
///
/// - `Some(uid)`：仅该账号 manager 内 `owner_uid == uid` 的任务；无 manager 返回空。
/// - `None`：跨账号聚合全部 manager，并按任务 ID 去重（历史库全局共享，会被每个账号的
///   `get_all_tasks` 各捞一遍，避免同一历史任务按账号数 N 倍重复）。
async fn collect_upload_tasks(state: &AppState, filter_uid: Option<Uid>) -> Vec<UploadTask> {
    match filter_uid {
        Some(uid) => match state.upload_manager_for(uid) {
            Some(um) => um
                .get_all_tasks()
                .await
                .into_iter()
                .filter(|t| t.owner_uid == uid)
                .collect(),
            None => Vec::new(),
        },
        None => {
            let mut all = Vec::new();
            let mut seen = std::collections::HashSet::new();
            for (_uid, um) in state.list_upload_managers() {
                for t in um.get_all_tasks().await {
                    if seen.insert(t.id.clone()) {
                        all.push(t);
                    }
                }
            }
            all
        }
    }
}

fn scan_status_str(status: ScanTaskStatus) -> &'static str {
    match status {
        ScanTaskStatus::Scanning => "scanning",
        ScanTaskStatus::Completed => "completed",
        ScanTaskStatus::Failed => "failed",
        ScanTaskStatus::Cancelled => "cancelled",
    }
}

/// 把扫描内存信息映射为旧 `GET /uploads/scan/:id` 响应 DTO。
fn scan_status_response(info: &ScanTaskInfo) -> ScanStatusResponse {
    ScanStatusResponse {
        scan_task_id: info.scan_task_id.clone(),
        status: scan_status_str(info.status).to_string(),
        scanned_files: info.scanned_files,
        created_tasks: info.created_tasks,
        skipped_duplicates: info.skipped_duplicates,
        total_size: info.total_size,
        owner_uid: info.owner_uid.map(|u| u.raw()),
    }
}

/// 合并批量操作底层结果与 owner 校验被拒项（被拒项统一 `success=false`）。
fn merge_batch_results(
    raw: Vec<(String, bool, Option<String>)>,
    denied: Vec<(String, String)>,
) -> BatchUploadOperationResponse {
    let mut results: Vec<BatchUploadOperationItem> = raw
        .into_iter()
        .map(|(id, ok, err)| BatchUploadOperationItem {
            task_id: id,
            success: ok,
            error: err,
        })
        .collect();
    results.extend(
        denied
            .into_iter()
            .map(|(id, reason)| BatchUploadOperationItem {
                task_id: id,
                success: false,
                error: Some(reason),
            }),
    );
    BatchUploadOperationResponse::from_results(results)
}

// ============================================================================
// 用例：创建
// ============================================================================

/// 创建单文件上传任务（`POST /api/v1/uploads`）。
///
/// 多账号路由：
/// - `req.uid`（或 `owner_uid` 别名）= Some(uid) → 路由到对应账号 manager，
///   task / `.meta` / Created event 在创建瞬间使用该 uid；无此账号返回
///   `AccountUnavailable`（旧 400）。
/// - `req.uid = None` → 回退到当前活跃账号；无活跃账号返回 `NotAuthenticated`（旧 401）。
///
/// 未指定冲突策略时读取 `conflict_strategy.default_upload_strategy`；创建成功后自动
/// `start_task`，启动失败只记日志（保持旧语义：仍返回成功）。
pub async fn create_upload(state: &AppState, req: CreateUploadRequest) -> CoreResult<String> {
    // effective_uid = req.uid OR active
    let effective_uid = resolve_owner_uid(state, req.uid).await?;
    let upload_manager = state
        .upload_manager_for(effective_uid)
        .ok_or_else(|| upload_manager_missing(effective_uid))?;

    let config = state.config.read().await;
    let guard = create_path_guard(&config.filesystem);
    let conflict_strategy = effective_conflict_strategy(
        req.conflict_strategy,
        config.conflict_strategy.default_upload_strategy,
    );
    let local_path = validate_upload_file_path(&guard, &req.local_path)?;
    drop(config);

    // 普通文件上传 is_folder_upload = false；用 create_task_with_owner 在创建瞬间写入
    // effective_uid，task / .meta / Created event 三处一致。
    match upload_manager
        .create_task_with_owner(
            local_path,
            req.remote_path,
            req.encrypt,
            false,
            conflict_strategy,
            req.skip_rapid_upload,
            effective_uid,
        )
        .await
    {
        Ok(task_id) => {
            info!(
                "创建上传任务成功: {} (encrypt={}, effective_uid={})",
                task_id,
                req.encrypt,
                effective_uid.raw()
            );

            // 自动开始上传；启动失败只记日志（旧行为）
            if let Err(e) = upload_manager.start_task(&task_id).await {
                error!("启动上传任务失败: {:?}", e);
            }

            Ok(task_id)
        }
        Err(e) => {
            error!("创建上传任务失败: {:?}", e);
            Err(CoreError::internal_with_details(
                "创建上传任务失败",
                e.to_string(),
            ))
        }
    }
}

/// 创建文件夹上传任务（`POST /api/v1/uploads/folder`，异步扫描模式）。
///
/// 多账号语义：`ScanManager` 实例本身是共享单例，但每次扫描的归属（事件 owner_uid、
/// 上传子任务 owner_uid、checkpoint owner_uid）都按 `effective_uid = req.uid.or(active)`
/// 解析并显式传给 `start_scan_with_owner`：
/// - 切换到 B 账号后发起扫描，所有衍生资源都落到 B 账号；
/// - 显式 `req.uid` 只要求账号存在于 `account_manager`（不要求等于 active）；
/// - 显式 uid 不存在 → `AccountUnavailable`（旧 400 “账号 uid={} 不存在或已被删除”）；
/// - `req.uid = None` 且无 active → `AccountUnavailable`（旧 400
///   “无活跃账号，无法启动文件夹扫描”，历史行为不同于其它创建路由的 401）。
///
/// 路径/扫描选项：`PathGuard` 校验本地目录；`scan_options` 缺省时用
/// `upload.skip_hidden_files` 构造默认扫描选项；当开启符号链接白名单强制校验时，把
/// 配置 `filesystem.allowed_paths` 中可 canonicalize 的路径注入 `ScanOptions.allowed_paths`。
pub async fn create_folder_upload(
    state: &AppState,
    req: CreateFolderUploadRequest,
) -> CoreResult<ScanStartResponse> {
    // 解析 effective_uid（不再要求 == active）
    let effective_uid = match req.uid {
        Some(raw) => {
            let uid = Uid::new(raw);
            // 校验显式 uid 是已知账号
            let mgr = state.account_manager.lock().await;
            if mgr.get_user(uid).is_none() {
                return Err(account_unavailable_message(format!(
                    "账号 uid={} 不存在或已被删除",
                    uid.raw()
                ))
                .with_details(format!("uid={} 不存在于账号管理器", uid.raw())));
            }
            drop(mgr);
            uid
        }
        None => match *state.active_uid.read().await {
            Some(uid) => uid,
            None => {
                return Err(account_unavailable_message(
                    "无活跃账号，无法启动文件夹扫描",
                ))
            }
        },
    };

    // 获取扫描管理器
    let scan_manager = state
        .scan_manager
        .read()
        .await
        .clone()
        .ok_or_else(|| CoreError::internal("扫描管理器未初始化"))?;

    // 获取配置
    let config = state.config.read().await;
    let guard = create_path_guard(&config.filesystem);
    let skip_hidden_files = config.upload.skip_hidden_files;
    let conflict_strategy = effective_conflict_strategy(
        req.conflict_strategy,
        config.conflict_strategy.default_upload_strategy,
    );

    let local_folder = validate_upload_directory_path(&guard, &req.local_folder)?;

    // 当 enforce_allowlist_on_followed_symlinks 开启时，收集规范化后的白名单路径
    let symlink_allowed_paths = if config.filesystem.enforce_allowlist_on_followed_symlinks
        && !config.filesystem.allowed_paths.is_empty()
    {
        config
            .filesystem
            .allowed_paths
            .iter()
            .filter_map(|p| PathBuf::from(p).canonicalize().ok())
            .collect::<Vec<_>>()
    } else {
        vec![]
    };
    drop(config);

    let scan_options = if let Some(opts) = req.scan_options {
        let mut opts: ScanOptions = opts.into();
        opts.allowed_paths = symlink_allowed_paths;
        Some(opts)
    } else {
        Some(ScanOptions {
            skip_hidden: skip_hidden_files,
            allowed_paths: symlink_allowed_paths,
            ..Default::default()
        })
    };

    // 用 _with_owner 入口显式传入 effective_uid，使扫描事件 / 上传子任务 / checkpoint
    // 全部绑定到目标账号
    match scan_manager
        .start_scan_with_owner(
            local_folder,
            req.remote_folder,
            scan_options,
            req.encrypt,
            conflict_strategy,
            req.skip_rapid_upload,
            effective_uid,
        )
        .await
    {
        Ok(scan_task_id) => {
            info!(
                "文件夹扫描任务已启动: {} (encrypt={}, owner_uid={})",
                scan_task_id,
                req.encrypt,
                effective_uid.raw()
            );
            Ok(ScanStartResponse { scan_task_id })
        }
        Err(e) => {
            error!("启动文件夹扫描失败: {:?}", e);
            Err(CoreError::internal_with_details(
                "启动文件夹扫描失败",
                e.to_string(),
            ))
        }
    }
}

/// 批量创建上传任务（`POST /api/v1/uploads/batch`）。
///
/// 多账号路由与 `create_upload` 同语义；逐个校验本地文件路径后调用
/// `create_batch_tasks_with_owner`，创建成功后再逐个自动 `start_task`（启动失败只记日志）。
pub async fn create_batch_upload(
    state: &AppState,
    req: CreateBatchUploadRequest,
) -> CoreResult<Vec<String>> {
    // effective_uid = req.uid OR active
    let effective_uid = resolve_owner_uid(state, req.uid).await?;
    let upload_manager = state
        .upload_manager_for(effective_uid)
        .ok_or_else(|| upload_manager_missing(effective_uid))?;

    let config = state.config.read().await;
    let guard = create_path_guard(&config.filesystem);
    let conflict_strategy = effective_conflict_strategy(
        req.conflict_strategy,
        config.conflict_strategy.default_upload_strategy,
    );

    // 转换为 PathBuf，并补充白名单校验
    let files: Vec<(PathBuf, String)> = req
        .files
        .into_iter()
        .map(|(local, remote)| validate_upload_file_path(&guard, &local).map(|path| (path, remote)))
        .collect::<Result<Vec<_>, _>>()?;
    drop(config);

    // 用 create_batch_tasks_with_owner 在创建瞬间写入 effective_uid，避免事后纠错路径下
    // Created event 短暂带启动账号。
    match upload_manager
        .create_batch_tasks_with_owner(
            files,
            req.encrypt,
            conflict_strategy,
            req.skip_rapid_upload,
            effective_uid,
        )
        .await
    {
        Ok(task_ids) => {
            info!(
                "批量创建上传任务成功: {} 个 (encrypt={}, effective_uid={})",
                task_ids.len(),
                req.encrypt,
                effective_uid.raw()
            );

            // 自动开始所有任务；单个启动失败只记日志（旧行为）
            for task_id in &task_ids {
                if let Err(e) = upload_manager.start_task(task_id).await {
                    error!("启动上传任务失败: {}, 错误: {:?}", task_id, e);
                }
            }

            Ok(task_ids)
        }
        Err(e) => {
            error!("批量创建上传任务失败: {:?}", e);
            Err(CoreError::internal_with_details(
                "批量创建上传任务失败",
                e.to_string(),
            ))
        }
    }
}

// ============================================================================
// 用例：查询
// ============================================================================

/// 获取上传任务列表（`GET /api/v1/uploads?uid=`）。
///
/// - `?uid=` 缺省 → 跨账号聚合（按任务 ID 去重）；
/// - `?uid=X` → 仅该账号（`owner_uid == X`），无 manager 返回空。
pub async fn get_all_uploads(
    state: &AppState,
    filter_uid: Option<u64>,
) -> CoreResult<Vec<UploadTask>> {
    Ok(collect_upload_tasks(state, filter_uid.map(Uid::new)).await)
}

/// 按任务 ID 获取上传任务（跨账号反查归属 manager；任务不存在 → `NotFound`，旧 404）。
pub async fn get_upload(state: &AppState, task_id: &str) -> CoreResult<UploadTask> {
    let (_owner_uid, upload_manager) = state
        .find_upload_manager_for_task(task_id)
        .await
        .ok_or_else(|| CoreError::not_found(format!("上传任务不存在: {task_id}")))?;

    upload_manager
        .get_task(task_id)
        .await
        .ok_or_else(|| CoreError::not_found(format!("上传任务不存在: {task_id}")))
}

// ============================================================================
// 用例：单任务控制
// ============================================================================

/// 暂停上传任务（`POST /api/v1/uploads/:id/pause`）。
///
/// 任务不存在 → `NotFound`（旧 404）；
/// 仅存于历史库/不在内存的终态任务，或 `pause_task` 返回状态冲突 → `Conflict`（旧 409）。
pub async fn pause_upload(state: &AppState, task_id: &str) -> CoreResult<()> {
    let (_owner_uid, upload_manager) = state
        .find_upload_manager_for_task(task_id)
        .await
        .ok_or_else(|| CoreError::not_found(format!("上传任务不存在: {task_id}")))?;

    // 历史/终态任务（仅存于全局历史库、不在内存）不支持暂停：路由命中但内存无此任务
    // → Conflict（旧 409），而非把 `pause_task` 的“任务不存在”误报成 500。
    if !upload_manager.has_task_in_memory(task_id) {
        return Err(CoreError::conflict(format!(
            "上传任务不在内存中，无法暂停: {task_id}"
        )));
    }

    // skip_try_start_waiting = false，正常暂停行为（暂停后尝试启动等待队列中的任务）
    match upload_manager.pause_task(task_id, false).await {
        Ok(()) => {
            info!("暂停上传任务成功: {}", task_id);
            Ok(())
        }
        // `pause_task` 仅在两种情况返回 Err：①任务不存在(race，已被上面的内存守卫挡)
        // ②任务状态不支持暂停(终态/已完成等仍在内存、未 clear)。两者都是状态冲突而非
        // 内部错误，统一返回 Conflict（旧 409）。
        Err(e) => {
            error!("暂停上传任务失败(状态冲突): {:?}", e);
            Err(CoreError::conflict("上传任务当前状态不支持暂停")
                .with_details(format!("task_id={task_id}: {e}")))
        }
    }
}

/// 恢复上传任务（`POST /api/v1/uploads/:id/resume`）。
///
/// 任务不存在 → `NotFound`（旧 404）；
/// 仅存于历史库/不在内存的终态任务，或 `resume_task` 返回状态冲突 → `Conflict`（旧 409）。
pub async fn resume_upload(state: &AppState, task_id: &str) -> CoreResult<()> {
    let (_owner_uid, upload_manager) = state
        .find_upload_manager_for_task(task_id)
        .await
        .ok_or_else(|| CoreError::not_found(format!("上传任务不存在: {task_id}")))?;

    // 历史/终态任务（仅存于全局历史库、不在内存）不支持恢复 → Conflict（旧 409）。
    if !upload_manager.has_task_in_memory(task_id) {
        return Err(CoreError::conflict(format!(
            "上传任务不在内存中，无法恢复: {task_id}"
        )));
    }

    match upload_manager.resume_task(task_id).await {
        Ok(()) => {
            info!("恢复上传任务成功: {}", task_id);
            Ok(())
        }
        // `resume_task` 仅在任务不存在(race，已被上面的内存守卫挡)或任务非 Paused/Failed
        // (终态/已完成等仍在内存、未 clear)时返回 Err；两者都是状态冲突（旧 409）。
        Err(e) => {
            error!("恢复上传任务失败(状态冲突): {:?}", e);
            Err(CoreError::conflict("上传任务当前状态不支持恢复")
                .with_details(format!("task_id={task_id}: {e}")))
        }
    }
}

/// 删除上传任务（`DELETE /api/v1/uploads/:id`）。
///
/// 任务不存在（含 owner manager 无法定位）→ `NotFound`（旧 404）；
/// 底层删除失败 → `Internal`（旧 500）。
pub async fn delete_upload(state: &AppState, task_id: &str) -> CoreResult<()> {
    let (_owner_uid, upload_manager) = state
        .find_upload_manager_for_task(task_id)
        .await
        .ok_or_else(|| CoreError::not_found(format!("上传任务不存在: {task_id}")))?;

    match upload_manager.delete_task(task_id).await {
        Ok(()) => {
            info!("删除上传任务成功: {}", task_id);
            Ok(())
        }
        Err(e) => {
            error!("删除上传任务失败: {:?}", e);
            Err(CoreError::internal_with_details(
                "删除上传任务失败",
                e.to_string(),
            ))
        }
    }
}

// ============================================================================
// 用例：清理
// ============================================================================

/// 清除指定账号下已完成的上传任务，返回清除数量（`POST /api/v1/uploads/clear/completed`）。
///
/// 未登录 / 无活跃账号 → `NotAuthenticated`（旧 401）；
/// 显式 uid 无 manager（不做账号存在性校验）→ `Internal`（旧 500）。
pub async fn clear_completed_uploads(state: &AppState, uid: Option<u64>) -> CoreResult<usize> {
    let uid = resolve_owner_uid(state, uid).await?;
    let upload_manager = state
        .upload_manager_for(uid)
        .ok_or_else(|| upload_manager_unavailable(uid))?;

    let count = upload_manager.clear_completed_for_uid(uid).await;
    info!(
        "清除了 {} 个已完成的上传任务（owner_uid={}）",
        count,
        uid.raw()
    );
    Ok(count)
}

/// 清除指定账号下失败的上传任务，返回清除数量（`POST /api/v1/uploads/clear/failed`）。
///
/// 错误语义同 `clear_completed_uploads`。
pub async fn clear_failed_uploads(state: &AppState, uid: Option<u64>) -> CoreResult<usize> {
    let uid = resolve_owner_uid(state, uid).await?;
    let upload_manager = state
        .upload_manager_for(uid)
        .ok_or_else(|| upload_manager_unavailable(uid))?;

    let count = upload_manager.clear_failed_for_uid(uid).await;
    info!(
        "清除了 {} 个失败的上传任务（owner_uid={}）",
        count,
        uid.raw()
    );
    Ok(count)
}

// ============================================================================
// 用例：文件夹扫描状态 / 取消
// ============================================================================

/// 查询扫描任务状态（`GET /api/v1/uploads/scan/:id`）。
///
/// 扫描管理器未初始化 → `Internal`（旧 500）；扫描任务不存在 → `NotFound`（旧 404）。
pub async fn get_scan_status(state: &AppState, scan_task_id: &str) -> CoreResult<ScanStatusResponse> {
    let scan_manager = state
        .scan_manager
        .read()
        .await
        .clone()
        .ok_or_else(|| CoreError::internal("扫描管理器未初始化"))?;

    match scan_manager.get_scan_status(scan_task_id) {
        Some(info) => Ok(scan_status_response(&info)),
        None => Err(CoreError::not_found(format!(
            "扫描任务不存在: {scan_task_id}"
        ))),
    }
}

/// 取消扫描任务（`POST /api/v1/uploads/scan/:id/cancel`）。
///
/// 扫描管理器未初始化 → `Internal`（旧 500）；扫描任务不存在/取消失败 → `NotFound`（旧 404）。
pub async fn cancel_scan(state: &AppState, scan_task_id: &str) -> CoreResult<()> {
    let scan_manager = state
        .scan_manager
        .read()
        .await
        .clone()
        .ok_or_else(|| CoreError::internal("扫描管理器未初始化"))?;

    if scan_manager.cancel_scan(scan_task_id) {
        info!("取消扫描任务: {}", scan_task_id);
        Ok(())
    } else {
        Err(CoreError::not_found(format!(
            "扫描任务不存在: {scan_task_id}"
        )))
    }
}

// ============================================================================
// 用例：批量控制
// ============================================================================

/// 批量暂停上传任务（`POST /api/v1/uploads/batch/pause`）。
///
/// 所有路径都强制 owner_uid 过滤：
/// - `all = Some(true)` → 仅取该账号可暂停任务集合；
/// - 否则 → `validate_task_ids_for_uid` 逐条校验，被拒项以 `success: false` 合并进结果。
pub async fn batch_pause_uploads(
    state: &AppState,
    req: BatchUploadOperationRequest,
) -> CoreResult<BatchUploadOperationResponse> {
    let uid = resolve_owner_uid(state, req.uid).await?;
    let mgr = state
        .upload_manager_for(uid)
        .ok_or_else(|| upload_manager_unavailable(uid))?;

    let (allowed_ids, denied_pairs) = if req.all == Some(true) {
        (mgr.get_pausable_task_ids_for_uid(uid).await, Vec::new())
    } else {
        let raw_ids = req.task_ids.unwrap_or_default();
        mgr.validate_task_ids_for_uid(uid, &raw_ids).await
    };

    let raw = mgr.batch_pause(&allowed_ids).await;
    Ok(merge_batch_results(raw, denied_pairs))
}

/// 批量恢复上传任务（`POST /api/v1/uploads/batch/resume`）。
///
/// owner 过滤与结果聚合语义同 `batch_pause_uploads`。
pub async fn batch_resume_uploads(
    state: &AppState,
    req: BatchUploadOperationRequest,
) -> CoreResult<BatchUploadOperationResponse> {
    let uid = resolve_owner_uid(state, req.uid).await?;
    let mgr = state
        .upload_manager_for(uid)
        .ok_or_else(|| upload_manager_unavailable(uid))?;

    let (allowed_ids, denied_pairs) = if req.all == Some(true) {
        (mgr.get_resumable_task_ids_for_uid(uid).await, Vec::new())
    } else {
        let raw_ids = req.task_ids.unwrap_or_default();
        mgr.validate_task_ids_for_uid(uid, &raw_ids).await
    };

    let raw = mgr.batch_resume(&allowed_ids).await;
    Ok(merge_batch_results(raw, denied_pairs))
}

/// 批量删除上传任务（`POST /api/v1/uploads/batch/delete`）。
///
/// owner 过滤同批量暂停/恢复；`delete_files` 字段保持线缆兼容但旧实现忽略它
/// （上传任务只删记录，不删本地文件）。
pub async fn batch_delete_uploads(
    state: &AppState,
    req: BatchUploadOperationRequest,
) -> CoreResult<BatchUploadOperationResponse> {
    let uid = resolve_owner_uid(state, req.uid).await?;
    let mgr = state
        .upload_manager_for(uid)
        .ok_or_else(|| upload_manager_unavailable(uid))?;

    let (allowed_ids, denied_pairs) = if req.all == Some(true) {
        (mgr.get_all_task_ids_for_uid(uid).await, Vec::new())
    } else {
        let raw_ids = req.task_ids.unwrap_or_default();
        mgr.validate_task_ids_for_uid(uid, &raw_ids).await
    };

    let raw = mgr.batch_delete(&allowed_ids).await;
    Ok(merge_batch_results(raw, denied_pairs))
}

// ============================================================================
// Core 门面（供 FFI / 后续宿主直接调用；均带 `ensure_running` 守卫）
// ============================================================================

impl Core {
    /// 创建单文件上传任务用例（`POST /api/v1/uploads`）。
    pub async fn create_upload(&self, req: CreateUploadRequest) -> CoreResult<String> {
        self.ensure_running()?;
        create_upload(self.state(), req).await
    }

    /// 创建文件夹上传（异步扫描）用例（`POST /api/v1/uploads/folder`）。
    pub async fn create_folder_upload(
        &self,
        req: CreateFolderUploadRequest,
    ) -> CoreResult<ScanStartResponse> {
        self.ensure_running()?;
        create_folder_upload(self.state(), req).await
    }

    /// 批量创建上传任务用例（`POST /api/v1/uploads/batch`）。
    pub async fn create_batch_upload(
        &self,
        req: CreateBatchUploadRequest,
    ) -> CoreResult<Vec<String>> {
        self.ensure_running()?;
        create_batch_upload(self.state(), req).await
    }

    /// 上传任务列表用例（`GET /api/v1/uploads?uid=`）。
    pub async fn get_all_uploads(&self, filter_uid: Option<u64>) -> CoreResult<Vec<UploadTask>> {
        self.ensure_running()?;
        get_all_uploads(self.state(), filter_uid).await
    }

    /// 单任务查询用例（`GET /api/v1/uploads/:id`）。
    pub async fn get_upload(&self, task_id: &str) -> CoreResult<UploadTask> {
        self.ensure_running()?;
        get_upload(self.state(), task_id).await
    }

    /// 暂停上传任务用例（`POST /api/v1/uploads/:id/pause`）。
    pub async fn pause_upload(&self, task_id: &str) -> CoreResult<()> {
        self.ensure_running()?;
        pause_upload(self.state(), task_id).await
    }

    /// 恢复上传任务用例（`POST /api/v1/uploads/:id/resume`）。
    pub async fn resume_upload(&self, task_id: &str) -> CoreResult<()> {
        self.ensure_running()?;
        resume_upload(self.state(), task_id).await
    }

    /// 删除上传任务用例（`DELETE /api/v1/uploads/:id`）。
    pub async fn delete_upload(&self, task_id: &str) -> CoreResult<()> {
        self.ensure_running()?;
        delete_upload(self.state(), task_id).await
    }

    /// 清除已完成上传任务用例（`POST /api/v1/uploads/clear/completed`）。
    pub async fn clear_completed_uploads(&self, uid: Option<u64>) -> CoreResult<usize> {
        self.ensure_running()?;
        clear_completed_uploads(self.state(), uid).await
    }

    /// 清除失败上传任务用例（`POST /api/v1/uploads/clear/failed`）。
    pub async fn clear_failed_uploads(&self, uid: Option<u64>) -> CoreResult<usize> {
        self.ensure_running()?;
        clear_failed_uploads(self.state(), uid).await
    }

    /// 扫描状态查询用例（`GET /api/v1/uploads/scan/:id`）。
    pub async fn get_scan_status(&self, scan_task_id: &str) -> CoreResult<ScanStatusResponse> {
        self.ensure_running()?;
        get_scan_status(self.state(), scan_task_id).await
    }

    /// 取消扫描任务用例（`POST /api/v1/uploads/scan/:id/cancel`）。
    pub async fn cancel_scan(&self, scan_task_id: &str) -> CoreResult<()> {
        self.ensure_running()?;
        cancel_scan(self.state(), scan_task_id).await
    }

    /// 批量暂停上传任务用例（`POST /api/v1/uploads/batch/pause`）。
    pub async fn batch_pause_uploads(
        &self,
        req: BatchUploadOperationRequest,
    ) -> CoreResult<BatchUploadOperationResponse> {
        self.ensure_running()?;
        batch_pause_uploads(self.state(), req).await
    }

    /// 批量恢复上传任务用例（`POST /api/v1/uploads/batch/resume`）。
    pub async fn batch_resume_uploads(
        &self,
        req: BatchUploadOperationRequest,
    ) -> CoreResult<BatchUploadOperationResponse> {
        self.ensure_running()?;
        batch_resume_uploads(self.state(), req).await
    }

    /// 批量删除上传任务用例（`POST /api/v1/uploads/batch/delete`）。
    pub async fn batch_delete_uploads(
        &self,
        req: BatchUploadOperationRequest,
    ) -> CoreResult<BatchUploadOperationResponse> {
        self.ensure_running()?;
        batch_delete_uploads(self.state(), req).await
    }
}

// ============================================================================
// 单测：DTO 线缆兼容 / 纯逻辑
// ============================================================================

#[cfg(test)]
mod skip_rapid_upload_request_tests {
    use super::*;

    #[test]
    fn requests_accept_optional_skip_rapid_upload() {
        // 旧请求不带字段 → None（跟随全局设置）
        let r: CreateUploadRequest =
            serde_json::from_str(r#"{"local_path":"/a","remote_path":"/b"}"#).unwrap();
        assert_eq!(r.skip_rapid_upload, None);
        let r: CreateUploadRequest = serde_json::from_str(
            r#"{"local_path":"/a","remote_path":"/b","skip_rapid_upload":true}"#,
        )
        .unwrap();
        assert_eq!(r.skip_rapid_upload, Some(true));

        let r: CreateFolderUploadRequest = serde_json::from_str(
            r#"{"local_folder":"/a","remote_folder":"/b","skip_rapid_upload":false}"#,
        )
        .unwrap();
        assert_eq!(r.skip_rapid_upload, Some(false));

        let r: CreateBatchUploadRequest =
            serde_json::from_str(r#"{"files":[["/a","/b"]],"skip_rapid_upload":null}"#).unwrap();
        assert_eq!(r.skip_rapid_upload, None);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio_util::sync::CancellationToken;

    // ------------------------------------------------------------------
    // 请求 DTO：字段名、alias、默认值、序列化形状
    // ------------------------------------------------------------------

    #[test]
    fn create_upload_request_defaults_and_aliases() {
        let minimal: CreateUploadRequest =
            serde_json::from_str(r#"{"local_path":"C:/a.txt","remote_path":"/b.txt"}"#).unwrap();
        assert!(!minimal.encrypt);
        assert_eq!(minimal.conflict_strategy, None);
        assert_eq!(minimal.skip_rapid_upload, None);
        assert_eq!(minimal.uid, None);

        let with_uid: CreateUploadRequest = serde_json::from_str(
            r#"{"local_path":"/a","remote_path":"/b","encrypt":true,"conflict_strategy":"overwrite","uid":42}"#,
        )
        .unwrap();
        assert!(with_uid.encrypt);
        assert_eq!(with_uid.conflict_strategy, Some(UploadConflictStrategy::Overwrite));
        assert_eq!(with_uid.uid, Some(42));

        let with_owner: CreateUploadRequest = serde_json::from_str(
            r#"{"local_path":"/a","remote_path":"/b","owner_uid":7,"conflict_strategy":"auto_rename"}"#,
        )
        .unwrap();
        assert_eq!(with_owner.uid, Some(7));
        assert_eq!(
            with_owner.conflict_strategy,
            Some(UploadConflictStrategy::AutoRename)
        );

        assert!(serde_json::from_str::<CreateUploadRequest>(
            r#"{"local_path":"/a","remote_path":"/b","conflict_strategy":"bogus"}"#
        )
        .is_err());

        let json = serde_json::to_value(&with_owner).unwrap();
        assert_eq!(json["local_path"], "/a");
        assert_eq!(json["remote_path"], "/b");
        assert_eq!(json["encrypt"], false);
        assert_eq!(json["conflict_strategy"], "auto_rename");
        assert_eq!(json["uid"], 7);
        assert!(json.get("owner_uid").is_none());
        assert_eq!(
            serde_json::from_value::<CreateUploadRequest>(json).unwrap().uid,
            Some(7)
        );
    }

    #[test]
    fn folder_scan_options_defaults_and_conversion() {
        let opts: FolderScanOptions =
            serde_json::from_str(r#"{"max_file_size":10,"max_files":3}"#).unwrap();
        assert!(!opts.follow_symlinks);
        assert_eq!(opts.max_file_size, Some(10));
        assert_eq!(opts.max_files, Some(3));
        assert!(opts.skip_hidden, "skip_hidden 缺省必须为 true");

        let opts: FolderScanOptions = serde_json::from_str(
            r#"{"follow_symlinks":true,"max_file_size":null,"max_files":null,"skip_hidden":false}"#,
        )
        .unwrap();
        assert!(opts.follow_symlinks);
        assert!(!opts.skip_hidden);

        let scan: ScanOptions = opts.clone().into();
        assert!(scan.follow_symlinks);
        assert_eq!(scan.max_file_size, None);
        assert_eq!(scan.max_files, None);
        assert!(!scan.skip_hidden);
        assert!(scan.allowed_paths.is_empty());

        let json = serde_json::to_value(&opts).unwrap();
        assert_eq!(json["follow_symlinks"], true);
        assert_eq!(json["skip_hidden"], false);
        assert!(json["max_file_size"].is_null());
        assert_eq!(
            serde_json::from_value::<FolderScanOptions>(json).unwrap(),
            opts
        );
    }

    #[test]
    fn create_folder_and_batch_requests_defaults_and_aliases() {
        let folder: CreateFolderUploadRequest = serde_json::from_str(
            r#"{"local_folder":"/a","remote_folder":"/b","owner_uid":9,"conflict_strategy":"smart_dedup"}"#,
        )
        .unwrap();
        assert_eq!(folder.uid, Some(9));
        assert_eq!(folder.scan_options, None);
        assert!(!folder.encrypt);
        assert_eq!(
            folder.conflict_strategy,
            Some(UploadConflictStrategy::SmartDedup)
        );
        assert_eq!(folder.skip_rapid_upload, None);

        let folder: CreateFolderUploadRequest = serde_json::from_str(
            r#"{"local_folder":"/a","remote_folder":"/b","scan_options":{"skip_hidden":false},"uid":3}"#,
        )
        .unwrap();
        assert_eq!(folder.uid, Some(3));
        let opts = folder.scan_options.unwrap();
        assert!(!opts.skip_hidden);
        assert!(!opts.follow_symlinks);

        let batch: CreateBatchUploadRequest =
            serde_json::from_str(r#"{"files":[["/a","/b"],["/c","/d"]],"owner_uid":5}"#).unwrap();
        assert_eq!(batch.uid, Some(5));
        assert_eq!(batch.files.len(), 2);
        assert_eq!(batch.files[0], ("/a".to_string(), "/b".to_string()));
        assert!(!batch.encrypt);
        assert_eq!(batch.conflict_strategy, None);
        assert_eq!(batch.skip_rapid_upload, None);
    }

    #[test]
    fn clear_scope_query_accepts_uid_and_owner_uid_aliases() {
        let q: UploadClearScopeQuery = serde_json::from_str("{}").unwrap();
        assert_eq!(q.uid, None);
        let q: UploadClearScopeQuery = serde_json::from_str(r#"{"uid":8}"#).unwrap();
        assert_eq!(q.uid, Some(8));
        let q: UploadClearScopeQuery = serde_json::from_str(r#"{"owner_uid":9}"#).unwrap();
        assert_eq!(q.uid, Some(9));
    }

    #[test]
    fn scan_response_dtos_keep_wire_shape() {
        let start = ScanStartResponse {
            scan_task_id: "scan_1".to_string(),
        };
        assert_eq!(
            serde_json::to_string(&start).unwrap(),
            r#"{"scan_task_id":"scan_1"}"#
        );

        let with_owner = ScanStatusResponse {
            scan_task_id: "scan_1".to_string(),
            status: "scanning".to_string(),
            scanned_files: 2,
            created_tasks: 3,
            skipped_duplicates: 4,
            total_size: 5,
            owner_uid: Some(6),
        };
        let json = serde_json::to_value(&with_owner).unwrap();
        assert_eq!(json["scan_task_id"], "scan_1");
        assert_eq!(json["status"], "scanning");
        assert_eq!(json["scanned_files"], 2);
        assert_eq!(json["created_tasks"], 3);
        assert_eq!(json["skipped_duplicates"], 4);
        assert_eq!(json["total_size"], 5);
        assert_eq!(json["owner_uid"], 6);
        assert_eq!(
            serde_json::from_value::<ScanStatusResponse>(json).unwrap(),
            with_owner
        );

        let legacy = ScanStatusResponse {
            owner_uid: None,
            ..with_owner
        };
        let json = serde_json::to_value(&legacy).unwrap();
        assert!(
            json.get("owner_uid").is_none(),
            "owner_uid=None 必须省略字段"
        );
        assert_eq!(
            serde_json::from_value::<ScanStatusResponse>(json).unwrap(),
            legacy
        );
    }

    #[test]
    fn batch_operation_request_defaults_aliases_and_roundtrip() {
        let req: BatchUploadOperationRequest =
            serde_json::from_str(r#"{"owner_uid":11}"#).unwrap();
        assert_eq!(req.uid, Some(11));
        assert_eq!(req.task_ids, None);
        assert_eq!(req.all, None);
        assert_eq!(req.delete_files, None);

        let req: BatchUploadOperationRequest = serde_json::from_str(
            r#"{"task_ids":["a","b"],"all":true,"delete_files":true,"uid":3}"#,
        )
        .unwrap();
        assert_eq!(
            req.task_ids,
            Some(vec!["a".to_string(), "b".to_string()])
        );
        assert_eq!(req.all, Some(true));
        assert_eq!(req.delete_files, Some(true));
        assert_eq!(req.uid, Some(3));
    }

    #[test]
    fn batch_operation_response_counts_and_omits_empty_error() {
        let response = BatchUploadOperationResponse::from_results(vec![
            BatchUploadOperationItem {
                task_id: "a".to_string(),
                success: true,
                error: None,
            },
            BatchUploadOperationItem {
                task_id: "b".to_string(),
                success: false,
                error: Some("denied".to_string()),
            },
        ]);
        assert_eq!(response.total, 2);
        assert_eq!(response.success_count, 1);
        assert_eq!(response.failed_count, 1);

        let json = serde_json::to_value(&response).unwrap();
        assert_eq!(json["total"], 2);
        assert_eq!(json["success_count"], 1);
        assert_eq!(json["failed_count"], 1);
        assert_eq!(json["results"][0]["task_id"], "a");
        assert_eq!(json["results"][0]["success"], true);
        assert!(json["results"][0].get("error").is_none());
        assert_eq!(json["results"][1]["error"], "denied");
        assert_eq!(
            serde_json::from_value::<BatchUploadOperationResponse>(json).unwrap(),
            response
        );
    }

    // ------------------------------------------------------------------
    // 纯逻辑：默认策略、批量结果聚合、扫描状态映射
    // ------------------------------------------------------------------

    #[test]
    fn conflict_strategy_falls_back_to_config_default_only_when_absent() {
        assert_eq!(
            effective_conflict_strategy(None, UploadConflictStrategy::AutoRename),
            Some(UploadConflictStrategy::AutoRename)
        );
        assert_eq!(
            effective_conflict_strategy(
                Some(UploadConflictStrategy::Overwrite),
                UploadConflictStrategy::AutoRename
            ),
            Some(UploadConflictStrategy::Overwrite)
        );
    }

    #[test]
    fn merge_batch_results_appends_denied_after_raw_and_counts() {
        let response = merge_batch_results(
            vec![
                ("t1".to_string(), true, None),
                ("t2".to_string(), false, Some("busy".to_string())),
            ],
            vec![("t3".to_string(), "任务不存在".to_string())],
        );
        assert_eq!(response.total, 3);
        assert_eq!(response.success_count, 1);
        assert_eq!(response.failed_count, 2);
        let ids: Vec<&str> = response
            .results
            .iter()
            .map(|r| r.task_id.as_str())
            .collect();
        assert_eq!(ids, vec!["t1", "t2", "t3"]);
        assert!(response.results[0].success);
        assert_eq!(response.results[0].error, None);
        assert!(!response.results[1].success);
        assert_eq!(response.results[1].error.as_deref(), Some("busy"));
        assert!(!response.results[2].success);
        assert_eq!(response.results[2].error.as_deref(), Some("任务不存在"));
    }

    #[test]
    fn scan_status_maps_all_variants_and_owner() {
        let make_info = |status: ScanTaskStatus, owner_uid: Option<Uid>| ScanTaskInfo {
            scan_task_id: "scan_x".to_string(),
            local_folder: PathBuf::from("/tmp/local"),
            remote_folder: "/remote".to_string(),
            encrypt: false,
            status,
            scanned_files: 7,
            created_tasks: 5,
            skipped_duplicates: 2,
            total_size: 100,
            scan_options: ScanOptions::default(),
            cancel_token: CancellationToken::new(),
            owner_uid,
        };

        for (status, expected) in [
            (ScanTaskStatus::Scanning, "scanning"),
            (ScanTaskStatus::Completed, "completed"),
            (ScanTaskStatus::Failed, "failed"),
            (ScanTaskStatus::Cancelled, "cancelled"),
        ] {
            let resp = scan_status_response(&make_info(status, Some(Uid::new(12))));
            assert_eq!(resp.scan_task_id, "scan_x");
            assert_eq!(resp.status, expected);
            assert_eq!(resp.scanned_files, 7);
            assert_eq!(resp.created_tasks, 5);
            assert_eq!(resp.skipped_duplicates, 2);
            assert_eq!(resp.total_size, 100);
            assert_eq!(resp.owner_uid, Some(12));
        }

        let no_owner = scan_status_response(&make_info(ScanTaskStatus::Scanning, None));
        assert_eq!(no_owner.owner_uid, None);
    }

    // ------------------------------------------------------------------
    // 路径校验：PathGuard 校验与旧 400 文案
    // ------------------------------------------------------------------

    #[test]
    fn upload_file_path_validation_checks_existence_and_kind() {
        let guard = create_path_guard(&FilesystemConfig::default());
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("a.txt");
        std::fs::write(&file, b"x").unwrap();

        let normalized = validate_upload_file_path(&guard, &file.to_string_lossy()).unwrap();
        assert!(normalized.is_file());

        // 目录不能作为单文件上传源
        let err = validate_upload_file_path(&guard, &dir.path().to_string_lossy()).unwrap_err();
        assert_eq!(err.code, CoreErrorCode::InvalidArgument);
        assert!(err.message.starts_with("上传源文件不存在或不是文件: "));

        // 不存在的路径：PathGuard::normalize 先失败，沿用其 FsError 文案（旧 handler 同样）
        let missing = dir.path().join("missing.txt");
        let err = validate_upload_file_path(&guard, &missing.to_string_lossy()).unwrap_err();
        assert_eq!(err.code, CoreErrorCode::InvalidArgument);
        assert!(!err.message.is_empty());
        assert!(
            !err.message.starts_with("上传源文件不存在或不是文件: "),
            "不存在的路径应由 normalize 报错: {}",
            err.message
        );

        // 穿越路径被 PathGuard 拒绝，沿用 FsError 文案但归类为 InvalidArgument
        let err = validate_upload_file_path(&guard, "../escape.txt").unwrap_err();
        assert_eq!(err.code, CoreErrorCode::InvalidArgument);
    }

    #[test]
    fn upload_directory_path_validation_checks_existence_and_kind() {
        let guard = create_path_guard(&FilesystemConfig::default());
        let dir = tempfile::tempdir().unwrap();
        let sub = dir.path().join("folder");
        std::fs::create_dir(&sub).unwrap();
        let file = dir.path().join("f.txt");
        std::fs::write(&file, b"x").unwrap();

        let normalized = validate_upload_directory_path(&guard, &sub.to_string_lossy()).unwrap();
        assert!(normalized.is_dir());

        let err = validate_upload_directory_path(&guard, &file.to_string_lossy()).unwrap_err();
        assert_eq!(err.code, CoreErrorCode::InvalidArgument);
        assert!(err.message.starts_with("上传源目录不存在或不是目录: "));

        let missing = dir.path().join("missing-dir");
        let err = validate_upload_directory_path(&guard, &missing.to_string_lossy()).unwrap_err();
        assert_eq!(err.code, CoreErrorCode::InvalidArgument);
        assert!(!err.message.is_empty());
    }

    #[test]
    fn account_missing_error_uses_legacy_message_and_account_code() {
        let err = upload_manager_missing(Uid::new(42));
        assert_eq!(err.code, CoreErrorCode::AccountUnavailable);
        assert_eq!(err.message, "账号 uid=42 不存在");
        assert_eq!(err.details.as_deref(), Some("uid=42 未注册上传管理器"));

        let err = upload_manager_unavailable(Uid::new(42));
        assert_eq!(err.code, CoreErrorCode::Internal);
        assert!(err.details.as_deref().unwrap().contains("uid=42"));
    }
}
