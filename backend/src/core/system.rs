//! 系统能力域 Core 用例（阶段 1 · 切片 19）。
//!
//! 由 `server/handlers/system.rs` 的业务编排迁入；handler 只保留 Axum 提取与旧响应映射。
//!
//! 能力边界：
//! - [`open_local_folder`] / [`Core::open_local_folder`] 面向宿主本机（FFI / 桌面端）：只判断
//!   本机桌面环境是否可用（Docker / 图形界面 / 平台支持），不做 HTTP 来源校验；
//! - [`open_local_folder_for_origin`] / [`get_open_folder_capability`] 供 HTTP 适配器使用：
//!   先判断桌面环境，再判断请求来源（TCP 对端 loopback + `X-Forwarded-For`/`X-Real-IP`
//!   代理头首跳是否 loopback）。来源信息由适配器提取为传输无关的 [`OpenFolderOrigin`]；
//! - 不改变行为：命令构造/平台条件编译（Windows `explorer` 的 `/select,` raw_arg、macOS
//!   `open -R`、其它平台 `xdg-open`）与后台回收子进程逻辑均原样保留；Android 在环境探测阶段
//!   即返回「当前系统不支持打开文件管理器」，不会 panic 或尝试启动进程。
//!
//! 错误码保持旧 `ApiResponse.code` 业务码：能力不可用 403、参数非法 400、路径不存在 404、
//! 启动失败 500（旧接口全部 HTTP 200 + `ApiResponse::error(code, message)`）。

use serde::{Deserialize, Serialize};
use std::fmt;
use std::net::{IpAddr, SocketAddr};
use std::path::Path;
use std::process::Command;
use tracing::{info, warn};

use crate::config::EnvDetector;
use crate::core::Core;

/// 非本机来源访问时的旧提示文案。
pub const REMOTE_ONLY_REASON: &str =
    "仅在运行本程序的电脑上通过 localhost / 127.0.0.1 访问时可用";

// ============================================================================
// DTO
// ============================================================================

/// 打开文件夹能力检测结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct OpenFolderCapability {
    /// 是否可以直接唤起系统文件管理器
    pub supported: bool,
    /// 不支持时的原因（展示给用户）
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub reason: Option<String>,
}

/// 打开文件夹请求（`POST /api/v1/system/open-folder`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct OpenFolderRequest {
    /// 本地绝对路径；为文件时打开其所在目录并选中该文件
    pub path: String,
}

/// HTTP 请求来源（传输无关；由 HTTP 适配器从 `ConnectInfo` + 代理头提取）。
///
/// 字段语义与旧 `is_local_request(peer, headers)` 一致：
/// - `peer`：TCP 对端地址；缺省视为非本机；
/// - `forwarded_for` / `real_ip`：对应请求头存在时的原始值；请求头存在但无法解析为
///   loopback 地址（含空值）一律视为远程客户端。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct OpenFolderOrigin {
    #[serde(default)]
    pub peer: Option<SocketAddr>,
    #[serde(default)]
    pub forwarded_for: Option<String>,
    #[serde(default)]
    pub real_ip: Option<String>,
}

impl OpenFolderOrigin {
    /// 宿主本机直调（FFI）时无需来源校验；此为显式表达。
    pub fn local() -> Self {
        Self::default()
    }
}

/// 打开文件夹失败（业务码与旧 `ApiResponse.code` 一致）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct OpenFolderError {
    /// 旧 HTTP 业务码：403 能力不可用 / 400 参数非法 / 404 路径不存在 / 500 启动失败
    pub code: i32,
    /// 可直接展示的错误文案（与旧响应逐字一致）
    pub message: String,
}

impl OpenFolderError {
    pub fn new(code: i32, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }
}

impl fmt::Display for OpenFolderError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}: {}", self.code, self.message)
    }
}

impl std::error::Error for OpenFolderError {}

// ============================================================================
// 纯逻辑 helpers（便于单测）
// ============================================================================

