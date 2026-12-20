//! 文件与网盘域 Core 用例（阶段 1 · 切片 2）。
//!
//! 业务编排从 `server/handlers/file.rs` 原样迁入；HTTP handler 只保留：
//! Axum 提取 → 调用这里的用例 → 把结果 / `CoreError` 映射回旧的 HTTP 200
//! `ApiResponse` 形状（包含原有的 `code`、`message` 与错误文案）。
//!
//! 迁移清单（与 `handlers/file.rs` 的 8 个路由一一对应）：
//! `get_file_list` / `search_files` / `get_download_url` / `delete_files` /
//! `create_folder` / `copy_files` / `move_files` / `rename_file`。
//!
//! 错误类别与旧 `ApiResponse.code` 的对应关系（由 HTTP 适配器映射）：
//! - `InvalidArgument` → code 400（空路径、非法文件名、加密保护、同父目录等校验）
//! - `NotAuthenticated` → code 401（未登录或客户端未初始化）
//! - `Conflict` → code 132（仅删除接口的百度风控 `errno=132`）
//! - `SessionExpired` / `Internal` → code 500；`message` 即旧接口最终展示文案
//!   （例如 `-6` 预热重试后仍失败的 `ERRNO_MINUS6_HINT` 或各操作的“失败: …”前缀）。
//!
//! 说明：只读模式目前仍由 HTTP 只读中间件在路由入口拦截（旧文件域所有错误均以
//! HTTP 200 + `ApiResponse.code` 返回）；本模块不改变该既有语义。
//!
//! 约定：
//! - 对外 DTO 使用 `serde::{Serialize, Deserialize}`，字段名与现有 HTTP 线缆保持兼容；
//! - 统一返回 `CoreResult<T>`；错误类别语义见 `core::error::CoreErrorCode`；
//! - 在本文件内用 `impl Core { ... }` 暴露用例方法（内部通过 `self.state()` 访问引擎）。

use crate::auth::Uid;
use crate::core::{Core, CoreError, CoreResult};
use crate::encryption::EncryptionService;
use crate::netdisk::client::validate_filename;
use crate::netdisk::{
    AuthWidget, FileItem, FileOperationErrorPayload,
    FileOperationFailedItem as NetdiskFileOperationFailedItem, FileOperationItem,
    FileOperationOutcome, FileOperationResultItem, OnDup, RenameItem,
};
use crate::server::AppState;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::time::Duration;
use tracing::{error, info, warn};

/// errno=-6（身份校验失败）在预热重试后仍未恢复时，给用户的可操作提示。
///
/// 多为账号缺少 STOKEN（部分账号百度强制 BDUSS+STOKEN 双凭证）、且无 PTOKEN
/// 无法自动预热出 STOKEN 的场景（见 issue #130）；纯 BDUSS 导入的账号必须重新
/// 导入含 STOKEN 的完整 Cookie 才能恢复。
pub const ERRNO_MINUS6_HINT: &str =
    "账号登录已过期或凭证不完整（errno=-6）。请通过“添加账号”重新扫码登录，或重新导入包含 STOKEN 的完整 Cookie 后重试";

/// 未登录 / 无可用客户端时旧 HTTP 响应的统一业务文案（code=401）。
pub const NOT_LOGGED_IN_MESSAGE: &str = "未登录或客户端未初始化";

// ============================================================================
// 请求 DTO
// ============================================================================

fn default_dir() -> String {
    "/".to_string()
}

fn default_page() -> u32 {
    1
}

fn default_page_size() -> u32 {
    50
}

fn default_order() -> String {
    "name".to_string()
}

fn default_search_num() -> u32 {
    100
}

fn default_recursion() -> i32 {
    1
}

/// 文件列表请求（`GET /api/v1/files`；旧线缆名 `FileListQuery`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FileListRequest {
    /// 目录路径
    #[serde(default = "default_dir")]
    pub dir: String,
    /// 页码
    #[serde(default = "default_page")]
    pub page: u32,
    /// 每页数量
    #[serde(default = "default_page_size")]
    pub page_size: u32,
    /// 排序字段：`name` / `time` / `size`
    #[serde(default = "default_order")]
    pub order: String,
    /// 是否降序
    #[serde(default)]
    pub desc: bool,
    /// 指定账号（跨账号复制 / 移动时浏览目标账号目录）；缺省为活跃账号
    #[serde(default)]
    pub uid: Option<u64>,
}

/// 搜索请求（`GET /api/v1/files/search`；旧线缆名 `SearchQuery`）。
///
/// 搜索按既有语义只走**当前活跃账号**，不接受显式 uid。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SearchFilesRequest {
    /// 搜索关键词
    pub key: String,
    /// 页码
    #[serde(default = "default_page")]
    pub page: u32,
    /// 每页数量
    #[serde(default = "default_search_num")]
    pub num: u32,
    /// 是否递归搜索
    #[serde(default = "default_recursion")]
    pub recursion: i32,
}

/// 下载链接请求（`GET /api/v1/files/download`；旧线缆名 `DownloadUrlQuery`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DownloadUrlRequest {
    /// 文件服务器 ID
    pub fs_id: u64,
    /// 文件路径（必需，用于 Locate 下载）
    pub path: String,
}

/// 删除文件请求（`POST /api/v1/files/delete`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DeleteFilesRequest {
    pub paths: Vec<String>,
}

/// 创建文件夹请求（`POST /api/v1/files/folder`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CreateFolderRequest {
    /// 文件夹路径（必须以 `/` 开头）
    pub path: String,
    /// 指定账号（跨账号复制 / 移动时在目标账号建目录）；缺省为活跃账号
    #[serde(default)]
    pub uid: Option<u64>,
}

/// copy / move 共用请求（旧线缆名 `CopyFilesRequest` / `MoveFilesRequest`）。
///
/// `items` 中每条 item：
/// - `path` 必须以 `/` 开头且非根（拒绝整盘移动）
/// - `dest` 必须以 `/` 开头（无尾斜杠由 helper 归一化）
/// - `newname` 经过 `validate_filename` 校验（Windows 保留名 / 控制字符 / UTF-16 长度 / 非法字符）
///
/// `ondup`：目标已存在同名项时的处理策略（`fail` / `newcopy` / `overwrite`），缺省沿用
/// 百度默认：冲突项保留不动、其余照常完成，结果中逐项列出冲突。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FileOperationRequest {
    pub items: Vec<FileOperationItem>,
    #[serde(default)]
    pub ondup: Option<OnDup>,
}

/// 复制请求（旧线缆名，等价于 [`FileOperationRequest`]）。
pub type CopyFilesRequest = FileOperationRequest;
/// 移动请求（旧线缆名，等价于 [`FileOperationRequest`]）。
pub type MoveFilesRequest = FileOperationRequest;

/// 重命名单个文件请求（`POST /api/v1/files/rename`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RenameFileRequest {
    pub item: RenameItem,
}

// ============================================================================
// 响应 DTO
// ============================================================================

/// 带加密信息的文件项（与旧 `FileItemWithEncryption` 字段、序列化形状完全一致）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FileItemWithEncryption {
    /// 原始文件信息（flatten 展开到顶层）
    #[serde(flatten)]
    pub file: FileItem,
    /// 是否为加密文件（格式匹配且能查到映射）
    pub is_encrypted: bool,
    /// 是否为加密文件夹（UUID 格式；即使查不到映射也仍为 true）
    pub is_encrypted_folder: bool,
    /// 原始文件名（加密文件/加密文件夹显示用）
    #[serde(skip_serializing_if = "Option::is_none")]
    pub original_name: Option<String>,
    /// 原始文件大小（加密文件可能有）
    #[serde(skip_serializing_if = "Option::is_none")]
    pub original_size: Option<u64>,
}

