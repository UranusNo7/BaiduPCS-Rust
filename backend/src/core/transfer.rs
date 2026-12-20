//! 转存任务域 Core 用例（阶段 1 · 切片 7）。
//!
//! 由 `server/handlers/transfer.rs` 的业务编排迁入；handler 只保留 Axum 提取与旧响应映射。
//! 约定：
//! - DTO 可 Serialize/Deserialize，字段名与现有 HTTP 线缆兼容；
//! - 统一返回 `CoreResult<T>`；
//! - 在本文件内用 `impl Core { ... }` 暴露用例方法（内部通过 `self.state()` 访问引擎）。
//!
//! 迁移清单（与 handlers/transfer.rs 对应）：create_transfer / get_all_transfers /
//! get_transfer / delete_transfer / cancel_transfer / preview_share_files /
//! preview_share_dir / cleanup_orphaned_temp_dirs。
//!
//! 错误模型说明（转存域特殊，保持旧 HTTP 语义）：
//! - 本域旧契约**所有**响应都是 HTTP 200 的 `TransferApiResponse<T>`
//!   （`{code, message, data?}`），业务失败不是传输错误；
//! - 因此各用例返回 `CoreResult<TransferApiResponse<T>>`：业务失败（未登录 / 账号不存在 /
//!   管理器未就绪 / 提取码 / 失效 / 空间不足 / 任务不存在 / 删除取消失败 / 清理失败）作为
//!   `Ok(TransferApiResponse { code: 1001..=1009 或 -1, message, data: None })` 返回，
//!   文案与旧 handler 完全一致；
//! - `Err(CoreError)` 只表示 Core 未运行或不可预期的内部失败，HTTP 适配器按旧默认口径映射为
//!   `code = -1`、`message = CoreError.message`。
//! - manager 返回的错误目前仍是字符串；分类在 Core 边界一次性完成并收敛为类型化的
//!   [`TransferBusinessError`]（[`TransferBusinessError::legacy_code`] 映射回旧业务码），
//!   handler / FFI 不再做文本匹配。

use crate::auth::Uid;
use crate::core::{Core, CoreResult};
use crate::server::AppState;
use crate::transfer::manager::{
    CleanupOrphanedResult, CreateTransferRequest as ManagerCreateTransferRequest,
    CreateTransferResponse as ManagerCreateTransferResponse, PreviewShareResult,
};
use crate::transfer::temp_cleanup::OrphanSweepOptions;
use crate::transfer::{ShareKind, SharedFileInfo, TransferStatus, TransferTask};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use tracing::{error, info};

/// 业务成功码。
pub const SUCCESS_CODE: i32 = 0;
/// 未归类失败的旧默认业务码。
pub const GENERIC_ERROR_CODE: i32 = -1;

/// 转存域业务响应码（与旧 `handlers::transfer::error_codes` 常量完全一致）。
pub mod error_codes {
    /// 需要提取码
    pub const NEED_PASSWORD: i32 = 1001;
    /// 提取码错误
    pub const INVALID_PASSWORD: i32 = 1002;
    /// 分享已失效
    pub const SHARE_EXPIRED: i32 = 1003;
    /// 分享不存在
    pub const SHARE_NOT_FOUND: i32 = 1004;
    /// 转存管理器未初始化
    pub const MANAGER_NOT_READY: i32 = 1005;
    /// 任务不存在
    pub const TASK_NOT_FOUND: i32 = 1006;
    /// 网盘空间不足
    pub const INSUFFICIENT_SPACE: i32 = 1007;
    /// 转存失败
    pub const TRANSFER_FAILED: i32 = 1008;
    /// 下载失败
    pub const DOWNLOAD_FAILED: i32 = 1009;
}

/// 类型化的转存业务失败（旧线缆上对应 `TransferApiResponse.code` 1001–1009）。
///
/// 供 FFI / 新宿主直接消费，不必再做字符串匹配；`legacy_code()` 可还原旧数字码。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TransferBusinessError {
    /// 1001：需要提取码
    NeedPassword,
    /// 1002：提取码错误
    InvalidPassword,
    /// 1003：分享已失效
    ShareExpired,
    /// 1004：分享不存在
    ShareNotFound,
    /// 1005：转存管理器未初始化 / 未登录 / 目标账号不存在
    ManagerNotReady,
    /// 1006：任务不存在
    TaskNotFound,
    /// 1007：网盘空间不足
    InsufficientSpace,
    /// 1008：转存失败
    TransferFailed,
    /// 1009：下载失败
    DownloadFailed,
}

impl TransferBusinessError {
    /// 映射回旧 HTTP 业务码（1001–1009）。
    pub fn legacy_code(self) -> i32 {
        match self {
            Self::NeedPassword => error_codes::NEED_PASSWORD,
            Self::InvalidPassword => error_codes::INVALID_PASSWORD,
            Self::ShareExpired => error_codes::SHARE_EXPIRED,
            Self::ShareNotFound => error_codes::SHARE_NOT_FOUND,
            Self::ManagerNotReady => error_codes::MANAGER_NOT_READY,
            Self::TaskNotFound => error_codes::TASK_NOT_FOUND,
            Self::InsufficientSpace => error_codes::INSUFFICIENT_SPACE,
            Self::TransferFailed => error_codes::TRANSFER_FAILED,
            Self::DownloadFailed => error_codes::DOWNLOAD_FAILED,
        }
    }

    /// 从旧数字业务码还原；非 1001–1009 返回 `None`。
    pub fn from_legacy_code(code: i32) -> Option<Self> {
        Some(match code {
            error_codes::NEED_PASSWORD => Self::NeedPassword,
            error_codes::INVALID_PASSWORD => Self::InvalidPassword,
            error_codes::SHARE_EXPIRED => Self::ShareExpired,
            error_codes::SHARE_NOT_FOUND => Self::ShareNotFound,
            error_codes::MANAGER_NOT_READY => Self::ManagerNotReady,
            error_codes::TASK_NOT_FOUND => Self::TaskNotFound,
            error_codes::INSUFFICIENT_SPACE => Self::InsufficientSpace,
            error_codes::TRANSFER_FAILED => Self::TransferFailed,
            error_codes::DOWNLOAD_FAILED => Self::DownloadFailed,
            _ => return None,
        })
    }
}

// ============================================================================
// DTO（与旧 handlers/transfer.rs 的线缆字段名 / 默认值 / 省略规则完全一致）
// ============================================================================

/// API 响应结构（`{code, message, data?}`，HTTP 200）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TransferApiResponse<T> {
    pub code: i32,
    pub message: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub data: Option<T>,
}

impl<T> TransferApiResponse<T> {
    pub fn success(data: T) -> Self {
        Self {
            code: SUCCESS_CODE,
            message: "success".to_string(),
            data: Some(data),
        }
    }

    pub fn error(code: i32, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
            data: None,
        }
    }

    /// 以类型化业务失败构造响应（保留传入的旧文案）。
    pub fn business_error(kind: TransferBusinessError, message: impl Into<String>) -> Self {
        Self::error(kind.legacy_code(), message)
    }
}

/// 创建转存任务请求（`POST /api/v1/transfers`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CreateTransferRequest {
    /// 分享链接
    pub share_url: String,
    /// 提取码（可选）
    pub password: Option<String>,
    /// 网盘保存路径（分享直下模式下可省略，后端自动生成临时目录）
    #[serde(default)]
    pub save_path: String,
    /// 网盘保存目录 fs_id
    #[serde(default)]
    pub save_fs_id: u64,
    /// 是否自动下载（不传使用全局配置）
    pub auto_download: Option<bool>,
    /// 本地下载路径（auto_download=true 时可选）
    pub local_download_path: Option<String>,
    /// 是否为分享直下任务
    /// 分享直下任务会自动创建临时目录，下载完成后自动清理
    #[serde(default)]
    pub is_share_direct_download: bool,
    /// 用户选择的文件 fs_id 列表（可选）
    /// 为空或未提供时转存所有文件（向后兼容）
    #[serde(default)]
    pub selected_fs_ids: Option<Vec<u64>>,
    /// 用户选择的文件完整信息列表（可选）
    /// 前端在文件选择模式下传入，用于后端获取选中文件的名称、大小、类型等信息
    /// 解决子目录选择场景下后端无法从根目录文件列表中匹配到子文件信息的问题
    #[serde(default)]
    pub selected_files: Option<Vec<SharedFileInfo>>,
    /// 显式 owner_uid（多账号场景）
    /// - `Some(uid)` → 在指定账号下创建任务
    /// - `None` → 回退到 `state.active_uid()`
    ///
    /// **字段名兼容**：加 `alias = "owner_uid"`
    /// 兼容前端发送的 `owner_uid` 字段名（前端 transfer.ts 已用此命名）。
    #[serde(default, alias = "owner_uid")]
    pub uid: Option<u64>,
}

