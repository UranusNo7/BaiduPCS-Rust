//! 离线下载域 Core 用例（阶段 1 · 切片 10）。
//!
//! 由 `server/handlers/cloud_dl.rs` 的业务编排迁入；handler 只保留 Axum 提取与旧响应映射。
//! 约定：
//! - DTO 可 Serialize/Deserialize，字段名与现有 HTTP 线缆兼容；
//! - 统一返回 `CoreResult<T>`；
//! - 在本文件内用 `impl Core { ... }` 暴露用例方法（内部通过 `self.state()` 访问引擎）。
//!
//! 迁移清单（与 handlers/cloud_dl.rs 对应）：add_task / list_tasks / clear_tasks /
//! refresh_tasks / query_task / delete_task / cancel_task。
//!
//! 错误类别与旧 `ApiResponse.code` 的对应关系（由 HTTP 适配器映射；旧 7 个路由**全部**是
//! HTTP 200 + `ApiResponse { code, message, data? }`，业务失败不改传输层状态）：
//! - `InvalidArgument` → code 400：仅 `add_task` 显式 `uid`（或 `owner_uid`）与当前
//!   活跃账号不一致（跨账号创建被拒绝，文案保留 active/请求两个 uid）；
//! - `NotAuthenticated` → code 401：未登录 / 无活跃账号 / 活跃账号的客户端未初始化
//!   （统一文案 [`NOT_LOGGED_IN_MESSAGE`]）；
//! - `NotFound` → code 404：仅 `query_task` 上游成功返回但任务列表为空（“任务不存在”）；
//! - `Internal` → code 500：客户端懒加载失败（“无法构造目标账号客户端: …”）、各上游
//!   百度调用失败（“<动作>失败: …”）、以及 `add_task` 的“任务已创建但自动下载监控
//!   初始化失败”半成功错误（`task_id` 在文案中回传）。`message` 即旧接口最终展示文案。
//!
//! 多账号语义（逐路由保持原实现，不扩权）：
//! - `add_task`：只允许在当前活跃账号下创建；显式 `uid` 必须等于 active（`Some(active)`
//!   等价于未传）；按 active 懒加载 client（`ensure_client_for_uid`）；`auto_download`
//!   开启时按 active 取 `CloudDlMonitor`，缺失则 `init_cloud_dl_monitor_for` 兜底，
//!   仍拿不到则返回“任务已创建但监控初始化失败”的错误；注册失败不吞配置。
//! - `list_tasks` / `refresh_tasks` / `query_task`：只走当前活跃账号，响应前把每个任务的
//!   `owner_uid` 盖成 active（`CloudDlTaskInfo.owner_uid` 为 `Some(active)` 时序列化，
//!   `None` 时省略，线缆形状不变）；
//! - `cancel_task` / `delete_task` / `clear_tasks`：只走 `active_client()`（无活跃账号或
//!   无客户端统一 401）；上游任何失败一律 `Internal`（旧实现没有 404/409 分支）。
//!
//! 说明：
//! - 本域旧实现不存在 `LegacyHistoryReadonly`、历史行只读、任务存在性预检、取消/删除
//!   状态冲突（409）或离线任务清理/刷新之外的副作用；这里不新增这些语义。
//! - 上游错误仍由 `NetdiskClient` 以字符串返回；Core 原样拼进旧文案，仅把完整错误链
//!   放进 `CoreError.details` 供诊断（不改变 HTTP 响应）。
//! - 只读模式目前仍由 HTTP 只读中间件在路由入口拦截；本模块不改变该既有语义。
//! - 成功路径依赖真实 `NetdiskClient` 请求百度接口，当前引擎没有可注入的 mock 端口，
//!   因此本模块单测覆盖 DTO / 纯校验与错误映射，集成测试覆盖未登录、跨账号拒绝与
//!   客户端懒加载失败等离线可验证分支。

use crate::auth::Uid;
use crate::core::{Core, CoreError, CoreResult};
use crate::netdisk::cloud_dl::AutoDownloadConfig;
use crate::netdisk::NetdiskClient;
use crate::server::AppState;
use serde::{Deserialize, Serialize};
use std::sync::Arc;
use tracing::{error, info};

/// 复用现有离线下载任务类型（字段名 / 省略规则 / 已有 `Serialize`+`Deserialize` 不变）。
pub use crate::netdisk::cloud_dl::CloudDlTaskInfo;