/// 文件列表响应（旧线缆名 `FileListData`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FileListResponse {
    /// 文件列表（带加密信息）
    pub list: Vec<FileItemWithEncryption>,
    /// 当前目录
    pub dir: String,
    /// 页码
    pub page: u32,
    /// 当前页数量（= list.len()）
    pub total: usize,
    /// 是否还有更多数据（当前页条数 >= page_size）
    pub has_more: bool,
}

/// 搜索响应（旧线缆名 `SearchData`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SearchFilesResponse {
    /// 文件列表（带加密信息）
    pub list: Vec<FileItemWithEncryption>,
    /// 是否还有更多
    pub has_more: bool,
}

/// 下载链接响应（旧线缆名 `DownloadUrlData`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DownloadUrlResponse {
    pub fs_id: u64,
    pub url: String,
}

/// 删除文件响应（旧线缆名 `DeleteFilesData`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DeleteFilesResponse {
    pub deleted_count: usize,
    pub failed_paths: Vec<String>,
}

/// 创建文件夹响应（旧线缆名 `CreateFolderData`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CreateFolderResponse {
    pub fs_id: u64,
    pub path: String,
    pub isdir: i32,
}

/// 文件管理操作统一对外 DTO（旧线缆名 `FileOperationOutcomeDto`）。
///
/// 业务结果由 `kind` 字段表达，HTTP status code 始终为 200（仅在系统层错误如客户端未初始化、
/// 序列化失败时使用 5xx）。
///
/// `failed_items` 使用本模块的 [`FileOperationFailedItem`]（字段与
/// `netdisk::FileOperationFailedItem` 完全一致，额外实现 `Deserialize` 供 FFI /
/// 测试往返）；引擎原类型仅在迁移 `From<FileOperationOutcome>` 时使用。
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum FileOperationResponse {
    Success {
        taskid: i64,
        total: u32,
        list: Vec<FileOperationResultItem>,
    },
    Failed {
        message: String,
        taskid: i64,
        #[serde(skip_serializing_if = "Option::is_none")]
        errno: Option<i32>,
        #[serde(skip_serializing_if = "Option::is_none")]
        task_errno: Option<i32>,
        #[serde(skip_serializing_if = "Option::is_none")]
        authwidget: Option<AuthWidget>,
        #[serde(skip_serializing_if = "Option::is_none")]
        verify_scene: Option<i32>,
        still_running: bool,
        /// 逐项失败明细（error_code=-8 为同名冲突）；未列出的项已成功
        failed_items: Vec<FileOperationFailedItem>,
    },
}

/// 逐项失败明细（旧 `netdisk::FileOperationFailedItem` 的可反序列化镜像；字段与 JSON
/// 线缆完全一致：`from` / `to` / `error_code` / `isdir`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FileOperationFailedItem {
    /// 源路径
    pub from: String,
    /// 目标路径
    pub to: String,
    /// 百度逐项错误码（-8 = 目标已存在同名项）
    pub error_code: i32,
    /// 源是否为文件夹
    pub isdir: bool,
}

impl From<NetdiskFileOperationFailedItem> for FileOperationFailedItem {
    fn from(item: NetdiskFileOperationFailedItem) -> Self {
        Self {
            from: item.from,
            to: item.to,
            error_code: item.error_code,
            isdir: item.isdir,
        }
    }
}

impl From<FileOperationOutcome> for FileOperationResponse {
    fn from(o: FileOperationOutcome) -> Self {
        match o {
            FileOperationOutcome::Success(s) => FileOperationResponse::Success {
                taskid: s.taskid,
                total: s.total,
                list: s.list,
            },
            FileOperationOutcome::Failed { message, payload } => FileOperationResponse::Failed {
                message,
                taskid: payload.taskid,
                errno: payload.errno,
                task_errno: payload.task_errno,
                authwidget: payload.authwidget,
                verify_scene: payload.verify_scene,
                still_running: payload.still_running,
                failed_items: payload
                    .failed_items
                    .into_iter()
                    .map(FileOperationFailedItem::from)
                    .collect(),
            },
        }
    }
}

// ============================================================================
// 用例
// ============================================================================

/// 获取文件列表（`GET /api/v1/files`）。
///
/// - 多账号路由：显式 `uid` 优先，否则按 `active_uid` 取客户端（运行时单一真源）；
/// - 目标客户端未入池 → `NotAuthenticated`（旧 `code=401`）；
/// - `errno=-6`（`API error -6`）：对目标账号执行一次 `warmup_for_or_active` 并重试；
///   重试后仍为 `-6` → `SessionExpired`，`message` 为旧的可操作提示；
/// - 成功：叠加加密文件/文件夹映射，`has_more = list.len() >= page_size`。
pub async fn get_file_list(
    state: &AppState,
    req: FileListRequest,
) -> CoreResult<FileListResponse> {
    info!(
        "API: 获取文件列表 dir={}, page={}, uid={:?}",
        req.dir, req.page, req.uid
    );

    // 多账号路由：显式 uid 优先，否则按 active_uid 取客户端（运行时单一真源）
    let target_uid = req.uid.map(Uid::new);
    let client = state
        .client_for_or_active(target_uid)
        .await
        .ok_or_else(|| CoreError::not_authenticated(NOT_LOGGED_IN_MESSAGE))?;

    // 获取文件列表（透传百度支持的排序参数）
    let mut result = client
        .get_file_list_ordered(
            &req.dir,
            req.page,
            req.page_size,
            &req.order,
            req.desc,
        )
        .await;

    // errno=-6（身份校验失败）自愈：预热刷新会话后重试一次
    if let Err(e) = &result {
        if e.to_string().contains("API error -6") {
            warn!("获取文件列表遇到 errno=-6，触发预热重试...");
            match state.warmup_for_or_active(target_uid).await {
                Ok(true) => {
                    if let Some(c) = state.client_for_or_active(target_uid).await {
                        result = c
                            .get_file_list_ordered(
                                &req.dir,
                                req.page,
                                req.page_size,
                                &req.order,
                                req.desc,
                            )
                            .await;
                    }
                }
                Ok(false) => warn!("预热跳过（用户未登录）"),
                Err(warmup_err) => error!("预热失败: {}", warmup_err),
            }
        }
    }

    match result {
        Ok(file_list) => {
            let total = file_list.list.len();
            let has_more = total >= req.page_size as usize;

            let list = decorate_directory_entries(state, file_list.list, &req.dir);
            info!("成功获取 {} 个文件/文件夹, has_more={}", total, has_more);
            Ok(FileListResponse {
                list,
                dir: req.dir,
                page: req.page,
                total,
                has_more,
            })
        }
        Err(e) => {
            error!("获取文件列表失败: {}", e);
            // -6 预热重试后仍失败：给出明确的重登引导，而非晦涩的 errno
            if e.to_string().contains("API error -6") {
                Err(CoreError::session_expired(ERRNO_MINUS6_HINT))
            } else {
                Err(CoreError::internal(format!("获取文件列表失败: {}", e)))
            }
        }
    }
}