/// 是否为本机地址（兼容 IPv4-mapped IPv6，如 `::ffff:127.0.0.1`）。
pub fn is_loopback(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => v4.is_loopback(),
        IpAddr::V6(v6) => v6
            .to_ipv4_mapped()
            .map(|v4| v4.is_loopback())
            .unwrap_or_else(|| v6.is_loopback()),
    }
}

/// 请求是否来自本机：TCP 对端须为 loopback；经同机反向代理转发时，
/// 还要求代理头（X-Forwarded-For 首跳 / X-Real-IP）记录的原始客户端也是 loopback。
pub fn is_local_request(origin: &OpenFolderOrigin) -> bool {
    let Some(peer) = origin.peer else {
        return false;
    };
    if !is_loopback(peer.ip()) {
        return false;
    }
    for raw in [origin.forwarded_for.as_deref(), origin.real_ip.as_deref()] {
        // 有代理头但解析不出 loopback 地址 → 视为远程客户端
        if let Some(value) = raw {
            let forwarded_ip = value
                .split(',')
                .next()
                .and_then(|s| s.trim().parse::<IpAddr>().ok());
            if !forwarded_ip.is_some_and(is_loopback) {
                return false;
            }
        }
    }
    true
}

/// 后端所在环境是否有可唤起的图形文件管理器。
pub fn desktop_unavailable_reason() -> Option<&'static str> {
    if EnvDetector::is_docker() {
        return Some("当前运行在 Docker 容器中，无法打开系统文件管理器");
    }
    if cfg!(any(target_os = "windows", target_os = "macos")) {
        return None;
    }
    if cfg!(target_os = "linux") {
        let has_display = ["DISPLAY", "WAYLAND_DISPLAY"]
            .iter()
            .any(|k| std::env::var_os(k).is_some_and(|v| !v.is_empty()));
        if has_display {
            return None;
        }
        return Some("当前系统没有图形界面，无法打开文件管理器");
    }
    Some("当前系统不支持打开文件管理器")
}

/// 检查「宿主桌面能力 + 来源为本机」是否同时满足；返回旧错误文案。
pub fn check_open_folder_capability(origin: &OpenFolderOrigin) -> Result<(), String> {
    if let Some(reason) = desktop_unavailable_reason() {
        return Err(reason.to_string());
    }
    if is_local_request(origin) {
        Ok(())
    } else {
        Err(REMOTE_ONLY_REASON.to_string())
    }
}

/// `GET /api/v1/system/open-folder`：带请求来源校验的能力检测。
/// 顺序与旧 `check_capability` 一致：先桌面环境，再来源。
pub fn get_open_folder_capability(origin: &OpenFolderOrigin) -> OpenFolderCapability {
    let result = check_open_folder_capability(origin);
    OpenFolderCapability {
        supported: result.is_ok(),
        reason: result.err(),
    }
}

/// 宿主本机直调（FFI / 桌面端）的能力检测：只判断桌面环境，不做 HTTP 来源校验。
pub fn host_open_folder_capability() -> OpenFolderCapability {
    match desktop_unavailable_reason() {
        Some(reason) => OpenFolderCapability {
            supported: false,
            reason: Some(reason.to_string()),
        },
        None => OpenFolderCapability {
            supported: true,
            reason: None,
        },
    }
}

// ============================================================================
// 用例自由函数（HTTP 适配器与 Core 方法共用）
// ============================================================================

/// 路径校验 + 唤起文件管理器（不含能力/来源门禁）。
async fn open_folder_inner(req: OpenFolderRequest) -> Result<(), OpenFolderError> {
    let raw = req.path.trim();
    if raw.is_empty() {
        return Err(OpenFolderError::new(400, "路径不能为空"));
    }
    // 下载目录可配置为相对路径（相对后端工作目录），任务里的本地路径随之为相对路径
    let path = match std::path::absolute(raw) {
        Ok(p) => p,
        Err(e) => return Err(OpenFolderError::new(400, format!("无效路径: {}", e))),
    };
    let path = path.as_path();
    let is_dir = match tokio::fs::metadata(path).await {
        Ok(meta) => meta.is_dir(),
        Err(_) => {
            return Err(OpenFolderError::new(
                404,
                format!("路径不存在: {}", raw),
            ))
        }
    };

    match spawn_file_manager(path, is_dir) {
        Ok(()) => {
            info!("已打开本地文件夹: {}", raw);
            Ok(())
        }
        Err(e) => {
            warn!("打开本地文件夹失败: path={}, error={}", raw, e);
            Err(OpenFolderError::new(
                500,
                format!("打开文件夹失败: {}", e),
            ))
        }
    }
}

