//! 传输无关的应用 Core 层。
//!
//! 分层约定：
//! - `core::*`：面向用例的业务编排、稳定错误模型、事件总线、运行生命周期；
//! - `server::*`：Axum HTTP/WS 适配器，只做参数提取、鉴权、调用 Core、映射响应；
//! - FFI 桥（`app/rust`）：只做类型转换、启动参数注入与事件转发。
//!
//! 现有引擎模块（downloader/uploader/...）保持不变，Core 用例直接编排它们。

pub mod accounts;
pub mod auth;
pub mod autobackup;
pub mod budget;
pub mod cloud_dl;
pub mod config;
pub mod cross_account;
pub mod downloads;
pub mod encryption_export;
pub mod error;
pub mod event_bus;
pub mod files;
pub mod filesystem;
pub mod folder_download;
pub mod local_files;
pub mod runtime;
pub mod share;
pub mod share_sync;
pub mod system;
pub mod task_summary;
pub mod transfer;
pub mod upload;

pub use accounts::{
    AccountList, DeleteAccountOutcome, SwitchAccountOutcome,
};
pub use error::{CoreError, CoreErrorCode, CoreResult};
pub use event_bus::{CoreEventBus, CoreEventEnvelope, CORE_EVENT_BUFFER_CAPACITY};
pub use runtime::{Core, CoreInitOptions, CoreStatus};
