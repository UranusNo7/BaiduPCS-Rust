//! 跨账号操作域 Core 用例（阶段 1 · 切片 13）。
//!
//! 由 `server/handlers/cross_account.rs` 的业务编排迁入；handler 只保留 Axum 提取与旧响应映射。
//! 约定：
//! - DTO 可 Serialize/Deserialize，字段名与现有 HTTP 线缆兼容；
//! - 统一返回 `CoreResult<T>`；
//! - 在本文件内用 `impl Core { ... }` 暴露用例方法（内部通过 `self.state()` 访问引擎）。
//!
//! 迁移清单（与 handlers/cross_account.rs 对应）：create_cross_account_job /
//! get_cross_account_job / list_cross_account_jobs 及纯校验/路径归一化辅助逻辑。
//!
//! 错误类别与旧 `ApiResponse.code` 的对应关系（由 HTTP 适配器映射；旧 3 个路由**全部**是
//! HTTP 200 + `ApiResponse { code, message, data? }`，业务失败不改传输层状态）：
//! - `NotAuthenticated` → code 401：`source_uid` 缺省且 `active_uid` 为空（文案“未登录”）；
//! - `InvalidArgument` → code 400：请求字段校验失败、源/目标同账号、源账号或目标（下载）账号
//!   不存在或未登录、目标账号转存管理器未初始化；
//! - `NotFound` → code 404：查询单个任务时 id 不存在或已过期（“任务不存在或已过期”）；
//! - `Internal` → code 500：本域当前不会产生，仅作意外兜底。
//!
//! 校验顺序与旧 handler 逐字保持：
//! 1. 解析源账号（显式 `source_uid` 优先；缺省读 `active_uid`，为空 → 401“未登录”）；
//! 2. `build_job`：源路径校验（非空 → 均以 `/` 开头 → 去尾斜杠归一化 → 拒绝根目录 →
//!    去重保序 → 同一父目录）与模式校验（下载模式要求非空本地目录；复制/移动要求
//!    `target_dir` 以 `/` 开头并归一化）；
//! 3. 源/目标同账号拒绝（下载模式与复制/移动文案不同）；
//! 4. 依次校验源账号、目标（下载）账号在线（`client_for_or_active(Some(uid))`）；
//! 5. 校验目标账号转存管理器存在（`transfer_manager_for(target)`）；
//! 6. `cross_account::spawn_job` 登记任务并后台执行，立即返回任务快照。
//!
//! 后台编排（临时私密分享 → 目标账号转存/下载 → 撤销分享 → 移动完成后核对并删除源文件进
//! 回收站）仍完整保留在既有 `crate::cross_account` 引擎（`spawn_job` / `run_job`）；本模块
//! 只负责入口校验、账号/管理器前置检查与触发，不复制也不改变该状态机。
//!
//! 多账号语义：`source_uid` 缺省回退 active；`target_uid` 必填；三个接口都不改写任务表，
//! `get` / `list` 直接读 `state.cross_account_jobs`（列表含最近一小时内结束的，新的在前）。

use crate::auth::Uid;
use crate::core::{Core, CoreError, CoreResult};
use crate::cross_account::{self, CrossAccountJob, CrossAccountMode};
use crate::server::AppState;
use serde::{Deserialize, Serialize};
use std::collections::HashSet;

/// 未登录（`source_uid` 缺省且无活跃账号）时旧 `ApiResponse` 的文案（code=401）。
pub const NOT_LOGGED_IN_MESSAGE: &str = "未登录";

/// 查询任务不存在 / 已过期时的旧文案（code=404）。
pub const JOB_NOT_FOUND_MESSAGE: &str = "任务不存在或已过期";

/// 目标账号转存管理器未初始化时的旧文案（code=400）。
pub const TRANSFER_MANAGER_UNAVAILABLE_MESSAGE: &str =
    "目标账号转存管理器未初始化，请重新登录目标账号";

// =====================================================
// 请求 DTO
// =====================================================

