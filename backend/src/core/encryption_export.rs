//! 加密导出域 Core 用例（阶段 1 · 切片 14）。
//!
//! 由 `server/handlers/encryption_export.rs` 的业务编排迁入；handler 只保留 Axum 提取与旧响应映射。
//! 约定：
//! - DTO 可 Serialize/Deserialize，字段名与现有 HTTP 线缆兼容；
//! - 统一返回 `CoreResult<T>`；
//! - 在本文件内用 `impl Core { ... }` 暴露用例方法（内部通过 `self.state()` 访问引擎）。
//!
//! 迁移清单（与 handlers/encryption_export.rs 对应）：
//! - `export_bundle`：POST /api/v1/encryption/export-bundle（ZIP，含 encryption.json + mapping.json）；
//! - `export_mapping`：GET /api/v1/encryption/export-mapping（JSON）；
//! - `export_keys`：GET /api/v1/encryption/export-keys（JSON，明文密钥信息）。
//!
//! 错误类别与旧 `ApiError` 的对应关系（由 HTTP 适配器经 `From<CoreError> for ApiError`
//! 映射；旧 3 个路由成功为 HTTP 200，失败为非 200 的 `{code,message,details?}`）：
//! - `Internal` → 500 `{code:500,message:"Internal server error",details:"<message>"}`：
//!   - “自动备份管理器未初始化”（`autobackup_manager_for_active()` 返回 None）；
//!   - “导出失败: …”（ZIP 生成失败）；
//!   - “生成映射失败: …”（映射查询/生成失败）；
//!   - “加载密钥配置失败: …”（读取/解析 encryption.json 失败）。
//! - `NotFound` → 404 `{code:404,message:"没有密钥配置"}`：`export_keys` 时配置不存在。
//! - 意外类别兜底为 500（保持旧 `From<CoreError>` 的通用映射）。
//!
//! 多账号语义：`export_bundle` / `export_keys` 通过 `autobackup_manager_for_active()`
//! 取活跃账号（含进程级单例回退）的加密配置存储；`export_mapping` 不要求活跃账号，
//! 直接使用 `state.backup_record_manager` 生成全部已完成映射（与旧实现一致）。
//!
//! 高敏数据：导出内容包含明文主密钥/历史密钥与文件映射，Core 仅返回数据，不做日志输出；
//! HTTP 下载头（`Content-Type` / `Content-Disposition` / `Content-Length`）由适配器按
//! `ExportBundleFile` 组装。

use std::sync::Arc;

use serde::{Deserialize, Serialize};

use crate::core::{Core, CoreError, CoreResult};
use crate::encryption::{
    DecryptBundleExporter, EncryptionConfigStore, EncryptionKeyConfig, EncryptionKeyInfo,
    MappingExport, MappingGenerator,
};
use crate::server::AppState;

/// ZIP 导出包的 Content-Type（旧响应头 `application/zip`）。
pub const BUNDLE_CONTENT_TYPE: &str = "application/zip";

// =====================================================
// DTO
// =====================================================

/// 密钥信息（旧 `KeyInfo` 线缆形状）
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct KeyInfo {
    /// 主密钥（Base64 编码）
    pub master_key: String,
    /// 加密算法
    pub algorithm: String,
    /// 密钥版本
    pub key_version: u32,
    /// 创建时间（Unix 时间戳，毫秒）
    pub created_at: i64,
    /// 最后使用时间
    pub last_used_at: Option<i64>,
    /// 废弃时间（仅历史密钥）
    pub deprecated_at: Option<i64>,
}

/// 密钥导出响应（`GET /api/v1/encryption/export-keys` 的 `data` 形状）
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct KeyExportResponse {
    /// 当前密钥信息
    pub current_key: KeyInfo,
    /// 历史密钥列表
    pub key_history: Vec<KeyInfo>,
}

/// 解密数据包导出结果（`POST /api/v1/encryption/export-bundle` 的响应载荷）。
///
/// Core 不构造 HTTP 响应；`filename` / `content_type` / `data` 由 HTTP 适配器映射为
/// `Content-Disposition: attachment; filename="<filename>"`、`Content-Type` 与
/// `Content-Length`，FFI 侧可据此直接保存/分享文件。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ExportBundleFile {
    /// 建议下载文件名，形如 `decrypt_bundle_YYYYMMDD_HHMMSS.zip`（UTC 时间戳）
    pub filename: String,
    /// 内容类型（固定 `application/zip`，见 [`BUNDLE_CONTENT_TYPE`]）
    pub content_type: String,
    /// ZIP 文件字节（包含 `encryption.json` 与 `mapping.json`）
    pub data: Vec<u8>,
}

