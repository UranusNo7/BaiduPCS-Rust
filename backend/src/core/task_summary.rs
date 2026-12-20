//! 任务摘要域 Core 用例（阶段 1 · 切片 12）。
//!
//! 由 `server/handlers/task_summary.rs` 的业务编排迁入；handler 只保留 Axum 提取与旧响应映射。
//!
//! 口径与上传/下载列表页一致：按列表行数任务，文件夹下载算 1 个任务（不展开子任务），
//! 与列表页「全部 / 已完成 / 失败」的计数相同；用户点「清除已完成」后相应减少。
//! 剩余数 / 速度 / 字节进度只看未结束的任务（进度条只反映还在传的这部分）。
//!
//! 前端每隔几秒轮询一次，所以这里不复用列表接口：内存任务只读字段、不克隆；
//! 历史库只查 id / 状态列，不读整行。
//!
//! 多账号语义：摘要**跨全部账号聚合**（遍历 `list_download_managers` /
//! `list_upload_managers` 与机器级 `folder_download_manager`），不接收 uid 过滤；
//! 历史库取当前 active 账号的 history db（与旧实现 `state.persistence_manager.history_db()`
//! 一致）。只读查询，无副作用。
//!
//! DTO（`TransferSummary` / `TasksSummary`）同时实现 `Serialize` 与 `Deserialize`，
//! 字段名与旧 HTTP 线缆 `data` 完全一致。

use std::collections::{HashMap, HashSet};
use std::sync::Arc;

use serde::{Deserialize, Serialize};

use crate::core::{Core, CoreResult};
use crate::downloader::{DownloadTask, FolderDownload, FolderStatus, TaskStatus};
use crate::persistence::HistoryDbManager;
use crate::server::AppState;
use crate::uploader::{UploadTask, UploadTaskStatus};

/// 列表页从历史库取已完成任务的条数上限（与 DownloadManager / UploadManager 的 `get_all_tasks` 一致）
const HISTORY_LIST_LIMIT: usize = 500;

/// 任务的终态分类
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum UnitState {
    /// 未到终态（等待 / 进行中 / 暂停 / 扫描中）
    Running,
    Completed,
    Failed,
}

/// 列表里的一行：单文件任务或一个文件夹任务
#[derive(Debug, Clone)]
struct SummaryUnit {
    state: UnitState,
    bytes_total: u64,
    bytes_done: u64,
    speed: u64,
    /// 已暂停（仍算未结束，但不在传输）
    paused: bool,
    /// 文件夹正在扫描，总量还会增长（暂停中的文件夹不算）
    scanning: bool,
}

impl SummaryUnit {
    /// 只在历史库里的任务：只计数，不参与字节进度
    fn history(state: UnitState) -> Self {
        Self {
            state,
            bytes_total: 0,
            bytes_done: 0,
            speed: 0,
            paused: false,
            scanning: false,
        }
    }
}

/// 单个方向（上传或下载）的进度摘要
///
/// 序列化始终输出全部 9 个字段（旧线缆形状不变）；反序列化对缺省字段按 0/false 补齐，
/// 便于 FFI 镜像结构只传关心的字段。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct TransferSummary {
    /// 列表里的任务总数（文件夹算 1 个）
    pub total: u64,
    /// 已完成的任务数
    pub completed: u64,
    /// 失败的任务数
    pub failed: u64,
    /// 未结束的任务数（含暂停）；为 0 时前端隐藏菜单进度
    pub remaining: u64,
    /// 未结束且未暂停的任务数；remaining > 0 而 active == 0 表示全部暂停
    pub active: u64,
    /// 未结束任务的总字节
    pub total_bytes: u64,
    /// 未结束任务的已完成字节
    pub done_bytes: u64,
    /// 当前总速度（字节/秒）
    pub speed: u64,
    /// 是否有文件夹正在扫描（总量不确定）
    pub scanning: bool,
}

/// 上传/下载任务摘要（`GET /api/v1/tasks/summary` 的 `data` 形状）
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct TasksSummary {
    pub download: TransferSummary,
    pub upload: TransferSummary,
}