/// 搜索文件（`GET /api/v1/files/search`）。
///
/// - 校验：关键词去空白后非空、长度 ≤ 255 字节（非法 → `InvalidArgument`，旧 code=400）；
/// - 仅走 active 账号；无客户端 → `NotAuthenticated`（旧 code=401）；
/// - 不做 `-6` 预热重试（旧行为）；
/// - 合并百度 `list` 与 `contentlist`；仅叠加加密**文件**映射，不查询加密文件夹映射
///   （`is_encrypted_folder` 仅按名称格式与 `isdir` 判定，保持旧搜索响应语义）。
pub async fn search_files(
    state: &AppState,
    req: SearchFilesRequest,
) -> CoreResult<SearchFilesResponse> {
    info!("API: 搜索文件 key={}, page={}", req.key, req.page);

    if req.key.trim().is_empty() {
        return Err(CoreError::invalid_argument("搜索关键词不能为空"));
    }
    if req.key.len() > 255 {
        return Err(CoreError::invalid_argument("搜索关键词过长"));
    }

    // 多账号路由：按 active_uid 取客户端
    let client = state
        .active_client()
        .await
        .ok_or_else(|| CoreError::not_authenticated(NOT_LOGGED_IN_MESSAGE))?;

    let search_result = match client
        .search_files(&req.key, req.page, req.num, req.recursion)
        .await
    {
        Ok(result) => result,
        Err(e) => {
            error!("搜索文件失败: {}", e);
            return Err(CoreError::internal(format!("搜索文件失败: {}", e)));
        }
    };

    let has_more = search_result.has_more == 1;
    // 合并 list 和 contentlist
    let mut file_list = search_result.list;
    file_list.extend(search_result.contentlist);

    let list = decorate_search_entries(state, file_list);
    Ok(SearchFilesResponse { list, has_more })
}

/// 获取下载链接（`GET /api/v1/files/download`）。
///
/// - 仅走 active 账号；无客户端 → `NotAuthenticated`（旧 code=401）；
/// - 默认取第一个链接（index 0）；请求失败 → `Internal`（旧 code=500，
///   message 前缀 `获取下载链接失败: `）。
pub async fn get_download_url(
    state: &AppState,
    req: DownloadUrlRequest,
) -> CoreResult<DownloadUrlResponse> {
    info!("API: 获取下载链接 fs_id={}, path={}", req.fs_id, req.path);

    // 多账号路由：按 active_uid 取客户端
    let client = state
        .active_client()
        .await
        .ok_or_else(|| CoreError::not_authenticated(NOT_LOGGED_IN_MESSAGE))?;

    // 获取下载链接（使用文件路径）；默认使用第一个链接（索引 0）
    match client.get_download_url(&req.path, 0).await {
        Ok(url) => {
            info!("成功获取下载链接");
            Ok(DownloadUrlResponse {
                fs_id: req.fs_id,
                url,
            })
        }
        Err(e) => {
            error!("获取下载链接失败: {}", e);
            Err(CoreError::internal(format!("获取下载链接失败: {}", e)))
        }
    }
}

/// 删除文件（`POST /api/v1/files/delete`）。
///
/// - 校验：路径列表非空、每条均以 `/` 开头（`InvalidArgument`，旧 code=400）；
/// - 仅走 active 账号；无客户端 → `NotAuthenticated`（旧 code=401）；
/// - 首次调用返回 `Err(e)` → `Internal("删除文件失败: {e}")`（旧 code=500）；
/// - 业务响应 `errno=-6`：`trigger_warmup` 后重试一次；重试请求本身 `Err` →
///   `Internal("删除文件失败（已重试）: {e}")`；重试后仍 `-6` → `SessionExpired`
///   附带旧提示；`errno=132` → `Conflict(msg)`（HTTP 适配器还原业务 code=132）；
///   其它失败 → `Internal(msg)`（旧 code=500，`msg = error.unwrap_or("删除失败")`）；
/// - 成功：保持旧行为等待 1 秒（百度异步删除生效窗口），返回 `deleted_count`、
///   `failed_paths`。
pub async fn delete_files(
    state: &AppState,
    req: DeleteFilesRequest,
) -> CoreResult<DeleteFilesResponse> {
    info!("API: 删除文件 paths={:?}", req.paths);

    if req.paths.is_empty() {
        return Err(CoreError::invalid_argument("路径列表不能为空"));
    }
    if let Some(p) = req.paths.iter().find(|p| !p.starts_with('/')) {
        return Err(CoreError::invalid_argument(format!(
            "路径必须以 / 开头: {}",
            p
        )));
    }

    // 多账号路由：按 active_uid 取客户端
    let client = state
        .active_client()
        .await
        .ok_or_else(|| CoreError::not_authenticated(NOT_LOGGED_IN_MESSAGE))?;

    let mut response = match client.delete_files_chunked(&req.paths).await {
        Ok(r) => r,
        Err(e) => {
            error!("删除文件失败: {}", e);
            return Err(CoreError::internal(format!("删除文件失败: {}", e)));
        }
    };

    // errno=-6（身份校验失败）自愈：预热刷新会话后重试一次。
    // 注意：API 层错误（含 -6）由 delete_files 以 Ok(failure_with_errno) 返回，
    // 因此必须在这里判断 response.errno，而不是上面的 Err 分支。
    if !response.success && response.errno == Some(-6) {
        warn!("删除文件遇到 errno=-6，触发预热重试...");
        match state.trigger_warmup().await {
            Ok(true) => {
                if let Some(c) = state.active_client().await {
                    match c.delete_files_chunked(&req.paths).await {
                        Ok(r) => response = r,
                        Err(retry_err) => {
                            error!("预热重试后仍失败: {}", retry_err);
                            return Err(CoreError::internal(format!(
                                "删除文件失败（已重试）: {}",
                                retry_err
                            )));
                        }
                    }
                }
            }
            Ok(false) => warn!("预热跳过（用户未登录）"),
            Err(warmup_err) => error!("预热失败: {}", warmup_err),
        }
    }

    if response.success {
        // 百度异步删除，等待 1 秒让服务端完成处理，避免前端刷新时文件仍在
        tokio::time::sleep(Duration::from_secs(1)).await;
        info!("成功删除 {} 个文件", response.deleted_count);
        Ok(DeleteFilesResponse {
            deleted_count: response.deleted_count,
            failed_paths: response.failed_paths,
        })
    } else if response.errno == Some(-6) {
        // -6 预热重试后仍失败：给出明确的重登引导，而非晦涩的 errno
        Err(CoreError::session_expired(ERRNO_MINUS6_HINT))
    } else {
        let msg = response.error.unwrap_or_else(|| "删除失败".to_string());
        // errno=132 透传给前端，让前端弹出明确的安全验证引导。
        if response.errno == Some(132) {
            Err(CoreError::conflict(msg))
        } else {
            Err(CoreError::internal(msg))
        }
    }
}