// =====================================================
// 内部 helpers（纯逻辑可单测）
// =====================================================

/// 自动备份管理器未初始化（旧 `ApiError::Internal(anyhow!("自动备份管理器未初始化"))`）。
fn manager_unavailable_error() -> CoreError {
    CoreError::internal("自动备份管理器未初始化")
}

/// 读取当前活跃账号的加密配置存储。
async fn encryption_config_store(state: &AppState) -> CoreResult<Arc<EncryptionConfigStore>> {
    match state.autobackup_manager_for_active().await {
        Some(manager) => Ok(manager.get_encryption_config_store()),
        None => Err(manager_unavailable_error()),
    }
}

/// ZIP 下载文件名（时间戳为 UTC，格式与旧 handler 完全一致）。
fn bundle_filename(now: chrono::DateTime<chrono::Utc>) -> String {
    format!("decrypt_bundle_{}.zip", now.format("%Y%m%d_%H%M%S"))
}

/// 单个密钥信息 → 旧线缆形状（算法取 Debug 小写，如 `aes256gcm` / `chacha20poly1305`）。
fn key_info(key: EncryptionKeyInfo) -> KeyInfo {
    KeyInfo {
        master_key: key.master_key,
        algorithm: format!("{:?}", key.algorithm).to_lowercase(),
        key_version: key.key_version,
        created_at: key.created_at,
        last_used_at: key.last_used_at,
        deprecated_at: key.deprecated_at,
    }
}

/// 密钥配置 → 旧 `KeyExportResponse` 线缆形状。
fn key_export_response(config: EncryptionKeyConfig) -> KeyExportResponse {
    KeyExportResponse {
        current_key: key_info(config.current),
        key_history: config.history.into_iter().map(key_info).collect(),
    }
}

// =====================================================
// 用例
// =====================================================

/// 导出完整的解密数据包（ZIP 格式）
///
/// POST /api/v1/encryption/export-bundle
///
/// 包含 encryption.json 和 mapping.json；验证顺序保持旧实现：
/// 取活跃账号的加密配置存储 → 生成 ZIP（内含密钥配置与映射）→ 组装文件名/内容类型。
pub async fn export_bundle(state: &AppState) -> CoreResult<ExportBundleFile> {
    // 获取加密配置存储（无活跃账号/管理器 → Internal“自动备份管理器未初始化”）
    let config_store = encryption_config_store(state).await?;

    // 创建导出器
    let exporter = DecryptBundleExporter::new(
        config_store,
        Arc::clone(&state.backup_record_manager),
    );

    // 生成 ZIP 数据
    let data = exporter
        .export_bundle()
        .map_err(|e| CoreError::internal(format!("导出失败: {}", e)))?;

    Ok(ExportBundleFile {
        filename: bundle_filename(chrono::Utc::now()),
        content_type: BUNDLE_CONTENT_TYPE.to_string(),
        data,
    })
}

/// 导出映射数据（JSON 格式）
///
/// GET /api/v1/encryption/export-mapping
///
/// 不要求活跃账号 / 自动备份管理器；直接由 `backup_record_manager` 生成映射。
pub async fn export_mapping(state: &AppState) -> CoreResult<MappingExport> {
    // 创建映射生成器
    let generator = MappingGenerator::new(Arc::clone(&state.backup_record_manager));

    // 生成映射数据
    generator
        .generate_mapping()
        .map_err(|e| CoreError::internal(format!("生成映射失败: {}", e)))
}

/// 导出密钥配置（JSON 格式，含明文密钥）
///
/// GET /api/v1/encryption/export-keys
///
/// 失败顺序与文案保持旧实现：管理器未初始化（500）→ 加载失败（500）→
/// 无配置（404“没有密钥配置”）。
pub async fn export_keys(state: &AppState) -> CoreResult<KeyExportResponse> {
    // 获取加密配置存储
    let config_store = encryption_config_store(state).await?;

    // 加载密钥配置
    let config = config_store
        .load()
        .map_err(|e| CoreError::internal(format!("加载密钥配置失败: {}", e)))?
        .ok_or_else(|| CoreError::not_found("没有密钥配置"))?;

    // 转换为响应格式
    Ok(key_export_response(config))
}