/// 宿主本机直调：检查桌面环境 → 路径校验 → 唤起系统文件管理器。
pub async fn open_local_folder(req: OpenFolderRequest) -> Result<(), OpenFolderError> {
    if let Some(reason) = desktop_unavailable_reason() {
        return Err(OpenFolderError::new(403, reason));
    }
    open_folder_inner(req).await
}

/// `POST /api/v1/system/open-folder`：带请求来源校验的打开本地文件夹。
pub async fn open_local_folder_for_origin(
    origin: &OpenFolderOrigin,
    req: OpenFolderRequest,
) -> Result<(), OpenFolderError> {
    if let Err(reason) = check_open_folder_capability(origin) {
        return Err(OpenFolderError::new(403, reason));
    }
    open_folder_inner(req).await
}

/// 唤起系统文件管理器：目录直接打开；文件则打开所在目录并尽量选中该文件。
fn spawn_file_manager(path: &Path, is_dir: bool) -> std::io::Result<()> {
    let mut cmd = build_command(path, is_dir)?;
    let mut child = cmd.spawn()?;
    // 后台回收子进程，避免 Unix 下残留僵尸进程；explorer 的退出码不可靠，不检查
    std::thread::spawn(move || {
        let _ = child.wait();
    });
    Ok(())
}

/// Windows explorer 的 raw_arg 拼装（独立成纯函数便于单测）：
/// `/select,` 与路径之间不能有空格，路径需整体加引号；Windows 路径不允许包含 `"`。
#[cfg(target_os = "windows")]
fn explorer_argument(path: &Path, is_dir: bool) -> std::io::Result<String> {
    // explorer 不走标准命令行解析：`/select,` 与路径之间不能有空格，路径需整体加引号，
    // 必须用 raw_arg 原样传递。Windows 路径不允许包含 `"`，这里兜底拒绝。
    let mut p = path.to_string_lossy().replace('/', "\\");
    if p.contains('"') {
        return Err(std::io::Error::new(
            std::io::ErrorKind::InvalidInput,
            "路径包含非法字符",
        ));
    }
    // 去掉目录末尾的反斜杠（盘符根目录 `C:\` 除外），避免 `"D:\dir\"` 中 `\"` 被当成转义
    while p.len() > 3 && p.ends_with('\\') {
        p.pop();
    }
    Ok(if is_dir {
        format!("\"{}\"", p)
    } else {
        format!("/select,\"{}\"", p)
    })
}

#[cfg(target_os = "windows")]
fn build_command(path: &Path, is_dir: bool) -> std::io::Result<Command> {
    use std::os::windows::process::CommandExt;

    let arg = explorer_argument(path, is_dir)?;
    let mut cmd = Command::new("explorer");
    cmd.raw_arg(arg);
    Ok(cmd)
}

#[cfg(target_os = "macos")]
fn build_command(path: &Path, is_dir: bool) -> std::io::Result<Command> {
    let mut cmd = Command::new("open");
    if !is_dir {
        // -R：在 Finder 中显示并选中
        cmd.arg("-R");
    }
    cmd.arg(path);
    Ok(cmd)
}

#[cfg(not(any(target_os = "windows", target_os = "macos")))]
fn build_command(path: &Path, is_dir: bool) -> std::io::Result<Command> {
    // xdg-open 不支持选中文件，文件时打开其所在目录
    let dir = if is_dir {
        path
    } else {
        path.parent().unwrap_or(path)
    };
    let mut cmd = Command::new("xdg-open");
    cmd.arg(dir);
    Ok(cmd)
}