/// 未登录 / 无可用客户端时旧 `ApiResponse` 的统一业务文案（`code=401`）。
pub const NOT_LOGGED_IN_MESSAGE: &str = "未登录或客户端未初始化";

// ============================================================================
// DTO
// ============================================================================

fn default_save_path() -> String {
    "/".to_string()
}

/// 添加离线下载任务请求（`POST /api/v1/cloud-dl/tasks`）。
///
/// 字段名 / 默认值 / alias 与旧 `netdisk::cloud_dl::AddTaskRequest` 完全一致，额外实现
/// `Serialize` 以供 FFI / Core 往返使用。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AddTaskRequest {
    /// 下载源链接（支持 HTTP/HTTPS/磁力链接/ed2k）
    pub source_url: String,
    /// 网盘保存路径（默认为根目录 "/"）
    #[serde(default = "default_save_path")]
    pub save_path: String,
    /// 是否启用自动下载到本地
    #[serde(default)]
    pub auto_download: bool,
    /// 本地下载目录（自动下载时使用）
    #[serde(default)]
    pub local_download_path: Option<String>,
    /// 完成时是否询问下载目录
    #[serde(default)]
    pub ask_download_path: bool,
    /// 显式归属 UID（向后兼容字段；`owner_uid` 为反序列化 alias）。
    ///
    /// 离线下载只能在当前活跃账号下创建：`None` 或 `Some(active)` 允许，其他值被拒绝
    /// （`InvalidArgument`，旧 `code=400`）。序列化只输出 `uid`。
    #[serde(default, alias = "owner_uid")]
    pub uid: Option<u64>,
}

/// 添加离线下载任务响应（旧 `data` 形状 `{ "task_id": 123 }`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AddTaskResponse {
    /// 新创建的任务 ID
    pub task_id: i64,
}

/// 离线下载任务列表响应（`GET /api/v1/cloud-dl/tasks` 与 `POST .../refresh` 的旧 `data` 形状）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TaskListResponse {
    /// 任务列表（复用 `netdisk::cloud_dl::CloudDlTaskInfo`，字段/省略规则不变）
    pub tasks: Vec<CloudDlTaskInfo>,
}

/// 清空离线下载任务记录响应（旧 `data` 形状 `{ "total": 5 }`）。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct ClearTasksResponse {
    /// 清空的任务数量
    pub total: i32,
}

/// 通用操作响应（取消 / 删除任务的旧 `data` 形状 `{ "success": true }`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct OperationResponse {
    /// 操作是否成功
    pub success: bool,
    /// 可选的消息（`None` 时按旧规则省略该字段）
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub message: Option<String>,
}

impl OperationResponse {
    /// 创建成功响应（无 message 字段）
    pub fn success() -> Self {
        Self {
            success: true,
            message: None,
        }
    }

    /// 创建带消息的成功响应
    pub fn success_with_message(message: impl Into<String>) -> Self {
        Self {
            success: true,
            message: Some(message.into()),
        }
    }

    /// 创建失败响应
    pub fn failure(message: impl Into<String>) -> Self {
        Self {
            success: false,
            message: Some(message.into()),
        }
    }
}

// ============================================================================
// 内部 helpers（纯逻辑可单测）
// ============================================================================

/// 未登录 / 客户端不可用错误（旧 `code=401`）。
fn not_logged_in() -> CoreError {
    CoreError::not_authenticated(NOT_LOGGED_IN_MESSAGE)
}

/// 从 `Option<Uid>` 解析当前活跃账号；缺失即未登录。
fn require_active_uid(active: Option<Uid>) -> CoreResult<Uid> {
    active.ok_or_else(not_logged_in)
}

/// 校验离线下载创建请求的归属：只允许当前活跃账号。
///
/// - `None` → 使用 active；
/// - `Some(uid)` 且 `uid == active` → 允许（等价于未传）；
/// - `Some(uid)` 且 `uid != active` → `InvalidArgument`（旧 `code=400`），文案保留两个 uid。
fn validate_create_uid(active: Uid, requested: Option<u64>) -> CoreResult<Uid> {
    if let Some(uid_raw) = requested {
        if uid_raw != active.raw() {
            return Err(CoreError::invalid_argument(format!(
                "离线下载只能在当前账号下创建 (当前账号 uid={}, 请求 uid={})",
                active.raw(),
                uid_raw
            )));
        }
    }
    Ok(active)
}