/// 创建文件夹（`POST /api/v1/files/folder`）。
///
/// - 校验：路径必须以 `/` 开头（`InvalidArgument`，旧 code=400）；
/// - 显式 `uid` 优先，否则 active；目标 client 缺失 → `NotAuthenticated`（旧 code=401）；
/// - 首次错误文本含 `errno=-6`：`warmup_for_or_active` 成功后重试一次；
///   重试请求 `Err` → `Internal("创建文件夹失败（已重试）: {e}")`（旧 code=500）；
///   重试成功 → 返回 `fs_id/path/isdir`；预热跳过/失败或预热后无 client → 按原始错误
///   返回 `Internal("创建文件夹失败: {e_original}")`；
/// - 非 `-6` 原始错误 → `Internal("创建文件夹失败: {e}")`（旧 code=500）。
pub async fn create_folder(
    state: &AppState,
    req: CreateFolderRequest,
) -> CoreResult<CreateFolderResponse> {
    info!("API: 创建文件夹 path={}", req.path);

    // 验证路径格式
    if !req.path.starts_with('/') {
        return Err(CoreError::invalid_argument("路径必须以 / 开头"));
    }

    // 多账号路由：显式 uid 优先，否则按 active_uid 取客户端
    let target_uid = req.uid.map(Uid::new);
    let client = state
        .client_for_or_active(target_uid)
        .await
        .ok_or_else(|| CoreError::not_authenticated(NOT_LOGGED_IN_MESSAGE))?;

    // 创建文件夹
    match client.create_folder(&req.path).await {
        Ok(response) => {
            let data = CreateFolderResponse {
                fs_id: response.fs_id,
                path: response.path,
                isdir: response.isdir,
            };
            info!("成功创建文件夹: fs_id={}", data.fs_id);
            Ok(data)
        }
        Err(e) => {
            let error_msg = e.to_string();

            // 检查是否是 errno=-6，需要预热重试
            if error_msg.contains("errno=-6") {
                warn!("创建文件夹遇到 errno=-6，触发预热重试...");

                // 触发预热
                match state.warmup_for_or_active(target_uid).await {
                    Ok(true) => {
                        info!("预热成功，重试创建文件夹...");
                        // 重新获取客户端（预热后 cookies 已刷新）
                        if let Some(c) = state.client_for_or_active(target_uid).await {
                            match c.create_folder(&req.path).await {
                                Ok(response) => {
                                    let data = CreateFolderResponse {
                                        fs_id: response.fs_id,
                                        path: response.path,
                                        isdir: response.isdir,
                                    };
                                    info!("预热重试成功，创建文件夹: fs_id={}", data.fs_id);
                                    return Ok(data);
                                }
                                Err(retry_err) => {
                                    error!("预热重试后仍失败: {}", retry_err);
                                    return Err(CoreError::internal(format!(
                                        "创建文件夹失败（已重试）: {}",
                                        retry_err
                                    )));
                                }
                            }
                        }
                    }
                    Ok(false) => {
                        warn!("预热跳过（用户未登录）");
                    }
                    Err(warmup_err) => {
                        error!("预热失败: {}", warmup_err);
                    }
                }
            }

            error!("创建文件夹失败: {}", e);
            Err(CoreError::internal(format!("创建文件夹失败: {}", e)))
        }
    }
}

/// 批量复制文件（`POST /api/v1/files/copy`）。
///
/// - 校验（空 items、逐项路径/文件名/加密保护、copy 同父同名）→ `InvalidArgument`
///   （旧 code=400，文案保持原样）；
/// - 仅 active 账号；无客户端 → `NotAuthenticated`（旧 code=401）；
/// - 请求本身 `Err(e)` → `Internal("复制文件失败: {e}")`（旧 code=500）；
/// - 业务失败（`Failed`）仍是 `Ok(FileOperationResponse::Failed{..})`（旧响应为
///   HTTP 200 + `ApiResponse::success`），只有 `errno/task_errno ∈ {-6,111}` 时才
///   `trigger_warmup` 并重试一次；重试本身 `Err` / 无客户端 / 预热跳过或失败 → 保留
///   **原始**失败结果（旧行为）；重试返回的新 `Outcome` 即使失败也作为最终结果。
pub async fn copy_files(
    state: &AppState,
    request: FileOperationRequest,
) -> CoreResult<FileOperationResponse> {
    info!(
        "API: 复制文件 items.len={} ondup={:?}",
        request.items.len(),
        request.ondup
    );
    if request.items.is_empty() {
        return Err(CoreError::invalid_argument("items 不能为空"));
    }

    // 归一化 + 校验
    let mut normalized: Vec<FileOperationItem> = Vec::with_capacity(request.items.len());
    for raw in &request.items {
        match normalize_copy_move_item(raw) {
            Ok(item) => normalized.push(item),
            Err(msg) => return Err(CoreError::invalid_argument(msg)),
        }
    }

    // copy 专属校验：拒绝「同父目录 + 同名」（百度 filemanager 会返回 errno=-8 文件已存在）
    // 允许「同父目录 + 改名」以保留副本创建语义。
    for item in &normalized {
        if let Err(msg) =
            ensure_copy_not_same_parent_same_name(&item.path, &item.dest, &item.newname)
        {
            return Err(CoreError::invalid_argument(msg));
        }
    }

    // 多账号路由：按 active_uid 取客户端
    let client = state
        .active_client()
        .await
        .ok_or_else(|| CoreError::not_authenticated(NOT_LOGGED_IN_MESSAGE))?;

    let outcome = match client.copy_files(&normalized, request.ondup).await {
        Ok(o) => o,
        Err(e) => {
            error!("复制文件请求失败: {}", e);
            return Err(CoreError::internal(format!("复制文件失败: {}", e)));
        }
    };

    // 失败时按需 warmup 重试一次
    let final_outcome = if let FileOperationOutcome::Failed { ref payload, .. } = outcome {
        if should_retry_after_warmup(payload) {
            warn!(
                "复制文件遇到会话过期类错误（errno={:?}, task_errno={:?}），触发 warmup 重试",
                payload.errno, payload.task_errno
            );
            match state.trigger_warmup().await {
                Ok(true) => match state.active_client().await {
                    Some(c2) => match c2.copy_files(&normalized, request.ondup).await {
                        Ok(o2) => o2,
                        Err(retry_err) => {
                            error!("warmup 重试后仍失败: {}", retry_err);
                            outcome
                        }
                    },
                    None => outcome,
                },
                Ok(false) => {
                    warn!("warmup 跳过（用户未登录）");
                    outcome
                }
                Err(warmup_err) => {
                    error!("warmup 失败: {}", warmup_err);
                    outcome
                }
            }
        } else {
            outcome
        }
    } else {
        outcome
    };

    Ok(final_outcome.into())
}

/// 批量移动文件（`POST /api/v1/files/move`）。
///
/// 校验与重试编排同 [`copy_files`]，但多两条 move 专属校验：
/// `ensure_not_move_into_self` 与 `ensure_move_not_same_parent`（顺序与旧 handler 一致）；
/// 系统错误 message 前缀为 `移动文件失败: ` / `移动文件请求失败`（日志）。
pub async fn move_files(
    state: &AppState,
    request: FileOperationRequest,
) -> CoreResult<FileOperationResponse> {
    info!(
        "API: 移动文件 items.len={} ondup={:?}",
        request.items.len(),
        request.ondup
    );
    if request.items.is_empty() {
        return Err(CoreError::invalid_argument("items 不能为空"));
    }

    let mut normalized: Vec<FileOperationItem> = Vec::with_capacity(request.items.len());
    for raw in &request.items {
        match normalize_copy_move_item(raw) {
            Ok(item) => normalized.push(item),
            Err(msg) => return Err(CoreError::invalid_argument(msg)),
        }
    }

    // move 专属校验：
    //   1) 不允许把目录移到自身或自身子目录（百度 API 会返回不可恢复错误）
    //   2) 不允许目标父目录 == 源父目录（同目录改名走 rename 接口，move 通道不应承担）
    for item in &normalized {
        if let Err(msg) = ensure_not_move_into_self(&item.path, &item.dest) {
            return Err(CoreError::invalid_argument(msg));
        }
        if let Err(msg) = ensure_move_not_same_parent(&item.path, &item.dest) {
            return Err(CoreError::invalid_argument(msg));
        }
    }

    // 多账号路由：按 active_uid 取客户端
    let client = state
        .active_client()
        .await
        .ok_or_else(|| CoreError::not_authenticated(NOT_LOGGED_IN_MESSAGE))?;

    let outcome = match client.move_files(&normalized, request.ondup).await {
        Ok(o) => o,
        Err(e) => {
            error!("移动文件请求失败: {}", e);
            return Err(CoreError::internal(format!("移动文件失败: {}", e)));
        }
    };

    let final_outcome = if let FileOperationOutcome::Failed { ref payload, .. } = outcome {
        if should_retry_after_warmup(payload) {
            warn!(
                "移动文件遇到会话过期类错误（errno={:?}, task_errno={:?}），触发 warmup 重试",
                payload.errno, payload.task_errno
            );
            match state.trigger_warmup().await {
                Ok(true) => match state.active_client().await {
                    Some(c2) => match c2.move_files(&normalized, request.ondup).await {
                        Ok(o2) => o2,
                        Err(retry_err) => {
                            error!("warmup 重试后仍失败: {}", retry_err);
                            outcome
                        }
                    },
                    None => outcome,
                },
                Ok(false) => {
                    warn!("warmup 跳过（用户未登录）");
                    outcome
                }
                Err(warmup_err) => {
                    error!("warmup 失败: {}", warmup_err);
                    outcome
                }
            }
        } else {
            outcome
        }
    } else {
        outcome
    };

    Ok(final_outcome.into())
}