/// 创建跨账号复制 / 移动 / 下载任务请求
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CreateCrossAccountJobRequest {
    /// 源账号；缺省为当前活跃账号
    #[serde(default)]
    pub source_uid: Option<u64>,
    /// 目标账号（下载模式为负责下载的账号）
    pub target_uid: u64,
    /// 源账号中的文件 / 文件夹路径
    pub paths: Vec<String>,
    /// 目标账号中的保存目录（复制 / 移动必填）
    #[serde(default)]
    pub target_dir: String,
    /// 本地下载目录（下载模式必填）
    #[serde(default)]
    pub local_download_path: Option<String>,
    pub mode: CrossAccountMode,
}

// =====================================================
// 既有任务类型的 Deserialize 补充（不改动 `crate::cross_account` 定义）
// =====================================================

/// `CrossAccountJob` 的远端反序列化形状。
///
/// 原定义只 derive 了 `Serialize`；这里用 `#[serde(remote = ...)]` 为其补上
/// `Deserialize`（供 FFI / Core 双向往返），字段与 `crate::cross_account::CrossAccountJob`
/// 一一对应——上游增删字段会在这里编译失败，不会静默漂移。
#[allow(dead_code)]
#[derive(Deserialize)]
#[serde(remote = "crate::cross_account::CrossAccountJob")]
struct CrossAccountJobDef {
    id: String,
    mode: CrossAccountMode,
    source_uid: u64,
    target_uid: u64,
    paths: Vec<String>,
    target_dir: String,
    local_download_path: Option<String>,
    transfer_task_id: Option<String>,
    stage: crate::cross_account::CrossAccountStage,
    transferred_count: usize,
    total_count: usize,
    error: Option<String>,
    failed_stage: Option<crate::cross_account::CrossAccountStage>,
    warnings: Vec<String>,
    source_deleted: bool,
    created_at: i64,
    updated_at: i64,
}

/// `CrossAccountStage` 的远端反序列化形状（`snake_case`，与既有 `Serialize` 对齐）。
#[allow(dead_code)]
#[derive(Deserialize)]
#[serde(remote = "crate::cross_account::CrossAccountStage", rename_all = "snake_case")]
enum CrossAccountStageDef {
    Checking,
    Sharing,
    Transferring,
    Revoking,
    Verifying,
    DeletingSource,
    Completed,
    Failed,
}

// `#[serde(remote = "...")]` 只生成 `Def::deserialize` 辅助函数，不直接实现 trait；
// 这里在同一 crate 内为既有类型补上 `Deserialize`（不修改 `crate::cross_account` 定义）。
impl<'de> Deserialize<'de> for crate::cross_account::CrossAccountStage {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        CrossAccountStageDef::deserialize(deserializer)
    }
}

impl<'de> Deserialize<'de> for CrossAccountJob {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        CrossAccountJobDef::deserialize(deserializer)
    }
}

// =====================================================
// 纯校验 / 构造 helpers
// =====================================================

/// 去掉尾部 `/`（根目录保持 `/`）
fn normalize_path(path: &str) -> String {
    let trimmed = path.trim();
    let stripped = trimmed.trim_end_matches('/');
    if stripped.is_empty() {
        "/".to_string()
    } else {
        stripped.to_string()
    }
}

/// 校验并归一化源路径
fn validate_source_paths(paths: &[String]) -> Result<Vec<String>, String> {
    if paths.is_empty() {
        return Err("请选择要操作的文件".to_string());
    }
    let mut seen = HashSet::new();
    let mut normalized = Vec::with_capacity(paths.len());
    for raw in paths {
        if !raw.trim().starts_with('/') {
            return Err(format!("路径必须以 / 开头: {}", raw));
        }
        let p = normalize_path(raw);
        if p == "/" {
            return Err("不能操作根目录".to_string());
        }
        if seen.insert(p.clone()) {
            normalized.push(p);
        }
    }
    // 只允许同一目录下的选中项（与网页版分享一致）。这同时排除了父子目录重叠
    // （["/d", "/d/a.txt"] 会让分享里既有整个 d 又有平级的 a.txt）和跨目录同名
    // （["/x/a.txt", "/y/a.txt"] 转存到同一目标目录必然冲突）。
    let parent = cross_account::parent_dir(&normalized[0]);
    if normalized.iter().any(|p| cross_account::parent_dir(p) != parent) {
        return Err("跨账号操作只支持同一目录下的文件，跨目录的搜索结果请分批操作".to_string());
    }
    Ok(normalized)
}

