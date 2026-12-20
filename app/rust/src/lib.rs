//! Flutter ↔ Rust Core 的 FFI 桥接层。
//!
//! 只做三件事：类型转换、生命周期管理、事件转发；业务逻辑全部委托给
//! `baidu_netdisk_rust::core`。生成代码位于 `frb_generated.rs`（由
//! `flutter_rust_bridge_codegen generate` 生成，勿手改）。

pub mod api;
mod frb_generated;