/// 重命名单个文件（`POST /api/v1/files/rename`）。
///
/// 校验顺序与旧 handler 完全一致：
/// `normalize_path(item.path)` → 非根 → `id != 0` → `validate_filename(newname)` →
/// 源 leaf 与目标名均不得为加密命名（`ensure_rename_not_encrypted`）。
/// 校验失败 → `InvalidArgument`（旧 code=400）。
///
/// 之后：仅 active 账号；无客户端 → `NotAuthenticated`（旧 code=401）；
/// 请求 `Err(e)` → `Internal("重命名失败: {e}")`（旧 code=500）；
/// 业务失败且 `errno/task_errno ∈ {-6,111}` 时 warmup 后以 owned `RenameItem` 重试一次；
/// 重试失败/不可用 → 保留原始 outcome（同 copy/move）。
pub async fn rename_file(
    state: &AppState,
    request: RenameFileRequest,
) -> CoreResult<FileOperationResponse> {
    info!(
        "API: 重命名 path={} newname={} id={}",
        request.item.path, request.item.newname, request.item.id
    );

    // 归一化 + 双层加密保护 + 文件名校验
    let path = normalize_path(&request.item.path).map_err(CoreError::invalid_argument)?;
    if is_root(&path) {
        return Err(CoreError::invalid_argument("源路径不能为根目录"));
    }
    // 拒绝 fs_id == 0：百度 filemanager rename 接口对 id=0 的行为不可预期，提前拦截
    if request.item.id == 0 {
        return Err(CoreError::invalid_argument("fs_id 不能为 0"));
    }
    if let Err(msg) = validate_filename(&request.item.newname) {
        return Err(CoreError::invalid_argument(msg));
    }
    let src_leaf = path.rsplit('/').find(|s| !s.is_empty()).unwrap_or("");
    if let Err(msg) = ensure_rename_not_encrypted(src_leaf, &request.item.newname) {
        return Err(CoreError::invalid_argument(msg));
    }

    let item = RenameItem {
        path,
        newname: request.item.newname.clone(),
        id: request.item.id,
    };

    // 多账号路由：按 active_uid 取客户端
    let client = state
        .active_client()
        .await
        .ok_or_else(|| CoreError::not_authenticated(NOT_LOGGED_IN_MESSAGE))?;

    // 首次调用：传 clone 副本，保留 owned `item` 用于潜在 warmup 重试
    let outcome = match client.rename_file(item.clone()).await {
        Ok(o) => o,
        Err(e) => {
            error!("重命名请求失败: {}", e);
            return Err(CoreError::internal(format!("重命名失败: {}", e)));
        }
    };

    let final_outcome = if let FileOperationOutcome::Failed { ref payload, .. } = outcome {
        if should_retry_after_warmup(payload) {
            warn!(
                "重命名遇到会话过期类错误（errno={:?}, task_errno={:?}），触发 warmup 重试",
                payload.errno, payload.task_errno
            );
            match state.trigger_warmup().await {
                Ok(true) => match state.active_client().await {
                    // 重试用 owned item（首次传的是克隆，item 仍在作用域内）
                    Some(c2) => match c2.rename_file(item).await {
                        Ok(o2) => o2,
                        Err(retry_err) => {
                            error!("warmup 重试后仍失败: {}", retry_err);
                            outcome
                        }
                    },
                    None => outcome,
                },
                Ok(false) => {
                    warn!("warmup 跳过（用户未登录）");
                    outcome
                }
                Err(warmup_err) => {
                    error!("warmup 失败: {}", warmup_err);
                    outcome
                }
            }
        } else {
            outcome
        }
    } else {
        outcome
    };

    Ok(final_outcome.into())
}

// ============================================================================
// 加密映射辅助
// ============================================================================

/// 判断文件名是否为加密文件格式
fn is_encrypted_filename(filename: &str) -> bool {
    EncryptionService::is_encrypted_filename(filename)
}

/// 判断文件夹名是否为加密文件夹格式
fn is_encrypted_folder_name(folder_name: &str) -> bool {
    EncryptionService::is_encrypted_folder_name(folder_name)
}

/// 批量查询加密文件映射（直接使用 AppState 中的 snapshot_manager，无需依赖自动备份管理器；
/// 查询出错时仅告警并返回空映射，保持旧行为）。
fn query_encryption_mappings(
    state: &AppState,
    encrypted_names: &[String],
) -> HashMap<String, (String, u64)> {
    if encrypted_names.is_empty() {
        return HashMap::new();
    }

    info!("查询加密映射，文件名列表: {:?}", encrypted_names);

    // 直接使用 AppState 中的 snapshot_manager
    match state.snapshot_manager.find_by_encrypted_names(encrypted_names) {
        Ok(snapshots) => {
            info!("查询到 {} 条加密映射记录", snapshots.len());
            snapshots
                .into_iter()
                .map(|s| (s.encrypted_name, (s.original_name, s.file_size)))
                .collect()
        }
        Err(e) => {
            warn!("查询加密映射失败: {}", e);
            HashMap::new()
        }
    }
}

/// 批量查询加密文件夹映射（按父目录匹配）；查询出错时忽略该项，保持旧行为。
fn query_folder_mappings(
    state: &AppState,
    parent_path: &str,
    encrypted_folder_names: &[String],
) -> HashMap<String, String> {
    if encrypted_folder_names.is_empty() {
        return HashMap::new();
    }

    info!(
        "查询文件夹映射，父路径: {}, 文件夹列表: {:?}",
        parent_path, encrypted_folder_names
    );

    let mut result = HashMap::new();

    // 遍历所有加密文件夹名，查找映射
    for encrypted_name in encrypted_folder_names {
        // 查询所有配置的映射（返回 EncryptionSnapshot）
        if let Ok(snapshots) = state
            .backup_record_manager
            .get_all_folder_mappings_by_encrypted_name(encrypted_name)
        {
            for snapshot in snapshots {
                // original_path 存储的是父路径
                if snapshot.original_path == parent_path {
                    result.insert(encrypted_name.clone(), snapshot.original_name);
                    break;
                }
            }
        }
    }

    info!("查询到 {} 条文件夹映射记录", result.len());
    result
}

