//! 文件夹下载域 Core 用例（阶段 1 · 切片 8）。
//!
//! 由 `server/handlers/folder_download.rs` 的业务编排迁入；handler 只保留 Axum 提取与旧响应映射。
//! 约定：
//! - DTO 可 Serialize/Deserialize，字段名与现有 HTTP 线缆兼容；
//! - 统一返回 `CoreResult<T>`；
//! - 在本文件内用 `impl Core { ... }` 暴露用例方法（内部通过 `self.state()` 访问引擎）。
//!
//! 迁移清单（与 handlers/folder_download.rs 对应）：create_folder_download /
//! get_all_folder_downloads / get_folder_download / get_folder_skipped_files /
//! get_all_downloads_mixed / pause_folder_download / resume_folder_download /
//! cancel_folder_download。
//!
//! 错误类别与旧 HTTP 状态码的对应关系（由 HTTP 适配器映射，按原实现逐路由保留）：
//! - `create_folder_download`：
//!   - 未传显式 uid 且无 `active_uid`（未登录）→ `NotAuthenticated` → 旧 401；
//!   - 有效 uid 在 `AccountManager` 中查不到账号 → `NotFound` → 旧 404
//!     （注意：这里历史行为不是 `AccountUnavailable`/400）；
//!   - 底层创建失败 → `Internal` → 旧 500。
//! - `get_folder_download` / `get_folder_skipped_files`：仅查内存表，找不到 → `NotFound` → 旧 404。
//! - `pause_folder_download` / `resume_folder_download` / `cancel_folder_download`：
//!   旧 handler 对底层任何 `Err`（包括“文件夹不存在”“文件夹状态不正确”
//!   “下载管理器未初始化”）一律返回 500，因此 Core 将失败统一归类为 `Internal`
//!   （附底层诊断 details），**不**改写成 `NotFound`/`Conflict`，避免改变历史 HTTP 语义，
//!   也保证 FFI 与 HTTP 对同一失败给出一致分类。
//! - 集合查询（`get_all_folder_downloads` / `get_all_downloads_mixed`）无账号时也成功返回空集合。
//! - 取消成功后的 `delete_folder` 记录清理是 best-effort（旧实现忽略其错误），不改变响应。
//!
//! 另：旧 handler 创建时用 `config.blocking_read()` 读默认冲突策略；本实现改为异步
//! `read().await`（与 `core::downloads` 一致），线缆语义不变。

use crate::auth::Uid;
use crate::core::{Core, CoreError, CoreResult};
use crate::downloader::folder::SkippedFile;
use crate::downloader::{DownloadConflictStrategy, DownloadTask, FolderDownload, TaskStatus};
use crate::server::AppState;
use serde::{Deserialize, Serialize};
use tracing::{error, info, warn};

// ============================================================================
// DTO
// ============================================================================

/// 创建文件夹下载请求（`POST /api/v1/downloads/folder`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CreateFolderDownloadRequest {
    /// 网盘远端文件夹路径
    pub path: String,
    /// 原始文件夹名（如果是加密文件夹，前端传入还原后的名称）
    #[serde(default)]
    pub original_name: Option<String>,
    /// 冲突策略（可选，未指定则使用配置中的默认值）
    #[serde(default)]
    pub conflict_strategy: Option<DownloadConflictStrategy>,
    /// 显式指定 owner_uid
    ///
    /// 未指定时回退到 `active_uid`；两者都缺失返回 `NotAuthenticated`（旧 401）。
    ///
    /// **字段名兼容**：同时接受 `uid` 与 `owner_uid` 两个字段名。
    #[serde(default, alias = "owner_uid")]
    pub uid: Option<u64>,
}

/// 取消/删除文件夹下载的查询参数（`DELETE /api/v1/downloads/folder/:id?delete_files=`）。
#[derive(Debug, Clone, Copy, Default, Serialize, Deserialize)]
pub struct DeleteFolderQuery {
    #[serde(default)]
    pub delete_files: bool,
}

/// 统一下载项（文件或文件夹，`GET /api/v1/downloads/all` 的元素）。
///
/// 线缆格式：内部标签 `type = "file" | "folder"`，任务/文件夹字段扁平展开到顶层，
/// 文件夹项额外附带两个由 Core 聚合得到的字段。
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "lowercase")]
pub enum DownloadItem {
    File {
        #[serde(flatten)]
        task: DownloadTask,
    },
    Folder {
        #[serde(flatten)]
        folder: FolderDownload,
        /// 文件夹的聚合速度（当前仅统计处于 Downloading 状态的子任务）
        speed: u64,
        /// 已完成的文件数（取文件夹自身维护的 `completed_count`）
        completed_files: u64,
    },
}

impl DownloadItem {
    /// 创建时间（用于混合列表按时间倒序排序）。
    pub fn created_at(&self) -> i64 {
        match self {
            DownloadItem::File { task } => task.created_at,
            DownloadItem::Folder { folder, .. } => folder.created_at,
        }
    }
}