/// 把列表行聚合成摘要
fn aggregate(units: &[SummaryUnit]) -> TransferSummary {
    let mut s = TransferSummary::default();
    for u in units {
        s.total += 1;
        match u.state {
            UnitState::Completed => s.completed += 1,
            UnitState::Failed => s.failed += 1,
            UnitState::Running => {
                s.remaining += 1;
                s.active += u64::from(!u.paused);
                s.speed += u.speed;
                s.scanning |= u.scanning;
                s.total_bytes += u.bytes_total;
                s.done_bytes += u.bytes_done.min(u.bytes_total);
            }
        }
    }
    s
}

fn download_task_unit(t: &DownloadTask) -> SummaryUnit {
    let state = match t.status {
        TaskStatus::Completed => UnitState::Completed,
        TaskStatus::Failed => UnitState::Failed,
        _ => UnitState::Running,
    };
    SummaryUnit {
        state,
        bytes_total: t.total_size,
        bytes_done: t.downloaded_size,
        speed: if t.status == TaskStatus::Downloading { t.speed } else { 0 },
        paused: t.status == TaskStatus::Paused,
        scanning: false,
    }
}

/// 文件夹任务；取消的文件夹不计入（返回 None）
fn folder_unit(f: &FolderDownload, speed: u64) -> Option<SummaryUnit> {
    let state = match f.status {
        FolderStatus::Completed => UnitState::Completed,
        FolderStatus::Failed => UnitState::Failed,
        FolderStatus::Cancelled => return None,
        _ => UnitState::Running,
    };
    Some(SummaryUnit {
        state,
        bytes_total: f.total_size,
        // 冲突策略跳过的字节算作已处理（与下载页进度条口径一致）
        bytes_done: f.downloaded_size + f.skipped_size,
        speed,
        paused: f.status == FolderStatus::Paused,
        // 扫描中途暂停的文件夹 scan_completed 仍为 false，不能据此判断，只看状态
        scanning: f.status == FolderStatus::Scanning,
    })
}

/// 只在历史库里的文件夹；取消的不计入（与内存中的文件夹口径一致）
fn history_folder_unit(status: &str) -> Option<SummaryUnit> {
    match status {
        "cancelled" => None,
        "failed" => Some(SummaryUnit::history(UnitState::Failed)),
        // 进了历史库的文件夹都已结束，其它状态按已完成计
        _ => Some(SummaryUnit::history(UnitState::Completed)),
    }
}

fn upload_task_unit(t: &UploadTask) -> SummaryUnit {
    let state = match t.status {
        UploadTaskStatus::Completed | UploadTaskStatus::RapidUploadSuccess => {
            UnitState::Completed
        }
        UploadTaskStatus::Failed => UnitState::Failed,
        _ => UnitState::Running,
    };
    SummaryUnit {
        state,
        bytes_total: t.total_size,
        bytes_done: t.uploaded_size,
        speed: if t.status == UploadTaskStatus::Uploading { t.speed } else { 0 },
        paused: t.status == UploadTaskStatus::Paused,
        scanning: false,
    }
}

async fn history_db(app_state: &AppState) -> Option<Arc<HistoryDbManager>> {
    app_state.persistence_manager.lock().await.history_db().cloned()
}

/// 列表页会从历史库补上的已完成任务 id
///
/// 调用方遍历内存任务时把命中的 id 移除，剩下的就是只在历史库里、要额外计数的
/// （与列表页按 id 去重一致）。
fn history_completed_ids(
    db: Option<&HistoryDbManager>,
    task_type: &str,
    include_grouped: bool,
) -> HashSet<String> {
    let Some(db) = db else {
        return HashSet::new();
    };
    match db.list_recent_completed_task_ids(task_type, HISTORY_LIST_LIMIT) {
        Ok(rows) => rows
            .into_iter()
            .filter(|(_, grouped)| include_grouped || !grouped)
            .map(|(id, _)| id)
            .collect(),
        Err(e) => {
            tracing::warn!("读取{}历史任务失败: {}", task_type, e);
            HashSet::new()
        }
    }
}