/// 为目录列表叠加加密文件/文件夹信息（与旧 `get_file_list` 映射逻辑逐分支一致）。
fn decorate_directory_entries(
    state: &AppState,
    files: Vec<FileItem>,
    parent_dir: &str,
) -> Vec<FileItemWithEncryption> {
    // 筛选出加密文件名（UUID.dat 格式）
    let encrypted_names: Vec<String> = files
        .iter()
        .filter(|f| is_encrypted_filename(&f.server_filename))
        .map(|f| f.server_filename.clone())
        .collect();

    // 筛选出加密文件夹名（纯 UUID 格式）
    let encrypted_folder_names: Vec<String> = files
        .iter()
        .filter(|f| f.isdir == 1 && is_encrypted_folder_name(&f.server_filename))
        .map(|f| f.server_filename.clone())
        .collect();

    // 批量查询加密文件映射
    let encryption_map = query_encryption_mappings(state, &encrypted_names);

    // 批量查询加密文件夹映射
    let folder_map = query_folder_mappings(state, parent_dir, &encrypted_folder_names);

    // 构建带加密信息的文件列表
    files
        .into_iter()
        .map(|file| {
            // 检查是否为加密文件夹
            let (is_encrypted_folder, folder_original_name) =
                if file.isdir == 1 && is_encrypted_folder_name(&file.server_filename) {
                    match folder_map.get(&file.server_filename) {
                        Some(name) => (true, Some(name.clone())),
                        None => (true, None), // 是加密格式但找不到映射
                    }
                } else {
                    (false, None)
                };

            // 检查是否为加密文件
            let (is_encrypted, original_name, original_size) =
                if is_encrypted_filename(&file.server_filename) {
                    match encryption_map.get(&file.server_filename) {
                        Some((name, size)) => (true, Some(name.clone()), Some(*size)),
                        None => (false, None, None),
                    }
                } else {
                    (false, None, None)
                };

            // 如果是加密文件夹，使用文件夹的原始名
            let final_original_name = if is_encrypted_folder {
                folder_original_name
            } else {
                original_name
            };

            FileItemWithEncryption {
                file,
                is_encrypted,
                is_encrypted_folder,
                original_name: final_original_name,
                original_size,
            }
        })
        .collect()
}

/// 为搜索结果叠加加密信息（与旧 `search_files` 一致：只查加密文件映射，
/// 不按父目录解析加密文件夹原始名）。
fn decorate_search_entries(
    state: &AppState,
    files: Vec<FileItem>,
) -> Vec<FileItemWithEncryption> {
    // 处理加密信息
    let encrypted_names: Vec<String> = files
        .iter()
        .filter(|f| is_encrypted_filename(&f.server_filename))
        .map(|f| f.server_filename.clone())
        .collect();

    let encryption_map = query_encryption_mappings(state, &encrypted_names);

    files
        .into_iter()
        .map(|file| {
            let (is_encrypted, original_name, original_size) =
                if is_encrypted_filename(&file.server_filename) {
                    match encryption_map.get(&file.server_filename) {
                        Some((name, size)) => (true, Some(name.clone()), Some(*size)),
                        None => (false, None, None),
                    }
                } else {
                    (false, None, None)
                };

            let is_encrypted_folder =
                file.isdir == 1 && is_encrypted_folder_name(&file.server_filename);

            FileItemWithEncryption {
                file,
                is_encrypted,
                is_encrypted_folder,
                original_name,
                original_size,
            }
        })
        .collect()
}

// ============================================================================
// 路径 / 加密命名 / 重试判定校验辅助（原 handler 内实现，测试一并迁入）
// ============================================================================

/// 路径归一化：去除尾斜杠（除根路径），并做最简单的非空检查
///
/// 注意：本函数不做 `.` / `..` 合并，调用方应保证 `path` 来自客户端真实文件路径，
/// 而非用户拼接的相对路径。
fn normalize_path(p: &str) -> Result<String, String> {
    if p.is_empty() {
        return Err("路径不能为空".to_string());
    }
    if !p.starts_with('/') {
        return Err(format!("路径必须以 / 开头: {}", p));
    }
    if p == "/" {
        return Ok("/".to_string());
    }
    // 去除尾斜杠
    let trimmed = p.trim_end_matches('/');
    if trimmed.is_empty() {
        return Ok("/".to_string());
    }
    Ok(trimmed.to_string())
}

/// 是否为根路径
#[inline]
fn is_root(p: &str) -> bool {
    p == "/" || p.is_empty()
}

/// 是否为加密文件命名（UUID.dat）或加密文件夹命名（UUID）
fn is_encrypted_leaf(name: &str) -> bool {
    EncryptionService::is_encrypted_filename(name)
        || EncryptionService::is_encrypted_folder_name(name)
}

/// 加密保护：禁止 copy/move 的源路径为加密文件或加密文件夹
///
/// 仅判断 leaf 名称（路径最后一段），避免把加密目录 / 文件作为整体 copy/move
/// 后破坏「UUID.dat 一一对应原文件名」的元数据约束。
fn ensure_not_encrypted_path(path: &str) -> Result<(), String> {
    let leaf = path.rsplit('/').find(|s| !s.is_empty()).unwrap_or("");
    if is_encrypted_leaf(leaf) {
        return Err(format!("加密文件/文件夹禁止移动或复制: {}", path));
    }
    Ok(())
}

/// 加密保护：禁止 rename 的源是加密命名 或 目标改成加密命名
fn ensure_rename_not_encrypted(src_leaf: &str, new_name: &str) -> Result<(), String> {
    if is_encrypted_leaf(src_leaf) {
        return Err(format!("加密文件/文件夹禁止重命名: {}", src_leaf));
    }
    if is_encrypted_leaf(new_name) {
        return Err(format!("新名称不能使用加密命名格式: {}", new_name));
    }
    Ok(())
}

/// 校验 move 操作不会把文件夹移动到自己内部（避免百度返回不可恢复的错误）
fn ensure_not_move_into_self(path: &str, dest: &str) -> Result<(), String> {
    let path_norm = path.trim_end_matches('/');
    let dest_norm = dest.trim_end_matches('/');
    if dest_norm == path_norm {
        return Err(format!("目标位置不能与源位置相同: {}", path));
    }
    // 拒绝 dest 在 path 之下（含 path 自身作为前缀且后接 `/`）
    let prefix = format!("{}/", path_norm);
    if dest_norm.starts_with(&prefix) {
        return Err(format!(
            "不能把文件夹移动到自己的子目录: {} -> {}",
            path, dest
        ));
    }
    Ok(())
}

/// 取已归一化路径的父目录（保留 leading `/`，根路径返回 "/"）
fn parent_dir_of(path: &str) -> &str {
    let p = path.trim_end_matches('/');
    match p.rfind('/') {
        Some(0) => "/",
        Some(idx) => &p[..idx],
        None => "/",
    }
}

/// 取已归一化路径的 basename（最后一段）
fn basename_of(path: &str) -> &str {
    let p = path.trim_end_matches('/');
    p.rsplit('/').find(|s| !s.is_empty()).unwrap_or("")
}

