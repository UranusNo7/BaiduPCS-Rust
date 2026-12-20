//! 文件系统浏览/路径校验域 Core 用例（阶段 1 · 切片 17）。
//!
//! 由 `server/handlers/filesystem.rs` 的业务编排迁入；handler 只保留 Axum 提取与旧响应映射。
//!
//! 约定：
//! - 对外 DTO 使用 `serde::{Serialize, Deserialize}`，字段名/省略规则与现有 HTTP 线缆保持一致；
//! - 文件系统错误使用本域类型 [`FilesystemError`]（保留旧 `FsErrorCode` 的 50001–50010 分类、
//!   `message` 与可选 `path`），由 HTTP 适配器映射回旧状态码与 `{code,message,path?}` 错误体；
//! - 在本文件内用 `impl Core { ... }` 暴露用例方法（先 `self.ensure_running()`）。
//!
//! 说明：目录列举/根目录读取沿用同步 `FilesystemService`（与旧 handler 同一调用方式、同一
//! 错误分类与文案）；仅把「读取 `config.filesystem` → 组装 `FilesystemService` → 调用引擎」
//! 的编排从 handler 移入 Core。其余路径安全规则（PathGuard 白名单/穿越/符号链接/隐藏文件）
//! 仍由 `crate::filesystem` 实现。

use crate::core::{Core, CoreError};
use crate::filesystem as fs_engine;
use crate::server::AppState;
use serde::{Deserialize, Serialize};
use std::fmt;

pub use crate::filesystem::EntryType;
pub use crate::config::FilesystemConfig;

// ============================================================================
// 错误模型（保留旧 FsErrorCode 50001–50010 分类）
// ============================================================================

/// 文件系统域错误码；序列化形状与旧错误体 `code` 数值一致（50001–50010）。
///
/// `CoreUnavailable` 仅用于 Core 门面在关闭后拒绝调用，旧 HTTP 路径不会产生。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(try_from = "i32", into = "i32")]
#[repr(i32)]
pub enum FilesystemErrorCode {
    /// Core 未运行/已关闭（仅 FFI 生命周期错误）
    CoreUnavailable = 50000,
    /// 路径不在白名单
    PathNotAllowed = 50001,
    /// 目录不存在
    DirectoryNotFound = 50002,
    /// 权限不足
    PermissionDenied = 50003,
    /// 符号链接拒绝
    SymlinkRejected = 50004,
    /// 目录读取失败
    DirectoryReadFailed = 50005,
    /// 路径格式无效
    InvalidPathFormat = 50006,
    /// 路径穿越攻击
    PathTraversalDetected = 50007,
    /// 文件不存在
    FileNotFound = 50008,
    /// 不是目录
    NotADirectory = 50009,
    /// 不是文件
    NotAFile = 50010,
}

impl FilesystemErrorCode {
    /// 旧 HTTP 错误体中的数字 `code`。
    pub fn legacy_code(self) -> i32 {
        self as i32
    }

    /// 默认错误文案（与旧 `FsErrorCode::message` 逐字一致）。
    pub fn message(self) -> &'static str {
        match self {
            Self::PathNotAllowed => "路径不在允许访问的范围内",
            Self::DirectoryNotFound => "目录不存在",
            Self::PermissionDenied => "没有权限访问该路径",
            Self::SymlinkRejected => "不允许访问符号链接",
            Self::DirectoryReadFailed => "读取目录失败",
            Self::InvalidPathFormat => "路径格式无效",
            Self::PathTraversalDetected => "检测到路径穿越攻击",
            Self::FileNotFound => "文件不存在",
            Self::NotADirectory => "指定路径不是目录",
            Self::NotAFile => "指定路径不是文件",
            Self::CoreUnavailable => "Core 未就绪",
        }
    }

    /// 从旧数字错误码还原。
    pub fn from_legacy_code(code: i32) -> Option<Self> {
        Some(match code {
            50000 => Self::CoreUnavailable,
            50001 => Self::PathNotAllowed,
            50002 => Self::DirectoryNotFound,
            50003 => Self::PermissionDenied,
            50004 => Self::SymlinkRejected,
            50005 => Self::DirectoryReadFailed,
            50006 => Self::InvalidPathFormat,
            50007 => Self::PathTraversalDetected,
            50008 => Self::FileNotFound,
            50009 => Self::NotADirectory,
            50010 => Self::NotAFile,
            _ => return None,
        })
    }
}

impl From<FilesystemErrorCode> for i32 {
    fn from(code: FilesystemErrorCode) -> Self {
        code.legacy_code()
    }
}

impl TryFrom<i32> for FilesystemErrorCode {
    type Error = String;

    fn try_from(value: i32) -> Result<Self, Self::Error> {
        Self::from_legacy_code(value).ok_or_else(|| format!("未知的文件系统错误码: {}", value))
    }
}

/// 文件系统域错误；序列化形状与旧 HTTP 错误体完全一致：
/// `{"code":50001,"message":"...","path":"..."}`（`path` 为空时省略）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct FilesystemError {
    /// 错误分类（旧 50001–50010；FFI 可直接匹配）
    pub code: FilesystemErrorCode,
    /// 面向用户的错误文案
    pub message: String,
    /// 相关路径（可选）
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub path: Option<String>,
}

impl FilesystemError {
    pub fn new(code: FilesystemErrorCode) -> Self {
        Self {
            code,
            message: code.message().to_string(),
            path: None,
        }
    }

    pub fn with_path(mut self, path: impl Into<String>) -> Self {
        self.path = Some(path.into());
        self
    }

    pub fn with_message(mut self, message: impl Into<String>) -> Self {
        self.message = message.into();
        self
    }

    /// Core 已关闭等生命周期错误（旧 HTTP 路径不会产生）。
    pub fn core_unavailable(message: impl Into<String>) -> Self {
        Self {
            code: FilesystemErrorCode::CoreUnavailable,
            message: message.into(),
            path: None,
        }
    }