/// 响应前把任务归属盖成当前活跃账号（只改 `owner_uid`，其余字段保持上游原值）。
fn stamp_owner_uid(tasks: &mut [CloudDlTaskInfo], uid: Uid) {
    for task in tasks {
        task.owner_uid = Some(uid.raw());
    }
}

/// 自动下载监控初始化失败时的“半成功”错误（任务已创建，仅监控注册失败）。
///
/// 文案与旧 handler 逐字一致（`code=500`，并在 message 中回传 `task_id`）。
fn monitor_unavailable_error(task_id: i64) -> CoreError {
    CoreError::internal(format!(
        "离线下载任务创建成功 (task_id={})，但自动下载监控初始化失败，请稍后重试自动下载注册",
        task_id
    ))
}

/// 上游 `NetdiskClient` 调用失败 → 旧 `code=500` 文案 `<context>: <e>`。
///
/// `message` 与旧 `ApiResponse::error(500, format!("{}: {}", context, e))` 完全一致；
/// 完整 anyhow 错误链放进 `details` 仅用于日志/诊断（HTTP 不输出 details）。
fn upstream_failure(context: &str, err: anyhow::Error) -> CoreError {
    error!("{}: {}", context, err);
    let message = format!("{}: {}", context, err);
    let details = format!("{err:#}");
    CoreError::internal(message).with_details(details)
}

/// 读取当前活跃账号（未登录 → `NotAuthenticated`，旧 401）。
async fn resolve_active_uid(state: &AppState) -> CoreResult<Uid> {
    require_active_uid(*state.active_uid.read().await)
}

/// 按 uid 取已注册的客户端（缺失 → `NotAuthenticated`，旧 401）。
async fn client_for_uid(state: &AppState, uid: Uid) -> CoreResult<Arc<NetdiskClient>> {
    state
        .client_pool
        .read()
        .await
        .get_client(uid)
        .ok_or_else(not_logged_in)
}

/// 取当前活跃账号的客户端（未登录 / 客户端未初始化 → `NotAuthenticated`，旧 401）。
async fn require_active_client(state: &AppState) -> CoreResult<Arc<NetdiskClient>> {
    state.active_client().await.ok_or_else(not_logged_in)
}

// ============================================================================
// 用例：添加任务
// ============================================================================