// ============================================================================
// Core 门面（FFI / 后续宿主直接调用；均带 `ensure_running` 守卫）
// ============================================================================

impl Core {
    /// 宿主本机的打开文件夹能力检测（不含 HTTP 来源校验）。
    pub async fn get_open_folder_capability(&self) -> Result<OpenFolderCapability, OpenFolderError> {
        self.ensure_running()
            .map_err(|err| OpenFolderError::new(500, err.message))?;
        Ok(host_open_folder_capability())
    }

    /// 宿主本机打开文件夹（检查桌面环境 → 路径校验 → 启动系统文件管理器）。
    pub async fn open_local_folder(&self, req: OpenFolderRequest) -> Result<(), OpenFolderError> {
        self.ensure_running()
            .map_err(|err| OpenFolderError::new(500, err.message))?;
        open_local_folder(req).await
    }
}

// ============================================================================
// 单测（原 handler 内联测试迁入 + 纯逻辑/错误分支补充；不会真的启动文件管理器）
// ============================================================================

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::{Ipv4Addr, Ipv6Addr};

    fn local_origin(xff: Option<&str>, real_ip: Option<&str>) -> OpenFolderOrigin {
        OpenFolderOrigin {
            peer: Some("127.0.0.1:50000".parse().unwrap()),
            forwarded_for: xff.map(str::to_string),
            real_ip: real_ip.map(str::to_string),
        }
    }

    #[test]
    fn test_is_loopback() {
        assert!(is_loopback(IpAddr::V4(Ipv4Addr::LOCALHOST)));
        assert!(is_loopback(IpAddr::V6(Ipv6Addr::LOCALHOST)));
        assert!(is_loopback(IpAddr::V6(Ipv4Addr::LOCALHOST.to_ipv6_mapped())));
        assert!(!is_loopback(IpAddr::V4(Ipv4Addr::new(192, 168, 1, 2))));
        assert!(!is_loopback(IpAddr::V6(
            Ipv4Addr::new(192, 168, 1, 2).to_ipv6_mapped()
        )));
    }

    #[test]
    fn test_is_local_request() {
        let local: SocketAddr = "127.0.0.1:50000".parse().unwrap();
        let remote: SocketAddr = "192.168.1.2:50000".parse().unwrap();

        assert!(is_local_request(&OpenFolderOrigin {
            peer: Some(local),
            ..Default::default()
        }));
        assert!(!is_local_request(&OpenFolderOrigin {
            peer: Some(remote),
            ..Default::default()
        }));
        assert!(!is_local_request(&OpenFolderOrigin::default()));
        // IPv6 loopback 对端
        let local_v6: SocketAddr = "[::1]:50000".parse().unwrap();
        assert!(is_local_request(&OpenFolderOrigin {
            peer: Some(local_v6),
            ..Default::default()
        }));
        let mapped_v6: SocketAddr = "[::ffff:127.0.0.1]:50000".parse().unwrap();
        assert!(is_local_request(&OpenFolderOrigin {
            peer: Some(mapped_v6),
            ..Default::default()
        }));

        // 同机反向代理转发的远程客户端
        assert!(!is_local_request(&local_origin(
            Some("192.168.1.9, 127.0.0.1"),
            None
        )));
        // 代理头记录 loopback：通过
        assert!(is_local_request(&local_origin(
            Some("127.0.0.1"),
            Some("::1")
        )));
        // 有代理头但解析不出 IP（含无效 UTF-8 被适配器转为空串）→ 视为远程
        assert!(!is_local_request(&local_origin(None, Some("unknown"))));
        assert!(!is_local_request(&local_origin(Some(""), None)));
        // x-forwarded-for 合法但 x-real-ip 非 loopback → 拒绝
        assert!(!is_local_request(&local_origin(
            Some("127.0.0.1"),
            Some("192.168.1.9")
        )));
        // 首跳解析规则：取逗号分隔的第一项并 trim
        assert!(is_local_request(&local_origin(
            Some("  127.0.0.1 , 10.0.0.1"),
            None
        )));
    }

    #[test]
    fn capability_respects_desktop_environment_and_origin_precedence() {
        let local = local_origin(None, None);
        let remote = OpenFolderOrigin {
            peer: None,
            ..Default::default()
        };

        match desktop_unavailable_reason() {
            Some(reason) => {
                // 桌面环境不可用时，无论来源是否本机，都先返回环境原因
                assert_eq!(
                    check_open_folder_capability(&local),
                    Err(reason.to_string())
                );
                assert_eq!(
                    check_open_folder_capability(&remote),
                    Err(reason.to_string())
                );
                let cap = get_open_folder_capability(&local);
                assert!(!cap.supported);
                assert_eq!(cap.reason.as_deref(), Some(reason));
                let host = host_open_folder_capability();
                assert!(!host.supported);
                assert_eq!(host.reason.as_deref(), Some(reason));
            }
            None => {
                assert_eq!(check_open_folder_capability(&local), Ok(()));
                assert_eq!(
                    check_open_folder_capability(&remote),
                    Err(REMOTE_ONLY_REASON.to_string())
                );
                let cap = get_open_folder_capability(&local);
                assert!(cap.supported);
                assert_eq!(cap.reason, None);
                let cap = get_open_folder_capability(&remote);
                assert!(!cap.supported);
                assert_eq!(cap.reason.as_deref(), Some(REMOTE_ONLY_REASON));
                let host = host_open_folder_capability();
                assert!(host.supported);
                assert_eq!(host.reason, None);
            }
        }
    }

    #[test]
    fn capability_dto_serialization_omits_none_reason_and_roundtrips() {
        let supported = OpenFolderCapability {
            supported: true,
            reason: None,
        };
        let value = serde_json::to_value(&supported).unwrap();
        assert_eq!(value, serde_json::json!({"supported": true}));
        assert!(value.get("reason").is_none());
        let roundtrip: OpenFolderCapability = serde_json::from_value(value).unwrap();
        assert_eq!(roundtrip, supported);

        let unsupported = OpenFolderCapability {
            supported: false,
            reason: Some("原因".to_string()),
        };
        let value = serde_json::to_value(&unsupported).unwrap();
        assert_eq!(value, serde_json::json!({"supported": false, "reason": "原因"}));
        let roundtrip: OpenFolderCapability = serde_json::from_value(value).unwrap();
        assert_eq!(roundtrip, unsupported);
    }

    #[test]
    fn request_and_error_dtos_roundtrip_with_legacy_shape() {
        let req: OpenFolderRequest =
            serde_json::from_value(serde_json::json!({"path": " /tmp/a "})).unwrap();
        assert_eq!(req.path, " /tmp/a ");
        assert_eq!(
            serde_json::to_value(&req).unwrap(),
            serde_json::json!({"path": " /tmp/a "})
        );

        let err = OpenFolderError::new(404, "路径不存在: /x");
        let value = serde_json::to_value(&err).unwrap();
        assert_eq!(
            value,
            serde_json::json!({"code": 404, "message": "路径不存在: /x"})
        );
        let roundtrip: OpenFolderError = serde_json::from_value(value).unwrap();
        assert_eq!(roundtrip, err);
        assert_eq!(err.to_string(), "404: 路径不存在: /x");
    }

    #[test]
    fn origin_dto_roundtrips_and_defaults_missing_fields() {
        let origin: OpenFolderOrigin = serde_json::from_value(serde_json::json!({})).unwrap();
        assert_eq!(origin, OpenFolderOrigin::default());
        assert_eq!(origin.peer, None);
        assert_eq!(origin, OpenFolderOrigin::local());

        let origin = OpenFolderOrigin {
            peer: Some("127.0.0.1:50000".parse().unwrap()),
            forwarded_for: Some("127.0.0.1".to_string()),
            real_ip: Some("::1".to_string()),
        };
        let roundtrip: OpenFolderOrigin =
            serde_json::from_value(serde_json::to_value(&origin).unwrap()).unwrap();
        assert_eq!(roundtrip, origin);
    }

    #[tokio::test]
    async fn open_folder_inner_rejects_empty_trimmed_and_missing_paths() {
        let err = open_folder_inner(OpenFolderRequest {
            path: String::new(),
        })
        .await
        .unwrap_err();
        assert_eq!(err.code, 400);
        assert_eq!(err.message, "路径不能为空");

        let err = open_folder_inner(OpenFolderRequest {
            path: "   \t ".to_string(),
        })
        .await
        .unwrap_err();
        assert_eq!(err.code, 400);
        assert_eq!(err.message, "路径不能为空");

        // 不存在的路径（临时目录下）→ 404，文案使用 trim 后的原始输入，不触达 spawn
        let tmp = tempfile::tempdir().unwrap();
        let missing = tmp.path().join("does-not-exist");
        let raw = missing.to_string_lossy().to_string();
        let err = open_folder_inner(OpenFolderRequest {
            path: format!("  {}  ", raw),
        })
        .await
        .unwrap_err();
        assert_eq!(err.code, 404);
        assert_eq!(err.message, format!("路径不存在: {}", raw));

        // 相对路径不存在同样在 metadata 分支返回 404（以 trim 后的输入作为文案）
        let relative_missing = format!(
            "pcs-core-platform-missing-{}",
            std::process::id()
        );
        let err = open_folder_inner(OpenFolderRequest {
            path: relative_missing.clone(),
        })
        .await
        .unwrap_err();
        assert_eq!(err.code, 404);
        assert_eq!(err.message, format!("路径不存在: {}", relative_missing));

        // 平台若对 NUL 等非法字符报错，应走 400「无效路径: ...」；无论是否报错都不会触达 spawn
        if let Err(abs_err) = std::path::absolute("bad\0path") {
            let err = open_folder_inner(OpenFolderRequest {
                path: "bad\0path".to_string(),
            })
            .await
            .unwrap_err();
            assert_eq!(err.code, 400);
            assert_eq!(err.message, format!("无效路径: {}", abs_err));
        }
    }

    #[tokio::test]
    async fn open_local_folder_origin_gate_and_host_mode_never_spawn_in_error_cases() {
        let local = local_origin(None, None);
        let remote = OpenFolderOrigin::default();
        // 远程来源（或桌面不可用）→ 403，来源原因与环境原因与能力探测一致
        let remote_cap = get_open_folder_capability(&remote);
        assert!(!remote_cap.supported);
        let err = open_local_folder_for_origin(
            &remote,
            OpenFolderRequest {
                path: "/definitely-not-used".to_string(),
            },
        )
        .await
        .unwrap_err();
        assert_eq!(err.code, 403);
        assert_eq!(err.message, remote_cap.reason.unwrap());

        if desktop_unavailable_reason().is_some() {
            // 桌面不可用：本机来源也返回 403，不会走到路径校验/进程启动
            let err = open_local_folder(OpenFolderRequest {
                path: "/definitely-not-used".to_string(),
            })
            .await
            .unwrap_err();
            assert_eq!(err.code, 403);
            assert_eq!(
                err.message,
                host_open_folder_capability().reason.unwrap()
            );
        } else {
            // 桌面可用：本机来源 + 空路径 → 400（在 spawn 之前返回）
            let err = open_local_folder_for_origin(
                &local,
                OpenFolderRequest {
                    path: "   ".to_string(),
                },
            )
            .await
            .unwrap_err();
            assert_eq!(err.code, 400);
            assert_eq!(err.message, "路径不能为空");

            // 宿主直调 + 不存在的路径 → 404（不启动文件管理器）
            let tmp = tempfile::tempdir().unwrap();
            let missing = tmp.path().join("missing");
            let raw = missing.to_string_lossy().to_string();
            let err = open_local_folder(OpenFolderRequest {
                path: raw.clone(),
            })
            .await
            .unwrap_err();
            assert_eq!(err.code, 404);
            assert_eq!(err.message, format!("路径不存在: {}", raw));
        }
    }

    #[cfg(target_os = "windows")]
    #[test]
    fn explorer_argument_keeps_windows_raw_arg_semantics() {
        // 目录：整体加引号；反斜杠统一；末尾分隔符去除
        assert_eq!(
            explorer_argument(Path::new(r"C:\Users\me\docs"), true).unwrap(),
            r#""C:\Users\me\docs""#
        );
        assert_eq!(
            explorer_argument(Path::new(r"D:\dir\"), true).unwrap(),
            r#""D:\dir""#
        );
        assert_eq!(
            explorer_argument(Path::new(r"D:\dir\\\"), true).unwrap(),
            r#""D:\dir""#
        );
        // 盘符根目录保留末尾反斜杠
        assert_eq!(
            explorer_argument(Path::new(r"C:\"), true).unwrap(),
            r#""C:\""#
        );
        assert_eq!(
            explorer_argument(Path::new("C:/"), true).unwrap(),
            r#""C:\""#
        );
        // 正斜杠路径统一为反斜杠
        assert_eq!(
            explorer_argument(Path::new("C:/a/b/"), true).unwrap(),
            r#""C:\a\b""#
        );
        // 文件：/select,"path"
        assert_eq!(
            explorer_argument(Path::new(r"C:\Users\me\a.txt"), false).unwrap(),
            r#"/select,"C:\Users\me\a.txt""#
        );
        assert_eq!(
            explorer_argument(Path::new("C:/Users/me/a.txt"), false).unwrap(),
            r#"/select,"C:\Users\me\a.txt""#
        );
        // 路径包含双引号：拒绝（InvalidInput + 旧文案）
        let err = explorer_argument(Path::new(r#"C:\bad"name"#), true).unwrap_err();
        assert_eq!(err.kind(), std::io::ErrorKind::InvalidInput);
        assert_eq!(err.to_string(), "路径包含非法字符");

        // build_command 使用 explorer + raw_arg
        let cmd = build_command(Path::new(r"C:\Users\me\docs"), true).unwrap();
        assert_eq!(cmd.get_program(), "explorer");
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn macos_build_command_uses_open_and_selects_files() {
        let cmd = build_command(Path::new("/tmp/dir"), true).unwrap();
        assert_eq!(cmd.get_program(), "open");
        assert_eq!(
            cmd.get_args().collect::<Vec<_>>(),
            vec![std::ffi::OsStr::new("/tmp/dir")]
        );

        let cmd = build_command(Path::new("/tmp/dir/a.txt"), false).unwrap();
        assert_eq!(cmd.get_program(), "open");
        assert_eq!(
            cmd.get_args().collect::<Vec<_>>(),
            vec![std::ffi::OsStr::new("-R"), std::ffi::OsStr::new("/tmp/dir/a.txt")]
        );
    }

    #[cfg(not(any(target_os = "windows", target_os = "macos")))]
    #[test]
    fn unix_build_command_uses_xdg_open_on_dir_or_parent_dir() {
        let cmd = build_command(Path::new("/tmp/dir"), true).unwrap();
        assert_eq!(cmd.get_program(), "xdg-open");
        assert_eq!(
            cmd.get_args().collect::<Vec<_>>(),
            vec![std::ffi::OsStr::new("/tmp/dir")]
        );

        let cmd = build_command(Path::new("/tmp/dir/a.txt"), false).unwrap();
        assert_eq!(cmd.get_program(), "xdg-open");
        assert_eq!(
            cmd.get_args().collect::<Vec<_>>(),
            vec![std::ffi::OsStr::new("/tmp/dir")]
        );

        // 无父目录的相对路径回退为自身
        let cmd = build_command(Path::new("bare"), false).unwrap();
        assert_eq!(
            cmd.get_args().collect::<Vec<_>>(),
            vec![std::ffi::OsStr::new("bare")]
        );
    }
}