/// 校验请求字段并按模式建任务（账号是否存在由调用方另行校验）
fn build_job(
    req: &CreateCrossAccountJobRequest,
    source: Uid,
    target: Uid,
) -> Result<CrossAccountJob, String> {
    let paths = validate_source_paths(&req.paths)?;
    if req.mode == CrossAccountMode::Download {
        let local = req
            .local_download_path
            .as_deref()
            .map(str::trim)
            .unwrap_or_default();
        if local.is_empty() {
            return Err("请选择本地下载目录".to_string());
        }
        return Ok(CrossAccountJob::new_download(
            source,
            target,
            paths,
            local.to_string(),
        ));
    }
    if !req.target_dir.trim().starts_with('/') {
        return Err(format!("目标目录必须以 / 开头: {}", req.target_dir));
    }
    Ok(CrossAccountJob::new(
        req.mode,
        source,
        target,
        paths,
        normalize_path(&req.target_dir),
    ))
}

/// 解析源账号：显式 `source_uid` 优先，缺省回退当前活跃账号。
fn resolve_source_uid(source_uid: Option<u64>, active_uid: Option<Uid>) -> CoreResult<Uid> {
    match source_uid {
        Some(raw) => Ok(Uid::new(raw)),
        None => active_uid.ok_or_else(|| CoreError::not_authenticated(NOT_LOGGED_IN_MESSAGE)),
    }
}

/// 源账号与目标账号不得相同（下载模式文案与复制/移动不同）。
fn ensure_distinct_accounts(
    source: Uid,
    target: Uid,
    mode: CrossAccountMode,
) -> CoreResult<()> {
    if source == target {
        let msg = match mode {
            CrossAccountMode::Download => "下载账号与文件所属账号相同，请直接下载",
            _ => "源账号与目标账号相同，请使用普通的复制 / 移动",
        };
        return Err(CoreError::invalid_argument(msg));
    }
    Ok(())
}

/// 账号不存在或未登录（旧 code=400，文案含角色与 uid）。
fn account_unavailable_error(label: &str, uid: Uid) -> CoreError {
    CoreError::invalid_argument(format!("{}（uid={}）不存在或未登录", label, uid.raw()))
}

/// 目标账号的转存管理器未初始化（旧 code=400）。
fn transfer_manager_unavailable_error() -> CoreError {
    CoreError::invalid_argument(TRANSFER_MANAGER_UNAVAILABLE_MESSAGE)
}

// =====================================================
// 用例
// =====================================================

/// 创建跨账号复制 / 移动 / 下载任务（后台执行，立即返回任务快照）
///
/// POST /api/v1/cross-account/jobs
pub async fn create_cross_account_job(
    state: &AppState,
    req: CreateCrossAccountJobRequest,
) -> CoreResult<CrossAccountJob> {
    // 1. 源账号：显式 source_uid 优先，缺省回退 active_uid
    //    （显式 source_uid 时不读取 active_uid 锁，保持旧 handler 行为）
    let source = match req.source_uid {
        Some(raw) => resolve_source_uid(Some(raw), None)?,
        None => resolve_source_uid(None, *state.active_uid.read().await)?,
    };
    let target = Uid::new(req.target_uid);

    // 2. 字段 / 路径 / 模式校验（先于同账号与账号在线检查）
    let job = build_job(&req, source, target).map_err(CoreError::invalid_argument)?;

    // 3. 拒绝同账号操作
    ensure_distinct_accounts(source, target, req.mode)?;

    // 4. 源账号与目标（下载）账号必须存在且已登录
    let target_label = match req.mode {
        CrossAccountMode::Download => "下载账号",
        _ => "目标账号",
    };
    for (uid, label) in [(source, "源账号"), (target, target_label)] {
        if state.client_for_or_active(Some(uid)).await.is_none() {
            return Err(account_unavailable_error(label, uid));
        }
    }

    // 5. 目标账号必须已有转存管理器
    if state.transfer_manager_for(target).is_none() {
        return Err(transfer_manager_unavailable_error());
    }

    // 6. 登记任务并后台执行（编排在 crate::cross_account 引擎内），立即返回快照
    Ok(cross_account::spawn_job(state, job))
}

