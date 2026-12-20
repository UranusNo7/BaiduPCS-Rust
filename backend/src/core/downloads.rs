//! 下载任务域 Core 用例（阶段 1 · 切片 3）。
//!
//! 由 `server/handlers/download.rs` 的业务编排迁入；handler 只保留 Axum 提取与旧响应映射。
//! 约定：
//! - 对外 DTO 使用 `serde::{Serialize, Deserialize}`，字段名与现有 HTTP 线缆保持兼容；
//! - 统一返回 `CoreResult<T>`；错误类别语义见 `core::error::CoreErrorCode`；
//! - 在本文件内用 `impl Core { ... }` 暴露用例方法（内部通过 `self.state()` 访问引擎）。
//!
//! 迁移清单（与 handlers/download.rs 对应）：create_download / get_all_downloads /
//! get_active_downloads / get_download / pause_download / resume_download / delete_download /
//! clear_completed / clear_failed / create_batch_download / batch_pause_downloads /
//! batch_resume_downloads / batch_delete_downloads。
//!
//! 错误类别与旧 HTTP 状态码的对应关系（由 HTTP 适配器映射）：
//! - 未登录 / 无活跃账号（`NotAuthenticated`）→ 401
//! - 显式 uid 无对应 manager（`AccountUnavailable`）/ 批量下载目标目录创建失败
//!   （`InvalidArgument`）→ 400
//! - 任务不存在（`NotFound`）→ 404
//! - 历史/终态任务不可暂停/恢复、状态冲突（`Conflict`）→ 409
//! - 创建/删除失败、clear 与批量操作找不到指定 uid 的 manager（`Internal`）→ 500
//!
//! 注意一个历史差异，已按原实现原样保留：创建单任务/批量下载时，显式 uid 找不到
//! manager 返回 `AccountUnavailable`（旧 400）；而 clear / 批量控制接口对显式 uid
//! 不做存在性校验，找不到 manager 返回 `Internal`（旧 500）。

use crate::auth::Uid;
use crate::core::{Core, CoreError, CoreResult};
use crate::downloader::{DownloadConflictStrategy, DownloadTask, TaskStatus};
use crate::server::AppState;
use serde::{Deserialize, Serialize};
use tracing::{error, info, warn};

/// `DownloadManager` 在“跳过已存在文件”策略命中时返回的哨兵任务 ID。
pub const SKIPPED_TASK_ID: &str = "skipped";

/// 命中跳过策略时旧 HTTP 接口返回的 message。
pub const SKIPPED_MESSAGE: &str = "文件已存在，已跳过";

// ============================================================================
// DTO
// ============================================================================

/// 创建下载任务请求（`POST /api/v1/downloads`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CreateDownloadRequest {
    pub fs_id: u64,
    pub remote_path: String,
    pub filename: String,
    pub total_size: u64,
    /// 冲突策略（可选，未指定则使用配置中的默认值）
    #[serde(default)]
    pub conflict_strategy: Option<DownloadConflictStrategy>,
    /// 显式指定 owner_uid（多账号场景）
    ///
    /// 未指定时回退到 `active_uid`；两者都缺失返回 `NotAuthenticated`（旧 401）。
    ///
    /// **字段名兼容**：同时接受 `uid` 和 `owner_uid` 两个字段名。
    #[serde(default, alias = "owner_uid")]
    pub uid: Option<u64>,
}

/// 创建下载任务结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CreateDownloadOutcome {
    /// 新任务 ID；命中跳过策略时为 `"skipped"`。
    pub task_id: String,
    /// 是否因冲突策略（跳过）而未创建任务。
    pub skipped: bool,
}

/// 批量下载项。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct BatchDownloadItem {
    /// 文件系统 ID
    pub fs_id: u64,
    /// 远程路径
    pub path: String,
    /// 文件/文件夹名称
    pub name: String,
    /// 是否为目录
    pub is_dir: bool,
    /// 文件大小（文件夹为 None 或 0）
    pub size: Option<u64>,
    /// 原始名称（加密文件/文件夹的还原名称）
    pub original_name: Option<String>,
}

/// 批量下载请求（`POST /api/v1/downloads/batch`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CreateBatchDownloadRequest {
    /// 下载项列表
    pub items: Vec<BatchDownloadItem>,
    /// 本地下载目录
    pub target_dir: String,
    /// 冲突策略（可选，未指定则使用配置中的默认值）
    #[serde(default)]
    pub conflict_strategy: Option<DownloadConflictStrategy>,
    /// 显式指定 owner_uid（同时接受 `uid` 与 `owner_uid` 字段名）
    #[serde(default, alias = "owner_uid")]
    pub uid: Option<u64>,
}