/// 添加离线下载任务（`POST /api/v1/cloud-dl/tasks`）。
///
/// 编排顺序与旧 handler 完全一致：
/// 1. 读 active_uid（缺失 → `NotAuthenticated`，旧 401）；
/// 2. 显式 `uid` 必须等于 active（否则 `InvalidArgument`，旧 400）；
/// 3. 按 active `ensure_client_for_uid` 懒加载（失败 → `Internal`，旧 500
///    “无法构造目标账号客户端: …”）；池中仍无客户端 → `NotAuthenticated`（旧 401）；
/// 4. 调 `cloud_dl_add_task(source_url, save_path)`（失败 → `Internal`，旧 500
///    “添加离线下载任务失败: …”）；
/// 5. 若 `auto_download`：构造 `AutoDownloadConfig::enabled(task_id, local_download_path,
///    ask_download_path)`，按 active 取 monitor，缺失则 `init_cloud_dl_monitor_for` 兜底；
///    拿到则 `register_auto_download`；仍拿不到 → `Internal`（旧 500 半成功文案，含 task_id）。
pub async fn add_task(state: &AppState, req: AddTaskRequest) -> CoreResult<AddTaskResponse> {
    info!(
        "API: 添加离线下载任务 source_url={}, save_path={}, auto_download={}, local_download_path={:?}, ask_download_path={}, uid={:?}",
        req.source_url,
        req.save_path,
        req.auto_download,
        req.local_download_path,
        req.ask_download_path,
        req.uid
    );

    // 🔥 离线下载只允许在当前 active 账号下创建（云端任务按 active 路由查询/控制，
    // 跨账号创建会导致创建后无法在创建账号下查询/取消，并有跨账号注入风险）。
    let active_uid = resolve_active_uid(state).await?;
    let effective_uid = validate_create_uid(active_uid, req.uid)?;

    // 多账号路由：按 effective_uid 取客户端（懒加载兜底）
    if let Err(e) = state.ensure_client_for_uid(effective_uid).await {
        error!(
            "add_task: 懒加载 client 失败: uid={}, err={:?}",
            effective_uid.raw(),
            e
        );
        let message = format!("无法构造目标账号客户端: {}", e);
        let details = format!("{e:#}");
        return Err(CoreError::internal(message).with_details(details));
    }
    let client = client_for_uid(state, effective_uid).await?;

    // 调用 API 添加任务
    match client
        .cloud_dl_add_task(&req.source_url, &req.save_path)
        .await
    {
        Ok(task_id) => {
            info!(
                "添加离线下载任务成功: task_id={}, owner_uid={}",
                task_id,
                effective_uid.raw()
            );

            // 如果启用了自动下载，注册自动下载配置到监听服务
            if req.auto_download {
                let auto_config = AutoDownloadConfig::enabled(
                    task_id,
                    req.local_download_path.clone(),
                    req.ask_download_path,
                );

                // 获取离线下载监听服务并注册配置（按 effective_uid 路由）。
                // monitor 不存在时（新账号刚切换、还没订阅 CloudDL 等场景）先 lazy init
                // 兜底再注册；初始化后仍拿不到 monitor → 返回 500，避免静默丢配置。
                let monitor = match state.cloud_dl_monitor_for(effective_uid) {
                    Some(m) => Some(m),
                    None => {
                        info!(
                            "add_task: cloud_dl_monitor uid={} 不存在，先 lazy init 兜底再注册自动下载配置",
                            effective_uid.raw()
                        );
                        state.init_cloud_dl_monitor_for(effective_uid).await;
                        state.cloud_dl_monitor_for(effective_uid)
                    }
                };

                match monitor {
                    Some(monitor) => {
                        monitor.register_auto_download(task_id, auto_config).await;
                        info!(
                            "已注册自动下载配置: task_id={}, local_path={:?}, ask_each_time={}, uid={}",
                            task_id,
                            req.local_download_path,
                            req.ask_download_path,
                            effective_uid.raw()
                        );
                    }
                    None => {
                        error!(
                            "add_task: 无法初始化离线下载监控 uid={}，自动下载配置丢失 (task_id={})",
                            effective_uid.raw(),
                            task_id
                        );
                        return Err(monitor_unavailable_error(task_id));
                    }
                }
            }

            Ok(AddTaskResponse { task_id })
        }
        Err(e) => Err(upstream_failure("添加离线下载任务失败", e)),
    }
}

// ============================================================================
// 用例：查询任务列表 / 单个任务
// ============================================================================

/// 获取离线下载任务列表（`GET /api/v1/cloud-dl/tasks`）。
///
/// 只走当前活跃账号；成功后把每个任务的 `owner_uid` 盖成 active（兼容字段/内部事件
/// 路由，前端不再渲染账号维度）；上游失败 → `Internal`（旧 500
/// “获取离线下载任务列表失败: …”）。
pub async fn list_tasks(state: &AppState) -> CoreResult<TaskListResponse> {
    info!("API: 获取离线下载任务列表");

    // 多账号路由：按 active_uid 取客户端
    let active_uid = resolve_active_uid(state).await?;
    let client = client_for_uid(state, active_uid).await?;

    match client.cloud_dl_list_task().await {
        Ok(mut tasks) => {
            // 在响应前 stamp 当前 active_uid：仅作为内部事件路由 / 跨账号防御 / 兼容字段。
            stamp_owner_uid(&mut tasks, active_uid);
            info!(
                "获取离线下载任务列表成功: {} 个任务 (uid={})",
                tasks.len(),
                active_uid.raw()
            );
            Ok(TaskListResponse { tasks })
        }
        Err(e) => Err(upstream_failure("获取离线下载任务列表失败", e)),
    }
}

/// 查询单个离线下载任务详情（`GET /api/v1/cloud-dl/tasks/:task_id`）。
///
/// 只走当前活跃账号；上游成功但返回空列表 → `NotFound`（旧 404 “任务不存在”）；
/// 取到首个任务后 stamp `owner_uid = active`；上游失败 → `Internal`（旧 500
/// “查询离线下载任务详情失败: …”）。
pub async fn query_task(state: &AppState, task_id: i64) -> CoreResult<CloudDlTaskInfo> {
    info!("API: 查询离线下载任务详情 task_id={}", task_id);

    // 多账号路由：按 active_uid 取客户端
    let active_uid = resolve_active_uid(state).await?;
    let client = client_for_uid(state, active_uid).await?;

    // 调用 API 查询任务详情
    match client.cloud_dl_query_task(&[task_id]).await {
        Ok(tasks) => {
            if let Some(mut task) = tasks.into_iter().next() {
                // stamp active_uid（同 list_tasks）
                task.owner_uid = Some(active_uid.raw());
                info!(
                    "查询离线下载任务详情成功: task_id={} (uid={})",
                    task_id,
                    active_uid.raw()
                );
                Ok(task)
            } else {
                Err(CoreError::not_found("任务不存在"))
            }
        }
        Err(e) => Err(upstream_failure("查询离线下载任务详情失败", e)),
    }
}