/// 查询单个跨账号任务
///
/// GET /api/v1/cross-account/jobs/:id
pub async fn get_cross_account_job(
    state: &AppState,
    id: &str,
) -> CoreResult<CrossAccountJob> {
    state
        .cross_account_jobs
        .get(id)
        .ok_or_else(|| CoreError::not_found(JOB_NOT_FOUND_MESSAGE))
}

/// 列出跨账号任务（含最近一小时内结束的），新的在前
///
/// GET /api/v1/cross-account/jobs
pub async fn list_cross_account_jobs(state: &AppState) -> CoreResult<Vec<CrossAccountJob>> {
    Ok(state.cross_account_jobs.list())
}

// =====================================================
// Core 门面（FFI / HTTP 统一入口；均带 `ensure_running` 守卫）
// =====================================================

impl Core {
    /// 创建跨账号任务用例（`POST /api/v1/cross-account/jobs`）。
    pub async fn create_cross_account_job(
        &self,
        req: CreateCrossAccountJobRequest,
    ) -> CoreResult<CrossAccountJob> {
        self.ensure_running()?;
        create_cross_account_job(self.state(), req).await
    }

    /// 查询单个跨账号任务用例（`GET /api/v1/cross-account/jobs/:id`）。
    pub async fn get_cross_account_job(&self, id: &str) -> CoreResult<CrossAccountJob> {
        self.ensure_running()?;
        get_cross_account_job(self.state(), id).await
    }