/// 批量下载错误项。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BatchDownloadError {
    /// 文件/文件夹路径
    pub path: String,
    /// 失败原因
    pub reason: String,
}

/// 批量下载响应。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BatchDownloadResponse {
    /// 成功创建的单文件任务 ID 列表
    pub task_ids: Vec<String>,
    /// 成功创建的文件夹任务 ID 列表
    pub folder_task_ids: Vec<String>,
    /// 失败的项（逐项聚合，不使整个请求失败）
    pub failed: Vec<BatchDownloadError>,
}

/// 删除下载任务查询参数（`DELETE /api/v1/downloads/:id?delete_file=`）。
#[derive(Debug, Clone, Copy, Default, Serialize, Deserialize)]
pub struct DeleteDownloadQuery {
    #[serde(default)]
    pub delete_file: bool,
}

/// clear 路由按 owner_uid 过滤的查询参数。
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct ClearScopeQuery {
    /// 显式指定 owner_uid；缺省时使用当前 active_uid
    #[serde(default, alias = "owner_uid")]
    pub uid: Option<u64>,
}

/// 批量控制请求（`POST /api/v1/downloads/batch/{pause,resume,delete}`）。
///
/// 线缆格式与 `server::handlers::common::BatchOperationRequest` 完全一致。
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct BatchDownloadOperationRequest {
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
pub struct BatchOperationItem {
    pub task_id: String,
    pub success: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

/// 批量控制聚合结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BatchOperationResponse {
    pub total: usize,
    pub success_count: usize,
    pub failed_count: usize,
    pub results: Vec<BatchOperationItem>,
}

impl BatchOperationResponse {
    pub fn from_results(results: Vec<BatchOperationItem>) -> Self {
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
        .ok_or_else(|| CoreError::not_authenticated("未登录：没有活跃账号"))
}

/// 未指定冲突策略时读取 AppConfig 的默认下载策略（保持旧 handler 行为）。
async fn resolve_conflict_strategy(
    state: &AppState,
    explicit: Option<DownloadConflictStrategy>,
) -> Option<DownloadConflictStrategy> {
    match explicit {
        Some(s) => Some(s),
        None => {
            let config = state.config.read().await;
            Some(config.conflict_strategy.default_download_strategy)
        }
    }
}

/// clear / 批量控制接口找不到 manager 时的内部错误（旧 HTTP 500）。
fn download_manager_unavailable(uid: Uid) -> CoreError {
    CoreError::internal_with_details(
        "下载管理器不可用",
        format!("uid={} 未注册下载管理器", uid.raw()),
    )
}

/// 按 `?uid=` 过滤条件收集下载任务。
///
/// - `Some(uid)`：仅该账号 manager 内 `owner_uid == uid` 的任务；无 manager 返回空。
/// - `None`：跨账号聚合全部 manager，并按任务 ID 去重（历史库全局共享）。
async fn collect_download_tasks(state: &AppState, filter_uid: Option<Uid>) -> Vec<DownloadTask> {
    match filter_uid {
        Some(uid) => match state.download_manager_for(uid) {
            Some(dm) => dm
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
            for (_uid, dm) in state.list_download_managers() {
                for t in dm.get_all_tasks().await {
                    if seen.insert(t.id.clone()) {
                        all.push(t);
                    }
                }
            }
            all
        }
    }
}

// ============================================================================
// 用例：创建 / 查询
// ============================================================================

/// 创建下载任务（`POST /api/v1/downloads`）。
///
/// - 解析 `effective_uid = req.uid.or(active_uid)`，始终按 effective_uid 归属任务；
/// - 未指定策略时取 AppConfig 默认下载冲突策略；
/// - 命中跳过策略返回 `CreateDownloadOutcome { task_id: "skipped", skipped: true }`；
/// - 创建成功后自动 `start_task`，启动失败只记日志（保持旧语义：仍返回成功）。
pub async fn create_download(
    state: &AppState,
    req: CreateDownloadRequest,
) -> CoreResult<CreateDownloadOutcome> {
    // 解析显式 owner_uid（缺省回退 active）
    let effective_uid = resolve_owner_uid(state, req.uid).await?;

    // 路由到对应 manager；显式 uid 不存在 → AccountUnavailable（旧 400）
    let download_manager = state.download_manager_for(effective_uid).ok_or_else(|| {
        CoreError::account_unavailable()
            .with_details(format!("uid={} 未注册下载管理器", effective_uid.raw()))
    })?;

    // 如果未指定策略，从 AppConfig 读取默认值
    let conflict_strategy = resolve_conflict_strategy(state, req.conflict_strategy).await;

    // 用 _with_owner 入口，task / 持久化 / Created event 在创建瞬间就用 effective_uid，
    // 根除事后 override 与 Created event / async execution 竞态。
    match download_manager
        .create_task_with_owner(
            req.fs_id,
            req.remote_path,
            req.filename,
            req.total_size,
            conflict_strategy,
            effective_uid,
        )
        .await
    {
        Ok(task_id) => {
            if task_id == SKIPPED_TASK_ID {
                info!("文件已存在，已跳过下载");
                return Ok(CreateDownloadOutcome {
                    task_id,
                    skipped: true,
                });
            }

            info!(
                "创建下载任务成功: {} (effective_uid={})",
                task_id,
                effective_uid.raw()
            );

            // 自动开始下载；启动失败只记日志，任务仍视为创建成功（旧行为）。
            if let Err(e) = download_manager.start_task(&task_id).await {
                error!("启动下载任务失败: {:?}", e);
            }

            Ok(CreateDownloadOutcome {
                task_id,
                skipped: false,
            })
        }
        Err(e) => {
            error!("创建下载任务失败: {:?}", e);
            Err(CoreError::internal_with_details(
                "创建下载任务失败",
                e.to_string(),
            ))
        }
    }
}

/// 获取下载任务列表。
///
/// - `filter_uid = None` → 跨账号聚合（按任务 ID 去重）；
/// - `filter_uid = Some(uid)` → 仅该账号（`owner_uid == uid`），无 manager 返回空。
pub async fn get_all_downloads(
    state: &AppState,
    filter_uid: Option<u64>,
) -> CoreResult<Vec<DownloadTask>> {
    Ok(collect_download_tasks(state, filter_uid.map(Uid::new)).await)
}

/// 获取活跃（Downloading / Pending）下载任务，过滤口径同 `get_all_downloads`。
pub async fn get_active_downloads(
    state: &AppState,
    filter_uid: Option<u64>,
) -> CoreResult<Vec<DownloadTask>> {
    let tasks = collect_download_tasks(state, filter_uid.map(Uid::new)).await;
    Ok(tasks
        .into_iter()
        .filter(|t| matches!(t.status, TaskStatus::Downloading | TaskStatus::Pending))
        .collect())
}

/// 按任务 ID 获取下载任务（跨账号反查归属 manager；任务不存在 → `NotFound`）。
pub async fn get_download(state: &AppState, task_id: &str) -> CoreResult<DownloadTask> {
    let (_owner_uid, download_manager) = state
        .find_download_manager_for_task(task_id)
        .await
        .ok_or_else(|| CoreError::not_found(format!("下载任务不存在: {task_id}")))?;

    download_manager
        .get_task(task_id)
        .await
        .ok_or_else(|| CoreError::not_found(format!("下载任务不存在: {task_id}")))
}

// ============================================================================
// 用例：单任务控制
// ============================================================================

/// 暂停下载任务。
///
/// 任务不存在 → `NotFound`（旧 404）；
/// 仅存于历史库/不在内存的终态任务，或当前状态不可暂停 → `Conflict`（旧 409）。
pub async fn pause_download(state: &AppState, task_id: &str) -> CoreResult<()> {
    let (_owner_uid, download_manager) = state
        .find_download_manager_for_task(task_id)
        .await
        .ok_or_else(|| CoreError::not_found(format!("下载任务不存在: {task_id}")))?;

    // 历史/终态任务（仅存于全局历史库、不在内存）不支持暂停。
    if !download_manager.has_task_in_memory(task_id).await {
        return Err(CoreError::conflict(format!(
            "下载任务不在内存中，无法暂停: {task_id}"
        )));
    }

    // 正常暂停场景，skip_try_start_waiting=false，允许启动等待队列任务
    match download_manager.pause_task(task_id, false).await {
        Ok(_) => {
            info!("暂停下载任务成功: {}", task_id);
            Ok(())
        }
        // pause_task 仅在任务不存在（race）或任务非 Downloading 时返回 Err；
        // 两者都是状态冲突而非内部错误，统一返回 Conflict。
        Err(e) => {
            error!("暂停下载任务失败(状态冲突): {:?}", e);
            Err(CoreError::conflict("下载任务当前状态不支持暂停")
                .with_details(format!("task_id={task_id}: {e}")))
        }
    }
}

/// 恢复下载任务。
///
/// 任务不存在 → `NotFound`（旧 404）；
/// 仅存于历史库/不在内存的终态任务，或当前状态不可恢复 → `Conflict`（旧 409）。
pub async fn resume_download(state: &AppState, task_id: &str) -> CoreResult<()> {
    let (_owner_uid, download_manager) = state
        .find_download_manager_for_task(task_id)
        .await
        .ok_or_else(|| CoreError::not_found(format!("下载任务不存在: {task_id}")))?;

    // 历史/终态任务（仅存于全局历史库、不在内存）不支持恢复。
    if !download_manager.has_task_in_memory(task_id).await {
        return Err(CoreError::conflict(format!(
            "下载任务不在内存中，无法恢复: {task_id}"
        )));
    }

    match download_manager.resume_task(task_id).await {
        Ok(_) => {
            info!("恢复下载任务成功: {}", task_id);
            Ok(())
        }
        // resume_task 仅在任务不存在（race）或任务非 Paused/Failed 时返回 Err，
        // 两者都是状态冲突而非内部错误，统一返回 Conflict。
        Err(e) => {
            error!("恢复下载任务失败(状态冲突): {:?}", e);
            Err(CoreError::conflict("下载任务当前状态不支持恢复")
                .with_details(format!("task_id={task_id}: {e}")))
        }
    }
}

/// 删除下载任务（可选同时删除本地文件）。
///
/// 任务不存在（含 owner manager 无法定位）→ `NotFound`（旧 404）；
/// 底层删除失败 → `Internal`（旧 500）。
pub async fn delete_download(state: &AppState, task_id: &str, delete_file: bool) -> CoreResult<()> {
    let (_owner_uid, download_manager) = state
        .find_download_manager_for_task(task_id)
        .await
        .ok_or_else(|| CoreError::not_found(format!("下载任务不存在: {task_id}")))?;

    match download_manager.delete_task(task_id, delete_file).await {
        Ok(_) => {
            info!("删除下载任务成功: {}", task_id);
            Ok(())
        }
        Err(e) => {
            error!("删除下载任务失败: {:?}", e);
            Err(CoreError::internal_with_details(
                "删除下载任务失败",
                e.to_string(),
            ))
        }
    }
}

// ============================================================================
// 用例：清理
// ============================================================================

/// 清除指定账号下已完成的任务，返回清除数量（内存任务 + 历史 + 文件夹）。
///
/// 未登录 → `NotAuthenticated`（旧 401）；显式 uid 无 manager → `Internal`（旧 500）。
pub async fn clear_completed(state: &AppState, uid: Option<u64>) -> CoreResult<usize> {
    let uid = resolve_owner_uid(state, uid).await?;
    let download_manager = state
        .download_manager_for(uid)
        .ok_or_else(|| download_manager_unavailable(uid))?;
    Ok(download_manager.clear_completed_for_uid(uid).await)
}

/// 清除指定账号下失败的任务，返回清除数量。
///
/// 未登录 → `NotAuthenticated`（旧 401）；显式 uid 无 manager → `Internal`（旧 500）。
pub async fn clear_failed(state: &AppState, uid: Option<u64>) -> CoreResult<usize> {
    let uid = resolve_owner_uid(state, uid).await?;
    let download_manager = state
        .download_manager_for(uid)
        .ok_or_else(|| download_manager_unavailable(uid))?;
    Ok(download_manager.clear_failed_for_uid(uid).await)
}

// ============================================================================
// 用例：批量下载创建
// ============================================================================

/// 批量下载文件/文件夹（`POST /api/v1/downloads/batch`）。
///
/// 编排顺序与旧 handler 完全一致：
/// 1. 校验/创建目标目录（失败 → `InvalidArgument`，旧 400；注意这一步先于 uid 解析）；
/// 2. 解析冲突策略默认值；
/// 3. 解析 effective_uid（未登录 → `NotAuthenticated`，旧 401）与 manager（缺失 →
///    `AccountUnavailable`，旧 400）；
/// 4. 逐项按 `is_dir` 分流：文件夹走 `FolderDownloadManager`，单文件走
///    `DownloadManager::create_task_with_dir_and_owner` 并自动开始；单项失败聚合进
///    `failed`，文件已存在跳过不计入失败也不计入 `task_ids`。
pub async fn create_batch_download(
    state: &AppState,
    req: CreateBatchDownloadRequest,
) -> CoreResult<BatchDownloadResponse> {
    info!(
        "批量下载请求: {} 个项目, 目标目录: {}",
        req.items.len(),
        req.target_dir
    );

    // 验证目标目录
    let target_dir = std::path::PathBuf::from(&req.target_dir);
    if !target_dir.exists() {
        // 尝试创建目录
        if let Err(e) = std::fs::create_dir_all(&target_dir) {
            error!("创建目标目录失败: {:?}, 错误: {}", target_dir, e);
            return Err(CoreError::invalid_argument("创建目标目录失败")
                .with_details(format!("{}: {e}", target_dir.display())));
        }
        info!("已创建目标目录: {:?}", target_dir);
    }

    // 如果未指定策略，从 AppConfig 读取默认值
    let conflict_strategy = resolve_conflict_strategy(state, req.conflict_strategy).await;

    // 多账号路由：effective_uid = req.uid.or(active)；req.uid 无 manager → 400；
    // 无显式 uid 且无 active → 401。
    let effective_uid = resolve_owner_uid(state, req.uid).await?;
    let download_manager = state.download_manager_for(effective_uid).ok_or_else(|| {
        CoreError::account_unavailable()
            .with_details(format!("uid={} 未注册下载管理器", effective_uid.raw()))
    })?;

    let folder_download_manager = &state.folder_download_manager;
    // folder 任务归属用 effective_uid（已含 active 兜底）
    let owner_uid = effective_uid;

    let mut task_ids = Vec::new();
    let mut folder_task_ids = Vec::new();
    let mut failed = Vec::new();

    // 处理每个下载项
    for item in req.items {
        if item.is_dir {
            // 文件夹下载
            match folder_download_manager
                .create_folder_download_with_dir(
                    item.path.clone(),
                    &target_dir,
                    item.original_name.clone(),
                    conflict_strategy,
                    owner_uid,
                )
                .await
            {
                Ok(folder_id) => {
                    info!("创建文件夹下载任务成功: {}, ID: {}", item.path, folder_id);
                    folder_task_ids.push(folder_id);
                }
                Err(e) => {
                    warn!("创建文件夹下载任务失败: {}, 错误: {:?}", item.path, e);
                    failed.push(BatchDownloadError {
                        path: item.path.clone(),
                        reason: e.to_string(),
                    });
                }
            }
        } else {
            // 单文件下载
            let file_size = item.size.unwrap_or(0);

            // 用 _with_dir_and_owner 入口
            match download_manager
                .create_task_with_dir_and_owner(
                    item.fs_id,
                    item.path.clone(),
                    item.name.clone(),
                    file_size,
                    &target_dir,
                    conflict_strategy,
                    effective_uid,
                )
                .await
            {
                Ok(task_id) => {
                    // 检查是否为跳过标记
                    if task_id == SKIPPED_TASK_ID {
                        info!("跳过下载（文件已存在）: {}", item.path);
                        // 不添加到 task_ids，也不算失败
                        continue;
                    }

                    info!("创建下载任务成功: {}, ID: {}", item.path, task_id);

                    // 自动开始下载；失败只记日志（旧行为）
                    if let Err(e) = download_manager.start_task(&task_id).await {
                        warn!("启动下载任务失败: {:?}", e);
                    }

                    task_ids.push(task_id);
                }
                Err(e) => {
                    warn!("创建下载任务失败: {}, 错误: {:?}", item.path, e);
                    failed.push(BatchDownloadError {
                        path: item.path.clone(),
                        reason: e.to_string(),
                    });
                }
            }
        }
    }

    info!(
        "批量下载完成: {} 个文件任务, {} 个文件夹任务, {} 个失败",
        task_ids.len(),
        folder_task_ids.len(),
        failed.len()
    );

    Ok(BatchDownloadResponse {
        task_ids,
        folder_task_ids,
        failed,
    })
}

// ============================================================================
// 用例：批量控制（暂停 / 恢复 / 删除）
// ============================================================================

/// 批量暂停下载任务（`POST /api/v1/downloads/batch/pause`）。
///
/// 所有路径都强制 owner_uid 过滤：
/// - `all = Some(true)` → 仅取该账号可暂停任务集合；
/// - 否则 → `validate_task_ids_for_uid` 逐条校验，denied 项以 `success: false` 合并进结果。
pub async fn batch_pause_downloads(
    state: &AppState,
    req: BatchDownloadOperationRequest,
) -> CoreResult<BatchOperationResponse> {
    let uid = resolve_owner_uid(state, req.uid).await?;
    let mgr = state
        .download_manager_for(uid)
        .ok_or_else(|| download_manager_unavailable(uid))?;

    let (allowed_ids, denied_pairs) = if req.all == Some(true) {
        (mgr.get_pausable_task_ids_for_uid(uid).await, Vec::new())
    } else {
        let raw_ids = req.task_ids.unwrap_or_default();
        mgr.validate_task_ids_for_uid(uid, &raw_ids).await
    };

    let raw = mgr.batch_pause(&allowed_ids).await;
    let mut results: Vec<BatchOperationItem> = raw
        .into_iter()
        .map(|(id, ok, err)| BatchOperationItem {
            task_id: id,
            success: ok,
            error: err,
        })
        .collect();
    // 合并 denied 项（owner 不匹配 / 任务不存在 / 备份任务）
    results.extend(
        denied_pairs
            .into_iter()
            .map(|(id, reason)| BatchOperationItem {
                task_id: id,
                success: false,
                error: Some(reason),
            }),
    );
    Ok(BatchOperationResponse::from_results(results))
}

/// 批量恢复下载任务（`POST /api/v1/downloads/batch/resume`）。
pub async fn batch_resume_downloads(
    state: &AppState,
    req: BatchDownloadOperationRequest,
) -> CoreResult<BatchOperationResponse> {
    let uid = resolve_owner_uid(state, req.uid).await?;
    let mgr = state
        .download_manager_for(uid)
        .ok_or_else(|| download_manager_unavailable(uid))?;

    let (allowed_ids, denied_pairs) = if req.all == Some(true) {
        (mgr.get_resumable_task_ids_for_uid(uid).await, Vec::new())
    } else {
        let raw_ids = req.task_ids.unwrap_or_default();
        mgr.validate_task_ids_for_uid(uid, &raw_ids).await
    };

    let raw = mgr.batch_resume(&allowed_ids).await;
    let mut results: Vec<BatchOperationItem> = raw
        .into_iter()
        .map(|(id, ok, err)| BatchOperationItem {
            task_id: id,
            success: ok,
            error: err,
        })
        .collect();
    results.extend(
        denied_pairs
            .into_iter()
            .map(|(id, reason)| BatchOperationItem {
                task_id: id,
                success: false,
                error: Some(reason),
            }),
    );
    Ok(BatchOperationResponse::from_results(results))
}

/// 批量删除下载任务（`POST /api/v1/downloads/batch/delete`）。
pub async fn batch_delete_downloads(
    state: &AppState,
    req: BatchDownloadOperationRequest,
) -> CoreResult<BatchOperationResponse> {
    let uid = resolve_owner_uid(state, req.uid).await?;
    let mgr = state
        .download_manager_for(uid)
        .ok_or_else(|| download_manager_unavailable(uid))?;

    let delete_files = req.delete_files.unwrap_or(false);
    let (allowed_ids, denied_pairs) = if req.all == Some(true) {
        (mgr.get_all_task_ids_for_uid(uid).await, Vec::new())
    } else {
        let raw_ids = req.task_ids.unwrap_or_default();
        mgr.validate_task_ids_for_uid(uid, &raw_ids).await
    };

    let raw = mgr.batch_delete(&allowed_ids, delete_files).await;
    let mut results: Vec<BatchOperationItem> = raw
        .into_iter()
        .map(|(id, ok, err)| BatchOperationItem {
            task_id: id,
            success: ok,
            error: err,
        })
        .collect();
    results.extend(
        denied_pairs
            .into_iter()
            .map(|(id, reason)| BatchOperationItem {
                task_id: id,
                success: false,
                error: Some(reason),
            }),
    );
    Ok(BatchOperationResponse::from_results(results))
}

// ============================================================================
// Core 门面（供 FFI / 后续宿主直接调用；均带 `ensure_running` 守卫）
// ============================================================================

impl Core {
    pub async fn create_download(
        &self,
        req: CreateDownloadRequest,
    ) -> CoreResult<CreateDownloadOutcome> {
        self.ensure_running()?;
        create_download(self.state(), req).await
    }

    pub async fn get_all_downloads(
        &self,
        filter_uid: Option<u64>,
    ) -> CoreResult<Vec<DownloadTask>> {
        self.ensure_running()?;
        get_all_downloads(self.state(), filter_uid).await
    }

    pub async fn get_active_downloads(
        &self,
        filter_uid: Option<u64>,
    ) -> CoreResult<Vec<DownloadTask>> {
        self.ensure_running()?;
        get_active_downloads(self.state(), filter_uid).await
    }

    pub async fn get_download(&self, task_id: &str) -> CoreResult<DownloadTask> {
        self.ensure_running()?;
        get_download(self.state(), task_id).await
    }

    pub async fn pause_download(&self, task_id: &str) -> CoreResult<()> {
        self.ensure_running()?;
        pause_download(self.state(), task_id).await
    }

    pub async fn resume_download(&self, task_id: &str) -> CoreResult<()> {
        self.ensure_running()?;
        resume_download(self.state(), task_id).await
    }

    pub async fn delete_download(&self, task_id: &str, delete_file: bool) -> CoreResult<()> {
        self.ensure_running()?;
        delete_download(self.state(), task_id, delete_file).await
    }

    pub async fn clear_completed(&self, uid: Option<u64>) -> CoreResult<usize> {
        self.ensure_running()?;
        clear_completed(self.state(), uid).await
    }

    pub async fn clear_failed(&self, uid: Option<u64>) -> CoreResult<usize> {
        self.ensure_running()?;
        clear_failed(self.state(), uid).await
    }

    pub async fn create_batch_download(
        &self,
        req: CreateBatchDownloadRequest,
    ) -> CoreResult<BatchDownloadResponse> {
        self.ensure_running()?;
        create_batch_download(self.state(), req).await
    }

    pub async fn batch_pause_downloads(
        &self,
        req: BatchDownloadOperationRequest,
    ) -> CoreResult<BatchOperationResponse> {
        self.ensure_running()?;
        batch_pause_downloads(self.state(), req).await
    }

    pub async fn batch_resume_downloads(
        &self,
        req: BatchDownloadOperationRequest,
    ) -> CoreResult<BatchOperationResponse> {
        self.ensure_running()?;
        batch_resume_downloads(self.state(), req).await
    }

    pub async fn batch_delete_downloads(
        &self,
        req: BatchDownloadOperationRequest,
    ) -> CoreResult<BatchOperationResponse> {
        self.ensure_running()?;
        batch_delete_downloads(self.state(), req).await
    }
}

// ============================================================================
// 单测：纯 DTO / 聚合逻辑
// ============================================================================

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn create_request_accepts_uid_and_owner_uid_alias() {
        let base = r#""fs_id":1,"remote_path":"/a.txt","filename":"a.txt","total_size":3"#;
        let with_uid: CreateDownloadRequest =
            serde_json::from_str(&format!("{{{base},\"uid\":42}}")).unwrap();
        assert_eq!(with_uid.uid, Some(42));
        assert_eq!(with_uid.conflict_strategy, None);

        let with_owner: CreateDownloadRequest =
            serde_json::from_str(&format!("{{{base},\"owner_uid\":7}}")).unwrap();
        assert_eq!(with_owner.uid, Some(7));

        let minimal: CreateDownloadRequest = serde_json::from_str(&format!("{{{base}}}")).unwrap();
        assert_eq!(minimal.uid, None);
        assert_eq!(minimal.conflict_strategy, None);
    }

    #[test]
    fn create_request_validates_conflict_strategy_and_roundtrips_wire_shape() {
        let base = r#""fs_id":1,"remote_path":"/a.txt","filename":"a.txt","total_size":3"#;
        let bad = serde_json::from_str::<CreateDownloadRequest>(&format!(
            "{{{base},\"conflict_strategy\":\"bogus\"}}"
        ));
        assert!(bad.is_err(), "非法冲突策略必须在 DTO 边界被拒绝");

        let req: CreateDownloadRequest = serde_json::from_str(&format!(
            "{{{base},\"conflict_strategy\":\"auto_rename\",\"uid\":9}}"
        ))
        .unwrap();
        assert_eq!(
            req.conflict_strategy,
            Some(DownloadConflictStrategy::AutoRename)
        );

        let json = serde_json::to_value(&req).unwrap();
        assert_eq!(json["fs_id"], 1);
        assert_eq!(json["remote_path"], "/a.txt");
        assert_eq!(json["filename"], "a.txt");
        assert_eq!(json["total_size"], 3);
        assert_eq!(json["conflict_strategy"], "auto_rename");
        assert_eq!(json["uid"], 9);
        // owner_uid 只是反序列化 alias，序列化仍只输出 uid
        assert!(json.get("owner_uid").is_none());
    }

    #[test]
    fn create_outcome_roundtrips_skipped_flag() {
        let outcome = CreateDownloadOutcome {
            task_id: SKIPPED_TASK_ID.to_string(),
            skipped: true,
        };
        let json = serde_json::to_string(&outcome).unwrap();
        assert_eq!(json, r#"{"task_id":"skipped","skipped":true}"#);
        assert_eq!(
            serde_json::from_str::<CreateDownloadOutcome>(&json).unwrap(),
            outcome
        );
    }

    #[test]
    fn batch_download_response_serializes_legacy_fields() {
        let response = BatchDownloadResponse {
            task_ids: vec!["t1".to_string()],
            folder_task_ids: vec!["f1".to_string()],
            failed: vec![BatchDownloadError {
                path: "/b".to_string(),
                reason: "boom".to_string(),
            }],
        };
        let json = serde_json::to_value(&response).unwrap();
        assert_eq!(json["task_ids"][0], "t1");
        assert_eq!(json["folder_task_ids"][0], "f1");
        assert_eq!(json["failed"][0]["path"], "/b");
        assert_eq!(json["failed"][0]["reason"], "boom");
        assert_eq!(
            serde_json::from_value::<BatchDownloadResponse>(json).unwrap(),
            response
        );
    }

    #[test]
    fn batch_create_request_accepts_owner_uid_alias_and_classifies_items() {
        let req: CreateBatchDownloadRequest = serde_json::from_str(
            r#"{
                "items":[
                    {"fs_id":1,"path":"/a.txt","name":"a.txt","is_dir":false,"size":12,"original_name":null},
                    {"fs_id":2,"path":"/dir","name":"dir","is_dir":true,"size":null}
                ],
                "target_dir":"/tmp/dl",
                "owner_uid":5
            }"#,
        )
        .unwrap();
        assert_eq!(req.uid, Some(5));
        assert_eq!(req.conflict_strategy, None);
        assert_eq!(req.items.len(), 2);
        assert!(!req.items[0].is_dir);
        assert_eq!(req.items[0].size, Some(12));
        assert!(req.items[1].is_dir);
        assert_eq!(req.items[1].original_name, None);
    }

    #[test]
    fn batch_operation_request_defaults_and_alias() {
        let req: BatchDownloadOperationRequest =
            serde_json::from_str(r#"{"owner_uid":11}"#).unwrap();
        assert_eq!(req.uid, Some(11));
        assert_eq!(req.task_ids, None);
        assert_eq!(req.all, None);
        assert_eq!(req.delete_files, None);

        let req: BatchDownloadOperationRequest =
            serde_json::from_str(r#"{"task_ids":["a"],"all":true,"delete_files":true,"uid":3}"#)
                .unwrap();
        assert_eq!(req.task_ids, Some(vec!["a".to_string()]));
        assert_eq!(req.all, Some(true));
        assert_eq!(req.delete_files, Some(true));
        assert_eq!(req.uid, Some(3));
    }

    #[test]
    fn batch_operation_response_counts_and_omits_empty_error() {
        let response = BatchOperationResponse::from_results(vec![
            BatchOperationItem {
                task_id: "a".to_string(),
                success: true,
                error: None,
            },
            BatchOperationItem {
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
            serde_json::from_value::<BatchOperationResponse>(json).unwrap(),
            response
        );
    }

    #[test]
    fn query_dtos_keep_legacy_aliases_and_defaults() {
        let q: DeleteDownloadQuery = serde_json::from_str("{}").unwrap();
        assert!(!q.delete_file);
        let q: DeleteDownloadQuery = serde_json::from_str(r#"{"delete_file":true}"#).unwrap();
        assert!(q.delete_file);

        let q: ClearScopeQuery = serde_json::from_str("{}").unwrap();
        assert_eq!(q.uid, None);
        let q: ClearScopeQuery = serde_json::from_str(r#"{"owner_uid":8}"#).unwrap();
        assert_eq!(q.uid, Some(8));
        let q: ClearScopeQuery = serde_json::from_str(r#"{"uid":9}"#).unwrap();
        assert_eq!(q.uid, Some(9));
    }
}