/// 创建转存任务响应。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CreateTransferResponse {
    /// 任务 ID（创建成功时返回）
    pub task_id: Option<String>,
    /// 任务状态
    pub status: Option<TransferStatus>,
    /// 是否需要提取码
    pub need_password: bool,
}

/// 转存任务列表查询参数（`GET /api/v1/transfers`）。
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct TransferListQuery {
    /// 过滤：是否为分享直下任务（可选）
    #[serde(default)]
    pub is_share_direct_download: Option<bool>,
    /// 多账号筛选 `?uid=`
    /// - `None` → 跨账号聚合
    /// - `Some(uid)` → 仅该账号
    #[serde(default)]
    pub uid: Option<u64>,
}

/// 转存任务列表响应。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TransferListResponse {
    pub tasks: Vec<TransferTask>,
    pub total: usize,
}

/// 清理孤立目录响应。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CleanupOrphanedResponse {
    /// 成功删除的目录数
    pub deleted_count: usize,
    /// 删除失败的目录路径列表
    pub failed_paths: Vec<String>,
    /// 因属于其他实例而未清理的命名空间数（带 include_foreign=true 才会清理）
    pub foreign_namespace_skipped: usize,
}

/// 手动清理孤立临时目录的查询参数（`POST /api/v1/transfers/cleanup`）。
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct CleanupOrphanedQuery {
    /// 是否连同其他实例命名空间下的目录一起清理
    ///
    /// 同一百度账号挂在多个实例上时，其他实例正在用的目录也会被删，只在用户明确
    /// 确认后传 true。
    #[serde(default)]
    pub include_foreign: bool,
}

/// 预览分享文件请求（`POST /api/v1/transfers/preview`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PreviewShareRequest {
    pub share_url: String,
    pub password: Option<String>,
    /// 页码（从 1 开始，默认 1）
    pub page: Option<u32>,
    /// 每页数量（默认 100）
    pub num: Option<u32>,
}

/// 预览分享文件响应。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PreviewShareResponse {
    pub files: Vec<SharedFileInfo>,
    /// 分享信息（用于后续目录导航，首次预览时返回）
    #[serde(skip_serializing_if = "Option::is_none")]
    pub share_info: Option<PreviewShareInfo>,
}

/// 预览时返回的分享信息（前端缓存后用于目录导航）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PreviewShareInfo {
    pub short_key: String,
    pub shareid: String,
    pub uk: String,
    pub bdstoken: String,
    /// 分享体系类型：`personal` / `apaas`
    ///
    /// 前端只需原样缓存并在子目录导航时回传，不必理解含义。
    pub kind: ShareKind,
    /// 提取码凭据
    ///
    /// 企业版（apaas）的 spwd 不在 Cookie 里，翻子目录必须回传；
    /// 个人版为 randsk，回传只是为了两边一致。
    #[serde(skip_serializing_if = "Option::is_none")]
    pub token: Option<String>,
}

/// 浏览分享子目录请求（`POST /api/v1/transfers/preview/dir`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PreviewShareDirRequest {
    /// 分享短链 ID（如 "1abcDEFg"）
    pub short_key: String,
    /// 分享 ID
    pub shareid: String,
    /// 分享者 UK
    pub uk: String,
    /// CSRF 令牌
    pub bdstoken: String,
    /// 要浏览的目录路径
    pub dir: String,
    /// 页码（从 1 开始，默认 1）
    pub page: Option<u32>,
    /// 每页数量（默认 100）
    pub num: Option<u32>,
    /// 分享体系类型，由前端从预览结果原样回传
    ///
    /// 缺省为个人版：老前端不带这个字段时行为与改动前完全一致。
    #[serde(default)]
    pub kind: ShareKind,
    /// 提取码凭据，由前端从预览结果原样回传（企业版必需）
    #[serde(default)]
    pub token: Option<String>,
}

// ============================================================================
// 纯逻辑 helpers（错误分类 / 归属解析 / 列表聚合 / 响应组装）
// ============================================================================

/// 解析 `effective_uid`：显式 uid 优先，否则回退活跃账号。
fn resolve_effective_uid(active: Option<Uid>, explicit: Option<u64>) -> Option<Uid> {
    match explicit {
        Some(raw) => Some(Uid::new(raw)),
        None => active,
    }
}

/// 是否把本次保存目录记为全局「最近保存目录」：仅当保存到当前活跃账号时。
fn should_remember_recent_dir(active: Option<Uid>, effective: Uid) -> bool {
    active == Some(effective)
}

/// `create_task` 返回 `Ok` 且带 `error` 文案时的旧业务码分类（create_transfer 路径）。
fn classify_create_response_error(err: &str) -> Option<TransferBusinessError> {
    if err.contains("需要密码") || err.contains("需要提取码") {
        Some(TransferBusinessError::NeedPassword)
    } else if err.contains("提取码错误") {
        Some(TransferBusinessError::InvalidPassword)
    } else if err.contains("已失效") {
        Some(TransferBusinessError::ShareExpired)
    } else if err.contains("不存在") {
        Some(TransferBusinessError::ShareNotFound)
    } else if err.contains("空间不足") {
        Some(TransferBusinessError::InsufficientSpace)
    } else {
        None
    }
}

/// `create_task` 返回 `Err` 时的旧业务码分类（注意：旧实现此分支不识别“需要密码”）。
fn classify_create_direct_error(err: &str) -> Option<TransferBusinessError> {
    if err.contains("提取码错误") {
        Some(TransferBusinessError::InvalidPassword)
    } else if err.contains("已失效") {
        Some(TransferBusinessError::ShareExpired)
    } else if err.contains("不存在") {
        Some(TransferBusinessError::ShareNotFound)
    } else if err.contains("空间不足") {
        Some(TransferBusinessError::InsufficientSpace)
    } else {
        None
    }
}

/// `preview_share` 返回 `Err` 时的旧业务码分类（比创建路径多识别英文关键词与 "-9"）。
fn classify_preview_error(err: &str) -> Option<TransferBusinessError> {
    if err.contains("需要密码") || err.contains("need password") || err.contains("需要提取码")
    {
        Some(TransferBusinessError::NeedPassword)
    } else if err.contains("提取码错误") || err.contains("-9") {
        Some(TransferBusinessError::InvalidPassword)
    } else if err.contains("已失效") || err.contains("expired") {
        Some(TransferBusinessError::ShareExpired)
    } else if err.contains("不存在") || err.contains("not found") {
        Some(TransferBusinessError::ShareNotFound)
    } else {
        None
    }
}

/// 分类结果 → 旧错误响应（未识别时 `code = -1`，文案原样保留）。
fn classified_error_response<T>(
    kind: Option<TransferBusinessError>,
    message: String,
) -> TransferApiResponse<T> {
    match kind {
        Some(kind) => TransferApiResponse::business_error(kind, message),
        None => TransferApiResponse::error(GENERIC_ERROR_CODE, message),
    }
}

/// `create_task` 的 `Ok` 响应（含 need_password / error / 成功）→ 旧线缆响应。
fn create_outcome_response(
    response: ManagerCreateTransferResponse,
) -> TransferApiResponse<CreateTransferResponse> {
    if response.need_password {
        return TransferApiResponse::business_error(
            TransferBusinessError::NeedPassword,
            response.error.unwrap_or_else(|| "需要提取码".to_string()),
        );
    }

    if let Some(err) = response.error {
        return classified_error_response(classify_create_response_error(&err), err);
    }

    TransferApiResponse::success(CreateTransferResponse {
        task_id: response.task_id,
        status: response.status,
        need_password: false,
    })
}

/// `create_task` 的 `Err` → 旧线缆响应。
fn create_direct_error_response(err_msg: String) -> TransferApiResponse<CreateTransferResponse> {
    classified_error_response(classify_create_direct_error(&err_msg), err_msg)
}

/// `preview_share` 的 `Err` → 旧线缆响应。
fn preview_error_response(err_msg: String) -> TransferApiResponse<PreviewShareResponse> {
    classified_error_response(classify_preview_error(&err_msg), err_msg)
}

