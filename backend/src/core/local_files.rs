//! 本地文件管理域 Core 用例（阶段 1 · 切片 18）。
//!
//! 由 `server/handlers/local_files.rs` 的业务编排迁入；handler 只保留 Axum 提取与旧响应映射。
//!
//! 约束（与旧实现逐行对齐）：
//! - 列表：以当前配置的下载目录（`canonicalize()`，失败时回退原值）构造独立
//!   `FilesystemService` 白名单；`path` 为空时列出下载目录本身；`keyword` 恒为 None；
//!   分页/排序选项透传。失败时旧接口返回 HTTP 200 + `ApiResponse::error(500, "列出本地文件失败: {e}")`，
//!   本模块返回 `CoreError(Internal)`，`message` 已是完整旧文案。
//! - 删除：`paths` 为空 → `InvalidArgument("路径列表不能为空")`（旧 HTTP 200 + code 400）；
//!   否则逐项 `canonicalize()` 并要求规范化后位于下载目录内（防 `..`、符号链接与绝对路径越界），
//!   目录 `remove_dir_all`、文件 `remove_file`；失败项收集进 `failed_paths`，成功数计入
//!   `deleted_count`，整体仍返回成功（部分失败不报错）。
//! - 同步文件 IO 放进 `spawn_blocking`，避免阻塞异步运行时（响应结果不变）。
//! - 只读保护沿用既有语义：HTTP 由全局只读中间件在路由入口拦截；本模块不额外改变行为。

use crate::core::filesystem::{ListRequest, ListResponse, SortField, SortOrder};
use crate::core::{Core, CoreError, CoreResult};
use crate::filesystem::{FilesystemConfig, FilesystemService};
use crate::server::AppState;
use serde::{Deserialize, Serialize};
use std::path::Path;
use tracing::{error, info};

// ============================================================================
// DTO
// ============================================================================

fn default_page_size() -> usize {
    100
}

/// 本地文件列表查询参数（`GET /api/v1/local-files`；旧线缆名 `LocalFileListQuery`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LocalFileListQuery {
    /// 目录路径；缺省/空串时列出下载目录
    #[serde(default)]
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
}

/// 删除本地文件请求（`POST /api/v1/local-files/delete`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DeleteLocalFilesRequest {
    /// 待删除的本地路径列表（必须全部位于下载目录内）
    pub paths: Vec<String>,
}

/// 删除本地文件响应数据（旧线缆名 `DeleteLocalFilesData`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DeleteLocalFilesData {
    /// 成功删除的条目数（目录按 1 项计）
    pub deleted_count: usize,
    /// 校验失败或删除失败的原始路径
    pub failed_paths: Vec<String>,
}

// ============================================================================
// 纯逻辑 helpers（便于单测，不依赖 AppState）
// ============================================================================

/// 用下载目录构造独立白名单的 `FilesystemService` 并列出目录。
fn list_local_files_in_dir(
    download_dir: &Path,
    query: LocalFileListQuery,
) -> CoreResult<ListResponse> {
    let LocalFileListQuery {
        path,
        page,
        page_size,
        sort_field,
        sort_order,
    } = query;

    let download_dir = download_dir
        .canonicalize()
        .unwrap_or_else(|_| download_dir.to_path_buf());
    let download_dir_str = download_dir.to_string_lossy().to_string();

    let service = FilesystemService::new(FilesystemConfig {
        allowed_paths: vec![download_dir_str.clone()],
        default_path: Some(download_dir_str.clone()),
        ..Default::default()
    });

    let list_path = if path.is_empty() {
        download_dir_str
    } else {
        path
    };

    let req = ListRequest {
        path: list_path,
        page,
        page_size,
        sort_field,
        sort_order,
        keyword: None,
    };

    match service.list_directory(&req.into()) {
        Ok(response) => Ok(ListResponse::from(response)),
        Err(e) => {
            error!("列出本地文件失败: {}", e);
            Err(CoreError::internal(format!("列出本地文件失败: {}", e)))
        }
    }
}