// ============================================================================
// 用例：控制任务（取消 / 删除 / 清空 / 刷新）
// ============================================================================

/// 取消离线下载任务（`POST /api/v1/cloud-dl/tasks/:task_id/cancel`）。
///
/// 只走 `active_client()`（未登录/无客户端 → `NotAuthenticated`，旧 401）；上游任何
/// 失败一律 `Internal`（旧 500 “取消离线下载任务失败: …”）；成功返回
/// `OperationResponse::success()`。
pub async fn cancel_task(state: &AppState, task_id: i64) -> CoreResult<OperationResponse> {
    info!("API: 取消离线下载任务 task_id={}", task_id);

    // 多账号路由：按 active_uid 取客户端
    let client = require_active_client(state).await?;

    match client.cloud_dl_cancel_task(task_id).await {
        Ok(()) => {
            info!("取消离线下载任务成功: task_id={}", task_id);
            Ok(OperationResponse::success())
        }
        Err(e) => Err(upstream_failure("取消离线下载任务失败", e)),
    }
}

/// 删除离线下载任务（`DELETE /api/v1/cloud-dl/tasks/:task_id`）。
///
/// 只走 `active_client()`（未登录/无客户端 → `NotAuthenticated`，旧 401）；上游任何
/// 失败一律 `Internal`（旧 500 “删除离线下载任务失败: …”）；成功返回
/// `OperationResponse::success()`。
pub async fn delete_task(state: &AppState, task_id: i64) -> CoreResult<OperationResponse> {
    info!("API: 删除离线下载任务 task_id={}", task_id);

    // 多账号路由：按 active_uid 取客户端
    let client = require_active_client(state).await?;

    match client.cloud_dl_delete_task(task_id).await {
        Ok(()) => {
            info!("删除离线下载任务成功: task_id={}", task_id);
            Ok(OperationResponse::success())
        }
        Err(e) => Err(upstream_failure("删除离线下载任务失败", e)),
    }
}

/// 清空离线下载任务记录（`DELETE /api/v1/cloud-dl/tasks/clear`）。
///
/// 只走 `active_client()`（未登录/无客户端 → `NotAuthenticated`，旧 401）；上游任何
/// 失败一律 `Internal`（旧 500 “清空离线下载任务记录失败: …”）；成功返回上游 `total`。
pub async fn clear_tasks(state: &AppState) -> CoreResult<ClearTasksResponse> {
    info!("API: 清空离线下载任务记录");

    // 多账号路由：按 active_uid 取客户端
    let client = require_active_client(state).await?;

    match client.cloud_dl_clear_task().await {
        Ok(total) => {
            info!("清空离线下载任务记录成功: total={}", total);
            Ok(ClearTasksResponse { total })
        }
        Err(e) => Err(upstream_failure("清空离线下载任务记录失败", e)),
    }
}

/// 手动刷新离线下载任务列表（`POST /api/v1/cloud-dl/tasks/refresh`）。
///
/// 与 `list_tasks` 同样只走当前活跃账号并 stamp `owner_uid = active`，只是日志文案
/// 使用“手动刷新…”；上游失败 → `Internal`（旧 500
/// “手动刷新离线下载任务列表失败: …”）。
pub async fn refresh_tasks(state: &AppState) -> CoreResult<TaskListResponse> {
    info!("API: 手动刷新离线下载任务列表");

    // 多账号路由：按 active_uid 取客户端
    let active_uid = resolve_active_uid(state).await?;
    let client = client_for_uid(state, active_uid).await?;

    // 直接调用 API 获取最新任务列表（旧实现未接入 CloudDlMonitor::trigger_refresh）
    match client.cloud_dl_list_task().await {
        Ok(mut tasks) => {
            // stamp active_uid（同 list_tasks）
            stamp_owner_uid(&mut tasks, active_uid);
            info!(
                "手动刷新离线下载任务列表成功: {} 个任务 (uid={})",
                tasks.len(),
                active_uid.raw()
            );
            Ok(TaskListResponse { tasks })
        }
        Err(e) => Err(upstream_failure("手动刷新离线下载任务列表失败", e)),
    }
}