/// 预览结果 → 旧线缆响应（`share_root_path` 不出现在响应里）。
fn preview_response_from_result(result: PreviewShareResult) -> PreviewShareResponse {
    PreviewShareResponse {
        files: result.files,
        share_info: Some(PreviewShareInfo {
            short_key: result.short_key,
            shareid: result.shareid,
            uk: result.uk,
            bdstoken: result.bdstoken,
            kind: result.kind,
            token: result.token,
        }),
    }
}

/// 清理结果 → 旧线缆响应。
///
/// 旧语义：`error` 存在且 `deleted_count == 0` 视为完全失败（`code = -1`）；
/// 部分成功（`deleted_count > 0`）仍返回成功，并带上 `failed_paths` 等字段。
fn cleanup_response(result: CleanupOrphanedResult) -> TransferApiResponse<CleanupOrphanedResponse> {
    if let Some(err) = result.error {
        if result.deleted_count == 0 {
            return TransferApiResponse::error(GENERIC_ERROR_CODE, err);
        }
    }
    TransferApiResponse::success(CleanupOrphanedResponse {
        deleted_count: result.deleted_count,
        failed_paths: result.failed_paths,
        foreign_namespace_skipped: result.foreign_namespace_skipped,
    })
}

/// 跨账号聚合去重：先收内存活跃任务，再收各 manager 全量（含历史重建副本）。
///
/// 先到先得：历史重建副本的 `transferred_count` 是伪造的“全部成功”，必须让
/// 内存里的真实进度先进 `seen`。
fn merge_transfers_live_first(
    live: Vec<TransferTask>,
    all: Vec<TransferTask>,
) -> Vec<TransferTask> {
    let mut merged = Vec::new();
    let mut seen = HashSet::new();
    for task in live {
        if seen.insert(task.id.clone()) {
            merged.push(task);
        }
    }
    for task in all {
        if seen.insert(task.id.clone()) {
            merged.push(task);
        }
    }
    merged
}

/// 列表查询收尾：按 `is_share_direct_download` 过滤，按创建时间降序排序，返回 `(tasks, total)`。
fn finalize_transfer_list(
    mut tasks: Vec<TransferTask>,
    query: &TransferListQuery,
) -> TransferListResponse {
    if let Some(is_share_direct) = query.is_share_direct_download {
        tasks.retain(|task| task.is_share_direct_download == is_share_direct);
    }
    tasks.sort_by(|a, b| b.created_at.cmp(&a.created_at));
    let total = tasks.len();
    TransferListResponse { tasks, total }
}

/// 按 `?uid=` 收集转存任务。
///
/// - `Some(uid)`：仅该账号 manager 内 `owner_uid == uid` 的任务；无 manager 返回空。
/// - `None`：跨账号聚合，live-first 去重（见 [`merge_transfers_live_first`]）。
async fn collect_transfer_tasks(state: &AppState, filter_uid: Option<Uid>) -> Vec<TransferTask> {
    match filter_uid {
        // 共享 manager 必须按 owner_uid 过滤
        Some(uid) => match state.transfer_manager_for(uid) {
            Some(tm) => tm
                .get_all_tasks()
                .await
                .into_iter()
                .filter(|t| t.owner_uid == uid)
                .collect(),
            None => Vec::new(),
        },
        None => {
            let mut live = Vec::new();
            let mut all = Vec::new();
            for (_uid, tm) in state.list_transfer_managers() {
                live.extend(tm.get_live_tasks().await);
            }
            for (_uid, tm) in state.list_transfer_managers() {
                all.extend(tm.get_all_tasks().await);
            }
            merge_transfers_live_first(live, all)
        }
    }
}

// ============================================================================
// 用例
// ============================================================================

/// 创建转存任务（`POST /api/v1/transfers`）。
///
/// 编排顺序（与旧 handler 一致）：
/// 1. `effective_uid = req.uid.or(active_uid)`；两者都缺失 → 1005 “未登录，无法创建转存任务”；
/// 2. 校验目标账号存在于 `account_manager`，不存在 → 1005 “账号 uid={} 不存在”；
/// 3. 取 `effective_uid` 对应的 per-uid `TransferManager`，缺失 → 1005 “转存管理器未初始化，请先登录”；
/// 4. 以 `owner_uid_override = Some(effective_uid)` 创建任务（分享链接 / 提取码 / 保存路径 /
///    自动下载 / 分享直下 / 选择文件 / 多账号归属全部透传），`remember_recent_dir` 仅当
///    `effective_uid == active_uid`；用户手动转存：`is_internal=false`、无同步归属；
/// 5. manager 结果分类为旧业务码（1001–1009 / -1），保留原始文案。
pub async fn create_transfer(
    state: &AppState,
    req: CreateTransferRequest,
) -> CoreResult<TransferApiResponse<CreateTransferResponse>> {
    let active_uid = *state.active_uid.read().await;
    let effective_uid = match resolve_effective_uid(active_uid, req.uid) {
        Some(uid) => uid,
        None => {
            error!("create_transfer: 未登录且无 explicit uid");
            return Ok(TransferApiResponse::business_error(
                TransferBusinessError::ManagerNotReady,
                "未登录，无法创建转存任务",
            ));
        }
    };

    // 校验目标账号存在（锁只包住同步查询，不跨 await 持有）
    let account_exists = {
        let mgr = state.account_manager.lock().await;
        mgr.get_user(effective_uid).is_some()
    };
    if !account_exists {
        error!(
            "create_transfer: 目标账号不存在: uid={}",
            effective_uid.raw()
        );
        return Ok(TransferApiResponse::business_error(
            TransferBusinessError::ManagerNotReady,
            format!("账号 uid={} 不存在", effective_uid.raw()),
        ));
    }

    // 获取目标账号的转存管理器（按 effective_uid 路由 per-uid 池；历史共享 Arc 路径也兼容）
    let transfer_manager = match state.transfer_manager_for(effective_uid) {
        Some(tm) => tm,
        None => {
            error!("转存管理器未初始化（uid={}）", effective_uid.raw());
            return Ok(TransferApiResponse::business_error(
                TransferBusinessError::ManagerNotReady,
                "转存管理器未初始化，请先登录",
            ));
        }
    };

    let create_request = ManagerCreateTransferRequest {
        share_url: req.share_url,
        password: req.password,
        randsk: None,
        prefetched_share: None,
        save_path: req.save_path,
        save_fs_id: req.save_fs_id,
        auto_download: req.auto_download,
        local_download_path: req.local_download_path,
        download_conflict_strategy: None,
        is_share_direct_download: req.is_share_direct_download,
        selected_fs_ids: req.selected_fs_ids,
        selected_files: req.selected_files,
        owner_uid_override: Some(effective_uid),
        // 用户手动转存：非内部任务、无同步归属
        is_internal: false,
        backup_config_id: None,
        // 「最近保存目录」是活跃账号转存对话框的默认位置：跨账号保存不记
        remember_recent_dir: should_remember_recent_dir(active_uid, effective_uid),
    };

    match transfer_manager.create_task(create_request).await {
        Ok(response) => {
            let resp = create_outcome_response(response);
            if resp.code == SUCCESS_CODE {
                let task_id = resp.data.as_ref().and_then(|d| d.task_id.clone());
                info!("转存任务创建成功: task_id={:?}", task_id);
            }
            Ok(resp)
        }
        Err(e) => {
            let err_msg = e.to_string();
            error!("创建转存任务失败: {:?}", err_msg);
            Ok(create_direct_error_response(err_msg))
        }
    }
}

/// 获取转存任务列表（`GET /api/v1/transfers`）。
///
/// - `uid = Some(uid)`：仅该账号（`owner_uid == uid`），无 manager 返回空；
/// - `uid = None`：跨账号聚合，先内存活跃任务后全量（含历史），按任务 ID 去重；
/// - 可选 `is_share_direct_download` 过滤；按 `created_at` 降序；`total` 为过滤后条数。
pub async fn get_all_transfers(
    state: &AppState,
    query: TransferListQuery,
) -> CoreResult<TransferApiResponse<TransferListResponse>> {
    let tasks = collect_transfer_tasks(state, query.uid.map(Uid::new)).await;
    Ok(TransferApiResponse::success(finalize_transfer_list(
        tasks, &query,
    )))
}

