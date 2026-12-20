//! 系统本地操作 API：在运行后端的机器上用系统文件管理器打开目录（HTTP 适配器）
//!
//! 业务编排全部在 `crate::core::system`；本文件只做 Axum 提取（`ConnectInfo` + 代理头 →
//! 传输无关的 `OpenFolderOrigin`）、调用 Core 与旧 `ApiResponse` 响应映射。
//!
//! 仅当「后端运行在桌面系统」且「请求来自本机（loopback）」时可用：
//! - Docker / 无图形界面的 Linux 上没有可唤起的文件管理器；
//! - 远程浏览器访问时，窗口会弹在服务器上而不是用户眼前，没有意义。
//!
//! 不满足条件时前端回退为展示路径 + 复制。

use std::net::SocketAddr;

use axum::{extract::ConnectInfo, http::HeaderMap, Json};

use crate::core::system as core_system;
use crate::server::handlers::ApiResponse;

// 公开类型名保持原路径可用（`handlers::system::OpenFolderCapability` /
// `handlers::system::OpenFolderRequest` 引用不受影响）。
pub use crate::core::system::{OpenFolderCapability, OpenFolderRequest};

/// 把 HTTP 来源信息提取为 Core 的来源上下文（仅传输层提取，无业务判断）。
///
/// 请求头存在但非 UTF-8 / 无法解析时用空串表示：Core 按「有代理头但解析不出 loopback 地址
/// → 视为远程客户端」处理，与旧 `headers.get(name).map(|v| v.to_str().ok()...)` 行为一致。
fn origin_from(
    peer: Option<ConnectInfo<SocketAddr>>,
    headers: &HeaderMap,
) -> core_system::OpenFolderOrigin {
    let header_text = |name: &str| {
        headers
            .get(name)
            .map(|value| value.to_str().unwrap_or("").to_string())
    };
    core_system::OpenFolderOrigin {
        peer: peer.map(|c| c.0),
        forwarded_for: header_text("x-forwarded-for"),
        real_ip: header_text("x-real-ip"),
    }
}

/// GET /api/v1/system/open-folder
pub async fn get_open_folder_capability(
    peer: Option<ConnectInfo<SocketAddr>>,
    headers: HeaderMap,
) -> Json<ApiResponse<OpenFolderCapability>> {
    let origin = origin_from(peer, &headers);
    Json(ApiResponse::success(
        core_system::get_open_folder_capability(&origin),
    ))
}

/// POST /api/v1/system/open-folder
pub async fn open_local_folder(
    peer: Option<ConnectInfo<SocketAddr>>,
    headers: HeaderMap,
    Json(req): Json<OpenFolderRequest>,
) -> Json<ApiResponse<()>> {
    let origin = origin_from(peer, &headers);
    match core_system::open_local_folder_for_origin(&origin, req).await {
        Ok(()) => Json(ApiResponse::success(())),
        Err(err) => Json(ApiResponse::error(err.code, err.message)),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::http::HeaderValue;

    #[test]
    fn origin_from_extracts_peer_and_proxy_headers() {
        let peer: ConnectInfo<SocketAddr> = ConnectInfo("127.0.0.1:50000".parse().unwrap());
        let mut headers = HeaderMap::new();
        headers.insert("x-forwarded-for", HeaderValue::from_static("127.0.0.1, 10.0.0.1"));
        headers.insert("x-real-ip", HeaderValue::from_static("::1"));
        let origin = origin_from(Some(peer), &headers);
        assert_eq!(
            origin.peer,
            Some("127.0.0.1:50000".parse::<SocketAddr>().unwrap())
        );
        assert_eq!(origin.forwarded_for.as_deref(), Some("127.0.0.1, 10.0.0.1"));
        assert_eq!(origin.real_ip.as_deref(), Some("::1"));

        // 无对端、无代理头：缺省 None；Core 视为非本机
        let origin = origin_from(None, &HeaderMap::new());
        assert_eq!(origin.peer, None);
        assert_eq!(origin.forwarded_for, None);
        assert_eq!(origin.real_ip, None);
        assert!(!core_system::is_local_request(&origin));

        // 对端为 loopback 且无代理头：视为本机
        let origin = origin_from(Some(peer), &HeaderMap::new());
        assert!(core_system::is_local_request(&origin));
    }

    #[test]
    fn origin_from_marks_non_utf8_proxy_header_as_unparseable_remote() {
        // 非 UTF-8 的代理头：旧实现 to_str().ok() -> None -> 视为远程客户端；
        // 适配器以空串表示，Core 解析失败 → 非 loopback → 同样拒绝。
        let mut headers = HeaderMap::new();
        let opaque = HeaderValue::from_bytes(&[0xff]).expect("obs-text header value");
        headers.insert("x-real-ip", opaque);
        let peer: ConnectInfo<SocketAddr> = ConnectInfo("127.0.0.1:50000".parse().unwrap());
        let origin = origin_from(Some(peer), &headers);
        assert_eq!(origin.real_ip.as_deref(), Some(""));
        assert!(!core_system::is_local_request(&origin));
    }

    #[test]
    fn reexported_dtos_keep_legacy_wire_shape() {
        let cap = OpenFolderCapability {
            supported: true,
            reason: None,
        };
        assert_eq!(
            serde_json::to_value(&cap).unwrap(),
            serde_json::json!({"supported": true})
        );

        let req: OpenFolderRequest = serde_json::from_value(serde_json::json!({"path": "/a"})).unwrap();
        assert_eq!(req.path, "/a");
        assert_eq!(
            serde_json::to_value(&req).unwrap(),
            serde_json::json!({"path": "/a"})
        );
    }
}
