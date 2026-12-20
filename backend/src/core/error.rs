//! Core 层统一错误模型。
//!
//! 设计目标：
//! - 与传输无关：不依赖 axum / HTTP 状态码，FFI 与 HTTP 适配器各自映射；
//! - 对 UI 友好：稳定的 `code` + 可直接展示的 `message` + 是否可重试；
//! - 可序列化：FFI 桥生成类型时无需手工转换。

use serde::{Deserialize, Serialize};
use std::fmt;

/// 稳定的错误类别。新增变体属于对外契约变更，需要同步更新 Dart 侧与 HTTP 映射。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CoreErrorCode {
    /// 参数不合法（空路径、非法 uid、格式错误等）
    InvalidArgument,
    /// 未登录 / 无活跃账号
    NotAuthenticated,
    /// 会话过期，需要重新登录
    SessionExpired,
    /// 目标资源不存在
    NotFound,
    /// 与当前状态冲突（例如仍有运行中的任务）
    Conflict,
    /// 账号不存在或客户端不可用
    AccountUnavailable,
    /// 全局只读保护模式（迁移失败等），写操作被拒绝
    ReadonlyMode,
    /// 内部错误（伴随日志与 details）
    Internal,
}

impl CoreErrorCode {
    /// 线上/日志使用的稳定字符串标识。
    pub fn as_str(&self) -> &'static str {
        match self {
            CoreErrorCode::InvalidArgument => "invalid_argument",
            CoreErrorCode::NotAuthenticated => "not_authenticated",
            CoreErrorCode::SessionExpired => "session_expired",
            CoreErrorCode::NotFound => "not_found",
            CoreErrorCode::Conflict => "conflict",
            CoreErrorCode::AccountUnavailable => "account_unavailable",
            CoreErrorCode::ReadonlyMode => "readonly_mode",
            CoreErrorCode::Internal => "internal",
        }
    }
}

impl fmt::Display for CoreErrorCode {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

/// Core 层统一错误。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CoreError {
    /// 稳定错误类别
    pub code: CoreErrorCode,
    /// 面向用户的简短错误说明
    pub message: String,
    /// 调用方是否可以在稍后重试（网络抖动、临时锁等）
    #[serde(default)]
    pub retryable: bool,
    /// 仅用于日志/诊断的补充信息，不直接展示给普通用户
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub details: Option<String>,
}

impl CoreError {
    fn new(code: CoreErrorCode, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
            retryable: false,
            details: None,
        }
    }

    pub fn invalid_argument(message: impl Into<String>) -> Self {
        Self::new(CoreErrorCode::InvalidArgument, message)
    }

    pub fn not_authenticated(message: impl Into<String>) -> Self {
        Self::new(CoreErrorCode::NotAuthenticated, message)
    }

    pub fn session_expired(message: impl Into<String>) -> Self {
        Self::new(CoreErrorCode::SessionExpired, message)
    }

    pub fn not_found(message: impl Into<String>) -> Self {
        Self::new(CoreErrorCode::NotFound, message)
    }

    pub fn conflict(message: impl Into<String>) -> Self {
        Self::new(CoreErrorCode::Conflict, message)
    }

    pub fn account_unavailable() -> Self {
        Self::new(CoreErrorCode::AccountUnavailable, "账号不可用，请重新登录")
    }

    pub fn readonly_mode() -> Self {
        Self::new(
            CoreErrorCode::ReadonlyMode,
            "数据处于只读保护模式，暂时无法写入",
        )
    }

    pub fn internal(message: impl Into<String>) -> Self {
        Self::new(CoreErrorCode::Internal, message)
    }

    /// 内部错误 + 诊断详情（详情只写入日志，不作为用户文案）。
    pub fn internal_with_details(message: impl Into<String>, details: impl Into<String>) -> Self {
        Self {
            details: Some(details.into()),
            ..Self::new(CoreErrorCode::Internal, message)
        }
    }

    /// 标记为可重试。
    pub fn retryable(mut self) -> Self {
        self.retryable = true;
        self
    }

    /// 附加诊断详情。
    pub fn with_details(mut self, details: impl Into<String>) -> Self {
        self.details = Some(details.into());
        self
    }
}

impl fmt::Display for CoreError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}: {}", self.code, self.message)
    }
}

impl std::error::Error for CoreError {}

impl From<anyhow::Error> for CoreError {
    fn from(err: anyhow::Error) -> Self {
        let details = format!("{err:#}");
        Self::internal_with_details(err.to_string(), details)
    }
}

/// Core 用例统一返回类型。
pub type CoreResult<T> = Result<T, CoreError>;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn error_codes_serialize_as_snake_case() {
        let err = CoreError::not_authenticated("Not logged in");
        let json = serde_json::to_value(&err).unwrap();
        assert_eq!(json["code"], "not_authenticated");
        assert_eq!(json["message"], "Not logged in");
        assert_eq!(json["retryable"], false);
        assert!(json.get("details").is_none());
    }

    #[test]
    fn anyhow_conversion_keeps_diagnostics_out_of_message() {
        let err: CoreError = anyhow::anyhow!("root cause").into();
        assert_eq!(err.code, CoreErrorCode::Internal);
        assert_eq!(err.message, "root cause");
        assert_eq!(err.details.as_deref(), Some("root cause"));
    }

    #[test]
    fn builders_set_expected_fields() {
        let err = CoreError::conflict("task still running")
            .retryable()
            .with_details("2 active tasks");
        assert_eq!(err.code, CoreErrorCode::Conflict);
        assert!(err.retryable);
        assert_eq!(err.details.as_deref(), Some("2 active tasks"));
        assert_eq!(err.to_string(), "conflict: task still running");
    }
}