/// 获取单个转存任务（`GET /api/v1/transfers/:id`）。
///
/// 先按 task_id 跨账号反查归属 manager，找不到归属回退 active manager；
/// 两者都没有 manager → 1005 “转存管理器未初始化”；任务不在内存 → 1006 “任务不存在”。
pub async fn get_transfer(
    state: &AppState,
    task_id: &str,
) -> CoreResult<TransferApiResponse<TransferTask>> {
    let transfer_manager = match state.find_transfer_manager_for_task(task_id).await {
        Some((_uid, tm)) => tm,
        None => match state.transfer_manager_for_active().await {
            Some(tm) => tm,
            None => {
                return Ok(TransferApiResponse::business_error(
                    TransferBusinessError::ManagerNotReady,
                    "转存管理器未初始化",
                ));
            }
        },
    };

    match transfer_manager.get_task(task_id).await {
        Some(task) => Ok(TransferApiResponse::success(task)),
        None => Ok(TransferApiResponse::business_error(
            TransferBusinessError::TaskNotFound,
            "任务不存在",
        )),
    }
}

/// 删除转存任务（`DELETE /api/v1/transfers/:id`）。
///
/// manager 解析 / 回退语义同 [`get_transfer`]；成功返回 `data = "ok"`，
/// 底层删除失败 → `code = -1` + 原始错误文案。
pub async fn delete_transfer(
    state: &AppState,
    task_id: &str,
) -> CoreResult<TransferApiResponse<String>> {
    info!("删除转存任务: {}", task_id);

    let transfer_manager = match state.find_transfer_manager_for_task(task_id).await {
        Some((_uid, tm)) => tm,
        None => match state.transfer_manager_for_active().await {
            Some(tm) => tm,
            None => {
                return Ok(TransferApiResponse::business_error(
                    TransferBusinessError::ManagerNotReady,
                    "转存管理器未初始化",
                ));
            }
        },
    };

    match transfer_manager.remove_task(task_id).await {
        Ok(()) => {
            info!("转存任务删除成功: {}", task_id);
            Ok(TransferApiResponse::success("ok".to_string()))
        }
        Err(e) => {
            error!("删除转存任务失败: {:?}", e.to_string());
            Ok(TransferApiResponse::error(
                GENERIC_ERROR_CODE,
                e.to_string(),
            ))
        }
    }
}

/// 取消转存任务（`POST /api/v1/transfers/:id/cancel`）。
///
/// manager 解析 / 回退语义同 [`get_transfer`]；成功返回 `data = "ok"`，
/// 底层取消失败 → `code = -1` + 原始错误文案。
pub async fn cancel_transfer(
    state: &AppState,
    task_id: &str,
) -> CoreResult<TransferApiResponse<String>> {
    info!("取消转存任务: {}", task_id);

    let transfer_manager = match state.find_transfer_manager_for_task(task_id).await {
        Some((_uid, tm)) => tm,
        None => match state.transfer_manager_for_active().await {
            Some(tm) => tm,
            None => {
                return Ok(TransferApiResponse::business_error(
                    TransferBusinessError::ManagerNotReady,
                    "转存管理器未初始化",
                ));
            }
        },
    };

    match transfer_manager.cancel_task(task_id).await {
        Ok(()) => {
            info!("转存任务取消成功: {}", task_id);
            Ok(TransferApiResponse::success("ok".to_string()))
        }
        Err(e) => {
            error!("取消转存任务失败: {:?}", e);
            Ok(TransferApiResponse::error(
                GENERIC_ERROR_CODE,
                e.to_string(),
            ))
        }
    }
}

/// 预览分享链接中的文件列表（`POST /api/v1/transfers/preview`，不执行转存）。
///
/// - 无 active manager → 1005 “转存管理器未初始化，请先登录”；
/// - `page` 默认 1，`num` 默认 100；
/// - 成功返回文件列表 + `share_info`（含 `kind` 与 `token`，个人版 randsk / 企业版 apaas spwd）；
/// - 失败按旧规则分类回 1001–1004 / -1，文案保留原始错误。
pub async fn preview_share_files(
    state: &AppState,
    req: PreviewShareRequest,
) -> CoreResult<TransferApiResponse<PreviewShareResponse>> {
    let transfer_manager = match state.transfer_manager_for_active().await {
        Some(tm) => tm,
        None => {
            error!("转存管理器未初始化");
            return Ok(TransferApiResponse::business_error(
                TransferBusinessError::ManagerNotReady,
                "转存管理器未初始化，请先登录",
            ));
        }
    };

    let page = req.page.unwrap_or(1);
    let num = req.num.unwrap_or(100);

    match transfer_manager
        .preview_share(&req.share_url, req.password, page, num)
        .await
    {
        Ok(result) => {
            info!("预览分享文件成功: {} 个文件", result.files.len());
            Ok(TransferApiResponse::success(preview_response_from_result(
                result,
            )))
        }
        Err(e) => {
            let err_msg = e.to_string();
            error!("预览分享文件失败: {}", err_msg);
            Ok(preview_error_response(err_msg))
        }
    }
}

/// 浏览分享链接中指定目录的文件列表（`POST /api/v1/transfers/preview/dir`）。
///
/// - 无 active manager → 1005 “转存管理器未初始化，请先登录”；
/// - `page` 默认 1，`num` 默认 100；
/// - `kind` 缺省为 `Personal`（老前端兼容），`token` 原样透传（企业版 apaas 必需）；
/// - 成功只返回 `files`（`share_info` 省略）；失败统一 `code = -1` + 原始错误文案。
pub async fn preview_share_dir(
    state: &AppState,
    req: PreviewShareDirRequest,
) -> CoreResult<TransferApiResponse<PreviewShareResponse>> {
    let transfer_manager = match state.transfer_manager_for_active().await {
        Some(tm) => tm,
        None => {
            error!("转存管理器未初始化");
            return Ok(TransferApiResponse::business_error(
                TransferBusinessError::ManagerNotReady,
                "转存管理器未初始化，请先登录",
            ));
        }
    };

    let page = req.page.unwrap_or(1);
    let num = req.num.unwrap_or(100);

    match transfer_manager
        .preview_share_dir(
            &req.short_key,
            &req.shareid,
            &req.uk,
            &req.bdstoken,
            &req.dir,
            page,
            num,
            req.kind,
            req.token.as_deref(),
        )
        .await
    {
        Ok(files) => {
            info!(
                "浏览分享子目录成功: {} 个文件, dir={}",
                files.len(),
                req.dir
            );
            Ok(TransferApiResponse::success(PreviewShareResponse {
                files,
                share_info: None,
            }))
        }
        Err(e) => {
            let err_msg = e.to_string();
            error!("浏览分享子目录失败: {}", err_msg);
            Ok(TransferApiResponse::error(GENERIC_ERROR_CODE, err_msg))
        }
    }
}

/// 手动清理孤立的临时目录（`POST /api/v1/transfers/cleanup`）。
///
/// - 无 active manager → 1005 “转存管理器未初始化，请先登录”；
/// - 扫描口径 `OrphanSweepOptions::manual(query.include_foreign)`；
/// - 完全失败（有 error 且 deleted_count == 0）→ `code = -1` + 错误文案；
/// - 部分成功仍返回成功并带 `failed_paths` / `foreign_namespace_skipped`。
pub async fn cleanup_orphaned_temp_dirs(
    state: &AppState,
    query: CleanupOrphanedQuery,
) -> CoreResult<TransferApiResponse<CleanupOrphanedResponse>> {
    info!(
        "手动清理孤立临时目录: include_foreign={}",
        query.include_foreign
    );

    let transfer_manager = match state.transfer_manager_for_active().await {
        Some(tm) => tm,
        None => {
            return Ok(TransferApiResponse::business_error(
                TransferBusinessError::ManagerNotReady,
                "转存管理器未初始化，请先登录",
            ));
        }
    };

    let result = transfer_manager
        .cleanup_orphaned_temp_dirs_with(OrphanSweepOptions::manual(query.include_foreign))
        .await;

    if result.error.is_some() {
        if result.deleted_count > 0 {
            // 部分成功，仍返回成功但包含失败信息
            info!(
                "孤立目录清理部分成功: 删除={}, 失败={}",
                result.deleted_count,
                result.failed_paths.len()
            );
        }
        // deleted_count == 0：完全失败（旧契约：错误响应，不带 failed_paths / skipped 字段）
    } else {
        info!("孤立目录清理成功: 删除={}", result.deleted_count);
    }

    Ok(cleanup_response(result))
}