async fn download_summary(app_state: &AppState) -> TransferSummary {
    let db = history_db(app_state).await;
    // 下载列表里文件夹子任务不单独成行，历史库只补单文件任务
    let mut history_ids = history_completed_ids(db.as_deref(), "download", false);
    let mut history_folders: HashMap<String, String> = match db.as_deref() {
        Some(db) => db.list_folder_history_statuses().unwrap_or_else(|e| {
            tracing::warn!("读取文件夹历史失败: {}", e);
            Vec::new()
        }),
        None => Vec::new(),
    }
    .into_iter()
    .collect();

    let mut units = Vec::new();
    // 文件夹子任务不单独计数，只把速度汇总到所属文件夹
    let mut folder_speed: HashMap<String, u64> = HashMap::new();

    for (_uid, dm) in app_state.list_download_managers() {
        dm.visit_tasks(|t| {
            history_ids.remove(&t.id);
            if t.is_backup {
                return;
            }
            match &t.group_id {
                Some(group_id) => {
                    if t.status == TaskStatus::Downloading && t.speed > 0 {
                        *folder_speed.entry(group_id.clone()).or_default() += t.speed;
                    }
                }
                None => units.push(download_task_unit(t)),
            }
        })
        .await;
    }

    app_state
        .folder_download_manager
        .visit_folders(|f| {
            history_folders.remove(&f.id);
            // 内部隐藏文件夹下载（分享同步等）不进「下载管理」，这里也不统计
            if f.backup_config_id.is_some() {
                return;
            }
            let speed = folder_speed.get(&f.id).copied().unwrap_or(0);
            units.extend(folder_unit(f, speed));
        })
        .await;

    units.extend(history_ids.iter().map(|_| SummaryUnit::history(UnitState::Completed)));
    units.extend(history_folders.values().filter_map(|status| history_folder_unit(status)));

    aggregate(&units)
}

async fn upload_summary(app_state: &AppState) -> TransferSummary {
    let db = history_db(app_state).await;
    let mut history_ids = history_completed_ids(db.as_deref(), "upload", true);

    let mut units = Vec::new();
    for (_uid, um) in app_state.list_upload_managers() {
        um.visit_tasks(|t| {
            history_ids.remove(&t.id);
            if !t.is_backup {
                units.push(upload_task_unit(t));
            }
        })
        .await;
    }
    units.extend(history_ids.iter().map(|_| SummaryUnit::history(UnitState::Completed)));

    aggregate(&units)
}

// =====================================================
// 用例
// =====================================================

/// 上传/下载进度摘要（跨账号聚合，口径同列表页）
///
/// GET /api/v1/tasks/summary
pub async fn get_tasks_summary(state: &AppState) -> CoreResult<TasksSummary> {
    let (download, upload) = tokio::join!(download_summary(state), upload_summary(state));
    Ok(TasksSummary { download, upload })
}

// =====================================================
// Core 门面（FFI / HTTP 统一入口；带 `ensure_running` 守卫）
// =====================================================