// ============================================================================
// 内部 helpers
// ============================================================================

/// 未指定冲突策略时读取 AppConfig 的默认下载策略（保持旧 handler 行为）。
async fn resolve_conflict_strategy(
    state: &AppState,
    explicit: Option<DownloadConflictStrategy>,
) -> DownloadConflictStrategy {
    match explicit {
        Some(strategy) => strategy,
        None => state.config.read().await.conflict_strategy.default_download_strategy,
    }
}

/// 下载管理列表只展示用户可见的文件夹下载；分享同步等内部任务
/// （`backup_config_id.is_some()`）必须排除。
fn is_user_visible_folder(folder: &FolderDownload) -> bool {
    folder.backup_config_id.is_none()
}

/// 纯聚合逻辑：把已按 `?uid=` 作用域收集好的单文件任务与文件夹任务合并为混合列表。
///
/// - 单文件侧只收 `group_id.is_none()` 的任务（文件夹子任务不单独出现）；
/// - 文件夹侧排除 `backup_config_id.is_some()` 的内部隐藏项，并在 `filter_uid` 给定时
///   只保留 `owner_uid == uid` 的项；文件任务的 uid 过滤/跨账号去重已在上游
///   `core::downloads::get_all_downloads` 完成；
/// - 文件夹 `speed` 只累加同组子任务中 `TaskStatus::Downloading` 的 `speed`；
/// - 文件夹 `downloaded_size` 用 `active_downloaded_excluding_counted` 只统计
///   未计入完成账的活跃子任务（排除 `Completed` 子任务与 `counted_task_ids`），
///   避免已完成字节与 `completed_downloaded_size` 双重累加；
/// - `completed_files` 取文件夹自身的 `completed_count`（不重算子任务）；
/// - 最后按 `created_at` 倒序稳定排序（相同时间戳保持“文件在前、文件夹在后”的
///   原始插入顺序）。
fn aggregate_mixed_items(
    all_tasks: &[DownloadTask],
    folders: Vec<FolderDownload>,
    filter_uid: Option<Uid>,
) -> Vec<DownloadItem> {
    let mut items: Vec<DownloadItem> = Vec::new();

    // 添加单文件任务（排除属于文件夹的）
    for task in all_tasks.iter() {
        if task.group_id.is_none() {
            items.push(DownloadItem::File { task: task.clone() });
        }
    }

    // 添加文件夹任务
    for mut folder in folders {
        // 🔥 内部隐藏文件夹下载（分享同步等）不进「下载管理」混合列表
        if !is_user_visible_folder(&folder) {
            continue;
        }
        if let Some(uid) = filter_uid {
            if folder.owner_uid != uid {
                continue;
            }
        }

        // 计算该文件夹的聚合速度（仅从活跃子任务）
        let folder_tasks: Vec<&DownloadTask> = all_tasks
            .iter()
            .filter(|t| t.group_id.as_deref() == Some(folder.id.as_str()))
            .collect();

        let speed: u64 = folder_tasks
            .iter()
            .filter(|t| t.status == TaskStatus::Downloading)
            .map(|t| t.speed)
            .sum();

        // 使用文件夹自身维护的 completed_count（由 start_task_completed_listener 递增）
        // 不再从内存子任务重新计数，因为已完成的任务会被移除
        let completed_files = folder.completed_count;

        // 🔥 使用 compute_downloaded_size：completed_downloaded_size + active_sum
        // max() 保证单调性，不再用活跃子任务之和覆盖 folder.downloaded_size。
        //
        // 必须用 active_downloaded_excluding_counted 而不是裸求和：子任务成功时
        // completed_downloaded_size 已 += 该文件 total_size，但完成的任务可能仍残留在
        // 内存任务表里；裸求和会把它们再算一遍。
        //
        // 还必须额外按 status 过滤掉已完成任务：本接口的 all_tasks 来自
        // get_all_tasks()，它会把历史数据库里已归档的已完成子任务也捞回来
        // （downloaded_size = 文件完整大小），而 counted_task_ids 是运行时字段、
        // 重启后为空，排除不到这些历史任务。已完成子任务的字节必定已计入
        // completed_downloaded_size，任何情况下都不该再进 active_sum。
        let active_downloaded = folder.active_downloaded_excluding_counted(
            folder_tasks
                .iter()
                .filter(|t| t.status != TaskStatus::Completed)
                .map(|t| (t.id.as_str(), t.downloaded_size)),
        );
        folder.compute_downloaded_size(active_downloaded);

        items.push(DownloadItem::Folder {
            folder,
            speed,
            completed_files,
        });
    }

    // 按创建时间倒序排序（最新的在前面）；sort_by 稳定，同时间戳保持插入顺序
    items.sort_by(|a, b| b.created_at().cmp(&a.created_at()));
    items
}

// ============================================================================
// 用例：创建 / 查询
// ============================================================================