    /// 列出跨账号任务用例（`GET /api/v1/cross-account/jobs`）。
    pub async fn list_cross_account_jobs(&self) -> CoreResult<Vec<CrossAccountJob>> {
        self.ensure_running()?;
        list_cross_account_jobs(self.state()).await
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn req(json: &str) -> CreateCrossAccountJobRequest {
        serde_json::from_str(json).unwrap()
    }

    fn build(json: &str) -> Result<CrossAccountJob, String> {
        build_job(&req(json), Uid::new(1), Uid::new(2))
    }

    // ------------------------------------------------------------------
    // 原有内联单测（迁移自 handlers/cross_account.rs，断言原样保留）
    // ------------------------------------------------------------------

    #[test]
    fn source_paths_normalize_and_dedup() {
        let paths = validate_source_paths(&["/a/b/".into(), "/a/b".into(), "/a/c".into()]).unwrap();
        assert_eq!(paths, vec!["/a/b".to_string(), "/a/c".to_string()]);
    }

    #[test]
    fn source_paths_require_same_parent() {
        // 父子重叠
        assert!(validate_source_paths(&["/d".into(), "/d/a.txt".into()]).is_err());
        // 跨目录同名
        assert!(validate_source_paths(&["/x/a.txt".into(), "/y/a.txt".into()]).is_err());
        // 同目录多选、根目录多选
        assert!(validate_source_paths(&["/d/a".into(), "/d/b".into()]).is_ok());
        assert!(validate_source_paths(&["/a".into(), "/b".into()]).is_ok());
    }

    #[test]
    fn source_paths_reject_bad_input() {
        assert!(validate_source_paths(&[]).is_err());
        assert!(validate_source_paths(&["a/b".into()]).is_err());
        assert!(validate_source_paths(&["/".into()]).is_err());
    }

    #[test]
    fn build_copy_move_job_normalizes_target_dir() {
        let job = build(r#"{"target_uid":2,"paths":["/a"],"target_dir":"/dst/","mode":"move"}"#).unwrap();
        assert_eq!(job.mode, CrossAccountMode::Move);
        assert_eq!(job.target_dir, "/dst");
        assert!(job.local_download_path.is_none());
        let job = build(r#"{"target_uid":2,"paths":["/a"],"target_dir":"/","mode":"copy"}"#).unwrap();
        assert_eq!(job.target_dir, "/");
        // 复制 / 移动必须给出网盘目录
        assert!(build(r#"{"target_uid":2,"paths":["/a"],"target_dir":"dst","mode":"copy"}"#).is_err());
        assert!(build(r#"{"target_uid":2,"paths":["/a"],"mode":"copy"}"#).is_err());
    }

    #[test]
    fn build_download_job_requires_local_path() {
        let job = build(
            r#"{"target_uid":2,"paths":["/d/a","/d/b"],"local_download_path":" D:/dl ","mode":"download"}"#,
        )
            .unwrap();
        assert_eq!(job.mode, CrossAccountMode::Download);
        assert_eq!(job.paths, vec!["/d/a".to_string(), "/d/b".to_string()]);
        assert_eq!(job.local_download_path.as_deref(), Some("D:/dl"));
        assert_eq!(job.target_dir, "");
        assert!(build(r#"{"target_uid":2,"paths":["/a"],"mode":"download"}"#).is_err());
        assert!(build(r#"{"target_uid":2,"paths":["/a"],"local_download_path":"  ","mode":"download"}"#).is_err());
        // 源路径规则对下载同样适用
        assert!(build(r#"{"target_uid":2,"paths":["/x/a","/y/b"],"local_download_path":"D:/dl","mode":"download"}"#).is_err());
    }

    #[test]
    fn request_mode_deserializes() {
        let r = req(r#"{"target_uid":2,"paths":["/a"],"target_dir":"/","mode":"move"}"#);
        assert_eq!(r.mode, CrossAccountMode::Move);
        assert!(r.source_uid.is_none());
        assert_eq!(req(r#"{"target_uid":2,"paths":["/a"],"mode":"download"}"#).mode, CrossAccountMode::Download);
    }

    // ------------------------------------------------------------------
    // 校验顺序 / 精确文案
    // ------------------------------------------------------------------

    #[test]
    fn source_path_error_messages_match_legacy_wording() {
        assert_eq!(
            validate_source_paths(&[]).unwrap_err(),
            "请选择要操作的文件"
        );
        assert_eq!(
            validate_source_paths(&["a/b".into()]).unwrap_err(),
            "路径必须以 / 开头: a/b"
        );
        assert_eq!(
            validate_source_paths(&["/".into()]).unwrap_err(),
            "不能操作根目录"
        );
        assert_eq!(
            validate_source_paths(&["/d".into(), "/d/a.txt".into()]).unwrap_err(),
            "跨账号操作只支持同一目录下的文件，跨目录的搜索结果请分批操作"
        );
        // 空白字符串按 trim 后判断
        assert_eq!(
            validate_source_paths(&["   ".into()]).unwrap_err(),
            "路径必须以 / 开头:    "
        );
        // 首尾空白被 trim；重复项去重且保序
        assert_eq!(
            validate_source_paths(&[" /a/x/ ".into(), "/a/y".into(), "/a/x".into()]).unwrap(),
            vec!["/a/x".to_string(), "/a/y".to_string()]
        );
    }

    #[test]
    fn target_dir_and_local_path_error_messages_match_legacy_wording() {
        let err = build(r#"{"target_uid":2,"paths":["/a"],"target_dir":" dst ","mode":"copy"}"#)
            .unwrap_err();
        assert_eq!(err, "目标目录必须以 / 开头:  dst ");

        let err = build(r#"{"target_uid":2,"paths":["/a"],"local_download_path":"  ","mode":"download"}"#)
            .unwrap_err();
        assert_eq!(err, "请选择本地下载目录");

        let err = build(r#"{"target_uid":2,"paths":["/a"],"local_download_path":null,"mode":"download"}"#)
            .unwrap_err();
        assert_eq!(err, "请选择本地下载目录");

        // 源路径校验先于模式字段校验
        let err = build(r#"{"target_uid":2,"paths":[],"mode":"download"}"#).unwrap_err();
        assert_eq!(err, "请选择要操作的文件");
        let err = build(r#"{"target_uid":2,"paths":[],"target_dir":"dst","mode":"copy"}"#).unwrap_err();
        assert_eq!(err, "请选择要操作的文件");
    }

    #[test]
    fn normalize_path_keeps_root_and_trims_trailing_slashes() {
        assert_eq!(normalize_path("/"), "/");
        assert_eq!(normalize_path("  /// "), "/");
        assert_eq!(normalize_path("/a/b/"), "/a/b");
        assert_eq!(normalize_path(" /a/b/// "), "/a/b");
        assert_eq!(normalize_path("/a"), "/a");
    }

    #[test]
    fn build_download_job_trims_local_path_and_leaves_target_dir_empty() {
        let job = build(
            r#"{"target_uid":2,"paths":["/d/a"],"local_download_path":"  D:/dl  ","target_dir":"/ignored","mode":"download"}"#,
        )
        .unwrap();
        assert_eq!(job.local_download_path.as_deref(), Some("D:/dl"));
        assert_eq!(job.target_dir, "");
        assert_eq!(job.mode, CrossAccountMode::Download);
        assert!(job.transfer_task_id.is_none());
        assert!(job.error.is_none());

        // 下载模式不校验 target_dir
        assert!(build(r#"{"target_uid":2,"paths":["/d/a"],"local_download_path":"D:/dl","target_dir":"relative","mode":"download"}"#).is_ok());
    }

    // ------------------------------------------------------------------
    // 源账号解析 / 同账号拒绝 / 账号与管理器校验错误
    // ------------------------------------------------------------------

    #[test]
    fn source_uid_resolution_prefers_explicit_and_falls_back_to_active() {
        assert_eq!(resolve_source_uid(Some(5), None).unwrap(), Uid::new(5));
        assert_eq!(
            resolve_source_uid(Some(5), Some(Uid::new(9))).unwrap(),
            Uid::new(5)
        );
        assert_eq!(
            resolve_source_uid(None, Some(Uid::new(9))).unwrap(),
            Uid::new(9)
        );
        let err = resolve_source_uid(None, None).unwrap_err();
        assert_eq!(err.code, crate::core::CoreErrorCode::NotAuthenticated);
        assert_eq!(err.message, "未登录");
    }

    #[test]
    fn same_account_rejection_messages_match_legacy_wording() {
        let err = ensure_distinct_accounts(Uid::new(3), Uid::new(3), CrossAccountMode::Copy)
            .unwrap_err();
        assert_eq!(err.code, crate::core::CoreErrorCode::InvalidArgument);
        assert_eq!(err.message, "源账号与目标账号相同，请使用普通的复制 / 移动");

        let err = ensure_distinct_accounts(Uid::new(3), Uid::new(3), CrossAccountMode::Move)
            .unwrap_err();
        assert_eq!(err.message, "源账号与目标账号相同，请使用普通的复制 / 移动");

        let err = ensure_distinct_accounts(Uid::new(3), Uid::new(3), CrossAccountMode::Download)
            .unwrap_err();
        assert_eq!(err.code, crate::core::CoreErrorCode::InvalidArgument);
        assert_eq!(err.message, "下载账号与文件所属账号相同，请直接下载");

        assert!(ensure_distinct_accounts(Uid::new(3), Uid::new(4), CrossAccountMode::Copy).is_ok());
    }

    #[test]
    fn account_and_manager_errors_use_legacy_labels_and_message() {
        let err = account_unavailable_error("源账号", Uid::new(1));
        assert_eq!(err.code, crate::core::CoreErrorCode::InvalidArgument);
        assert_eq!(err.message, "源账号（uid=1）不存在或未登录");

        let err = account_unavailable_error("目标账号", Uid::new(2));
        assert_eq!(err.message, "目标账号（uid=2）不存在或未登录");

        let err = account_unavailable_error("下载账号", Uid::new(8));
        assert_eq!(err.message, "下载账号（uid=8）不存在或未登录");

        let err = transfer_manager_unavailable_error();
        assert_eq!(err.code, crate::core::CoreErrorCode::InvalidArgument);
        assert_eq!(
            err.message,
            "目标账号转存管理器未初始化，请重新登录目标账号"
        );
    }

    // ------------------------------------------------------------------
    // DTO 线缆兼容 / 双向 serde
    // ------------------------------------------------------------------

    #[test]
    fn create_request_deserializes_legacy_defaults_and_roundtrips() {
        let r: CreateCrossAccountJobRequest = serde_json::from_str(
            r#"{"source_uid":9,"target_uid":2,"paths":["/a"],"target_dir":"/dst","local_download_path":"D:/dl","mode":"copy"}"#,
        )
        .unwrap();
        assert_eq!(r.source_uid, Some(9));
        assert_eq!(r.target_uid, 2);
        assert_eq!(r.paths, vec!["/a".to_string()]);
        assert_eq!(r.target_dir, "/dst");
        assert_eq!(r.local_download_path.as_deref(), Some("D:/dl"));
        assert_eq!(r.mode, CrossAccountMode::Copy);

        let round: CreateCrossAccountJobRequest =
            serde_json::from_value(serde_json::to_value(&r).unwrap()).unwrap();
        assert_eq!(round.source_uid, Some(9));
        assert_eq!(round.target_uid, 2);
        assert_eq!(round.paths, r.paths);
        assert_eq!(round.target_dir, "/dst");
        assert_eq!(round.local_download_path.as_deref(), Some("D:/dl"));
        assert_eq!(round.mode, CrossAccountMode::Copy);

        // 缺省字段：source_uid=None、target_dir=""、local_download_path=None
        let defaulted = req(r#"{"target_uid":2,"paths":["/a"],"mode":"move"}"#);
        assert_eq!(defaulted.source_uid, None);
        assert_eq!(defaulted.target_dir, "");
        assert_eq!(defaulted.local_download_path, None);
        let json = serde_json::to_value(&defaulted).unwrap();
        assert_eq!(json["mode"], "move");
        assert!(json["source_uid"].is_null());
        assert!(json["local_download_path"].is_null());
        assert_eq!(json["target_dir"], "");
    }

    #[test]
    fn cross_account_job_is_deserializable_and_roundtrips() {
        let mut job = CrossAccountJob::new(
            CrossAccountMode::Move,
            Uid::new(1),
            Uid::new(2),
            vec!["/a".to_string(), "/b".to_string()],
            "/dst".to_string(),
        );
        job.stage = crate::cross_account::CrossAccountStage::Completed;
        job.transferred_count = 2;
        job.total_count = 2;
        job.transfer_task_id = Some("t-1".to_string());
        job.failed_stage = Some(crate::cross_account::CrossAccountStage::Transferring);
        job.warnings = vec!["partial".to_string()];
        job.source_deleted = true;
        job.error = Some("none".to_string());

        let json = serde_json::to_value(&job).unwrap();
        assert_eq!(json["mode"], "move");
        assert_eq!(json["stage"], "completed");
        assert_eq!(json["failed_stage"], "transferring");
        assert_eq!(json["source_uid"], 1);
        assert_eq!(json["target_uid"], 2);
        assert_eq!(json["paths"], serde_json::json!(["/a", "/b"]));
        assert_eq!(json["target_dir"], "/dst");

        let back: CrossAccountJob = serde_json::from_value(json).unwrap();
        assert_eq!(back.id, job.id);
        assert_eq!(back.mode, job.mode);
        assert_eq!(back.source_uid, job.source_uid);
        assert_eq!(back.target_uid, job.target_uid);
        assert_eq!(back.paths, job.paths);
        assert_eq!(back.target_dir, job.target_dir);
        assert_eq!(back.local_download_path, job.local_download_path);
        assert_eq!(back.transfer_task_id, job.transfer_task_id);
        assert_eq!(back.stage, job.stage);
        assert_eq!(back.transferred_count, job.transferred_count);
        assert_eq!(back.total_count, job.total_count);
        assert_eq!(back.error, job.error);
        assert_eq!(back.failed_stage, job.failed_stage);
        assert_eq!(back.warnings, job.warnings);
        assert_eq!(back.source_deleted, job.source_deleted);
        assert_eq!(back.created_at, job.created_at);
        assert_eq!(back.updated_at, job.updated_at);
    }

    #[test]
    fn cross_account_stage_deserializes_all_snake_case_variants() {
        use crate::cross_account::CrossAccountStage as S;
        for (raw, expected) in [
            ("\"checking\"", S::Checking),
            ("\"sharing\"", S::Sharing),
            ("\"transferring\"", S::Transferring),
            ("\"revoking\"", S::Revoking),
            ("\"verifying\"", S::Verifying),
            ("\"deleting_source\"", S::DeletingSource),
            ("\"completed\"", S::Completed),
            ("\"failed\"", S::Failed),
        ] {
            let parsed: S = serde_json::from_str(raw).unwrap();
            assert_eq!(parsed, expected);
        }
    }
}