// ============================================================================
// Core 门面（供 FFI / 后续宿主直接调用；均带 `ensure_running` 守卫）
// ============================================================================

impl Core {
    pub async fn create_transfer(
        &self,
        req: CreateTransferRequest,
    ) -> CoreResult<TransferApiResponse<CreateTransferResponse>> {
        self.ensure_running()?;
        create_transfer(self.state(), req).await
    }

    pub async fn get_all_transfers(
        &self,
        query: TransferListQuery,
    ) -> CoreResult<TransferApiResponse<TransferListResponse>> {
        self.ensure_running()?;
        get_all_transfers(self.state(), query).await
    }

    pub async fn get_transfer(
        &self,
        task_id: &str,
    ) -> CoreResult<TransferApiResponse<TransferTask>> {
        self.ensure_running()?;
        get_transfer(self.state(), task_id).await
    }

    pub async fn delete_transfer(&self, task_id: &str) -> CoreResult<TransferApiResponse<String>> {
        self.ensure_running()?;
        delete_transfer(self.state(), task_id).await
    }

    pub async fn cancel_transfer(&self, task_id: &str) -> CoreResult<TransferApiResponse<String>> {
        self.ensure_running()?;
        cancel_transfer(self.state(), task_id).await
    }

    pub async fn preview_share_files(
        &self,
        req: PreviewShareRequest,
    ) -> CoreResult<TransferApiResponse<PreviewShareResponse>> {
        self.ensure_running()?;
        preview_share_files(self.state(), req).await
    }

    pub async fn preview_share_dir(
        &self,
        req: PreviewShareDirRequest,
    ) -> CoreResult<TransferApiResponse<PreviewShareResponse>> {
        self.ensure_running()?;
        preview_share_dir(self.state(), req).await
    }

    pub async fn cleanup_orphaned_temp_dirs(
        &self,
        query: CleanupOrphanedQuery,
    ) -> CoreResult<TransferApiResponse<CleanupOrphanedResponse>> {
        self.ensure_running()?;
        cleanup_orphaned_temp_dirs(self.state(), query).await
    }
}

// ============================================================================
// 单测：纯逻辑（DTO 线缆兼容 / 业务码映射 / 列表聚合 / 清理结果映射）
// ============================================================================

#[cfg(test)]
mod tests {
    use super::*;

    fn task(id: &str, created_at: i64, is_share_direct_download: bool) -> TransferTask {
        let mut task = TransferTask::new(
            "https://pan.baidu.com/s/1abc".to_string(),
            None,
            "/保存目录".to_string(),
            0,
            false,
            None,
        );
        task.id = id.to_string();
        task.created_at = created_at;
        task.is_share_direct_download = is_share_direct_download;
        task
    }

    // ------------------------------------------------------------------
    // DTO：请求字段 / 默认值 / alias / 往返
    // ------------------------------------------------------------------