/// 同步删除实现：逐项 canonicalize → 校验位于下载目录内 → 目录/文件分别删除。
fn delete_local_files_blocking(
    download_dir: &Path,
    paths: &[String],
) -> DeleteLocalFilesData {
    let mut deleted_count = 0usize;
    let mut failed_paths = Vec::new();

    for path_str in paths {
        let path = Path::new(path_str);
        let canonical = match path.canonicalize() {
            Ok(p) => p,
            Err(_) => {
                failed_paths.push(path_str.clone());
                continue;
            }
        };

        if !canonical.starts_with(download_dir) {
            error!("路径不在下载目录内: {}", path_str);
            failed_paths.push(path_str.clone());
            continue;
        }

        let result = if canonical.is_dir() {
            std::fs::remove_dir_all(&canonical)
        } else {
            std::fs::remove_file(&canonical)
        };

        match result {
            Ok(()) => deleted_count += 1,
            Err(e) => {
                error!("删除失败 {}: {}", path_str, e);
                failed_paths.push(path_str.clone());
            }
        }
    }

    info!(
        "本地文件删除完成: 成功={}, 失败={}",
        deleted_count,
        failed_paths.len()
    );
    DeleteLocalFilesData {
        deleted_count,
        failed_paths,
    }
}

// ============================================================================
// 用例自由函数（HTTP 适配器与 Core 方法共用）
// ============================================================================

/// `GET /api/v1/local-files`：列出下载目录（或下载目录内的指定子路径）内容。
pub async fn list_local_files(
    state: &AppState,
    query: LocalFileListQuery,
) -> CoreResult<ListResponse> {
    let download_dir = state.config.read().await.download.download_dir.clone();
    list_local_files_in_dir(Path::new(&download_dir), query)
}

/// `POST /api/v1/local-files/delete`：删除下载目录内的本地文件/目录。
pub async fn delete_local_files(
    state: &AppState,
    request: DeleteLocalFilesRequest,
) -> CoreResult<DeleteLocalFilesData> {
    info!("API: 删除本地文件 paths={:?}", request.paths);

    if request.paths.is_empty() {
        return Err(CoreError::invalid_argument("路径列表不能为空"));
    }

    let download_dir = state.config.read().await.download.download_dir.clone();
    let download_dir = download_dir.canonicalize().unwrap_or(download_dir);
    let paths = request.paths;

    let data = tokio::task::spawn_blocking(move || {
        delete_local_files_blocking(&download_dir, &paths)
    })
    .await
    .map_err(|e| CoreError::internal(format!("删除本地文件失败: {}", e)))?;

    Ok(data)
}

// ============================================================================
// Core 门面（FFI / 后续宿主直接调用；均带 `ensure_running` 守卫）
// ============================================================================

impl Core {
    /// `GET /api/v1/local-files`
    pub async fn list_local_files(&self, query: LocalFileListQuery) -> CoreResult<ListResponse> {
        self.ensure_running()?;
        list_local_files(self.state(), query).await
    }

    /// `POST /api/v1/local-files/delete`
    pub async fn delete_local_files(
        &self,
        request: DeleteLocalFilesRequest,
    ) -> CoreResult<DeleteLocalFilesData> {
        self.ensure_running()?;
        delete_local_files(self.state(), request).await
    }
}