    fn from_fs_error(err: fs_engine::FsError) -> Self {
        let code = match err.code {
            fs_engine::FsErrorCode::PathNotAllowed => FilesystemErrorCode::PathNotAllowed,
            fs_engine::FsErrorCode::DirectoryNotFound => FilesystemErrorCode::DirectoryNotFound,
            fs_engine::FsErrorCode::PermissionDenied => FilesystemErrorCode::PermissionDenied,
            fs_engine::FsErrorCode::SymlinkRejected => FilesystemErrorCode::SymlinkRejected,
            fs_engine::FsErrorCode::DirectoryReadFailed => FilesystemErrorCode::DirectoryReadFailed,
            fs_engine::FsErrorCode::InvalidPathFormat => FilesystemErrorCode::InvalidPathFormat,
            fs_engine::FsErrorCode::PathTraversalDetected => {
                FilesystemErrorCode::PathTraversalDetected
            }
            fs_engine::FsErrorCode::FileNotFound => FilesystemErrorCode::FileNotFound,
            fs_engine::FsErrorCode::NotADirectory => FilesystemErrorCode::NotADirectory,
            fs_engine::FsErrorCode::NotAFile => FilesystemErrorCode::NotAFile,
        };
        Self {
            code,
            message: err.message,
            path: err.path,
        }
    }
}

impl From<fs_engine::FsError> for FilesystemError {
    fn from(err: fs_engine::FsError) -> Self {
        Self::from_fs_error(err)
    }
}

impl fmt::Display for FilesystemError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        if let Some(ref path) = self.path {
            write!(f, "{}: {}", self.message, path)
        } else {
            write!(f, "{}", self.message)
        }
    }
}

impl std::error::Error for FilesystemError {}

// ============================================================================
// DTO（字段名/重命名/省略规则与 crate::filesystem::types 完全一致，额外实现 Deserialize/Serialize）
// ============================================================================

fn default_page_size() -> usize {
    100
}

// 条目类型复用引擎 `EntryType`（文件头 `pub use` 导出）：
// serialize/deserialize 形状均为 `"file"` / `"directory"`。

/// 排序字段（`name` / `created_at` / `updated_at` / `size`，默认 `name`）。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum SortField {
    #[default]
    Name,
    CreatedAt,
    UpdatedAt,
    Size,
}

/// 排序顺序（`asc` / `desc`，默认 `asc`）。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "lowercase")]
pub enum SortOrder {
    #[default]
    Asc,
    Desc,
}

impl From<fs_engine::SortField> for SortField {
    fn from(value: fs_engine::SortField) -> Self {
        match value {
            fs_engine::SortField::Name => Self::Name,
            fs_engine::SortField::CreatedAt => Self::CreatedAt,
            fs_engine::SortField::UpdatedAt => Self::UpdatedAt,
            fs_engine::SortField::Size => Self::Size,
        }
    }
}

impl From<SortField> for fs_engine::SortField {
    fn from(value: SortField) -> Self {
        match value {
            SortField::Name => Self::Name,
            SortField::CreatedAt => Self::CreatedAt,
            SortField::UpdatedAt => Self::UpdatedAt,
            SortField::Size => Self::Size,
        }
    }
}

impl From<fs_engine::SortOrder> for SortOrder {
    fn from(value: fs_engine::SortOrder) -> Self {
        match value {
            fs_engine::SortOrder::Asc => Self::Asc,
            fs_engine::SortOrder::Desc => Self::Desc,
        }
    }
}

impl From<SortOrder> for fs_engine::SortOrder {
    fn from(value: SortOrder) -> Self {
        match value {
            SortOrder::Asc => Self::Asc,
            SortOrder::Desc => Self::Desc,
        }
    }
}

/// 文件条目（`id/name/entryType/size/createdAt/updatedAt/icon?/path`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct FileEntry {
    /// 唯一标识（路径哈希）
    pub id: String,
    /// 文件名
    pub name: String,
    /// 条目类型
    #[serde(rename = "entryType")]
    pub entry_type: EntryType,
    /// 文件大小（文件夹为 None）
    pub size: Option<u64>,
    /// 创建时间 (ISO8601)
    #[serde(rename = "createdAt")]
    pub created_at: String,
    /// 修改时间 (ISO8601)
    #[serde(rename = "updatedAt")]
    pub updated_at: String,
    /// 可选图标建议
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub icon: Option<String>,
    /// 完整路径
    pub path: String,
}

impl From<fs_engine::FileEntry> for FileEntry {
    fn from(entry: fs_engine::FileEntry) -> Self {
        Self {
            id: entry.id,
            name: entry.name,
            entry_type: entry.entry_type,
            size: entry.size,
            created_at: entry.created_at,
            updated_at: entry.updated_at,
            icon: entry.icon,
            path: entry.path,
        }
    }
}

/// 目录权限信息（Unix 字段；Windows 为 None 不序列化）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PermissionInfo {
    /// 目录所属用户名
    #[serde(rename = "dirOwner")]
    pub dir_owner: String,
    /// 目录所属用户组名
    #[serde(rename = "dirGroup")]
    pub dir_group: String,
    /// 程序运行用户名
    #[serde(rename = "processUser")]
    pub process_user: String,
    /// 程序运行用户组名
    #[serde(rename = "processGroup")]
    pub process_group: String,
    /// 程序是否对目录有写权限
    #[serde(rename = "canWrite")]
    pub can_write: bool,
}

impl From<fs_engine::PermissionInfo> for PermissionInfo {
    fn from(info: fs_engine::PermissionInfo) -> Self {
        Self {
            dir_owner: info.dir_owner,
            dir_group: info.dir_group,
            process_user: info.process_user,
            process_group: info.process_group,
            can_write: info.can_write,
        }
    }
}