impl Core {
    /// 上传/下载任务进度摘要（`GET /api/v1/tasks/summary`）。
    pub async fn get_tasks_summary(&self) -> CoreResult<TasksSummary> {
        self.ensure_running()?;
        get_tasks_summary(self.state()).await
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn unit(state: UnitState, bytes: (u64, u64)) -> SummaryUnit {
        SummaryUnit {
            state,
            bytes_total: bytes.0,
            bytes_done: bytes.1,
            speed: 0,
            paused: false,
            scanning: false,
        }
    }

    #[test]
    fn test_counts_tasks_like_list_but_bytes_only_unfinished() {
        // 列表：100 个已完成（部分只在历史库里）+ 1 个下载中 → 100/101，进度条只看那 1 个
        let mut units: Vec<_> = (0..60).map(|_| unit(UnitState::Completed, (10, 10))).collect();
        units.extend((0..40).map(|_| SummaryUnit::history(UnitState::Completed)));
        units.push(unit(UnitState::Running, (100, 40)));

        let s = aggregate(&units);
        assert_eq!((s.total, s.completed, s.remaining), (101, 100, 1));
        assert_eq!((s.total_bytes, s.done_bytes), (100, 40));
    }

    #[test]
    fn test_all_finished_has_no_remaining() {
        let units = vec![unit(UnitState::Completed, (10, 10)), unit(UnitState::Failed, (10, 3))];
        let s = aggregate(&units);
        assert_eq!((s.total, s.completed, s.failed, s.remaining), (2, 1, 1, 0));
        assert_eq!(aggregate(&[]), TransferSummary::default());
    }

    #[test]
    fn test_failed_counted_but_bytes_excluded() {
        let units = vec![unit(UnitState::Running, (100, 50)), unit(UnitState::Failed, (1000, 10))];
        let s = aggregate(&units);
        assert_eq!((s.total, s.completed, s.failed, s.remaining), (2, 0, 1, 1));
        assert_eq!((s.total_bytes, s.done_bytes), (100, 50));
    }

    #[test]
    fn test_folder_counts_as_one_task() {
        // 文件夹里有很多文件也只算 1 个任务；速度汇总
        let mut folder = FolderDownload::new("/remote/dir".to_string(), std::path::PathBuf::from("/local/dir"));
        folder.status = FolderStatus::Downloading;
        folder.total_files = 50;
        folder.completed_count = 20;
        folder.total_size = 5000;
        folder.downloaded_size = 2000;
        let mut file = unit(UnitState::Running, (100, 10));
        file.speed = 200;

        let s = aggregate(&[folder_unit(&folder, 300).unwrap(), file]);
        assert_eq!((s.total, s.completed, s.remaining), (2, 0, 2));
        assert_eq!((s.total_bytes, s.done_bytes, s.speed), (5100, 2010, 500));
    }

    #[test]
    fn test_paused_units_counted_but_not_active() {
        let mut paused_a = unit(UnitState::Running, (5000, 2000));
        paused_a.paused = true;
        let mut paused_b = unit(UnitState::Running, (100, 10));
        paused_b.paused = true;

        let s = aggregate(&[paused_a.clone(), paused_b]);
        assert_eq!((s.remaining, s.active), (2, 0));

        let running = unit(UnitState::Running, (100, 0));
        assert_eq!(aggregate(&[paused_a, running]).active, 1);
    }

    #[test]
    fn test_folder_scanning_only_when_status_scanning() {
        let mut f = FolderDownload::new("/remote/dir".to_string(), std::path::PathBuf::from("/local/dir"));
        f.scan_completed = false;

        f.status = FolderStatus::Paused;
        let u = folder_unit(&f, 0).unwrap();
        assert!(u.paused && !u.scanning, "扫描中途暂停的文件夹不应算扫描中");

        f.status = FolderStatus::Scanning;
        let u = folder_unit(&f, 0).unwrap();
        assert!(!u.paused && u.scanning);

        f.status = FolderStatus::Cancelled;
        assert!(folder_unit(&f, 0).is_none());
    }

    #[test]
    fn test_history_folder_units() {
        assert_eq!(history_folder_unit("completed").unwrap().state, UnitState::Completed);
        assert_eq!(history_folder_unit("failed").unwrap().state, UnitState::Failed);
        assert!(history_folder_unit("cancelled").is_none());
    }

    #[test]
    fn test_done_bytes_clamped_to_total() {
        let units = vec![unit(UnitState::Running, (100, 150))];
        assert_eq!(aggregate(&units).done_bytes, 100);
    }

    // ------------------------------------------------------------------
    // 聚合补充：扫描标记、历史文件夹只计数不计字节、跳过字节计入文件夹进度
    // ------------------------------------------------------------------

    #[test]
    fn test_scanning_folder_marks_summary_scanning_only_while_running_unpaused() {
        let mut scanning = FolderDownload::new(
            "/remote/scan".to_string(),
            std::path::PathBuf::from("/local/scan"),
        );
        scanning.status = FolderStatus::Scanning;
        scanning.total_size = 100;
        scanning.downloaded_size = 20;
        let s = aggregate(&[folder_unit(&scanning, 0).unwrap()]);
        assert!(s.scanning);
        assert_eq!((s.remaining, s.active), (1, 1));

        // 暂停中的扫描文件夹：仍算未结束，但不算 active、不再标记 scanning
        scanning.status = FolderStatus::Paused;
        let s = aggregate(&[folder_unit(&scanning, 0).unwrap()]);
        assert!(!s.scanning);
        assert_eq!((s.remaining, s.active), (1, 0));
    }

    #[test]
    fn test_history_units_count_only_and_never_contribute_progress() {
        let mut units = vec![
            SummaryUnit::history(UnitState::Completed),
            SummaryUnit::history(UnitState::Failed),
        ];
        let running = SummaryUnit {
            state: UnitState::Running,
            bytes_total: 80,
            bytes_done: 30,
            speed: 12,
            paused: false,
            scanning: false,
        };
        units.push(running);
        let s = aggregate(&units);
        assert_eq!((s.total, s.completed, s.failed, s.remaining), (3, 1, 1, 1));
        assert_eq!((s.total_bytes, s.done_bytes, s.speed, s.active), (80, 30, 12, 1));
    }

    #[test]
    fn test_folder_skipped_bytes_are_counted_as_done() {
        let mut folder = FolderDownload::new(
            "/remote/skip".to_string(),
            std::path::PathBuf::from("/local/skip"),
        );
        folder.status = FolderStatus::Downloading;
        folder.total_size = 1000;
        folder.downloaded_size = 100;
        folder.skipped_size = 250;
        let u = folder_unit(&folder, 0).unwrap();
        assert_eq!((u.bytes_total, u.bytes_done), (1000, 350));
        let s = aggregate(&[u]);
        assert_eq!((s.total_bytes, s.done_bytes), (1000, 350));
    }

    // ------------------------------------------------------------------
    // DTO 线缆兼容（字段名 / 默认 0 值 / 双向 serde）
    // ------------------------------------------------------------------

    #[test]
    fn summary_dtos_keep_wire_field_names_and_roundtrip() {
        let summary = TasksSummary {
            download: TransferSummary {
                total: 7,
                completed: 3,
                failed: 1,
                remaining: 3,
                active: 2,
                total_bytes: 900,
                done_bytes: 300,
                speed: 42,
                scanning: true,
            },
            upload: TransferSummary::default(),
        };
        let json = serde_json::to_value(&summary).unwrap();
        assert_eq!(
            json,
            serde_json::json!({
                "download": {
                    "total": 7,
                    "completed": 3,
                    "failed": 1,
                    "remaining": 3,
                    "active": 2,
                    "total_bytes": 900,
                    "done_bytes": 300,
                    "speed": 42,
                    "scanning": true
                },
                "upload": {
                    "total": 0,
                    "completed": 0,
                    "failed": 0,
                    "remaining": 0,
                    "active": 0,
                    "total_bytes": 0,
                    "done_bytes": 0,
                    "speed": 0,
                    "scanning": false
                }
            })
        );

        let back: TasksSummary = serde_json::from_value(json).unwrap();
        assert_eq!(back, summary);
    }

    #[test]
    fn default_summary_serializes_as_two_zero_summaries() {
        let json = serde_json::to_value(TasksSummary::default()).unwrap();
        assert_eq!(json["download"]["total"], 0);
        assert_eq!(json["download"]["remaining"], 0);
        assert_eq!(json["download"]["scanning"], false);
        assert_eq!(json["upload"]["total"], 0);
        assert_eq!(json["upload"]["active"], 0);
        assert_eq!(json.as_object().unwrap().len(), 2);
        assert_eq!(json["download"].as_object().unwrap().len(), 9);

        // 缺省字段反序列化：FFI 镜像结构可只传关心的字段
        let partial: TransferSummary = serde_json::from_str(r#"{"total":2,"completed":1}"#).unwrap();
        assert_eq!(partial.total, 2);
        assert_eq!(partial.completed, 1);
        assert_eq!(partial.remaining, 0);
        assert!(!partial.scanning);
    }

    #[test]
    fn aggregate_default_zero_and_clamp_invariant_hold_for_all_units() {
        // 已完成/失败/历史任务绝不贡献未结束字节；done_bytes 永远不超过 total_bytes
        let s = aggregate(&[
            unit(UnitState::Completed, (100, 100)),
            SummaryUnit::history(UnitState::Completed),
            unit(UnitState::Failed, (500, 500)),
            SummaryUnit::history(UnitState::Failed),
            SummaryUnit::history(UnitState::Running),
        ]);
        assert_eq!((s.total, s.completed, s.failed, s.remaining), (5, 2, 2, 1));
        assert_eq!((s.total_bytes, s.done_bytes, s.speed), (0, 0, 0));
        assert!(s.done_bytes <= s.total_bytes);
    }
}