/// 创建文件夹下载（`POST /api/v1/downloads/folder`），返回新文件夹任务 ID。
///
/// 顺序与旧 handler 一致：
/// 1. 解析冲突策略（显式值优先，否则读配置默认值）；
/// 2. 解析 effective_uid：显式 `uid`/`owner_uid` 优先，否则回退 `active_uid`；
///    两者都缺失 → `NotAuthenticated`（旧 401）；
/// 3. 校验目标账号在 `AccountManager` 中存在，不存在 → `NotFound`（旧 404）；
/// 4. 调用 `create_folder_download_with_name`，失败 → `Internal`（旧 500）。
pub async fn create_folder_download(
    state: &AppState,
    req: CreateFolderDownloadRequest,
) -> CoreResult<String> {
    info!(
        "创建文件夹下载: {}, original_name: {:?}, uid: {:?}",
        req.path, req.original_name, req.uid
    );

    // 如果未指定策略，从 AppConfig 读取默认值（旧实现恒为 Some）
    let conflict_strategy = Some(resolve_conflict_strategy(state, req.conflict_strategy).await);

    // 🔥 解析 effective_uid
    // 优先使用前端显式 req.uid（owner_uid alias），否则回退到 active_uid。
    // 切账号后未传 uid 时，task 应归属当前活跃账号（不是 startup 账号）。
    let effective_uid = match req.uid {
        Some(uid_raw) => Uid::new(uid_raw),
        None => match *state.active_uid.read().await {
            Some(uid) => uid,
            None => {
                error!("create_folder_download: 未登录且无 explicit uid");
                return Err(CoreError::not_authenticated("未登录：没有活跃账号"));
            }
        },
    };

    // 校验目标账号存在（旧行为：不存在直接 404，而非 AccountUnavailable/400）
    {
        let mgr = state.account_manager.lock().await;
        if mgr.get_user(effective_uid).is_none() {
            error!(
                "create_folder_download: 目标账号不存在: uid={}",
                effective_uid.raw()
            );
            return Err(CoreError::not_found(format!(
                "目标账号不存在: uid={}",
                effective_uid.raw()
            )));
        }
    }

    match state
        .folder_download_manager
        .create_folder_download_with_name(
            req.path,
            req.original_name,
            conflict_strategy,
            effective_uid,
        )
        .await
    {
        Ok(folder_id) => Ok(folder_id),
        Err(e) => {
            error!("创建文件夹下载失败: {:?}", e);
            Err(CoreError::internal_with_details(
                "创建文件夹下载失败",
                format!("{e:#}"),
            ))
        }
    }
}

/// 获取所有文件夹下载（`GET /api/v1/downloads/folders`）。
///
/// 只读内存表，并过滤掉内部隐藏文件夹（分享同步等，`backup_config_id.is_some()`）；
/// 这些不应出现在「下载管理」，由对应业务页（分享同步）展示。
pub async fn get_all_folder_downloads(state: &AppState) -> CoreResult<Vec<FolderDownload>> {
    let folders: Vec<FolderDownload> = state
        .folder_download_manager
        .get_all_folders()
        .await
        .into_iter()
        .filter(is_user_visible_folder)
        .collect();
    Ok(folders)
}

/// 按 ID 获取指定文件夹下载（`GET /api/v1/downloads/folder/:id`，仅查内存表）。
///
/// 找不到 → `NotFound`（旧 404）。
pub async fn get_folder_download(state: &AppState, folder_id: &str) -> CoreResult<FolderDownload> {
    state
        .folder_download_manager
        .get_folder(folder_id)
        .await
        .ok_or_else(|| CoreError::not_found(format!("文件夹下载不存在: {folder_id}")))
}

/// 获取该文件夹因冲突策略被跳过的文件明细（`GET /api/v1/downloads/folder/:id/skipped`）。
///
/// 跳过的文件不会创建子任务，因此不会出现在 `/downloads/all` 的任务列表里。
/// 前端下载详情用本接口把它们以「跳过」状态补进子任务列表，否则用户看到的是
/// 「已完成 + 空列表」，无从判断跳过了哪些文件（issue #141 用户反馈）。
///
/// 单独开接口而不是塞进文件夹列表：明细条数与文件数同量级，塞进列表会让大文件夹的
/// 列表响应显著膨胀（`skipped_entries` 因此标了 `skip_serializing`）。
///
/// 找不到文件夹 → `NotFound`（旧 404）。
pub async fn get_folder_skipped_files(
    state: &AppState,
    folder_id: &str,
) -> CoreResult<Vec<SkippedFile>> {
    let folder = state
        .folder_download_manager
        .get_folder(folder_id)
        .await
        .ok_or_else(|| CoreError::not_found(format!("文件夹下载不存在: {folder_id}")))?;
    Ok(folder.skipped_entries)
}