// ============================================================================
// 单测（全部限定在临时目录内，不触碰宿主用户目录）
// ============================================================================

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::filesystem::{EntryType, ListRequest as FsListRequest};
    use crate::core::CoreErrorCode;

    fn query_for(path: impl Into<String>) -> LocalFileListQuery {
        LocalFileListQuery {
            path: path.into(),
            page: 0,
            page_size: 100,
            sort_field: SortField::Name,
            sort_order: SortOrder::Asc,
        }
    }

    #[test]
    fn query_defaults_match_legacy_wire_contract() {
        let q: LocalFileListQuery = serde_json::from_value(serde_json::json!({})).unwrap();
        assert_eq!(q.path, "");
        assert_eq!(q.page, 0);
        assert_eq!(q.page_size, 100);
        assert_eq!(q.sort_field, SortField::Name);
        assert_eq!(q.sort_order, SortOrder::Asc);

        let q: LocalFileListQuery = serde_json::from_value(serde_json::json!({
            "path": "/downloads/sub",
            "page": 3,
            "page_size": 25,
            "sort_field": "updated_at",
            "sort_order": "desc"
        }))
        .unwrap();
        assert_eq!(q.path, "/downloads/sub");
        assert_eq!(q.page, 3);
        assert_eq!(q.page_size, 25);
        assert_eq!(q.sort_field, SortField::UpdatedAt);
        assert_eq!(q.sort_order, SortOrder::Desc);

        let roundtrip: LocalFileListQuery =
            serde_json::from_value(serde_json::to_value(&q).unwrap()).unwrap();
        assert_eq!(roundtrip, q);
    }

    #[test]
    fn delete_dtos_serialize_with_legacy_field_names() {
        let req: DeleteLocalFilesRequest =
            serde_json::from_value(serde_json::json!({"paths": ["/a", "/b"]})).unwrap();
        assert_eq!(req.paths, vec!["/a".to_string(), "/b".to_string()]);

        let data = DeleteLocalFilesData {
            deleted_count: 2,
            failed_paths: vec!["/c".to_string()],
        };
        let value = serde_json::to_value(&data).unwrap();
        assert_eq!(
            value,
            serde_json::json!({"deleted_count": 2, "failed_paths": ["/c"]})
        );
        let roundtrip: DeleteLocalFilesData = serde_json::from_value(value).unwrap();
        assert_eq!(roundtrip, data);
    }

    #[test]
    fn list_in_temp_download_dir_defaults_to_download_dir_and_paginates() {
        let tmp = tempfile::tempdir().unwrap();
        let download = tmp.path().join("downloads");
        let sub = download.join("sub");
        std::fs::create_dir_all(&sub).unwrap();
        std::fs::write(download.join("b.bin"), b"22").unwrap();
        std::fs::write(download.join("a.bin"), b"1").unwrap();
        std::fs::write(sub.join("c.txt"), b"3").unwrap();

        // 空 path 使用下载目录；白名单根目录 parentPath 为 None
        let resp = list_local_files_in_dir(&download, query_for("")).unwrap();
        assert_eq!(
            resp.entries.iter().map(|e| e.name.as_str()).collect::<Vec<_>>(),
            vec!["sub", "a.bin", "b.bin"]
        );
        assert_eq!(resp.total, 3);
        assert_eq!(resp.page, 0);
        assert_eq!(resp.page_size, 100);
        assert!(!resp.has_more);
        assert!(resp.parent_path.is_none());
        assert_eq!(resp.entries[0].entry_type, EntryType::Directory);
        assert!(resp.current_path.ends_with("downloads"));

        // 显式子路径 + 分页选项
        let mut q = query_for(sub.to_string_lossy());
        q.page = 0;
        q.page_size = 1;
        let page = list_local_files_in_dir(&download, q.clone()).unwrap();
        assert_eq!(page.total, 1);
        assert_eq!(page.page_size, 1);
        assert_eq!(page.page, 0);
        assert!(!page.has_more);
        assert_eq!(page.entries[0].name, "c.txt");
        assert!(page.parent_path.is_some());

        // 逐页列根目录：page_size=2 时第 0 页 2 条 + has_more，第 1 页 1 条
        let mut q = query_for(download.to_string_lossy());
        q.page_size = 2;
        let p0 = list_local_files_in_dir(&download, q.clone()).unwrap();
        assert_eq!(p0.entries.len(), 2);
        assert_eq!(p0.total, 3);
        assert!(p0.has_more);
        q.page = 1;
        let p1 = list_local_files_in_dir(&download, q).unwrap();
        assert_eq!(p1.entries.len(), 1);
        assert_eq!(p1.entries[0].name, "b.bin");
        assert!(!p1.has_more);
    }

    #[test]
    fn list_in_temp_download_dir_rejects_outside_traversal_and_missing_with_legacy_message() {
        let tmp = tempfile::tempdir().unwrap();
        let download = tmp.path().join("downloads");
        let outside = tmp.path().join("outside");
        std::fs::create_dir_all(&download).unwrap();
        std::fs::create_dir_all(&outside).unwrap();
        std::fs::write(outside.join("secret.txt"), b"no").unwrap();

        // 白名单外路径：ApiResponse::error(500, format!("列出本地文件失败: {e}"))
        let outside_str = outside.to_string_lossy().to_string();
        let err = list_local_files_in_dir(&download, query_for(&outside_str)).unwrap_err();
        assert_eq!(err.code, CoreErrorCode::Internal);
        assert_eq!(
            err.message,
            format!("列出本地文件失败: 路径不在允许访问的范围内: {}", outside_str)
        );

        // 穿越序列由 PathGuard 优先拒绝
        let traversal = format!("{}/../outside", download.to_string_lossy());
        let err = list_local_files_in_dir(&download, query_for(&traversal)).unwrap_err();
        assert_eq!(
            err.message,
            format!("列出本地文件失败: 检测到路径穿越攻击: {}", traversal)
        );

        // 下载目录内不存在路径 → DirectoryNotFound 文案
        let missing = download.join("missing");
        let missing_str = missing.to_string_lossy().to_string();
        let err = list_local_files_in_dir(&download, query_for(&missing_str)).unwrap_err();
        assert_eq!(
            err.message,
            format!("列出本地文件失败: 目录不存在: {}", missing_str)
        );

        // 目标为文件 → NotADirectory 文案
        let file_str = outside.join("secret.txt").to_string_lossy().to_string();
        let err = list_local_files_in_dir(&download, query_for(&file_str)).unwrap_err();
        // outside 不在白名单，故被白名单拒绝而不是 NotADirectory；在白名单内的文件才报 NotADirectory
        assert_eq!(
            err.message,
            format!("列出本地文件失败: 路径不在允许访问的范围内: {}", file_str)
        );

        let inner_file = download.join("inner.txt");
        std::fs::write(&inner_file, b"x").unwrap();
        let inner_str = inner_file.to_string_lossy().to_string();
        let err = list_local_files_in_dir(&download, query_for(&inner_str)).unwrap_err();
        assert_eq!(
            err.message,
            format!("列出本地文件失败: 指定路径不是目录: {}", inner_str)
        );
    }

    #[test]
    fn list_into_engine_request_keeps_default_keyword_none() {
        // 确认 local_files 的 keyword 恒为 None（旧 handler 不暴露该参数）
        let req = FsListRequest {
            path: "/x".to_string(),
            page: 1,
            page_size: 20,
            sort_field: SortField::Size,
            sort_order: SortOrder::Desc,
            keyword: None,
        };
        let converted: crate::filesystem::ListRequest = req.clone().into();
        assert_eq!(converted.path, "/x");
        assert_eq!(converted.page, 1);
        assert_eq!(converted.page_size, 20);
        assert!(converted.keyword.is_none());
    }

    #[test]
    fn delete_blocking_removes_only_canonical_paths_inside_download_dir() {
        let tmp = tempfile::tempdir().unwrap();
        let download = tmp.path().join("downloads");
        let sub = download.join("sub");
        let outside = tmp.path().join("outside");
        std::fs::create_dir_all(&sub).unwrap();
        std::fs::create_dir_all(&outside).unwrap();

        let inside_file = download.join("a.txt");
        let keep_file = download.join("keep.txt");
        let nested_file = sub.join("nested.txt");
        let outside_file = outside.join("outside.txt");
        std::fs::write(&inside_file, b"a").unwrap();
        std::fs::write(&keep_file, b"k").unwrap();
        std::fs::write(&nested_file, b"n").unwrap();
        std::fs::write(&outside_file, b"o").unwrap();

        let download_canonical = download.canonicalize().unwrap();
        let outside_str = outside_file.to_string_lossy().to_string();
        let traversal_str = format!(
            "{}/../outside/outside.txt",
            download_canonical.to_string_lossy()
        );
        let missing_str = download.join("missing.txt").to_string_lossy().to_string();
        let paths = vec![
            inside_file.to_string_lossy().to_string(),
            sub.to_string_lossy().to_string(),
            outside_str.clone(),
            traversal_str.clone(),
            missing_str.clone(),
        ];

        let data = delete_local_files_blocking(&download_canonical, &paths);
        assert_eq!(data.deleted_count, 2, "仅下载目录内的文件与目录被删除");
        assert_eq!(
            data.failed_paths,
            vec![outside_str, traversal_str, missing_str],
            "越界/穿越/不存在路径按原顺序收集"
        );
        assert!(!inside_file.exists());
        assert!(!sub.exists(), "目录应递归删除");
        assert!(keep_file.exists(), "未请求的下载目录内文件保留");
        assert!(outside_file.exists(), "下载目录外文件绝不能被删除");
    }

    #[test]
    fn delete_blocking_with_empty_paths_is_noop() {
        let tmp = tempfile::tempdir().unwrap();
        let download = tmp.path().canonicalize().unwrap();
        let data = delete_local_files_blocking(&download, &[]);
        assert_eq!(data.deleted_count, 0);
        assert!(data.failed_paths.is_empty());
    }
}