// ============================================================================
// Core 门面（供 FFI / 后续宿主直接调用；均带 `ensure_running` 守卫）
// ============================================================================

impl Core {
    /// 添加离线下载任务（`POST /api/v1/cloud-dl/tasks`）。
    pub async fn add_cloud_dl_task(&self, req: AddTaskRequest) -> CoreResult<AddTaskResponse> {
        self.ensure_running()?;
        add_task(self.state(), req).await
    }

    /// 获取离线下载任务列表（`GET /api/v1/cloud-dl/tasks`）。
    pub async fn list_cloud_dl_tasks(&self) -> CoreResult<TaskListResponse> {
        self.ensure_running()?;
        list_tasks(self.state()).await
    }

    /// 清空离线下载任务记录（`DELETE /api/v1/cloud-dl/tasks/clear`）。
    pub async fn clear_cloud_dl_tasks(&self) -> CoreResult<ClearTasksResponse> {
        self.ensure_running()?;
        clear_tasks(self.state()).await
    }

    /// 手动刷新离线下载任务列表（`POST /api/v1/cloud-dl/tasks/refresh`）。
    pub async fn refresh_cloud_dl_tasks(&self) -> CoreResult<TaskListResponse> {
        self.ensure_running()?;
        refresh_tasks(self.state()).await
    }

    /// 查询单个离线下载任务详情（`GET /api/v1/cloud-dl/tasks/:task_id`）。
    pub async fn query_cloud_dl_task(&self, task_id: i64) -> CoreResult<CloudDlTaskInfo> {
        self.ensure_running()?;
        query_task(self.state(), task_id).await
    }

    /// 删除离线下载任务（`DELETE /api/v1/cloud-dl/tasks/:task_id`）。
    pub async fn delete_cloud_dl_task(&self, task_id: i64) -> CoreResult<OperationResponse> {
        self.ensure_running()?;
        delete_task(self.state(), task_id).await
    }

    /// 取消离线下载任务（`POST /api/v1/cloud-dl/tasks/:task_id/cancel`）。
    pub async fn cancel_cloud_dl_task(&self, task_id: i64) -> CoreResult<OperationResponse> {
        self.ensure_running()?;
        cancel_task(self.state(), task_id).await
    }
}