/// 获取所有下载（文件+文件夹混合，按创建时间倒序，`GET /api/v1/downloads/all`）。
///
/// 多账号语义：
/// - `filter_uid = None` → 跨账号聚合（迭代全部 manager，按任务 ID 去重，历史库全局共享）；
/// - `filter_uid = Some(uid)` → 仅该账号（文件任务要求 `owner_uid == uid`，文件夹任务
///   要求 `owner_uid == uid`）；无该账号 manager 时任务侧为空集合。
///
/// 文件夹取自 `get_all_folders_with_history()`（内存 + 历史数据库），过滤内部隐藏项；
/// 聚合口径见 [`aggregate_mixed_items`]。
pub async fn get_all_downloads_mixed(
    state: &AppState,
    filter_uid: Option<u64>,
) -> CoreResult<Vec<DownloadItem>> {
    // 复用单文件下载域的跨账号聚合/去重/owner 过滤口径，避免两处实现漂移。
    let all_tasks = crate::core::downloads::get_all_downloads(state, filter_uid).await?;

    // 获取所有文件夹任务（内存 + 历史数据库；按 uid 过滤在聚合 helper 中完成）
    let folders = state
        .folder_download_manager
        .get_all_folders_with_history()
        .await;

    Ok(aggregate_mixed_items(
        &all_tasks,
        folders,
        filter_uid.map(Uid::new),
    ))
}

// ============================================================================
// 用例：控制命令
// ============================================================================

/// 暂停文件夹下载（`POST /api/v1/downloads/folder/:id/pause`）。
///
/// 底层任何失败（含文件夹不存在/状态不正确/下载管理器未初始化）→ `Internal`
/// （旧 handler 一律 500，保留历史行为；诊断信息在 `details`）。
pub async fn pause_folder_download(state: &AppState, folder_id: &str) -> CoreResult<()> {
    info!("暂停文件夹下载: {}", folder_id);

    match state.folder_download_manager.pause_folder(folder_id).await {
        Ok(()) => Ok(()),
        Err(e) => {
            error!("暂停文件夹下载失败: {:?}", e);
            Err(CoreError::internal_with_details(
                "暂停文件夹下载失败",
                format!("{e:#}"),
            ))
        }
    }
}

/// 恢复文件夹下载（`POST /api/v1/downloads/folder/:id/resume`）。
///
/// 底层任何失败（含文件夹不存在/状态不正确/下载管理器未初始化）→ `Internal`
/// （旧 handler 一律 500，保留历史行为；诊断信息在 `details`）。
pub async fn resume_folder_download(state: &AppState, folder_id: &str) -> CoreResult<()> {
    info!("恢复文件夹下载: {}", folder_id);

    match state.folder_download_manager.resume_folder(folder_id).await {
        Ok(()) => Ok(()),
        Err(e) => {
            error!("恢复文件夹下载失败: {:?}", e);
            Err(CoreError::internal_with_details(
                "恢复文件夹下载失败",
                format!("{e:#}"),
            ))
        }
    }
}

/// 取消/删除文件夹下载（`DELETE /api/v1/downloads/folder/:id?delete_files=`）。
///
/// `delete_files` 语义完全由 `FolderDownloadManager::cancel_folder` 负责（仅删除本次
/// 文件夹下载产生的文件，保留用户自有文件）。成功后按旧顺序 best-effort 删除记录
/// （`delete_folder` 的错误被忽略）。底层任何失败 → `Internal`（旧 handler 一律 500）。
pub async fn cancel_folder_download(
    state: &AppState,
    folder_id: &str,
    delete_files: bool,
) -> CoreResult<()> {
    info!(
        "取消文件夹下载: {}, 删除文件: {}",
        folder_id, delete_files
    );

    match state
        .folder_download_manager
        .cancel_folder(folder_id, delete_files)
        .await
    {
        Ok(()) => {
            // 删除记录（旧实现忽略此步错误）
            if let Err(e) = state
                .folder_download_manager
                .delete_folder(folder_id)
                .await
            {
                warn!("取消文件夹下载后删除记录失败: {:?}", e);
            }
            Ok(())
        }
        Err(e) => {
            error!("取消文件夹下载失败: {:?}", e);
            Err(CoreError::internal_with_details(
                "取消文件夹下载失败",
                format!("{e:#}"),
            ))
        }
    }
}

// ============================================================================
// Core 门面（供 FFI / 后续宿主直接调用；均带 `ensure_running` 守卫）
// ============================================================================

impl Core {
    pub async fn create_folder_download(
        &self,
        req: CreateFolderDownloadRequest,
    ) -> CoreResult<String> {
        self.ensure_running()?;
        create_folder_download(self.state(), req).await
    }

    pub async fn get_all_folder_downloads(&self) -> CoreResult<Vec<FolderDownload>> {
        self.ensure_running()?;
        get_all_folder_downloads(self.state()).await
    }

    pub async fn get_folder_download(&self, folder_id: &str) -> CoreResult<FolderDownload> {
        self.ensure_running()?;
        get_folder_download(self.state(), folder_id).await
    }

    pub async fn get_folder_skipped_files(
        &self,
        folder_id: &str,
    ) -> CoreResult<Vec<SkippedFile>> {
        self.ensure_running()?;
        get_folder_skipped_files(self.state(), folder_id).await
    }