/// 列目录请求参数（支持分页；GET /api/v1/fs/list）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ListRequest {
    /// 目录路径
    pub path: String,
    /// 页码，从 0 开始
    #[serde(default)]
    pub page: usize,
    /// 每页数量，默认 100
    #[serde(default = "default_page_size")]
    pub page_size: usize,
    /// 排序字段
    #[serde(default)]
    pub sort_field: SortField,
    /// 排序顺序
    #[serde(default)]
    pub sort_order: SortOrder,
    /// 搜索关键词（按文件名过滤，大小写不敏感）
    #[serde(default)]
    pub keyword: Option<String>,
}

impl From<ListRequest> for fs_engine::ListRequest {
    fn from(req: ListRequest) -> Self {
        Self {
            path: req.path,
            page: req.page,
            page_size: req.page_size,
            sort_field: req.sort_field.into(),
            sort_order: req.sort_order.into(),
            keyword: req.keyword,
        }
    }
}

/// 列目录响应（支持分页）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ListResponse {
    /// 文件条目列表
    pub entries: Vec<FileEntry>,
    /// 当前路径
    #[serde(rename = "currentPath")]
    pub current_path: String,
    /// 父目录路径
    #[serde(rename = "parentPath")]
    pub parent_path: Option<String>,
    /// 总条目数
    pub total: usize,
    /// 当前页码
    pub page: usize,
    /// 每页数量
    #[serde(rename = "pageSize")]
    pub page_size: usize,
    /// 是否还有更多
    #[serde(rename = "hasMore")]
    pub has_more: bool,
    /// 目录权限信息
    #[serde(rename = "permissionInfo", default, skip_serializing_if = "Option::is_none")]
    pub permission_info: Option<PermissionInfo>,
}

impl From<fs_engine::ListResponse> for ListResponse {
    fn from(resp: fs_engine::ListResponse) -> Self {
        Self {
            entries: resp.entries.into_iter().map(FileEntry::from).collect(),
            current_path: resp.current_path,
            parent_path: resp.parent_path,
            total: resp.total,
            page: resp.page,
            page_size: resp.page_size,
            has_more: resp.has_more,
            permission_info: resp.permission_info.map(PermissionInfo::from),
        }
    }
}

/// 根目录列表响应。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RootsResponse {
    /// 根目录条目列表
    pub roots: Vec<FileEntry>,
    /// 默认目录路径（配置中的 default_path 解析后的绝对路径）
    #[serde(rename = "defaultPath")]
    pub default_path: Option<String>,
}

impl From<fs_engine::RootsResponse> for RootsResponse {
    fn from(resp: fs_engine::RootsResponse) -> Self {
        Self {
            roots: resp.roots.into_iter().map(FileEntry::from).collect(),
            default_path: resp.default_path,
        }
    }
}

/// 路径跳转请求（GET /api/v1/fs/goto）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct GotoRequest {
    /// 目标路径（支持绝对路径）
    pub path: String,
}

impl From<GotoRequest> for fs_engine::GotoRequest {
    fn from(req: GotoRequest) -> Self {
        Self { path: req.path }
    }
}

/// 路径跳转响应。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct GotoResponse {
    /// 路径是否有效
    pub valid: bool,
    /// 解析后的绝对路径
    #[serde(rename = "resolvedPath")]
    pub resolved_path: String,
    /// 目标类型
    #[serde(rename = "entryType")]
    pub entry_type: Option<EntryType>,
    /// 错误信息
    pub message: Option<String>,
}

impl From<fs_engine::GotoResponse> for GotoResponse {
    fn from(resp: fs_engine::GotoResponse) -> Self {
        Self {
            valid: resp.valid,
            resolved_path: resp.resolved_path,
            entry_type: resp.entry_type,
            message: resp.message,
        }
    }
}

/// 路径校验请求（GET /api/v1/fs/validate）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ValidateRequest {
    /// 路径
    pub path: String,
    /// 期望的条目类型（线缆字段名 `type`）
    #[serde(rename = "type")]
    pub entry_type: Option<EntryType>,
}

impl From<ValidateRequest> for fs_engine::ValidateRequest {
    fn from(req: ValidateRequest) -> Self {
        Self {
            path: req.path,
            entry_type: req.entry_type,
        }
    }
}

/// 路径校验响应。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ValidateResponse {
    /// 是否有效
    pub valid: bool,
    /// 是否存在
    pub exists: bool,
    /// 条目类型
    #[serde(rename = "entryType")]
    pub entry_type: Option<EntryType>,
    /// 错误信息
    pub message: Option<String>,
}

impl From<fs_engine::ValidateResponse> for ValidateResponse {
    fn from(resp: fs_engine::ValidateResponse) -> Self {
        Self {
            valid: resp.valid,
            exists: resp.exists,
            entry_type: resp.entry_type,
            message: resp.message,
        }
    }
}

// ============================================================================
// 用例自由函数（HTTP 适配器与 Core 方法共用）
// ============================================================================

fn list_directory_with_service(
    service: &fs_engine::FilesystemService,
    req: ListRequest,
) -> Result<ListResponse, FilesystemError> {
    let response = service
        .list_directory(&req.into())
        .map_err(FilesystemError::from)?;
    Ok(ListResponse::from(response))
}

fn get_roots_with_service(
    service: &fs_engine::FilesystemService,
) -> Result<RootsResponse, FilesystemError> {
    let response = service
        .get_roots_with_default()
        .map_err(FilesystemError::from)?;
    Ok(RootsResponse::from(response))
}

/// `GET /api/v1/fs/list`：列出目录内容（支持分页）。
pub async fn list_directory(
    state: &AppState,
    req: ListRequest,
) -> Result<ListResponse, FilesystemError> {
    // 每次请求按当前 `config.filesystem` 新建 `FilesystemService`（与旧 handler 一致）。
    let config = state.config.read().await.filesystem.clone();
    let service = fs_engine::FilesystemService::new(config);
    list_directory_with_service(&service, req)
}