/// 校验 move 操作的目标父目录与源父目录不相同
///
/// 明确拒绝 `dest == 源父目录` 的请求，无论 `newname` 是否变化：
/// - 同父目录 + 同名 → 完全 no-op，无意义下发
/// - 同父目录 + 改名 → 语义上是 rename，应使用 `rename_file` 接口（基于 `fs_id` 契约）
///   走 move 通道会让 fs_id 检验失效，与协议契约冲突。
fn ensure_move_not_same_parent(path: &str, dest: &str) -> Result<(), String> {
    let parent = parent_dir_of(path);
    let dest_norm = if dest.is_empty() { "/" } else { dest };
    if parent == dest_norm {
        return Err(format!(
            "移动操作无效：目标目录与源父目录相同（同目录改名请使用重命名接口）: {}",
            path
        ));
    }
    Ok(())
}

/// 校验 copy 操作不会产生同目录同名的无效复制
///
/// 百度 filemanager 在 copy 目标目录等于源父目录且 newname 等于源 basename 时
/// 会返回 `errno=-8`（文件已存在）。前端目录选择器无法修改 newname，因此这种
/// 情况是纯 UI 错点，必须提前拦截；但 copy 保留「同父目录 + 改名」语义（副本创建），
/// 所以这里**只**拒绝「同父目录 + 同名」。
fn ensure_copy_not_same_parent_same_name(
    path: &str,
    dest: &str,
    newname: &str,
) -> Result<(), String> {
    let parent = parent_dir_of(path);
    let dest_norm = if dest.is_empty() { "/" } else { dest };
    if parent == dest_norm && basename_of(path) == newname {
        return Err(format!(
            "复制操作无效：目标目录与源父目录相同且未改名（同目录同名复制会与源文件冲突）: {}",
            path
        ));
    }
    Ok(())
}

/// 归一化并校验单条 copy/move item（通用部分：路径、文件名、加密保护）
///
/// **不**包含 move-only 校验（`ensure_not_move_into_self` /
/// `ensure_move_not_same_parent`）与 copy-only 校验
/// （`ensure_copy_not_same_parent_same_name`）。对应用例在调用本函数之后
/// 需自行追加 op-specific 校验。
fn normalize_copy_move_item(item: &FileOperationItem) -> Result<FileOperationItem, String> {
    let path = normalize_path(&item.path)?;
    if is_root(&path) {
        return Err("源路径不能为根目录".to_string());
    }
    let dest = normalize_path(&item.dest)?;
    validate_filename(&item.newname)?;
    ensure_not_encrypted_path(&path)?;
    Ok(FileOperationItem {
        path,
        dest,
        newname: item.newname.clone(),
    })
}

/// 是否需要触发预热并重试一次
///
/// 仅 errno / task_errno 在 -6 / 111 这类「会话过期类」错误时返回 true。
/// 132 风控不重试（需要用户主观介入）。
fn should_retry_after_warmup(payload: &FileOperationErrorPayload) -> bool {
    let candidates = [payload.errno, payload.task_errno];
    candidates
        .iter()
        .any(|e| matches!(e, Some(-6) | Some(111)))
}

// ============================================================================
// Core 方法（FFI / HTTP 统一入口；内部委托给上面的自由函数）
// ============================================================================

impl Core {
    /// 文件列表用例（`GET /api/v1/files`）。
    pub async fn get_file_list(&self, req: FileListRequest) -> CoreResult<FileListResponse> {
        self.ensure_running()?;
        get_file_list(self.state(), req).await
    }

    /// 搜索文件用例（`GET /api/v1/files/search`）。
    pub async fn search_files(&self, req: SearchFilesRequest) -> CoreResult<SearchFilesResponse> {
        self.ensure_running()?;
        search_files(self.state(), req).await
    }

    /// 获取下载链接用例（`GET /api/v1/files/download`）。
    pub async fn get_download_url(
        &self,
        req: DownloadUrlRequest,
    ) -> CoreResult<DownloadUrlResponse> {
        self.ensure_running()?;
        get_download_url(self.state(), req).await
    }

    /// 删除文件用例（`POST /api/v1/files/delete`）。
    pub async fn delete_files(&self, req: DeleteFilesRequest) -> CoreResult<DeleteFilesResponse> {
        self.ensure_running()?;
        delete_files(self.state(), req).await
    }

    /// 创建文件夹用例（`POST /api/v1/files/folder`）。
    pub async fn create_folder(
        &self,
        req: CreateFolderRequest,
    ) -> CoreResult<CreateFolderResponse> {
        self.ensure_running()?;
        create_folder(self.state(), req).await
    }

    /// 复制文件用例（`POST /api/v1/files/copy`）。
    pub async fn copy_files(
        &self,
        req: FileOperationRequest,
    ) -> CoreResult<FileOperationResponse> {
        self.ensure_running()?;
        copy_files(self.state(), req).await
    }

    /// 移动文件用例（`POST /api/v1/files/move`）。
    pub async fn move_files(
        &self,
        req: FileOperationRequest,
    ) -> CoreResult<FileOperationResponse> {
        self.ensure_running()?;
        move_files(self.state(), req).await
    }

    /// 重命名文件用例（`POST /api/v1/files/rename`）。
    pub async fn rename_file(
        &self,
        req: RenameFileRequest,
    ) -> CoreResult<FileOperationResponse> {
        self.ensure_running()?;
        rename_file(self.state(), req).await
    }
}

#[cfg(test)]
mod filemanager_validation_tests {
    use super::*;

    #[test]
    fn test_parent_dir_of_root_child() {
        assert_eq!(parent_dir_of("/a"), "/");
        assert_eq!(parent_dir_of("/x.txt"), "/");
    }

    #[test]
    fn test_parent_dir_of_nested() {
        assert_eq!(parent_dir_of("/a/b/c.mp4"), "/a/b");
        assert_eq!(parent_dir_of("/a/b"), "/a");
    }

    #[test]
    fn test_parent_dir_of_with_trailing_slash() {
        // 调用方应已 normalize 去尾斜杠，但 parent_dir_of 自身也对尾斜杠鲁棒
        assert_eq!(parent_dir_of("/a/b/"), "/a");
    }

    #[test]
    fn test_basename_of_simple() {
        assert_eq!(basename_of("/a/b/c.mp4"), "c.mp4");
        assert_eq!(basename_of("/x.txt"), "x.txt");
    }

    #[test]
    fn test_basename_of_with_trailing_slash() {
        assert_eq!(basename_of("/a/b/"), "b");
    }

    #[test]
    fn test_ensure_move_not_same_parent_same_name_rejected() {
        // /a/x.txt → 移动到 /a：no-op，必须拒绝
        assert!(ensure_move_not_same_parent("/a/x.txt", "/a").is_err());
        let err = ensure_move_not_same_parent("/a/x.txt", "/a").unwrap_err();
        assert!(err.contains("目标目录与源父目录相同"), "应拒绝同父目录: {}", err);
    }

    #[test]
    fn test_ensure_move_not_same_parent_diff_name_also_rejected() {
        // /a/x.txt → 移动到 /a 但 newname=y.txt：语义上是 rename，必须拒绝
        // （文档要求：同目录改名走 rename 接口，move 通道不应承担）
        let err = ensure_move_not_same_parent("/a/x.txt", "/a").unwrap_err();
        assert!(
            err.contains("重命名接口"),
            "同父目录即使改名也应拒绝并提示走 rename: {}",
            err
        );
    }

    #[test]
    fn test_ensure_move_not_same_parent_root_child_rejected() {
        // /x.txt → 移动到 /：根目录同父
        let err = ensure_move_not_same_parent("/x.txt", "/").unwrap_err();
        assert!(err.contains("目标目录与源父目录相同"), "应拒绝根目录同父: {}", err);
    }