    pub async fn get_all_downloads_mixed(
        &self,
        filter_uid: Option<u64>,
    ) -> CoreResult<Vec<DownloadItem>> {
        self.ensure_running()?;
        get_all_downloads_mixed(self.state(), filter_uid).await
    }

    pub async fn pause_folder_download(&self, folder_id: &str) -> CoreResult<()> {
        self.ensure_running()?;
        pause_folder_download(self.state(), folder_id).await
    }

    pub async fn resume_folder_download(&self, folder_id: &str) -> CoreResult<()> {
        self.ensure_running()?;
        resume_folder_download(self.state(), folder_id).await
    }

    pub async fn cancel_folder_download(
        &self,
        folder_id: &str,
        delete_files: bool,
    ) -> CoreResult<()> {
        self.ensure_running()?;
        cancel_folder_download(self.state(), folder_id, delete_files).await
    }
}

// ============================================================================
// 单测：DTO / 聚合逻辑 / 旧 handler 内联用例
// ============================================================================

#[cfg(test)]
mod tests {
    use super::*;
    use crate::downloader::FolderStatus;
    use std::collections::HashSet;
    use std::path::PathBuf;

    // ------------------------------------------------------------------
    // 测试构造 helpers
    // ------------------------------------------------------------------

    fn file_task(id: &str, created_at: i64) -> DownloadTask {
        let mut task = DownloadTask::new(
            1,
            "/remote/a.bin".to_string(),
            PathBuf::from("/local/a.bin"),
            1_000,
            Uid::new(1),
        );
        task.id = id.to_string();
        task.created_at = created_at;
        task
    }

    fn group_task(
        id: &str,
        group_id: &str,
        owner_uid: u64,
        status: TaskStatus,
        speed: u64,
        downloaded_size: u64,
    ) -> DownloadTask {
        let mut task = DownloadTask::new_with_group(
            2,
            format!("/remote/dir/{id}"),
            PathBuf::from(format!("/local/dir/{id}")),
            1_000,
            group_id.to_string(),
            "/remote/dir".to_string(),
            id.to_string(),
            Uid::new(owner_uid),
        );
        task.id = id.to_string();
        task.status = status;
        task.speed = speed;
        task.downloaded_size = downloaded_size;
        task
    }

    fn make_folder(id: &str, owner_uid: u64, created_at: i64) -> FolderDownload {
        let mut folder = FolderDownload::new(
            "/remote/dir".to_string(),
            PathBuf::from("/tmp/dir"),
        );
        folder.id = id.to_string();
        folder.owner_uid = Uid::new(owner_uid);
        folder.created_at = created_at;
        folder
    }

    // ------------------------------------------------------------------
    // DTO：请求默认值 / alias / 冲突策略校验 / 线缆字段
    // ------------------------------------------------------------------