/// `GET /api/v1/fs/goto`：路径跳转（直达路径）。旧接口不可失败（无效路径在响应体
/// `valid=false` + `message` 中表达）。
pub async fn goto_path(state: &AppState, req: GotoRequest) -> GotoResponse {
    let config = state.config.read().await.filesystem.clone();
    let service = fs_engine::FilesystemService::new(config);
    let response = service.goto_path(&req.into());
    GotoResponse::from(response)
}

/// `GET /api/v1/fs/validate`：校验路径有效性。旧接口不可失败（校验结果在响应体中）。
pub async fn validate_path(state: &AppState, req: ValidateRequest) -> ValidateResponse {
    let config = state.config.read().await.filesystem.clone();
    let service = fs_engine::FilesystemService::new(config);
    let response = service.validate_path(&req.into());
    ValidateResponse::from(response)
}

/// `GET /api/v1/fs/roots`：获取根目录列表（含默认目录路径）。
pub async fn get_roots(state: &AppState) -> Result<RootsResponse, FilesystemError> {
    let config = state.config.read().await.filesystem.clone();
    let service = fs_engine::FilesystemService::new(config);
    get_roots_with_service(&service)
}

// ============================================================================
// Core 门面（FFI / 后续宿主直接调用；均带 `ensure_running` 守卫）
// ============================================================================

fn ensure_filesystem_running(core: &Core) -> Result<(), FilesystemError> {
    core.ensure_running()
        .map_err(|err: CoreError| FilesystemError::core_unavailable(err.message))
}

impl Core {
    /// `GET /api/v1/fs/list`
    pub async fn list_directory(&self, req: ListRequest) -> Result<ListResponse, FilesystemError> {
        ensure_filesystem_running(self)?;
        list_directory(self.state(), req).await
    }

    /// `GET /api/v1/fs/goto`
    pub async fn goto_path(&self, req: GotoRequest) -> Result<GotoResponse, FilesystemError> {
        ensure_filesystem_running(self)?;
        Ok(goto_path(self.state(), req).await)
    }

    /// `GET /api/v1/fs/validate`
    pub async fn validate_path(
        &self,
        req: ValidateRequest,
    ) -> Result<ValidateResponse, FilesystemError> {
        ensure_filesystem_running(self)?;
        Ok(validate_path(self.state(), req).await)
    }

    /// `GET /api/v1/fs/roots`
    pub async fn get_roots(&self) -> Result<RootsResponse, FilesystemError> {
        ensure_filesystem_running(self)?;
        get_roots(self.state()).await
    }
}