// ============================================================================
// 单测：纯 DTO / 校验 / 错误映射
// ============================================================================

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::CoreErrorCode;

    fn sample_task(task_id: i64) -> CloudDlTaskInfo {
        CloudDlTaskInfo {
            task_id,
            status: 1,
            status_text: "下载进行中".to_string(),
            file_size: 1024,
            finished_size: 256,
            create_time: 1_700_000_000,
            start_time: 1_700_000_001,
            finish_time: 0,
            save_path: "/downloads".to_string(),
            source_url: "https://example.com/file.zip".to_string(),
            task_name: "file.zip".to_string(),
            od_type: 0,
            file_list: Vec::new(),
            result: 0,
            owner_uid: None,
        }
    }

    // ------------------------------------------------------------------
    // 请求 DTO：默认值 / alias / 往返
    // ------------------------------------------------------------------

    #[test]
    fn add_task_request_keeps_legacy_defaults_and_fields() {
        let req: AddTaskRequest =
            serde_json::from_str(r#"{"source_url":"http://example.com/file.zip"}"#).unwrap();
        assert_eq!(req.source_url, "http://example.com/file.zip");
        assert_eq!(req.save_path, "/");
        assert!(!req.auto_download);
        assert_eq!(req.local_download_path, None);
        assert!(!req.ask_download_path);
        assert_eq!(req.uid, None);

        let req: AddTaskRequest = serde_json::from_str(
            r#"{
                "source_url":"magnet:?xt=urn:btih:abc",
                "save_path":"/downloads",
                "auto_download":true,
                "local_download_path":"D:/dl",
                "ask_download_path":true,
                "uid":42
            }"#,
        )
        .unwrap();
        assert_eq!(req.save_path, "/downloads");
        assert!(req.auto_download);
        assert_eq!(req.local_download_path.as_deref(), Some("D:/dl"));
        assert!(req.ask_download_path);
        assert_eq!(req.uid, Some(42));
    }

    #[test]
    fn add_task_request_accepts_owner_uid_alias_and_roundtrips() {
        let req: AddTaskRequest =
            serde_json::from_str(r#"{"source_url":"http://x","owner_uid":7}"#).unwrap();
        assert_eq!(req.uid, Some(7));

        let json = serde_json::to_value(&req).unwrap();
        assert_eq!(json["source_url"], "http://x");
        assert_eq!(json["save_path"], "/");
        assert_eq!(json["auto_download"], false);
        assert_eq!(json["ask_download_path"], false);
        assert_eq!(json["uid"], 7);
        // owner_uid 只是反序列化 alias，序列化仍只输出 uid
        assert!(json.get("owner_uid").is_none());

        let round: AddTaskRequest = serde_json::from_value(json).unwrap();
        assert_eq!(round.uid, Some(7));
        assert_eq!(round.save_path, "/");
        assert_eq!(round.local_download_path, None);
    }

    #[test]
    fn add_task_request_requires_source_url() {
        assert!(serde_json::from_str::<AddTaskRequest>(r#"{"save_path":"/"}"#).is_err());
    }

    // ------------------------------------------------------------------
    // 纯校验：活跃账号 / 跨账号拒绝 / stamp
    // ------------------------------------------------------------------

    #[test]
    fn require_active_uid_rejects_none_with_legacy_401_message() {
        let err = require_active_uid(None).unwrap_err();
        assert_eq!(err.code, CoreErrorCode::NotAuthenticated);
        assert_eq!(err.message, NOT_LOGGED_IN_MESSAGE);
        assert_eq!(err.message, "未登录或客户端未初始化");
        assert_eq!(err.details, None);
        assert!(!err.retryable);

        let uid = Uid::new(42);
        assert_eq!(require_active_uid(Some(uid)).unwrap(), uid);
    }

    #[test]
    fn validate_create_uid_allows_absent_or_active_and_rejects_other_accounts() {
        let active = Uid::new(100);
        assert_eq!(validate_create_uid(active, None).unwrap(), active);
        assert_eq!(validate_create_uid(active, Some(100)).unwrap(), active);

        let err = validate_create_uid(active, Some(200)).unwrap_err();
        assert_eq!(err.code, CoreErrorCode::InvalidArgument);
        assert_eq!(
            err.message,
            "离线下载只能在当前账号下创建 (当前账号 uid=100, 请求 uid=200)"
        );
        assert_eq!(err.details, None);
    }

    #[test]
    fn stamp_owner_uid_marks_every_task_and_keeps_upstream_fields() {
        let mut tasks = vec![sample_task(1), sample_task(2)];
        stamp_owner_uid(&mut tasks, Uid::new(777));
        assert_eq!(tasks[0].owner_uid, Some(777));
        assert_eq!(tasks[1].owner_uid, Some(777));
        assert_eq!(tasks[0].task_id, 1);
        assert_eq!(tasks[0].task_name, "file.zip");
        assert_eq!(tasks[0].finished_size, 256);
        assert_eq!(tasks[0].status_text, "下载进行中");
    }

    // ------------------------------------------------------------------
    // 响应 DTO：旧 JSON 线缆形状与省略规则
    // ------------------------------------------------------------------

    #[test]
    fn add_task_response_serializes_legacy_shape_and_roundtrips() {
        let resp = AddTaskResponse {
            task_id: 123_456_789,
        };
        let json = serde_json::to_value(&resp).unwrap();
        assert_eq!(json, serde_json::json!({ "task_id": 123_456_789i64 }));
        assert_eq!(
            serde_json::from_value::<AddTaskResponse>(json).unwrap(),
            resp
        );
    }

    #[test]
    fn task_list_response_serializes_legacy_shape_and_owner_omission() {
        let mut tasks = vec![sample_task(1), sample_task(2)];
        // 未 stamp 时 owner_uid=None 必须省略（与旧 CloudDlTaskInfo 序列化规则一致）
        let raw = serde_json::to_value(TaskListResponse {
            tasks: tasks.clone(),
        })
        .unwrap();
        assert!(raw["tasks"][0].get("owner_uid").is_none());
        assert_eq!(raw["tasks"][0]["task_id"], 1);
        assert_eq!(raw["tasks"][0]["status_text"], "下载进行中");
        assert_eq!(raw["tasks"][0]["file_list"], serde_json::json!([]));

        // stamp 后 owner_uid 出现在线缆上
        stamp_owner_uid(&mut tasks, Uid::new(55));
        let resp = TaskListResponse { tasks };
        let json = serde_json::to_value(&resp).unwrap();
        assert_eq!(json["tasks"][0]["owner_uid"], 55);
        assert_eq!(json["tasks"][1]["owner_uid"], 55);

        let round: TaskListResponse = serde_json::from_value(json.clone()).unwrap();
        assert_eq!(round.tasks.len(), 2);
        assert_eq!(round.tasks[0].task_id, 1);
        assert_eq!(round.tasks[0].owner_uid, Some(55));
        assert_eq!(round.tasks[1].task_id, 2);
        // 空列表也保持 {"tasks":[]} 形状
        let empty = serde_json::to_value(TaskListResponse { tasks: Vec::new() }).unwrap();
        assert_eq!(empty, serde_json::json!({ "tasks": [] }));
    }

    #[test]
    fn clear_tasks_response_serializes_legacy_shape() {
        let resp = ClearTasksResponse { total: 5 };
        let json = serde_json::to_value(&resp).unwrap();
        assert_eq!(json, serde_json::json!({ "total": 5 }));
        assert_eq!(
            serde_json::from_value::<ClearTasksResponse>(json).unwrap(),
            resp
        );
    }

    #[test]
    fn operation_response_omits_none_message_and_roundtrips() {
        let ok = OperationResponse::success();
        let json = serde_json::to_value(&ok).unwrap();
        assert_eq!(json, serde_json::json!({ "success": true }));
        assert_eq!(
            serde_json::from_value::<OperationResponse>(json).unwrap(),
            ok
        );

        let with_msg = OperationResponse::success_with_message("done");
        let json = serde_json::to_value(&with_msg).unwrap();
        assert_eq!(
            json,
            serde_json::json!({ "success": true, "message": "done" })
        );
        assert_eq!(
            serde_json::from_value::<OperationResponse>(json).unwrap(),
            with_msg
        );

        let failure = OperationResponse::failure("boom");
        assert!(!failure.success);
        assert_eq!(failure.message.as_deref(), Some("boom"));

        // 反序列化时 message 缺失仍为 None（旧 Option 默认）
        let parsed: OperationResponse = serde_json::from_str(r#"{"success":true}"#).unwrap();
        assert_eq!(parsed.message, None);
    }

    // ------------------------------------------------------------------
    // 错误映射：半成功错误 / 上游失败
    // ------------------------------------------------------------------

    #[test]
    fn monitor_unavailable_error_keeps_half_success_message_and_task_id() {
        let err = monitor_unavailable_error(987_654_321);
        assert_eq!(err.code, CoreErrorCode::Internal);
        assert_eq!(
            err.message,
            "离线下载任务创建成功 (task_id=987654321)，但自动下载监控初始化失败，请稍后重试自动下载注册"
        );
        assert_eq!(err.details, None);
    }

    #[test]
    fn upstream_failure_prefixes_context_and_keeps_full_chain_in_details() {
        let err = upstream_failure(
            "取消离线下载任务失败",
            anyhow::anyhow!("百度接口返回 errno=42"),
        );
        assert_eq!(err.code, CoreErrorCode::Internal);
        assert_eq!(err.message, "取消离线下载任务失败: 百度接口返回 errno=42");
        assert_eq!(err.details.as_deref(), Some("百度接口返回 errno=42"));
        assert!(!err.retryable);

        // 带 source 的 anyhow 错误：message 只含顶层上下文（与旧 Display 一致），
        // details 保留完整错误链。
        let chained = anyhow::anyhow!("底层原因").context("外层上下文");
        let err = upstream_failure("添加离线下载任务失败", chained);
        assert_eq!(err.message, "添加离线下载任务失败: 外层上下文");
        assert_eq!(err.details.as_deref(), Some("外层上下文: 底层原因"));
    }

    #[test]
    fn not_logged_in_error_matches_legacy_401_response() {
        let err = not_logged_in();
        assert_eq!(err.code, CoreErrorCode::NotAuthenticated);
        assert_eq!(err.message, "未登录或客户端未初始化");
    }

    #[test]
    fn query_task_missing_error_matches_legacy_404_response() {
        let err = CoreError::not_found("任务不存在");
        assert_eq!(err.code, CoreErrorCode::NotFound);
        assert_eq!(err.message, "任务不存在");
    }
}