// =====================================================
// Core 门面（FFI / HTTP 统一入口；均带 `ensure_running` 守卫）
// =====================================================

impl Core {
    /// 导出解密数据包（ZIP）用例（`POST /api/v1/encryption/export-bundle`）。
    pub async fn export_bundle(&self) -> CoreResult<ExportBundleFile> {
        self.ensure_running()?;
        export_bundle(self.state()).await
    }

    /// 导出映射数据（JSON）用例（`GET /api/v1/encryption/export-mapping`）。
    pub async fn export_mapping(&self) -> CoreResult<MappingExport> {
        self.ensure_running()?;
        export_mapping(self.state()).await
    }

    /// 导出密钥配置（JSON）用例（`GET /api/v1/encryption/export-keys`）。
    pub async fn export_keys(&self) -> CoreResult<KeyExportResponse> {
        self.ensure_running()?;
        export_keys(self.state()).await
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::autobackup::config::EncryptionAlgorithm;
    use chrono::TimeZone;

    fn key(
        master_key: &str,
        algorithm: EncryptionAlgorithm,
        version: u32,
        last_used_at: Option<i64>,
        deprecated_at: Option<i64>,
    ) -> EncryptionKeyInfo {
        EncryptionKeyInfo {
            master_key: master_key.to_string(),
            algorithm,
            key_version: version,
            created_at: 1_700_000_000_000,
            last_used_at,
            deprecated_at,
        }
    }

    // ------------------------------------------------------------------
    // 文件名 / 响应头载荷
    // ------------------------------------------------------------------

    #[test]
    fn bundle_filename_uses_utc_timestamp_like_legacy_handler() {
        let at = chrono::Utc
            .with_ymd_and_hms(2026, 1, 2, 3, 4, 5)
            .single()
            .unwrap();
        assert_eq!(bundle_filename(at), "decrypt_bundle_20260102_030405.zip");
        let at = chrono::Utc
            .with_ymd_and_hms(2026, 12, 31, 23, 59, 59)
            .single()
            .unwrap();
        assert_eq!(bundle_filename(at), "decrypt_bundle_20261231_235959.zip");
    }

    #[test]
    fn bundle_file_dto_keeps_expected_fields_and_roundtrips() {
        let bundle = ExportBundleFile {
            filename: "decrypt_bundle_20260102_030405.zip".to_string(),
            content_type: BUNDLE_CONTENT_TYPE.to_string(),
            data: vec![0x50, 0x4b, 0x03, 0x04],
        };
        assert_eq!(bundle.content_type, "application/zip");
        let json = serde_json::to_value(&bundle).unwrap();
        assert_eq!(json["filename"], "decrypt_bundle_20260102_030405.zip");
        assert_eq!(json["content_type"], "application/zip");
        assert_eq!(json["data"], serde_json::json!([80, 75, 3, 4]));

        let back: ExportBundleFile = serde_json::from_value(json).unwrap();
        assert_eq!(back, bundle);
    }

    // ------------------------------------------------------------------
    // KeyInfo / KeyExportResponse：旧线缆形状 + 双向 serde
    // ------------------------------------------------------------------

    #[test]
    fn key_info_serialization_and_roundtrip() {
        let key_info = KeyInfo {
            master_key: "base64key".to_string(),
            algorithm: "aes256gcm".to_string(),
            key_version: 1,
            created_at: 1702454400000,
            last_used_at: Some(1702454500000),
            deprecated_at: None,
        };

        let json = serde_json::to_value(&key_info).unwrap();
        assert_eq!(
            json,
            serde_json::json!({
                "master_key": "base64key",
                "algorithm": "aes256gcm",
                "key_version": 1,
                "created_at": 1702454400000i64,
                "last_used_at": 1702454500000i64,
                "deprecated_at": null
            })
        );
        let back: KeyInfo = serde_json::from_value(json).unwrap();
        assert_eq!(back, key_info);
    }

    #[test]
    fn key_export_response_maps_current_and_history_keys_with_lowercase_algorithm() {
        let config = EncryptionKeyConfig {
            current: key(
                "current-key",
                EncryptionAlgorithm::Aes256Gcm,
                2,
                Some(1_700_000_001_000),
                None,
            ),
            history: vec![
                key(
                    "old-key-gcm",
                    EncryptionAlgorithm::Aes256Gcm,
                    1,
                    None,
                    Some(1_600_000_000_000),
                ),
                key(
                    "old-key-chacha",
                    EncryptionAlgorithm::ChaCha20Poly1305,
                    0,
                    Some(1_500_000_000_000),
                    Some(1_550_000_000_000),
                ),
            ],
        };
        let response = key_export_response(config);
        assert_eq!(response.current_key.master_key, "current-key");
        assert_eq!(response.current_key.algorithm, "aes256gcm");
        assert_eq!(response.current_key.key_version, 2);
        assert_eq!(response.current_key.created_at, 1_700_000_000_000);
        assert_eq!(response.current_key.last_used_at, Some(1_700_000_001_000));
        assert_eq!(response.current_key.deprecated_at, None);
        assert_eq!(response.key_history.len(), 2);
        assert_eq!(response.key_history[0].algorithm, "aes256gcm");
        assert_eq!(response.key_history[0].master_key, "old-key-gcm");
        assert_eq!(response.key_history[0].deprecated_at, Some(1_600_000_000_000));
        assert_eq!(response.key_history[1].algorithm, "chacha20poly1305");
        assert_eq!(response.key_history[1].key_version, 0);
        assert_eq!(response.key_history[1].last_used_at, Some(1_500_000_000_000));

        let json = serde_json::to_value(&response).unwrap();
        assert_eq!(
            json,
            serde_json::json!({
                "current_key": {
                    "master_key": "current-key",
                    "algorithm": "aes256gcm",
                    "key_version": 2,
                    "created_at": 1_700_000_000_000i64,
                    "last_used_at": 1_700_000_001_000i64,
                    "deprecated_at": null
                },
                "key_history": [
                    {
                        "master_key": "old-key-gcm",
                        "algorithm": "aes256gcm",
                        "key_version": 1,
                        "created_at": 1_700_000_000_000i64,
                        "last_used_at": null,
                        "deprecated_at": 1_600_000_000_000i64
                    },
                    {
                        "master_key": "old-key-chacha",
                        "algorithm": "chacha20poly1305",
                        "key_version": 0,
                        "created_at": 1_700_000_000_000i64,
                        "last_used_at": 1_500_000_000_000i64,
                        "deprecated_at": 1_550_000_000_000i64
                    }
                ]
            })
        );
        let back: KeyExportResponse = serde_json::from_value(json).unwrap();
        assert_eq!(back, response);
    }

    #[test]
    fn key_export_response_allows_empty_history() {
        let response = key_export_response(EncryptionKeyConfig {
            current: key("only", EncryptionAlgorithm::Aes256Gcm, 1, None, None),
            history: Vec::new(),
        });
        assert!(response.key_history.is_empty());
        let json = serde_json::to_value(&response).unwrap();
        assert_eq!(json["key_history"], serde_json::json!([]));
        assert_eq!(json["current_key"]["algorithm"], "aes256gcm");
    }

    // ------------------------------------------------------------------
    // 错误构造（HTTP 适配器再经 `From<CoreError> for ApiError` 映射）
    // ------------------------------------------------------------------

    #[test]
    fn error_helpers_produce_legacy_categories_and_messages() {
        let err = manager_unavailable_error();
        assert_eq!(err.code, crate::core::CoreErrorCode::Internal);
        assert_eq!(err.message, "自动备份管理器未初始化");
        assert!(err.details.is_none());

        let not_found = CoreError::not_found("没有密钥配置");
        assert_eq!(not_found.code, crate::core::CoreErrorCode::NotFound);
        assert_eq!(not_found.message, "没有密钥配置");

        // 旧文案前缀保持：导出失败: / 生成映射失败: / 加载密钥配置失败:
        let e = CoreError::internal(format!("导出失败: {}", "boom"));
        assert_eq!(e.message, "导出失败: boom");
        let e = CoreError::internal(format!("生成映射失败: {}", "disk full"));
        assert_eq!(e.message, "生成映射失败: disk full");
        let e = CoreError::internal(format!("加载密钥配置失败: {}", "bad json"));
        assert_eq!(e.message, "加载密钥配置失败: bad json");
    }
}