    #[test]
    fn create_request_defaults_aliases_and_conflict_strategy() {
        let minimal: CreateFolderDownloadRequest =
            serde_json::from_str(r#"{"path":"/dir/sub"}"#).unwrap();
        assert_eq!(minimal.path, "/dir/sub");
        assert_eq!(minimal.original_name, None);
        assert_eq!(minimal.conflict_strategy, None);
        assert_eq!(minimal.uid, None);

        let with_owner: CreateFolderDownloadRequest =
            serde_json::from_str(r#"{"path":"/dir","owner_uid":42}"#).unwrap();
        assert_eq!(with_owner.uid, Some(42));

        let with_uid: CreateFolderDownloadRequest =
            serde_json::from_str(r#"{"path":"/dir","uid":7}"#).unwrap();
        assert_eq!(with_uid.uid, Some(7));

        let with_all: CreateFolderDownloadRequest = serde_json::from_str(
            r#"{"path":"/dir","original_name":"还原名","conflict_strategy":"skip","uid":9}"#,
        )
        .unwrap();
        assert_eq!(with_all.original_name.as_deref(), Some("还原名"));
        assert_eq!(with_all.conflict_strategy, Some(DownloadConflictStrategy::Skip));

        for (raw, expected) in [
            ("overwrite", DownloadConflictStrategy::Overwrite),
            ("skip", DownloadConflictStrategy::Skip),
            ("auto_rename", DownloadConflictStrategy::AutoRename),
        ] {
            let req: CreateFolderDownloadRequest = serde_json::from_str(&format!(
                r#"{{"path":"/dir","conflict_strategy":"{raw}"}}"#
            ))
            .unwrap();
            assert_eq!(req.conflict_strategy, Some(expected));
        }

        let bad = serde_json::from_str::<CreateFolderDownloadRequest>(
            r#"{"path":"/dir","conflict_strategy":"bogus"}"#,
        );
        assert!(bad.is_err(), "非法冲突策略必须在 DTO 边界被拒绝");
    }

    #[test]
    fn create_request_roundtrips_wire_shape_without_owner_uid_alias() {
        let req = CreateFolderDownloadRequest {
            path: "/dir".to_string(),
            original_name: Some("name".to_string()),
            conflict_strategy: Some(DownloadConflictStrategy::AutoRename),
            uid: Some(9),
        };
        let json = serde_json::to_value(&req).unwrap();
        assert_eq!(json["path"], "/dir");
        assert_eq!(json["original_name"], "name");
        assert_eq!(json["conflict_strategy"], "auto_rename");
        assert_eq!(json["uid"], 9);
        // owner_uid 只是反序列化 alias，序列化仍只输出 uid
        assert!(json.get("owner_uid").is_none());

        let back: CreateFolderDownloadRequest = serde_json::from_value(json).unwrap();
        assert_eq!(back.path, "/dir");
        assert_eq!(back.original_name.as_deref(), Some("name"));
        assert_eq!(back.conflict_strategy, Some(DownloadConflictStrategy::AutoRename));
        assert_eq!(back.uid, Some(9));
    }

    #[test]
    fn delete_folder_query_defaults_and_roundtrips() {
        let q: DeleteFolderQuery = serde_json::from_str("{}").unwrap();
        assert!(!q.delete_files);
        let q: DeleteFolderQuery = serde_json::from_str(r#"{"delete_files":true}"#).unwrap();
        assert!(q.delete_files);
        let json = serde_json::to_value(q).unwrap();
        assert_eq!(json["delete_files"], true);
    }

    // ------------------------------------------------------------------
    // DTO：DownloadItem 扁平内部标签线缆形状与往返
    // ------------------------------------------------------------------

    #[test]
    fn download_item_file_serializes_flat_with_lowercase_type_tag() {
        let task = file_task("t1", 111);
        let item = DownloadItem::File { task };
        assert_eq!(item.created_at(), 111);

        let json = serde_json::to_value(&item).unwrap();
        assert_eq!(json["type"], "file");
        assert_eq!(json["id"], "t1");
        assert_eq!(json["created_at"], 111);
        // task 字段应扁平展开，而不是嵌套在 `task` 键下
        assert!(json.get("task").is_none());
        assert!(json.get("folder").is_none());

        let back: DownloadItem = serde_json::from_value(json).unwrap();
        match back {
            DownloadItem::File { task } => {
                assert_eq!(task.id, "t1");
                assert_eq!(task.created_at, 111);
                assert_eq!(task.fs_id, 1);
                assert_eq!(task.status, TaskStatus::Pending);
            }
            other => panic!("应还原为 File 变体，实际: {other:?}"),
        }
    }

    #[test]
    fn download_item_folder_flattens_folder_and_extra_aggregate_fields() {
        let mut folder = make_folder("f1", 3, 222);
        folder.completed_count = 10;
        folder.skipped_entries.push(SkippedFile {
            relative_path: "a.bin".to_string(),
            size: 5,
            skipped_at: 1,
        });
        folder.pending_files.push(crate::downloader::folder::PendingFile {
            fs_id: 9,
            filename: "p.bin".to_string(),
            remote_path: "/remote/dir/p.bin".to_string(),
            relative_path: "p.bin".to_string(),
            size: 1,
        });
        let item = DownloadItem::Folder {
            folder,
            speed: 1234,
            completed_files: 10,
        };
        assert_eq!(item.created_at(), 222);

        let json = serde_json::to_value(&item).unwrap();
        assert_eq!(json["type"], "folder");
        assert_eq!(json["id"], "f1");
        assert_eq!(json["speed"], 1234);
        assert_eq!(json["completed_files"], 10);
        assert_eq!(json["completed_count"], 10);
        assert_eq!(json["owner_uid"], 3);
        // 文件夹字段扁平展开；大字段维持旧的 skip_serializing 规则
        assert!(json.get("folder").is_none());
        assert!(json.get("pending_files").is_none());
        assert!(json.get("skipped_entries").is_none());

        let back: DownloadItem = serde_json::from_value(json).unwrap();
        match back {
            DownloadItem::Folder {
                folder,
                speed,
                completed_files,
            } => {
                assert_eq!(folder.id, "f1");
                assert_eq!(folder.completed_count, 10);
                assert_eq!(folder.owner_uid, Uid::new(3));
                assert_eq!(speed, 1234);
                assert_eq!(completed_files, 10);
                assert!(folder.pending_files.is_empty());
                assert!(folder.skipped_entries.is_empty());
            }
            other => panic!("应还原为 Folder 变体，实际: {other:?}"),
        }
    }

    // ------------------------------------------------------------------
    // 纯聚合逻辑：速度 / 进度 / 过滤 / 归属 / 排序
    // ------------------------------------------------------------------

    #[test]
    fn mixed_items_aggregate_folder_speed_and_downloaded_size() {
        let single = file_task("single", 100);

        let mut folder = make_folder("folder-1", 1, 50);
        folder.status = FolderStatus::Downloading;
        folder.total_files = 48;
        folder.total_size = 4_800;
        folder.completed_count = 10;
        folder.completed_downloaded_size = 1_000;
        folder.downloaded_size = 1_000;
        // 运行时已计数但可能仍残留的活跃子任务（按其 downloaded_size 不应再计）
        folder.counted_task_ids = HashSet::from(["child-counted".to_string()]);

        let all_tasks = vec![
            single,
            // 正在下载的子任务：速度与活跃字节都计入
            group_task("child-a", "folder-1", 1, TaskStatus::Downloading, 100, 30),
            group_task("child-b", "folder-1", 1, TaskStatus::Downloading, 50, 20),
            // 暂停任务：不计速度，但已下载字节仍是活跃字节
            group_task("child-c", "folder-1", 1, TaskStatus::Paused, 999, 40),
            // 已完成任务（可能来自历史库）：速度/字节都不得再计入
            group_task("child-d", "folder-1", 1, TaskStatus::Completed, 888, 1_000),
            // 已被 completed_downloaded_size 计入过的任务：字节不得重复计入
            group_task("child-counted", "folder-1", 1, TaskStatus::Paused, 777, 500),
            // 其他组的子任务：与本文件夹无关，也不得作为单文件项出现
            group_task("other-child", "folder-2", 1, TaskStatus::Downloading, 5_000, 999),
        ];

        let items = aggregate_mixed_items(&all_tasks, vec![folder], None);
        assert_eq!(items.len(), 2, "只应有单文件项 + 一个文件夹项，子任务不单独出现");

        // 按创建时间倒序：single(100) 在 folder-1(50) 前
        match &items[0] {
            DownloadItem::File { task } => assert_eq!(task.id, "single"),
            other => panic!("首项应为 File，实际: {other:?}"),
        }
        match &items[1] {
            DownloadItem::Folder {
                folder,
                speed,
                completed_files,
            } => {
                assert_eq!(folder.id, "folder-1");
                // 仅 Downloading 子任务贡献速度：100 + 50
                assert_eq!(*speed, 150);
                // 取文件夹自身的 completed_count
                assert_eq!(*completed_files, 10);
                assert_eq!(folder.completed_count, 10);
                // active = 30 + 20 + 40（Completed 按状态排除，counted 按 ID 排除）
                // downloaded_size = max(1000, 1000 + 90) = 1090
                assert_eq!(folder.downloaded_size, 1_090);
            }
            other => panic!("第二项应为 Folder，实际: {other:?}"),
        }
    }

    #[test]
    fn mixed_items_keep_existing_folder_progress_when_no_active_bytes() {
        // 旧内联用例迁移：文件夹已完成 10 个文件（累计 1000 字节），当前 1 个活跃子任务
        // 已下载 300 字节；total_size=4800 时进度不虚高。
        let mut folder = make_folder("f-progress", 1, 10);
        folder.status = FolderStatus::Downloading;
        folder.total_files = 48;
        folder.total_size = 4_800;
        folder.completed_count = 10;
        folder.completed_downloaded_size = 1_000;
        folder.downloaded_size = 1_300;
        // 快照下载字节已高于 completed+active（例如活跃任务进度刚回退），max 保持单调
        let items = aggregate_mixed_items(
            &[group_task(
                "child-a",
                "f-progress",
                1,
                TaskStatus::Downloading,
                12,
                300,
            )],
            vec![folder],
            None,
        );
        match &items[0] {
            DownloadItem::Folder {
                folder,
                speed,
                completed_files,
            } => {
                assert_eq!(*speed, 12);
                assert_eq!(*completed_files, 10);
                assert_eq!(folder.downloaded_size, 1_300);
            }
            other => panic!("应为 Folder，实际: {other:?}"),
        }

        // 另一个全部完成、无活跃任务的文件：进度只来自 completed_downloaded_size
        let mut done = make_folder("f-done", 1, 9);
        done.status = FolderStatus::Completed;
        done.total_files = 10;
        done.total_size = 10_000;
        done.completed_count = 5;
        done.completed_downloaded_size = 5_000;
        done.downloaded_size = 5_000;
        let items = aggregate_mixed_items(&[], vec![done], None);
        match &items[0] {
            DownloadItem::Folder { folder, speed, .. } => {
                assert_eq!(*speed, 0);
                assert_eq!(folder.downloaded_size, 5_000);
            }
            other => panic!("应为 Folder，实际: {other:?}"),
        }
    }

    #[test]
    fn mixed_items_filter_internal_folders_and_owner_uid_stably() {
        let tasks = vec![file_task("f1", 100), file_task("f2", 100)];

        let mut user_1 = make_folder("user-1", 1, 100);
        user_1.backup_config_id = None;
        let mut user_2 = make_folder("user-2", 2, 100);
        user_2.backup_config_id = None;
        let mut hidden = make_folder("hidden", 1, 200);
        hidden.backup_config_id = Some("share-sync:sub-1".to_string());
        let history = make_folder("history", 1, 50);

        // 无 uid 过滤：跨账号、过滤内部隐藏项、倒序稳定排序
        let items = aggregate_mixed_items(
            &tasks,
            vec![user_1.clone(), user_2.clone(), hidden.clone(), history.clone()],
            None,
        );
        let labels: Vec<String> = items
            .iter()
            .map(|item| match item {
                DownloadItem::File { task } => task.id.clone(),
                DownloadItem::Folder { folder, .. } => folder.id.clone(),
            })
            .collect();
        // 100 时间戳组按原始插入顺序（文件在前、文件夹按传入顺序），然后才是 50 的 history；
        // hidden（created_at=200）被过滤，不得排到最前。
        assert_eq!(labels, vec!["f1", "f2", "user-1", "user-2", "history"]);

        // 指定 uid=2：文件夹只保留 owner_uid == 2 的项（文件任务已在上游按 uid 过滤）
        let items = aggregate_mixed_items(
            &[],
            vec![user_1.clone(), user_2.clone(), hidden.clone()],
            Some(Uid::new(2)),
        );
        assert_eq!(items.len(), 1);
        match &items[0] {
            DownloadItem::Folder { folder, .. } => assert_eq!(folder.id, "user-2"),
            other => panic!("应为 Folder，实际: {other:?}"),
        }

        // 指定 uid=1：隐藏项即使 uid 匹配也必须排除
        let items = aggregate_mixed_items(
            &[],
            vec![user_1, user_2, hidden, history],
            Some(Uid::new(1)),
        );
        let labels: Vec<String> = items
            .iter()
            .map(|item| match item {
                DownloadItem::Folder { folder, .. } => folder.id.clone(),
                DownloadItem::File { task } => task.id.clone(),
            })
            .collect();
        assert_eq!(labels, vec!["user-1", "history"]);
    }

    #[test]
    fn mixed_items_ignore_other_groups_when_aggregating_folder() {
        // 两个文件夹各有子任务：按 group_id 精确归属，互不串速度/字节
        let mut a = make_folder("a", 1, 10);
        a.completed_downloaded_size = 100;
        a.downloaded_size = 100;
        a.total_size = 1_000;
        let mut b = make_folder("b", 1, 10);
        b.completed_downloaded_size = 200;
        b.downloaded_size = 200;
        b.total_size = 1_000;

        let all_tasks = vec![
            group_task("a-child", "a", 1, TaskStatus::Downloading, 11, 1),
            group_task("b-child", "b", 1, TaskStatus::Downloading, 22, 2),
        ];
        let items = aggregate_mixed_items(&all_tasks, vec![a, b], None);
        assert_eq!(items.len(), 2);
        // 同 created_at，稳定排序保持文件夹传入顺序 a 在前
        match (&items[0], &items[1]) {
            (
                DownloadItem::Folder {
                    folder: fa, speed: sa, ..
                },
                DownloadItem::Folder {
                    folder: fb, speed: sb, ..
                },
            ) => {
                assert_eq!(fa.id, "a");
                assert_eq!(fb.id, "b");
                assert_eq!(*sa, 11);
                assert_eq!(*sb, 22);
                assert_eq!(fa.downloaded_size, 101);
                assert_eq!(fb.downloaded_size, 202);
            }
            other => panic!("应均为 Folder，实际: {other:?}"),
        }
    }

    // ------------------------------------------------------------------
    // 旧 handler 内联单测迁移
    // ------------------------------------------------------------------

    #[test]
    fn folder_item_keeps_folder_level_progress_stats() {
        // 模拟：文件夹已完成 10 个文件（累计 1000 字节），当前 1 个活跃子任务已下载 300 字节
        let mut folder = FolderDownload::new(
            "/test/folder".to_string(),
            PathBuf::from("/tmp/folder"),
        );
        folder.status = FolderStatus::Downloading;
        folder.total_files = 48;
        folder.total_size = 4_800;
        folder.completed_count = 10;
        folder.completed_downloaded_size = 1_000;
        folder.downloaded_size = 1_300;

        // 使用文件夹自身的 completed_count，不从内存子任务重新计数
        let completed_files = folder.completed_count;
        assert_eq!(completed_files, 10);

        // compute_downloaded_size = max(1300, 1000 + 300) = 1300
        let computed = folder.compute_downloaded_size(300);
        assert_eq!(computed, 1_300);
        assert_eq!(folder.downloaded_size, 1_300);
    }

    #[test]
    fn failed_subtask_not_counted_as_completed() {
        // 验证失败的子任务不应计入 completed_count 和 completed_downloaded_size
        let mut folder = FolderDownload::new(
            "/test/folder".to_string(),
            PathBuf::from("/tmp/folder"),
        );
        folder.total_files = 10;
        folder.total_size = 10_000;
        folder.completed_count = 5;
        folder.completed_downloaded_size = 5_000;

        // 模拟成功的子任务
        folder.completed_count += 1;
        folder.completed_downloaded_size += 1_000;
        assert_eq!(folder.completed_count, 6);
        assert_eq!(folder.completed_downloaded_size, 6_000);

        // 模拟失败的子任务 — 不应递增 completed_count 和 completed_downloaded_size
        // (在实际代码中由 is_success 控制)
        assert_eq!(folder.completed_count, 6);
        assert_eq!(folder.completed_downloaded_size, 6_000);
    }
}