// ============================================================================
// 单测
// ============================================================================

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::Path;

    /// 与 `filesystem::guard::strip_extended_length_prefix` 一致，便于比较路径字符串。
    fn plain_path(p: &Path) -> String {
        let s = p.canonicalize().unwrap().to_string_lossy().into_owned();
        #[cfg(target_os = "windows")]
        {
            if let Some(rest) = s.strip_prefix(r"\\?\UNC\") {
                return format!(r"\\{}", rest);
            }
            if let Some(rest) = s.strip_prefix(r"\\?\") {
                return rest.to_string();
            }
        }
        s
    }

    fn temp_root() -> tempfile::TempDir {
        tempfile::tempdir().unwrap()
    }

    fn temp_service_allowing(root: &Path, default: Option<&Path>) -> fs_engine::FilesystemService {
        fs_engine::FilesystemService::new(FilesystemConfig {
            allowed_paths: vec![root.to_string_lossy().to_string()],
            default_path: default.map(|p| p.to_string_lossy().to_string()),
            ..Default::default()
        })
    }

    fn list_req(path: impl Into<String>) -> ListRequest {
        ListRequest {
            path: path.into(),
            page: 0,
            page_size: 100,
            sort_field: SortField::Name,
            sort_order: SortOrder::Asc,
            keyword: None,
        }
    }

    // ------------------------------------------------------------------
    // DTO 线缆兼容性
    // ------------------------------------------------------------------

    #[test]
    fn list_request_deserializes_legacy_query_defaults() {
        let req: ListRequest = serde_json::from_value(serde_json::json!({"path": "/tmp"})).unwrap();
        assert_eq!(req.path, "/tmp");
        assert_eq!(req.page, 0);
        assert_eq!(req.page_size, 100);
        assert_eq!(req.sort_field, SortField::Name);
        assert_eq!(req.sort_order, SortOrder::Asc);
        assert_eq!(req.keyword, None);

        let req: ListRequest = serde_json::from_value(serde_json::json!({
            "path": "/tmp",
            "page": 2,
            "page_size": 20,
            "sort_field": "created_at",
            "sort_order": "desc",
            "keyword": "abc"
        }))
        .unwrap();
        assert_eq!(req.page, 2);
        assert_eq!(req.page_size, 20);
        assert_eq!(req.sort_field, SortField::CreatedAt);
        assert_eq!(req.sort_order, SortOrder::Desc);
        assert_eq!(req.keyword.as_deref(), Some("abc"));

        for (field, expected) in [
            ("created_at", SortField::CreatedAt),
            ("updated_at", SortField::UpdatedAt),
            ("size", SortField::Size),
            ("name", SortField::Name),
        ] {
            let parsed: SortField = serde_json::from_value(serde_json::json!(field)).unwrap();
            assert_eq!(parsed, expected);
        }
    }

    #[test]
    fn validate_and_goto_request_wire_field_names_are_preserved() {
        let req: ValidateRequest =
            serde_json::from_value(serde_json::json!({"path": "/a", "type": "file"})).unwrap();
        assert_eq!(req.path, "/a");
        assert_eq!(req.entry_type, Some(EntryType::File));

        let req: ValidateRequest = serde_json::from_value(serde_json::json!({"path": "/a"})).unwrap();
        assert_eq!(req.entry_type, None);

        let req: ValidateRequest =
            serde_json::from_value(serde_json::json!({"path": "/a", "entryType": "file"})).unwrap();
        assert_eq!(
            req.entry_type, None,
            "旧线缆字段名是 type，entryType 不应被识别"
        );

        let req: GotoRequest = serde_json::from_value(serde_json::json!({"path": "/a"})).unwrap();
        assert_eq!(req.path, "/a");
        assert_eq!(serde_json::to_value(EntryType::File).unwrap(), "file");
        assert_eq!(serde_json::to_value(EntryType::Directory).unwrap(), "directory");
    }

    #[test]
    fn list_response_serializes_legacy_camel_case_fields_and_omissions() {
        let entry = FileEntry {
            id: "id1".to_string(),
            name: "a.txt".to_string(),
            entry_type: EntryType::File,
            size: Some(3),
            created_at: "2026-01-01T00:00:00.000Z".to_string(),
            updated_at: "2026-01-02T00:00:00.000Z".to_string(),
            icon: Some("text".to_string()),
            path: "/root/a.txt".to_string(),
        };
        let resp = ListResponse {
            entries: vec![entry.clone()],
            current_path: "/root".to_string(),
            parent_path: None,
            total: 1,
            page: 0,
            page_size: 100,
            has_more: false,
            permission_info: Some(PermissionInfo {
                dir_owner: "u".to_string(),
                dir_group: "g".to_string(),
                process_user: "pu".to_string(),
                process_group: "pg".to_string(),
                can_write: true,
            }),
        };
        let value = serde_json::to_value(&resp).unwrap();
        assert_eq!(value["currentPath"], "/root");
        assert!(value["parentPath"].is_null());
        assert_eq!(value["pageSize"], 100);
        assert_eq!(value["hasMore"], false);
        assert_eq!(value["entries"][0]["entryType"], "file");
        assert_eq!(value["entries"][0]["createdAt"], "2026-01-01T00:00:00.000Z");
        assert_eq!(value["entries"][0]["updatedAt"], "2026-01-02T00:00:00.000Z");
        assert_eq!(value["entries"][0]["icon"], "text");
        assert_eq!(value["permissionInfo"]["dirOwner"], "u");
        assert_eq!(value["permissionInfo"]["dirGroup"], "g");
        assert_eq!(value["permissionInfo"]["processUser"], "pu");
        assert_eq!(value["permissionInfo"]["processGroup"], "pg");
        assert_eq!(value["permissionInfo"]["canWrite"], true);
        // Serialize + Deserialize 往返一致
        let roundtrip: ListResponse = serde_json::from_value(value.clone()).unwrap();
        assert_eq!(roundtrip, resp);

        // permissionInfo/icon 为空时省略
        let mut bare = resp.clone();
        bare.permission_info = None;
        bare.entries[0].icon = None;
        let value = serde_json::to_value(&bare).unwrap();
        assert!(value.get("permissionInfo").is_none());
        assert!(value["entries"][0].get("icon").is_none());
        let roundtrip: ListResponse = serde_json::from_value(value).unwrap();
        assert_eq!(roundtrip, bare);
    }

    #[test]
    fn roots_and_goto_and_validate_responses_roundtrip_with_legacy_names() {
        let roots = RootsResponse {
            roots: vec![FileEntry {
                id: "id".to_string(),
                name: "root".to_string(),
                entry_type: EntryType::Directory,
                size: None,
                created_at: String::new(),
                updated_at: String::new(),
                icon: Some("drive".to_string()),
                path: "/root".to_string(),
            }],
            default_path: Some("/root".to_string()),
        };
        let value = serde_json::to_value(&roots).unwrap();
        assert_eq!(value["defaultPath"], "/root");
        assert_eq!(value["roots"][0]["entryType"], "directory");
        let roundtrip: RootsResponse = serde_json::from_value(value).unwrap();
        assert_eq!(roundtrip, roots);

        let goto = GotoResponse {
            valid: true,
            resolved_path: "/root".to_string(),
            entry_type: Some(EntryType::Directory),
            message: None,
        };
        let value = serde_json::to_value(&goto).unwrap();
        assert_eq!(value["resolvedPath"], "/root");
        assert_eq!(value["entryType"], "directory");
        assert!(value["message"].is_null());
        let roundtrip: GotoResponse = serde_json::from_value(value).unwrap();
        assert_eq!(roundtrip, goto);

        let validate = ValidateResponse {
            valid: false,
            exists: true,
            entry_type: Some(EntryType::File),
            message: Some("期望类型为目录，但实际不是".to_string()),
        };
        let value = serde_json::to_value(&validate).unwrap();
        assert_eq!(value["entryType"], "file");
        assert_eq!(value["message"], "期望类型为目录，但实际不是");
        let roundtrip: ValidateResponse = serde_json::from_value(value).unwrap();
        assert_eq!(roundtrip, validate);
    }

    // ------------------------------------------------------------------
    // 错误分类 / 线缆错误体
    // ------------------------------------------------------------------

    #[test]
    fn error_codes_keep_legacy_numbers_and_messages() {
        let cases = [
            (FilesystemErrorCode::PathNotAllowed, 50001, "路径不在允许访问的范围内"),
            (FilesystemErrorCode::DirectoryNotFound, 50002, "目录不存在"),
            (FilesystemErrorCode::PermissionDenied, 50003, "没有权限访问该路径"),
            (FilesystemErrorCode::SymlinkRejected, 50004, "不允许访问符号链接"),
            (FilesystemErrorCode::DirectoryReadFailed, 50005, "读取目录失败"),
            (FilesystemErrorCode::InvalidPathFormat, 50006, "路径格式无效"),
            (FilesystemErrorCode::PathTraversalDetected, 50007, "检测到路径穿越攻击"),
            (FilesystemErrorCode::FileNotFound, 50008, "文件不存在"),
            (FilesystemErrorCode::NotADirectory, 50009, "指定路径不是目录"),
            (FilesystemErrorCode::NotAFile, 50010, "指定路径不是文件"),
        ];
        for (code, legacy, message) in cases {
            assert_eq!(code.legacy_code(), legacy);
            assert_eq!(code.message(), message);
            assert_eq!(FilesystemErrorCode::from_legacy_code(legacy), Some(code));
            assert_eq!(
                serde_json::to_value(code).unwrap(),
                serde_json::json!(legacy),
                "枚举序列化为旧数字错误码"
            );
            let parsed: FilesystemErrorCode =
                serde_json::from_value(serde_json::json!(legacy)).unwrap();
            assert_eq!(parsed, code);

            let err = FilesystemError::new(code);
            assert_eq!(err.message, message);
            assert_eq!(err.path, None);
            let value = serde_json::to_value(&err).unwrap();
            assert_eq!(
                value,
                serde_json::json!({"code": legacy, "message": message}),
                "未设置 path 时不得序列化 path 字段"
            );
            let parsed: FilesystemError = serde_json::from_value(value).unwrap();
            assert_eq!(parsed, err);

            let err = err.with_path("/some/path");
            let value = serde_json::to_value(&err).unwrap();
            assert_eq!(
                value,
                serde_json::json!({"code": legacy, "message": message, "path": "/some/path"})
            );
            let parsed: FilesystemError = serde_json::from_value(value).unwrap();
            assert_eq!(parsed, err);
        }
        assert_eq!(FilesystemErrorCode::CoreUnavailable.legacy_code(), 50000);
        assert_eq!(FilesystemErrorCode::from_legacy_code(59999), None);
        assert!(serde_json::from_value::<FilesystemErrorCode>(serde_json::json!(59999)).is_err());
    }

    #[test]
    fn engine_fs_errors_convert_one_to_one_preserving_path_and_custom_message() {
        let cases = [
            (fs_engine::FsErrorCode::PathNotAllowed, FilesystemErrorCode::PathNotAllowed),
            (fs_engine::FsErrorCode::DirectoryNotFound, FilesystemErrorCode::DirectoryNotFound),
            (fs_engine::FsErrorCode::PermissionDenied, FilesystemErrorCode::PermissionDenied),
            (fs_engine::FsErrorCode::SymlinkRejected, FilesystemErrorCode::SymlinkRejected),
            (fs_engine::FsErrorCode::DirectoryReadFailed, FilesystemErrorCode::DirectoryReadFailed),
            (fs_engine::FsErrorCode::InvalidPathFormat, FilesystemErrorCode::InvalidPathFormat),
            (
                fs_engine::FsErrorCode::PathTraversalDetected,
                FilesystemErrorCode::PathTraversalDetected,
            ),
            (fs_engine::FsErrorCode::FileNotFound, FilesystemErrorCode::FileNotFound),
            (fs_engine::FsErrorCode::NotADirectory, FilesystemErrorCode::NotADirectory),
            (fs_engine::FsErrorCode::NotAFile, FilesystemErrorCode::NotAFile),
        ];
        for (engine_code, core_code) in cases {
            let engine_err = fs_engine::FsError::new(engine_code)
                .with_path("/x")
                .with_message("自定义错误文案");
            let err = FilesystemError::from(engine_err);
            assert_eq!(err.code, core_code);
            assert_eq!(err.message, "自定义错误文案");
            assert_eq!(err.path.as_deref(), Some("/x"));
        }
    }

    // ------------------------------------------------------------------
    // 列目录 / 根目录 / 跳转 / 校验（仅使用临时目录）
    // ------------------------------------------------------------------

    #[test]
    fn list_directory_temp_dir_supports_sorting_pagination_keyword_and_parent_path() {
        let tmp = temp_root();
        let root = tmp.path().join("root");
        let alpha = root.join("alpha");
        let beta = root.join("beta");
        let child = alpha.join("child");
        std::fs::create_dir_all(&child).unwrap();
        std::fs::create_dir_all(&beta).unwrap();
        std::fs::write(root.join("b.txt"), b"22").unwrap();
        std::fs::write(root.join("a.txt"), b"1").unwrap();
        std::fs::write(root.join(".hidden"), b"h").unwrap();
        std::fs::write(child.join("c.txt"), b"333").unwrap();

        let service = temp_service_allowing(&root, Some(&root));

        // 默认接口行为：隐藏文件被过滤、文件夹排前、名称不区分大小写升序
        let resp = list_directory_with_service(&service, list_req(root.to_string_lossy())).unwrap();
        let names: Vec<String> = resp.entries.iter().map(|e| e.name.clone()).collect();
        assert_eq!(names, vec!["alpha", "beta", "a.txt", "b.txt"]);
        assert_eq!(resp.total, 4);
        assert_eq!(resp.page, 0);
        assert_eq!(resp.page_size, 100);
        assert!(!resp.has_more);
        assert_eq!(resp.current_path, plain_path(&root));
        assert!(resp.parent_path.is_none(), "白名单根目录无 parentPath");
        assert_eq!(resp.entries[0].entry_type, EntryType::Directory);
        assert!(resp.entries[0].size.is_none());
        assert_eq!(resp.entries[2].entry_type, EntryType::File);
        assert_eq!(resp.entries[2].size, Some(1));

        // 分页：page/page_size 原样回显，has_more 判断一致
        let mut req = list_req(root.to_string_lossy());
        req.page_size = 2;
        let page0 = list_directory_with_service(&service, req.clone()).unwrap();
        assert_eq!(page0.page_size, 2);
        assert_eq!(page0.total, 4);
        assert_eq!(page0.entries.len(), 2);
        assert!(page0.has_more);
        req.page = 1;
        let page1 = list_directory_with_service(&service, req.clone()).unwrap();
        assert_eq!(page1.page, 1);
        assert_eq!(
            page1.entries.iter().map(|e| e.name.as_str()).collect::<Vec<_>>(),
            vec!["a.txt", "b.txt"]
        );
        assert!(!page1.has_more);
        req.page = 5;
        let page5 = list_directory_with_service(&service, req).unwrap();
        assert!(page5.entries.is_empty());
        assert!(!page5.has_more);

        // keyword：trim + 大小写不敏感过滤
        let mut req = list_req(root.to_string_lossy());
        req.keyword = Some("  TXT ".to_string());
        let filtered = list_directory_with_service(&service, req).unwrap();
        assert_eq!(filtered.total, 2);
        assert_eq!(
            filtered.entries.iter().map(|e| e.name.as_str()).collect::<Vec<_>>(),
            vec!["a.txt", "b.txt"]
        );
        assert!(!filtered.has_more);

        // 子目录 parentPath 指向父目录
        let child_resp =
            list_directory_with_service(&service, list_req(child.to_string_lossy())).unwrap();
        assert_eq!(child_resp.parent_path.as_deref(), Some(plain_path(&alpha).as_str()));
        assert_eq!(
            child_resp.entries.iter().map(|e| e.name.as_str()).collect::<Vec<_>>(),
            vec!["c.txt"]
        );
    }

    #[test]
    fn list_directory_temp_dir_maps_errors_to_legacy_categories_and_messages() {
        let tmp = temp_root();
        let allowed = tmp.path().join("allowed");
        let forbidden = tmp.path().join("forbidden");
        std::fs::create_dir_all(&allowed).unwrap();
        std::fs::create_dir_all(&forbidden).unwrap();
        let file = allowed.join("f.txt");
        std::fs::write(&file, b"x").unwrap();
        let service = temp_service_allowing(&allowed, Some(&allowed));

        // 白名单外 → 50001 + path 为原始请求路径；错误体不带额外包装
        let forbidden_str = forbidden.to_string_lossy().to_string();
        let err = list_directory_with_service(&service, list_req(&forbidden_str)).unwrap_err();
        assert_eq!(err.code, FilesystemErrorCode::PathNotAllowed);
        assert_eq!(err.code.legacy_code(), 50001);
        assert_eq!(err.message, "路径不在允许访问的范围内");
        assert_eq!(err.path.as_deref(), Some(forbidden_str.as_str()));

        // 路径穿越 → 50007，优先级先于 canonicalize/白名单
        let traversal = format!("{}/../escape", allowed.to_string_lossy());
        let err = list_directory_with_service(&service, list_req(&traversal)).unwrap_err();
        assert_eq!(err.code, FilesystemErrorCode::PathTraversalDetected);
        assert_eq!(err.message, "检测到路径穿越攻击");
        assert_eq!(err.path.as_deref(), Some(traversal.as_str()));

        // 不是目录 → 50009
        let file_str = file.to_string_lossy().to_string();
        let err = list_directory_with_service(&service, list_req(&file_str)).unwrap_err();
        assert_eq!(err.code, FilesystemErrorCode::NotADirectory);
        assert_eq!(err.message, "指定路径不是目录");
        assert_eq!(err.path.as_deref(), Some(file_str.as_str()));

        // 不存在的目录（在白名单内）→ 50002（PathGuard::normalize 的 canonicalize 失败）
        let missing = allowed.join("missing");
        let missing_str = missing.to_string_lossy().to_string();
        let err = list_directory_with_service(&service, list_req(&missing_str)).unwrap_err();
        assert_eq!(err.code, FilesystemErrorCode::DirectoryNotFound);
        assert_eq!(err.message, "目录不存在");
        assert_eq!(err.path.as_deref(), Some(missing_str.as_str()));
    }

    #[test]
    fn roots_with_service_uses_allowed_roots_and_default_path_and_maps_errors() {
        let tmp = temp_root();
        let alpha = tmp.path().join("alpha");
        let beta = tmp.path().join("beta");
        let forbidden = tmp.path().join("forbidden");
        std::fs::create_dir_all(&alpha).unwrap();
        std::fs::create_dir_all(&beta).unwrap();
        std::fs::create_dir_all(&forbidden).unwrap();

        // default_path 在 allowed_paths 内：优先置顶并作为 defaultPath 返回
        let service = fs_engine::FilesystemService::new(FilesystemConfig {
            allowed_paths: vec![
                alpha.to_string_lossy().to_string(),
                beta.to_string_lossy().to_string(),
            ],
            default_path: Some(beta.to_string_lossy().to_string()),
            ..Default::default()
        });
        let resp = get_roots_with_service(&service).unwrap();
        assert_eq!(resp.roots.len(), 2);
        assert_eq!(resp.roots[0].path, plain_path(&beta));
        assert_eq!(resp.roots[1].path, plain_path(&alpha));
        assert_eq!(resp.default_path.as_deref(), Some(plain_path(&beta).as_str()));
        assert_eq!(resp.roots[0].entry_type, EntryType::Directory);
        assert_eq!(resp.roots[0].icon.as_deref(), Some("drive"));

        // default_path 不在白名单 → 50001
        let service = fs_engine::FilesystemService::new(FilesystemConfig {
            allowed_paths: vec![alpha.to_string_lossy().to_string()],
            default_path: Some(forbidden.to_string_lossy().to_string()),
            ..Default::default()
        });
        let err = get_roots_with_service(&service).unwrap_err();
        assert_eq!(err.code, FilesystemErrorCode::PathNotAllowed);
        assert_eq!(
            err.path.as_deref(),
            Some(forbidden.to_string_lossy().as_ref())
        );
    }

    #[test]
    fn goto_path_temp_dir_keeps_validity_entry_type_and_legacy_messages() {
        let tmp = temp_root();
        let root = tmp.path().join("root");
        let docs = root.join("docs");
        let file = docs.join("a.txt");
        std::fs::create_dir_all(&docs).unwrap();
        std::fs::write(&file, b"hello").unwrap();
        let service = temp_service_allowing(&root, Some(&root));

        let dir_str = docs.to_string_lossy().to_string();
        let resp = GotoResponse::from(service.goto_path(&fs_engine::GotoRequest {
            path: dir_str.clone(),
        }));
        assert!(resp.valid);
        assert_eq!(resp.resolved_path, plain_path(&docs));
        assert_eq!(resp.entry_type, Some(EntryType::Directory));
        assert!(resp.message.is_none());

        let file_str = file.to_string_lossy().to_string();
        let resp = GotoResponse::from(service.goto_path(&fs_engine::GotoRequest {
            path: file_str.clone(),
        }));
        assert!(resp.valid);
        assert_eq!(resp.resolved_path, plain_path(&file));
        assert_eq!(resp.entry_type, Some(EntryType::File));
        assert!(resp.message.is_none());

        // 不存在：normalize 报 DirectoryNotFound，resolvedPath 回显原始输入
        let missing = root.join("missing");
        let missing_str = missing.to_string_lossy().to_string();
        let resp = GotoResponse::from(service.goto_path(&fs_engine::GotoRequest {
            path: missing_str.clone(),
        }));
        assert!(!resp.valid);
        assert_eq!(resp.resolved_path, missing_str);
        assert_eq!(resp.entry_type, None);
        assert_eq!(resp.message.as_deref(), Some(format!("目录不存在: {}", missing_str).as_str()));

        // 穿越：保留旧 FsError Display 文案
        let resp = GotoResponse::from(service.goto_path(&fs_engine::GotoRequest {
            path: "../escape".to_string(),
        }));
        assert!(!resp.valid);
        assert_eq!(resp.resolved_path, "../escape");
        assert_eq!(resp.entry_type, None);
        assert_eq!(resp.message.as_deref(), Some("检测到路径穿越攻击: ../escape"));

        // 白名单外存在目录：PathNotAllowed 文案
        let outside = tmp.path().join("outside");
        std::fs::create_dir_all(&outside).unwrap();
        let outside_str = outside.to_string_lossy().to_string();
        let resp = GotoResponse::from(service.goto_path(&fs_engine::GotoRequest {
            path: outside_str.clone(),
        }));
        assert!(!resp.valid);
        assert_eq!(resp.resolved_path, outside_str);
        assert_eq!(resp.entry_type, None);
        assert_eq!(
            resp.message.as_deref(),
            Some(format!("路径不在允许访问的范围内: {}", outside_str).as_str())
        );
    }

    #[test]
    fn validate_path_temp_dir_checks_existence_and_expected_type() {
        let tmp = temp_root();
        let root = tmp.path().join("root");
        let docs = root.join("docs");
        let file = docs.join("a.txt");
        std::fs::create_dir_all(&docs).unwrap();
        std::fs::write(&file, b"hello").unwrap();
        let service = temp_service_allowing(&root, Some(&root));

        let file_str = file.to_string_lossy().to_string();
        let resp = ValidateResponse::from(service.validate_path(&fs_engine::ValidateRequest {
            path: file_str.clone(),
            entry_type: Some(EntryType::File),
        }));
        assert!(resp.valid);
        assert!(resp.exists);
        assert_eq!(resp.entry_type, Some(EntryType::File));
        assert!(resp.message.is_none());

        let resp = ValidateResponse::from(service.validate_path(&fs_engine::ValidateRequest {
            path: file_str.clone(),
            entry_type: None,
        }));
        assert!(resp.valid);
        assert_eq!(resp.entry_type, Some(EntryType::File));

        // 类型不匹配：exists 保持真实值，valid=false，文案逐字一致
        let resp = ValidateResponse::from(service.validate_path(&fs_engine::ValidateRequest {
            path: file_str.clone(),
            entry_type: Some(EntryType::Directory),
        }));
        assert!(!resp.valid);
        assert!(resp.exists);
        assert_eq!(resp.entry_type, Some(EntryType::File));
        assert_eq!(resp.message.as_deref(), Some("期望类型为目录，但实际不是"));

        let docs_str = docs.to_string_lossy().to_string();
        let resp = ValidateResponse::from(service.validate_path(&fs_engine::ValidateRequest {
            path: docs_str.clone(),
            entry_type: Some(EntryType::File),
        }));
        assert!(!resp.valid);
        assert!(resp.exists);
        assert_eq!(resp.entry_type, Some(EntryType::Directory));
        assert_eq!(resp.message.as_deref(), Some("期望类型为文件，但实际不是"));

        let resp = ValidateResponse::from(service.validate_path(&fs_engine::ValidateRequest {
            path: docs_str,
            entry_type: Some(EntryType::Directory),
        }));
        assert!(resp.valid);
        assert_eq!(resp.entry_type, Some(EntryType::Directory));

        // 不存在的路径：valid=false, exists=false
        let missing = root.join("missing");
        let missing_str = missing.to_string_lossy().to_string();
        let resp = ValidateResponse::from(service.validate_path(&fs_engine::ValidateRequest {
            path: missing_str.clone(),
            entry_type: Some(EntryType::File),
        }));
        assert!(!resp.valid);
        assert!(!resp.exists);
        assert_eq!(resp.entry_type, None);
        assert_eq!(
            resp.message.as_deref(),
            Some(format!("目录不存在: {}", missing_str).as_str())
        );

        // 穿越
        let resp = ValidateResponse::from(service.validate_path(&fs_engine::ValidateRequest {
            path: "../escape".to_string(),
            entry_type: None,
        }));
        assert!(!resp.valid);
        assert!(!resp.exists);
        assert_eq!(resp.entry_type, None);
        assert_eq!(resp.message.as_deref(), Some("检测到路径穿越攻击: ../escape"));
    }
}