    #[test]
    fn test_ensure_move_not_same_parent_diff_dest_allowed() {
        // 不同父目录：允许
        assert!(ensure_move_not_same_parent("/a/x.txt", "/b").is_ok());
        // 注意：移到自身子目录由 ensure_not_move_into_self 处理；这里只校验"不同父目录"
        assert!(ensure_move_not_same_parent("/a/x.txt", "/a/sub").is_ok());
    }

    #[test]
    fn test_ensure_move_not_same_parent_dest_empty_treated_as_root() {
        // 容错：空 dest 视为根
        let err = ensure_move_not_same_parent("/x.txt", "").unwrap_err();
        assert!(err.contains("目标目录与源父目录相同"), "空 dest 应视为根: {}", err);
    }

    #[test]
    fn test_normalize_copy_move_item_no_longer_blocks_move_into_self() {
        // 拆分后：normalize_copy_move_item 不再含 move-only 校验。
        // 复制文件夹到自身子目录，对 copy 是合法的（百度 web 端允许递归复制）。
        let item = FileOperationItem {
            path: "/a/folder".into(),
            dest: "/a/folder/sub".into(),
            newname: "folder".into(),
        };
        let result = normalize_copy_move_item(&item);
        assert!(result.is_ok(), "copy 路径不应该被 move 校验拦截");
    }

    #[test]
    fn test_ensure_not_move_into_self_still_works_for_move_handler() {
        // ensure_not_move_into_self 单独可用，move handler 显式调用
        assert!(ensure_not_move_into_self("/a/folder", "/a/folder").is_err());
        assert!(ensure_not_move_into_self("/a/folder", "/a/folder/sub").is_err());
        assert!(ensure_not_move_into_self("/a/folder", "/b").is_ok());
    }

    #[test]
    fn test_ensure_copy_not_same_parent_same_name_rejected() {
        // /a/x.txt → 复制到 /a 且 newname=x.txt：同名 copy，百度 errno=-8
        let err =
            ensure_copy_not_same_parent_same_name("/a/x.txt", "/a", "x.txt").unwrap_err();
        assert!(
            err.contains("目标目录与源父目录相同且未改名"),
            "应拒绝同父 + 同名 copy: {}",
            err
        );
    }

    #[test]
    fn test_ensure_copy_not_same_parent_same_name_root_rejected() {
        // /x.txt → 复制到根且 newname=x.txt：同名 copy，百度 errno=-8
        let err = ensure_copy_not_same_parent_same_name("/x.txt", "/", "x.txt").unwrap_err();
        assert!(
            err.contains("目标目录与源父目录相同且未改名"),
            "根目录同父 + 同名 copy 应拒绝: {}",
            err
        );
    }

    #[test]
    fn test_ensure_copy_not_same_parent_diff_name_allowed() {
        // 同父目录 + 改名：copy 保留副本创建语义，允许
        assert!(ensure_copy_not_same_parent_same_name("/a/x.txt", "/a", "x_copy.txt").is_ok());
    }

    #[test]
    fn test_ensure_copy_not_same_parent_diff_dest_allowed() {
        // 不同父目录：永远允许
        assert!(ensure_copy_not_same_parent_same_name("/a/x.txt", "/b", "x.txt").is_ok());
        // 复制到自身子目录也允许（与 move 不同）
        assert!(
            ensure_copy_not_same_parent_same_name("/a/folder", "/a/folder/sub", "folder")
                .is_ok()
        );
    }

    #[test]
    fn test_ensure_copy_not_same_parent_dest_empty_treated_as_root() {
        let err = ensure_copy_not_same_parent_same_name("/x.txt", "", "x.txt").unwrap_err();
        assert!(
            err.contains("目标目录与源父目录相同且未改名"),
            "空 dest 应视为根: {}",
            err
        );
    }
}

#[cfg(test)]
mod dto_serialization_tests {
    use super::*;

    #[test]
    fn file_operation_success_dto_shape_matches_legacy() {
        let dto: FileOperationResponse = FileOperationOutcome::Success(
            crate::netdisk::FileOperationSuccess {
                taskid: 7,
                total: 1,
                list: vec![FileOperationResultItem {
                    from: "/a.txt".into(),
                    to: "/b.txt".into(),
                }],
            },
        )
        .into();
        let value = serde_json::to_value(&dto).unwrap();
        assert_eq!(value["kind"], "success");
        assert_eq!(value["taskid"], 7);
        assert_eq!(value["total"], 1);
        assert_eq!(value["list"][0]["from"], "/a.txt");
        assert_eq!(value["list"][0]["to"], "/b.txt");
        // 新 DTO 可反序列化（FFI / 测试用）
        let roundtrip: FileOperationResponse = serde_json::from_value(value).unwrap();
        assert!(matches!(roundtrip, FileOperationResponse::Success { .. }));
    }

    #[test]
    fn file_operation_failed_dto_omits_none_fields_and_keeps_failed_items() {
        let dto: FileOperationResponse = FileOperationOutcome::Failed {
            message: "目标已存在".into(),
            payload: FileOperationErrorPayload {
                taskid: 9,
                errno: None,
                task_errno: Some(-30),
                authwidget: None,
                verify_scene: None,
                still_running: false,
                failed_items: vec![crate::netdisk::FileOperationFailedItem {
                    from: "/a.txt".into(),
                    to: "/b/a.txt".into(),
                    error_code: -8,
                    isdir: false,
                }],
            },
        }
        .into();
        let value = serde_json::to_value(&dto).unwrap();
        assert_eq!(value["kind"], "failed");
        assert_eq!(value["task_errno"], -30);
        assert!(value.get("errno").is_none());
        assert!(value.get("authwidget").is_none());
        assert!(value.get("verify_scene").is_none());
        assert_eq!(value["failed_items"][0]["error_code"], -8);
    }

    #[test]
    fn file_list_request_defaults_match_legacy_query_defaults() {
        let req: FileListRequest = serde_json::from_value(serde_json::json!({})).unwrap();
        assert_eq!(req.dir, "/");
        assert_eq!(req.page, 1);
        assert_eq!(req.page_size, 50);
        assert_eq!(req.order, "name");
        assert!(!req.desc);
        assert_eq!(req.uid, None);

        let req: SearchFilesRequest = serde_json::from_value(serde_json::json!({"key":"abc"})).unwrap();
        assert_eq!(req.page, 1);
        assert_eq!(req.num, 100);
        assert_eq!(req.recursion, 1);
    }

    #[test]
    fn operation_request_accepts_legacy_aliases_and_ondup() {
        let req: CopyFilesRequest = serde_json::from_value(serde_json::json!({
            "items": [{"path": "/a/x.txt", "dest": "/b", "newname": "x.txt"}],
            "ondup": "overwrite"
        }))
        .unwrap();
        assert_eq!(req.items.len(), 1);
        assert_eq!(req.ondup, Some(OnDup::Overwrite));
        let req: MoveFilesRequest = serde_json::from_value(serde_json::json!({"items": []})).unwrap();
        assert!(req.items.is_empty());
        assert_eq!(req.ondup, None);
    }

    #[test]
    fn rename_request_deserializes_legacy_shape() {
        let req: RenameFileRequest = serde_json::from_value(serde_json::json!({
            "item": {"path": "/a/x.txt", "newname": "y.txt", "id": 1234}
        }))
        .unwrap();
        assert_eq!(req.item.path, "/a/x.txt");
        assert_eq!(req.item.newname, "y.txt");
        assert_eq!(req.item.id, 1234);
    }
}