    #[test]
    fn create_request_minimal_defaults_match_legacy() {
        let req: CreateTransferRequest =
            serde_json::from_str(r#"{"share_url":"https://pan.baidu.com/s/1abc"}"#).unwrap();
        assert_eq!(req.share_url, "https://pan.baidu.com/s/1abc");
        assert_eq!(req.password, None);
        assert_eq!(req.save_path, "");
        assert_eq!(req.save_fs_id, 0);
        assert_eq!(req.auto_download, None);
        assert_eq!(req.local_download_path, None);
        assert!(!req.is_share_direct_download);
        assert_eq!(req.selected_fs_ids, None);
        assert!(req.selected_files.is_none());
        assert_eq!(req.uid, None);
    }

    #[test]
    fn create_request_accepts_uid_and_owner_uid_alias() {
        let with_uid: CreateTransferRequest =
            serde_json::from_str(r#"{"share_url":"u","uid":42,"save_path":"/a","save_fs_id":7}"#)
                .unwrap();
        assert_eq!(with_uid.uid, Some(42));
        assert_eq!(with_uid.save_path, "/a");
        assert_eq!(with_uid.save_fs_id, 7);

        let with_owner: CreateTransferRequest =
            serde_json::from_str(r#"{"share_url":"u","owner_uid":9}"#).unwrap();
        assert_eq!(with_owner.uid, Some(9));

        let json = serde_json::to_value(&with_uid).unwrap();
        // owner_uid 只是反序列化 alias，序列化只输出 uid
        assert_eq!(json["uid"], 42);
        assert!(json.get("owner_uid").is_none());
        assert_eq!(json["share_url"], "u");
        assert_eq!(json["save_path"], "/a");
        assert_eq!(json["save_fs_id"], 7);
        // 可选字段保持旧线缆字段名并显式输出 null
        assert_eq!(json["password"], serde_json::Value::Null);
        assert_eq!(json["auto_download"], serde_json::Value::Null);
        assert_eq!(json["local_download_path"], serde_json::Value::Null);
        assert_eq!(json["is_share_direct_download"], false);
        assert_eq!(json["selected_fs_ids"], serde_json::Value::Null);
        assert_eq!(json["selected_files"], serde_json::Value::Null);
    }

    #[test]
    fn create_request_roundtrips_full_selection_payload() {
        let raw = r#"{
            "share_url":"https://pan.baidu.com/s/1abc",
            "password":"1234",
            "save_path":"/目标",
            "save_fs_id":99,
            "auto_download":true,
            "local_download_path":"D:/dl",
            "is_share_direct_download":false,
            "selected_fs_ids":[11,22],
            "selected_files":[
                {"fs_id":11,"is_dir":false,"path":"/a.txt","size":3,"name":"a.txt"},
                {"fs_id":22,"is_dir":true,"path":"/sub","size":0,"name":"sub"}
            ],
            "uid":7
        }"#;
        let req: CreateTransferRequest = serde_json::from_str(raw).unwrap();
        assert_eq!(req.password.as_deref(), Some("1234"));
        assert_eq!(req.save_fs_id, 99);
        assert_eq!(req.auto_download, Some(true));
        assert_eq!(req.local_download_path.as_deref(), Some("D:/dl"));
        assert_eq!(req.selected_fs_ids, Some(vec![11, 22]));
        let selected = req.selected_files.as_ref().unwrap();
        assert_eq!(selected.len(), 2);
        assert!(!selected[0].is_dir);
        assert_eq!(selected[0].path, "/a.txt");
        assert!(selected[1].is_dir);
        assert_eq!(req.uid, Some(7));

        let json = serde_json::to_value(&req).unwrap();
        assert_eq!(json["selected_files"][0]["fs_id"], 11);
        assert_eq!(json["selected_files"][0]["path"], "/a.txt");
        assert_eq!(json["selected_files"][1]["is_dir"], true);
        let back: CreateTransferRequest = serde_json::from_value(json).unwrap();
        assert_eq!(back.password, req.password);
        assert_eq!(back.save_path, req.save_path);
        assert_eq!(back.selected_fs_ids, req.selected_fs_ids);
        assert_eq!(back.selected_files.unwrap().len(), 2);
        assert_eq!(back.uid, Some(7));
    }

    #[test]
    fn list_query_and_cleanup_query_keep_defaults() {
        let q: TransferListQuery = serde_json::from_str("{}").unwrap();
        assert_eq!(q.is_share_direct_download, None);
        assert_eq!(q.uid, None);

        let q: TransferListQuery =
            serde_json::from_str(r#"{"is_share_direct_download":true,"uid":8}"#).unwrap();
        assert_eq!(q.is_share_direct_download, Some(true));
        assert_eq!(q.uid, Some(8));
        let json = serde_json::to_value(&q).unwrap();
        assert_eq!(json["is_share_direct_download"], true);
        assert_eq!(json["uid"], 8);
        let back: TransferListQuery = serde_json::from_value(json).unwrap();
        assert_eq!(back.uid, Some(8));

        let q: CleanupOrphanedQuery = serde_json::from_str("{}").unwrap();
        assert!(!q.include_foreign);
        let q: CleanupOrphanedQuery = serde_json::from_str(r#"{"include_foreign":true}"#).unwrap();
        assert!(q.include_foreign);
        let back: CleanupOrphanedQuery =
            serde_json::from_value(serde_json::to_value(&q).unwrap()).unwrap();
        assert!(back.include_foreign);
    }

    #[test]
    fn preview_request_dtos_roundtrip_personal_and_apaas() {
        let req: PreviewShareRequest =
            serde_json::from_str(r#"{"share_url":"https://pan.baidu.com/s/1abc"}"#).unwrap();
        assert_eq!(req.password, None);
        assert_eq!(req.page, None);
        assert_eq!(req.num, None);

        let req: PreviewShareRequest = serde_json::from_str(
            r#"{"share_url":"https://pan.baidu.com/s/1abc","password":"1234","page":2,"num":50}"#,
        )
        .unwrap();
        let json = serde_json::to_value(&req).unwrap();
        assert_eq!(json["page"], 2);
        assert_eq!(json["num"], 50);
        let back: PreviewShareRequest = serde_json::from_value(json).unwrap();
        assert_eq!(back.password.as_deref(), Some("1234"));
        assert_eq!(back.page, Some(2));

        // 老前端不带 kind / token：默认个人版 + None
        let dir: PreviewShareDirRequest = serde_json::from_str(
            r#"{"short_key":"1abc","shareid":"s","uk":"u","bdstoken":"t","dir":"/sub"}"#,
        )
        .unwrap();
        assert_eq!(dir.kind, ShareKind::Personal);
        assert_eq!(dir.token, None);
        assert_eq!(dir.page, None);
        assert_eq!(dir.num, None);
        let json = serde_json::to_value(&dir).unwrap();
        assert_eq!(json["kind"], "personal");
        assert_eq!(json["token"], serde_json::Value::Null);

        // 企业版 apaas：kind + token 原样往返
        let dir: PreviewShareDirRequest = serde_json::from_str(
            r#"{"short_key":"abc","shareid":"s","uk":"u","bdstoken":"","dir":"/sub","page":3,"num":20,"kind":"apaas","token":"spwd"}"#,
        )
        .unwrap();
        assert_eq!(dir.kind, ShareKind::Apaas);
        assert_eq!(dir.token.as_deref(), Some("spwd"));
        assert_eq!(dir.page, Some(3));
        assert_eq!(dir.num, Some(20));
        let json = serde_json::to_value(&dir).unwrap();
        assert_eq!(json["kind"], "apaas");
        assert_eq!(json["token"], "spwd");
        let back: PreviewShareDirRequest = serde_json::from_value(json).unwrap();
        assert_eq!(back.kind, ShareKind::Apaas);
        assert_eq!(back.token.as_deref(), Some("spwd"));
        assert_eq!(back.dir, "/sub");
    }

    // ------------------------------------------------------------------
    // DTO：响应线缆形状 / 省略规则 / 往返
    // ------------------------------------------------------------------

    #[test]
    fn api_response_success_and_error_wire_shapes() {
        let ok = TransferApiResponse::success(42u32);
        assert_eq!(
            serde_json::to_value(&ok).unwrap(),
            serde_json::json!({"code":0,"message":"success","data":42})
        );
        let back: TransferApiResponse<u32> =
            serde_json::from_value(serde_json::to_value(&ok).unwrap()).unwrap();
        assert_eq!(back.code, 0);
        assert_eq!(back.message, "success");
        assert_eq!(back.data, Some(42));

        let err: TransferApiResponse<u32> = TransferApiResponse::error(-1, "boom");
        let json = serde_json::to_value(&err).unwrap();
        assert_eq!(json, serde_json::json!({"code":-1,"message":"boom"}));
        assert!(json.get("data").is_none(), "data=None 必须省略");
        let back: TransferApiResponse<u32> = serde_json::from_value(json).unwrap();
        assert_eq!(back.code, -1);
        assert_eq!(back.data, None);
    }

    #[test]
    fn create_transfer_response_wire_shape_and_roundtrip() {
        let resp = TransferApiResponse::success(CreateTransferResponse {
            task_id: Some("t1".to_string()),
            status: Some(TransferStatus::CheckingShare),
            need_password: false,
        });
        let json = serde_json::to_value(&resp).unwrap();
        assert_eq!(
            json,
            serde_json::json!({
                "code":0,
                "message":"success",
                "data":{"task_id":"t1","status":"checking_share","need_password":false}
            })
        );
        let back: TransferApiResponse<CreateTransferResponse> =
            serde_json::from_value(json).unwrap();
        assert_eq!(
            back.data.unwrap().status,
            Some(TransferStatus::CheckingShare)
        );

        // 失败响应不带 data；成功响应里 task_id/status 仍显式输出 null
        let fail: TransferApiResponse<CreateTransferResponse> =
            TransferApiResponse::error(error_codes::NEED_PASSWORD, "需要提取码");
        assert_eq!(
            serde_json::to_value(&fail).unwrap(),
            serde_json::json!({"code":1001,"message":"需要提取码"})
        );
        let nulls = TransferApiResponse::success(CreateTransferResponse {
            task_id: None,
            status: None,
            need_password: true,
        });
        let json = serde_json::to_value(&nulls).unwrap();
        assert_eq!(
            json["data"],
            serde_json::json!({"task_id":null,"status":null,"need_password":true})
        );
    }

    #[test]
    fn preview_share_response_keeps_optional_share_info_and_token_rules() {
        let files = vec![SharedFileInfo {
            fs_id: 1,
            is_dir: false,
            path: "/a.txt".to_string(),
            size: 3,
            name: "a.txt".to_string(),
        }];

        // 子目录浏览：share_info=None 必须省略
        let dir_resp = TransferApiResponse::success(PreviewShareResponse {
            files: files.clone(),
            share_info: None,
        });
        let json = serde_json::to_value(&dir_resp).unwrap();
        assert_eq!(json["code"], 0);
        assert_eq!(json["data"]["files"][0]["fs_id"], 1);
        assert_eq!(json["data"]["files"][0]["is_dir"], false);
        assert_eq!(json["data"]["files"][0]["path"], "/a.txt");
        assert_eq!(json["data"]["files"][0]["size"], 3);
        assert_eq!(json["data"]["files"][0]["name"], "a.txt");
        assert!(json["data"].get("share_info").is_none());
        let back: TransferApiResponse<PreviewShareResponse> = serde_json::from_value(json).unwrap();
        assert!(back.data.unwrap().share_info.is_none());

        // 个人版：kind=personal，有 randsk token
        let personal = PreviewShareInfo {
            short_key: "1abc".to_string(),
            shareid: "s".to_string(),
            uk: "u".to_string(),
            bdstoken: "t".to_string(),
            kind: ShareKind::Personal,
            token: Some("randsk".to_string()),
        };
        let resp = TransferApiResponse::success(PreviewShareResponse {
            files: files.clone(),
            share_info: Some(personal.clone()),
        });
        let json = serde_json::to_value(&resp).unwrap();
        assert_eq!(json["data"]["share_info"]["short_key"], "1abc");
        assert_eq!(json["data"]["share_info"]["shareid"], "s");
        assert_eq!(json["data"]["share_info"]["uk"], "u");
        assert_eq!(json["data"]["share_info"]["bdstoken"], "t");
        assert_eq!(json["data"]["share_info"]["kind"], "personal");
        assert_eq!(json["data"]["share_info"]["token"], "randsk");
        let back: TransferApiResponse<PreviewShareResponse> = serde_json::from_value(json).unwrap();
        assert_eq!(back.data.unwrap().share_info.unwrap(), personal);

        // 企业版 apaas：kind=apaas + spwd；token=None 时字段省略
        let apaas = PreviewShareInfo {
            kind: ShareKind::Apaas,
            token: Some("spwd".to_string()),
            ..personal.clone()
        };
        let json = serde_json::to_value(&apaas).unwrap();
        assert_eq!(json["kind"], "apaas");
        assert_eq!(json["token"], "spwd");

        let no_token = PreviewShareInfo {
            token: None,
            ..personal
        };
        let json = serde_json::to_value(&no_token).unwrap();
        assert_eq!(json["kind"], "personal");
        assert!(json.get("token").is_none(), "token=None 必须省略");
        let back: PreviewShareInfo = serde_json::from_value(json).unwrap();
        assert_eq!(back.token, None);
    }

    #[test]
    fn list_and_cleanup_response_shapes_roundtrip() {
        let mut t = task("t1", 100, false);
        t.owner_uid = Uid::new(7);
        let list = TransferListResponse {
            tasks: vec![t],
            total: 1,
        };
        let json = serde_json::to_value(&list).unwrap();
        assert_eq!(json["total"], 1);
        assert_eq!(json["tasks"][0]["id"], "t1");
        assert_eq!(json["tasks"][0]["owner_uid"], 7);
        assert_eq!(json["tasks"][0]["status"], "queued");
        let back: TransferListResponse = serde_json::from_value(json).unwrap();
        assert_eq!(back.total, 1);
        assert_eq!(back.tasks[0].id, "t1");
        assert_eq!(back.tasks[0].owner_uid, Uid::new(7));

        let cleanup = CleanupOrphanedResponse {
            deleted_count: 2,
            failed_paths: vec!["/tmp/a".to_string()],
            foreign_namespace_skipped: 1,
        };
        let json = serde_json::to_value(&cleanup).unwrap();
        assert_eq!(
            json,
            serde_json::json!({
                "deleted_count":2,
                "failed_paths":["/tmp/a"],
                "foreign_namespace_skipped":1
            })
        );
        let back: CleanupOrphanedResponse = serde_json::from_value(json).unwrap();
        assert_eq!(back, cleanup);
    }

    // ------------------------------------------------------------------
    // 业务码类型化映射
    // ------------------------------------------------------------------

    #[test]
    fn business_error_maps_to_and_from_legacy_codes() {
        let cases = [
            (
                TransferBusinessError::NeedPassword,
                error_codes::NEED_PASSWORD,
                1001,
            ),
            (
                TransferBusinessError::InvalidPassword,
                error_codes::INVALID_PASSWORD,
                1002,
            ),
            (
                TransferBusinessError::ShareExpired,
                error_codes::SHARE_EXPIRED,
                1003,
            ),
            (
                TransferBusinessError::ShareNotFound,
                error_codes::SHARE_NOT_FOUND,
                1004,
            ),
            (
                TransferBusinessError::ManagerNotReady,
                error_codes::MANAGER_NOT_READY,
                1005,
            ),
            (
                TransferBusinessError::TaskNotFound,
                error_codes::TASK_NOT_FOUND,
                1006,
            ),
            (
                TransferBusinessError::InsufficientSpace,
                error_codes::INSUFFICIENT_SPACE,
                1007,
            ),
            (
                TransferBusinessError::TransferFailed,
                error_codes::TRANSFER_FAILED,
                1008,
            ),
            (
                TransferBusinessError::DownloadFailed,
                error_codes::DOWNLOAD_FAILED,
                1009,
            ),
        ];
        for (kind, constant, expected_code) in cases {
            assert_eq!(constant, expected_code);
            assert_eq!(kind.legacy_code(), expected_code);
            assert_eq!(
                TransferBusinessError::from_legacy_code(expected_code),
                Some(kind)
            );
            // 类型化错误可 serde 往返
            let json = serde_json::to_value(kind).unwrap();
            let back: TransferBusinessError = serde_json::from_value(json).unwrap();
            assert_eq!(back, kind);
        }
        assert_eq!(TransferBusinessError::from_legacy_code(0), None);
        assert_eq!(TransferBusinessError::from_legacy_code(-1), None);
        assert_eq!(TransferBusinessError::from_legacy_code(2001), None);

        // 业务码常量集合与 audit 契约一致
        assert_eq!(error_codes::NEED_PASSWORD, 1001);
        assert_eq!(error_codes::DOWNLOAD_FAILED, 1009);
    }

    #[test]
    fn create_response_error_classification_keeps_legacy_order_and_keywords() {
        assert_eq!(
            classify_create_response_error("需要密码"),
            Some(TransferBusinessError::NeedPassword)
        );
        assert_eq!(
            classify_create_response_error("需要提取码"),
            Some(TransferBusinessError::NeedPassword)
        );
        assert_eq!(
            classify_create_response_error("提取码错误"),
            Some(TransferBusinessError::InvalidPassword)
        );
        assert_eq!(
            classify_create_response_error("分享已失效"),
            Some(TransferBusinessError::ShareExpired)
        );
        assert_eq!(
            classify_create_response_error("分享不存在"),
            Some(TransferBusinessError::ShareNotFound)
        );
        assert_eq!(
            classify_create_response_error("网盘空间不足"),
            Some(TransferBusinessError::InsufficientSpace)
        );
        // 未识别：旧默认 -1
        assert_eq!(classify_create_response_error("网络错误"), None);
        // 创建路径的 Ok(error) 分类不识别英文关键词（与旧 handler 一致）
        assert_eq!(classify_create_response_error("need password"), None);
        assert_eq!(classify_create_response_error("expired"), None);

        assert_eq!(
            create_outcome_response(ManagerCreateTransferResponse {
                task_id: None,
                status: None,
                need_password: true,
                error: Some("需要密码".to_string()),
            })
            .code,
            error_codes::NEED_PASSWORD
        );
        // need_password 且无 error：旧默认文案“需要提取码”
        let resp = create_outcome_response(ManagerCreateTransferResponse {
            task_id: None,
            status: None,
            need_password: true,
            error: None,
        });
        assert_eq!(resp.code, error_codes::NEED_PASSWORD);
        assert_eq!(resp.message, "需要提取码");
        assert!(resp.data.is_none());

        // error 分支保留原始文案
        let resp = create_outcome_response(ManagerCreateTransferResponse {
            task_id: None,
            status: None,
            need_password: false,
            error: Some("提取码错误".to_string()),
        });
        assert_eq!(resp.code, error_codes::INVALID_PASSWORD);
        assert_eq!(resp.message, "提取码错误");
        assert!(resp.data.is_none());

        // 未识别错误：code=-1 + 原文案
        let resp = create_outcome_response(ManagerCreateTransferResponse {
            task_id: None,
            status: None,
            need_password: false,
            error: Some("未知错误".to_string()),
        });
        assert_eq!(resp.code, -1);
        assert_eq!(resp.message, "未知错误");
        assert!(resp.data.is_none());

        // 成功：透传 task_id/status，need_password=false
        let resp = create_outcome_response(ManagerCreateTransferResponse {
            task_id: Some("t1".to_string()),
            status: Some(TransferStatus::CheckingShare),
            need_password: false,
            error: None,
        });
        assert_eq!(resp.code, 0);
        assert_eq!(resp.message, "success");
        let data = resp.data.unwrap();
        assert_eq!(data.task_id.as_deref(), Some("t1"));
        assert_eq!(data.status, Some(TransferStatus::CheckingShare));
        assert!(!data.need_password);
    }

    #[test]
    fn create_direct_error_classification_matches_legacy_branch() {
        // 旧 handler 的 Err 分支不识别“需要密码/需要提取码”
        assert_eq!(classify_create_direct_error("需要密码"), None);
        assert_eq!(classify_create_direct_error("需要提取码"), None);
        assert_eq!(
            classify_create_direct_error("提取码错误"),
            Some(TransferBusinessError::InvalidPassword)
        );
        assert_eq!(
            classify_create_direct_error("已失效"),
            Some(TransferBusinessError::ShareExpired)
        );
        assert_eq!(
            classify_create_direct_error("不存在"),
            Some(TransferBusinessError::ShareNotFound)
        );
        assert_eq!(
            classify_create_direct_error("空间不足"),
            Some(TransferBusinessError::InsufficientSpace)
        );
        assert_eq!(classify_create_direct_error("其他"), None);

        let resp = create_direct_error_response("分享已失效".to_string());
        assert_eq!(resp.code, error_codes::SHARE_EXPIRED);
        assert_eq!(resp.message, "分享已失效");
        let resp = create_direct_error_response("boom".to_string());
        assert_eq!(resp.code, -1);
        assert_eq!(resp.message, "boom");
    }

    #[test]
    fn preview_error_classification_keeps_legacy_keywords() {
        for msg in ["需要密码", "need password", "需要提取码"] {
            assert_eq!(
                classify_preview_error(msg),
                Some(TransferBusinessError::NeedPassword),
                "msg={msg}"
            );
        }
        for msg in ["提取码错误", "errno=-9"] {
            assert_eq!(
                classify_preview_error(msg),
                Some(TransferBusinessError::InvalidPassword),
                "msg={msg}"
            );
        }
        for msg in ["已失效", "share expired"] {
            assert_eq!(
                classify_preview_error(msg),
                Some(TransferBusinessError::ShareExpired),
                "msg={msg}"
            );
        }
        for msg in ["不存在", "share not found"] {
            assert_eq!(
                classify_preview_error(msg),
                Some(TransferBusinessError::ShareNotFound),
                "msg={msg}"
            );
        }
        assert_eq!(classify_preview_error("网络错误"), None);

        let resp = preview_error_response("提取码错误".to_string());
        assert_eq!(resp.code, error_codes::INVALID_PASSWORD);
        assert_eq!(resp.message, "提取码错误");
        assert!(resp.data.is_none());

        let resp = preview_error_response("network down".to_string());
        assert_eq!(resp.code, -1);
        assert_eq!(resp.message, "network down");
    }

    // ------------------------------------------------------------------
    // 归属 / 最近目录 / 预览响应映射
    // ------------------------------------------------------------------

    #[test]
    fn effective_uid_and_remember_recent_dir_rules() {
        let active = Some(Uid::new(1));
        // 显式 uid 优先于 active
        assert_eq!(resolve_effective_uid(active, Some(2)), Some(Uid::new(2)));
        // 无显式 uid 回退 active
        assert_eq!(resolve_effective_uid(active, None), Some(Uid::new(1)));
        // 两者都没有
        assert_eq!(resolve_effective_uid(None, None), None);
        assert_eq!(resolve_effective_uid(None, Some(3)), Some(Uid::new(3)));

        // 仅保存到当前活跃账号才记“最近保存目录”
        assert!(should_remember_recent_dir(active, Uid::new(1)));
        assert!(!should_remember_recent_dir(active, Uid::new(2)));
        assert!(!should_remember_recent_dir(None, Uid::new(1)));
        assert!(!should_remember_recent_dir(None, Uid::new(0)));
    }

    #[test]
    fn preview_response_maps_result_and_hides_share_root_path() {
        let files = vec![SharedFileInfo {
            fs_id: 5,
            is_dir: true,
            path: "/dir".to_string(),
            size: 0,
            name: "dir".to_string(),
        }];

        let personal = preview_response_from_result(PreviewShareResult {
            files: files.clone(),
            short_key: "1abc".to_string(),
            shareid: "s".to_string(),
            uk: "u".to_string(),
            bdstoken: "t".to_string(),
            share_root_path: Some("/私密根路径".to_string()),
            kind: ShareKind::Personal,
            token: Some("randsk".to_string()),
        });
        assert_eq!(personal.files.len(), 1);
        let info = personal.share_info.as_ref().unwrap();
        assert_eq!(info.short_key, "1abc");
        assert_eq!(info.shareid, "s");
        assert_eq!(info.uk, "u");
        assert_eq!(info.bdstoken, "t");
        assert_eq!(info.kind, ShareKind::Personal);
        assert_eq!(info.token.as_deref(), Some("randsk"));
        let json = serde_json::to_value(&personal).unwrap();
        assert!(
            json.get("share_root_path").is_none(),
            "share_root_path 不属于旧预览响应形状"
        );
        assert!(json["share_info"].get("share_root_path").is_none());

        let apaas = preview_response_from_result(PreviewShareResult {
            files: Vec::new(),
            short_key: "xyz".to_string(),
            shareid: "s2".to_string(),
            uk: "u2".to_string(),
            bdstoken: String::new(),
            share_root_path: None,
            kind: ShareKind::Apaas,
            token: Some("spwd".to_string()),
        });
        let info = apaas.share_info.unwrap();
        assert_eq!(info.kind, ShareKind::Apaas);
        assert_eq!(info.token.as_deref(), Some("spwd"));
        assert!(apaas.files.is_empty());
    }

    // ------------------------------------------------------------------
    // 列表聚合：live-first 去重 / 过滤 / 排序
    // ------------------------------------------------------------------

    #[test]
    fn merge_transfers_live_first_keeps_real_progress_over_history_copy() {
        // 同一任务：内存真实进度 3/7，历史重建副本伪造 7/7
        let mut live_task = task("dup", 100, false);
        live_task.transferred_count = 3;
        live_task.total_count = 7;

        let mut history_copy = task("dup", 100, false);
        history_copy.transferred_count = 7;
        history_copy.total_count = 7;

        let history_only = task("hist-only", 50, false);

        let merged = merge_transfers_live_first(
            vec![live_task],
            vec![history_copy, history_only, task("dup", 100, false)],
        );
        assert_eq!(merged.len(), 2);
        assert_eq!(merged[0].id, "dup");
        assert_eq!(merged[0].transferred_count, 3, "必须保留内存里的真实进度");
        assert_eq!(merged[1].id, "hist-only");
    }

    #[test]
    fn merge_transfers_live_first_dedupes_duplicates_within_each_stage() {
        let live_a = task("a", 1, false);
        let live_a_dup = task("a", 1, false);
        let live_b = task("b", 2, false);
        let all_c = task("c", 3, false);
        let all_b = task("b", 2, false);

        let merged = merge_transfers_live_first(
            vec![live_a, live_a_dup, live_b],
            vec![all_c, all_b, task("a", 1, false)],
        );
        let ids: Vec<&str> = merged.iter().map(|t| t.id.as_str()).collect();
        assert_eq!(ids, vec!["a", "b", "c"]);
    }

    #[test]
    fn finalize_transfer_list_filters_sorts_desc_and_counts_total() {
        let tasks = vec![
            task("old", 10, false),
            task("direct", 30, true),
            task("new", 20, false),
            task("direct-old", 5, true),
        ];

        // 无过滤：按创建时间降序，最新在前
        let all = finalize_transfer_list(tasks.clone(), &TransferListQuery::default());
        let ids: Vec<&str> = all.tasks.iter().map(|t| t.id.as_str()).collect();
        assert_eq!(ids, vec!["direct", "new", "old", "direct-old"]);
        assert_eq!(all.total, 4);

        // 只要分享直下
        let only_direct = finalize_transfer_list(
            tasks.clone(),
            &TransferListQuery {
                is_share_direct_download: Some(true),
                uid: None,
            },
        );
        let ids: Vec<&str> = only_direct.tasks.iter().map(|t| t.id.as_str()).collect();
        assert_eq!(ids, vec!["direct", "direct-old"]);
        assert_eq!(only_direct.total, 2);

        // 排除分享直下
        let only_normal = finalize_transfer_list(
            tasks,
            &TransferListQuery {
                is_share_direct_download: Some(false),
                uid: None,
            },
        );
        let ids: Vec<&str> = only_normal.tasks.iter().map(|t| t.id.as_str()).collect();
        assert_eq!(ids, vec!["new", "old"]);
        assert_eq!(only_normal.total, 2);

        // 空列表
        let empty = finalize_transfer_list(
            Vec::new(),
            &TransferListQuery {
                is_share_direct_download: Some(true),
                uid: Some(1),
            },
        );
        assert!(empty.tasks.is_empty());
        assert_eq!(empty.total, 0);
    }

    // ------------------------------------------------------------------
    // 清理结果：完全失败 / 部分成功 / 成功
    // ------------------------------------------------------------------

    #[test]
    fn cleanup_result_maps_total_failure_partial_success_and_success() {
        // 完全失败：error 存在且 deleted_count == 0 → code=-1，只带 message（无 data）
        let failed = cleanup_response(CleanupOrphanedResult {
            deleted_count: 0,
            failed_paths: vec!["/tmp/a".to_string()],
            error: Some("已有清理任务在进行中，请稍后再试".to_string()),
            foreign_namespace_skipped: 3,
        });
        assert_eq!(failed.code, -1);
        assert_eq!(failed.message, "已有清理任务在进行中，请稍后再试");
        assert!(failed.data.is_none());
        let json = serde_json::to_value(&failed).unwrap();
        assert!(json.get("data").is_none());

        // 部分成功：error 存在但 deleted_count > 0 → 仍成功，带失败路径与跳过计数
        let partial = cleanup_response(CleanupOrphanedResult {
            deleted_count: 2,
            failed_paths: vec!["/tmp/b".to_string(), "/tmp/c".to_string()],
            error: Some("部分删除失败".to_string()),
            foreign_namespace_skipped: 4,
        });
        assert_eq!(partial.code, 0);
        assert_eq!(partial.message, "success");
        let data = partial.data.unwrap();
        assert_eq!(data.deleted_count, 2);
        assert_eq!(data.failed_paths, vec!["/tmp/b", "/tmp/c"]);
        assert_eq!(data.foreign_namespace_skipped, 4);

        // 成功：无 error
        let ok = cleanup_response(CleanupOrphanedResult {
            deleted_count: 0,
            failed_paths: Vec::new(),
            error: None,
            foreign_namespace_skipped: 1,
        });
        assert_eq!(ok.code, 0);
        let data = ok.data.unwrap();
        assert_eq!(data.deleted_count, 0);
        assert!(data.failed_paths.is_empty());
        assert_eq!(data.foreign_namespace_skipped, 1);
    }
}
