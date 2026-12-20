//! 分享管理域 Core 用例（阶段 1 · 切片 9）。
//!
//! 由 `server/handlers/share.rs` 的业务编排迁入；handler 只保留 Axum 提取与旧响应映射。
//! 约定：
//! - DTO 可 Serialize/Deserialize，字段名与现有 HTTP 线缆兼容；
//! - 统一返回 `CoreResult<T>`；
//! - 在本文件内用 `impl Core { ... }` 暴露用例方法（内部通过 `self.state()` 访问引擎）。
//!
//! 迁移清单（与 handlers/share.rs 对应）：create_share / cancel_share /
//! modify_share_expire / get_share_list / get_share_detail 及其纯校验/随机密码辅助逻辑。
//!
//! 响应/错误模型说明（保持旧 HTTP 契约）：
//! - 旧分享接口的**所有**响应都是 HTTP 200 的 `ApiResponse<T>`（`{code, message, data?}`），
//!   业务失败（参数校验 400、未登录 401、百度业务 `errno` 原样透传、请求失败 500）同样
//!   是 HTTP 200 响应体里的 `code/message`，不是传输层错误；
//! - 因此 5 个用例统一返回 `CoreResult<ShareApiResponse<T>>`：
//!   - 预期内的业务结果（成功 / 校验失败 / 未登录 / 百度 errno / 请求失败）全部作为
//!     `Ok(ShareApiResponse { code, message, data })` 返回，`code` 与 `message` 与原
//!     handler 逐字一致；
//!   - `Err(CoreError)` 只表示 Core 未运行（`EnsureRunning` 守卫）或不可预期的内部失败；
//!   - HTTP 适配器把 `ShareApiResponse<T>` 原样映射为旧的 `ApiResponse<T>`，并把意外的
//!     `CoreError` 兜底为 HTTP 200 + `ApiResponse::error(500, message)`；
//! - 多账号语义保持旧实现：所有分享接口只走当前活跃账号（`state.active_client()`），
//!   不接收显式 uid；仅创建分享在百度 `errno=-6` 时触发一次活跃账号预热重试。

use crate::core::{Core, CoreResult};
use crate::netdisk::share_expire::{validate_expire_days, MAX_BATCH_SHARE_EXPIRE};
use crate::netdisk::{ShareListResponse, ShareMexpireResponse};
use crate::server::AppState;
use serde::{Deserialize, Serialize};
use tracing::{error, info, warn};

/// 未登录 / 无可用客户端时旧 HTTP 响应的统一业务文案（code=401）。
pub const NOT_LOGGED_IN_MESSAGE: &str = "未登录或客户端未初始化";

// =====================================================
// 请求/响应数据结构
// =====================================================

/// 创建分享请求
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CreateShareRequest {
    /// 文件路径列表
    pub paths: Vec<String>,
    /// 有效期（0=永久, 1=1天, 7=7天, 30=30天）
    pub period: i32,
    /// 提取码（4位字符，可选，不提供则自动生成）
    #[serde(default)]
    pub pwd: Option<String>,
}

/// 取消分享请求
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CancelShareRequest {
    /// 分享ID列表
    pub share_ids: Vec<u64>,
}

/// 修改分享有效期请求
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ModifyShareExpireRequest {
    /// 分享ID列表（单条修改时只传一个）
    pub share_ids: Vec<u64>,
    /// 有效期：1 / 3 / 7 / 30 天，-1 = 永久有效（与网页端选项一致）
    pub days: i32,
}

/// 分享列表查询参数
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ShareListQuery {
    /// 页码（从1开始，默认1）
    #[serde(default = "default_page")]
    pub page: u32,
}

fn default_page() -> u32 {
    1
}

/// 分享创建结果
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ShareResult {
    /// 分享链接
    pub link: String,
    /// 提取码
    pub pwd: String,
    /// 分享ID
    pub shareid: u64,
}

/// 取消分享结果
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CancelShareResult {
    /// 是否成功
    pub success: bool,
}

/// 单条分享修改有效期的结果
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ShareExpireItemResult {
    #[serde(rename = "shareId")]
    pub share_id: u64,
    pub success: bool,
    /// 新的过期状态（与分享列表 `expiredType` 同义；失败时省略）
    #[serde(rename = "expiredType", skip_serializing_if = "Option::is_none")]
    pub expired_type: Option<i32>,
    /// 新的过期时间点（Unix 秒，永久为 0；失败时省略）
    #[serde(rename = "expiredTime", skip_serializing_if = "Option::is_none")]
    pub expired_time: Option<i64>,
    /// 百度返回的过期时间文本（如 `2026-11-05 15:29:11`，北京时间；可能为空）
    #[serde(rename = "expireDate", skip_serializing_if = "Option::is_none")]
    pub expire_date: Option<String>,
    /// 失败原因
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

/// 修改分享有效期结果
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ModifyShareExpireResult {
    pub results: Vec<ShareExpireItemResult>,
    #[serde(rename = "successCount")]
    pub success_count: usize,
    #[serde(rename = "failedCount")]
    pub failed_count: usize,
}

/// 分享列表数据
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ShareListData {
    /// 分享记录列表
    pub list: Vec<ShareRecordData>,
    /// 总数（百度 `/share/record` 实际不返回，通常为 0；前端不要依赖）
    pub total: u32,
    /// 本页条数（百度 `count`，缺失时为 list 长度）
    pub count: usize,
    /// 是否还有下一页（百度 `nextpage` > 0）
    pub has_more: bool,
    /// 百度返回的下一页页码（0 = 没有下一页）
    pub nextpage: i64,
    /// 当前页码
    pub page: u32,
}

/// 分享记录数据（用于API响应）
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ShareRecordData {
    /// 分享ID
    #[serde(rename = "shareId")]
    pub share_id: u64,
    /// 文件ID列表
    #[serde(rename = "fsIds")]
    pub fs_ids: Vec<i64>,
    /// 短链接
    pub shortlink: String,
    /// 状态（0=正常, 其他=异常）
    pub status: i32,
    /// 是否公开（0=私密, 1=公开）
    pub public: i32,
    /// 文件类型
    #[serde(rename = "typicalCategory")]
    pub typical_category: i32,
    /// 文件路径
    #[serde(rename = "typicalPath")]
    pub typical_path: String,
    /// 过期状态（-1=已过期, 0=有期限且未过期, 1=永久有效）
    #[serde(rename = "expiredType")]
    pub expired_type: i32,
    /// 过期时间点（Unix 秒级时间戳，0=永久或已过期）
    #[serde(rename = "expiredTime")]
    pub expired_time: i64,
    /// 浏览次数
    #[serde(rename = "viewCount")]
    pub view_count: i32,
    /// 下载次数（百度未返回时省略该字段）
    #[serde(rename = "downloadCount", skip_serializing_if = "Option::is_none")]
    pub download_count: Option<i64>,
    /// 保存（转存）次数（百度未返回时省略该字段）
    #[serde(rename = "transferCount", skip_serializing_if = "Option::is_none")]
    pub transfer_count: Option<i64>,
}

/// 分享详情数据
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ShareDetailData {
    /// 提取码
    pub pwd: String,
    /// 短链接
    pub shorturl: String,
}

/// 分享接口统一响应体（与旧 HTTP `ApiResponse<T>` 字段名/省略规则完全一致）。
///
/// - 成功：`code = 0`，`message = "Success"`，`data = Some(..)`；
/// - 失败：`message` 为旧接口文案（已含“创建分享失败: …”等前缀），`data = None` 时省略字段
///   （`code` 为旧业务码：400 / 401 / 500 / 百度 `errno`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ShareApiResponse<T> {
    /// 状态码（0=成功；失败时为旧业务码或百度 errno）
    pub code: i32,
    /// 提示消息
    pub message: String,
    /// 数据（失败时省略）
    #[serde(skip_serializing_if = "Option::is_none")]
    pub data: Option<T>,
}

impl<T> ShareApiResponse<T> {
    /// 成功响应（旧 `ApiResponse::success` 文案为 `"Success"`）。
    pub fn success(data: T) -> Self {
        Self {
            code: 0,
            message: "Success".to_string(),
            data: Some(data),
        }
    }

    /// 业务失败响应（HTTP 200 + `{code, message}`）。
    pub fn error(code: i32, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
            data: None,
        }
    }

    /// 是否为成功响应。
    pub fn is_success(&self) -> bool {
        self.code == 0
    }
}

/// 百度分享列表响应 → 旧线缆响应 DTO（`expiredTime` 统一转成过期时间点）。
fn share_list_data(response: ShareListResponse, page: u32, now: i64) -> ShareListData {
    let count = response.page_count();
    let has_more = response.has_more();
    let nextpage = response.nextpage.unwrap_or(0);
    let list: Vec<ShareRecordData> = response
        .list
        .into_iter()
        .map(|record| ShareRecordData {
            expired_time: record.expire_at(now),
            share_id: record.share_id,
            fs_ids: record.fs_ids,
            shortlink: record.shortlink,
            status: record.status,
            public: record.public,
            typical_category: record.typical_category,
            typical_path: record.typical_path,
            expired_type: record.expired_type,
            view_count: record.view_count,
            download_count: record.download_count,
            transfer_count: record.transfer_count,
        })
        .collect();
    ShareListData {
        list,
        total: response.total,
        count,
        has_more,
        nextpage,
        page,
    }
}

// =====================================================
// 验证函数（旧公开 API 保持不变）
// =====================================================

/// 有效的有效期参数值
pub const VALID_PERIODS: [i32; 4] = [0, 1, 7, 30];

/// 验证有效期参数
///
/// # 参数
/// * `period` - 有效期参数（0=永久, 1=1天, 7=7天, 30=30天）
///
/// # 返回
/// * `Ok(())` - 参数有效
/// * `Err(String)` - 参数无效，包含错误信息
pub fn validate_period(period: i32) -> Result<(), String> {
    if VALID_PERIODS.contains(&period) {
        Ok(())
    } else {
        Err(format!(
            "无效的有效期参数: {}，有效值为 0(永久), 1(1天), 7(7天), 30(30天)",
            period
        ))
    }
}

/// 验证提取码格式
///
/// # 参数
/// * `pwd` - 提取码字符串
///
/// # 返回
/// * `Ok(())` - 提取码格式正确（4位字母数字）
/// * `Err(String)` - 提取码格式错误，包含错误信息
pub fn validate_pwd(pwd: &str) -> Result<(), String> {
    if pwd.len() != 4 {
        return Err(format!("提取码必须为4位字符，当前长度: {}", pwd.len()));
    }
    // 检查是否为字母数字
    if !pwd.chars().all(|c| c.is_ascii_alphanumeric()) {
        return Err("提取码只能包含字母和数字".to_string());
    }
    Ok(())
}

/// 生成随机提取码（4位字母数字）
///
/// # 返回
/// 4位随机字母数字组成的提取码
pub fn generate_random_pwd() -> String {
    use rand::Rng;
    const CHARSET: &[u8] = b"abcdefghijklmnopqrstuvwxyz0123456789";
    let mut rng = rand::thread_rng();
    (0..4)
        .map(|_| {
            let idx = rng.gen_range(0..CHARSET.len());
            CHARSET[idx] as char
        })
        .collect()
}

/// 校验修改有效期请求，返回去重后的分享ID（保持顺序）
fn validate_modify_expire_request(
    request: &ModifyShareExpireRequest,
) -> std::result::Result<Vec<u64>, String> {
    validate_expire_days(request.days).map_err(|e| e.to_string())?;
    let mut seen = std::collections::HashSet::new();
    let ids: Vec<u64> = request
        .share_ids
        .iter()
        .copied()
        .filter(|id| seen.insert(*id))
        .collect();
    if ids.is_empty() {
        return Err("分享ID列表不能为空".to_string());
    }
    if ids.len() > MAX_BATCH_SHARE_EXPIRE {
        return Err(format!(
            "一次最多修改 {} 个分享的有效期",
            MAX_BATCH_SHARE_EXPIRE
        ));
    }
    Ok(ids)
}

/// 把单条 `share/mexpire` 调用结果转换成旧接口结果 DTO
fn share_expire_item_result(
    share_id: u64,
    days: i32,
    now: i64,
    outcome: anyhow::Result<ShareMexpireResponse>,
) -> ShareExpireItemResult {
    match outcome {
        Ok(resp) if resp.is_success() => {
            let (expired_type, expired_time) = resp.applied_expiry(days, now);
            ShareExpireItemResult {
                share_id,
                success: true,
                expired_type: Some(expired_type),
                expired_time: Some(expired_time),
                expire_date: Some(resp.expire_date).filter(|d| !d.is_empty()),
                error: None,
            }
        }
        Ok(resp) => ShareExpireItemResult {
            share_id,
            success: false,
            expired_type: None,
            expired_time: None,
            expire_date: None,
            error: Some(resp.error_reason()),
        },
        Err(e) => ShareExpireItemResult {
            share_id,
            success: false,
            expired_type: None,
            expired_time: None,
            expire_date: None,
            error: Some(format!("请求失败：{:#}", e)),
        },
    }
}

// =====================================================
// 用例
// =====================================================

/// 创建分享
///
/// POST /api/v1/shares
///
/// 校验顺序保持旧实现：路径列表非空 → 有效期合法 → 提取码格式（空/缺省自动生成）→
/// 活跃账号可用；全部通过后调用百度 `share/pset`。百度业务失败 `errno=-6` 时触发一次
/// 活跃账号预热并重试；重试响应/请求的失败文案带“（已重试）”后缀。成功时返回传入/生成的
/// 提取码（不信任百度响应里的 `pwd`）。
pub async fn create_share(
    state: &AppState,
    request: CreateShareRequest,
) -> CoreResult<ShareApiResponse<ShareResult>> {
    info!(
        "API: 创建分享 paths={:?}, period={}, pwd={:?}",
        request.paths, request.period, request.pwd
    );

    // 验证 paths 非空
    if request.paths.is_empty() {
        return Ok(ShareApiResponse::error(400, "文件路径列表不能为空"));
    }

    // 验证有效期
    if let Err(e) = validate_period(request.period) {
        return Ok(ShareApiResponse::error(400, e));
    }

    // 处理提取码
    let pwd = match &request.pwd {
        Some(p) if !p.is_empty() => {
            // 验证提取码格式
            if let Err(e) = validate_pwd(p) {
                return Ok(ShareApiResponse::error(400, e));
            }
            p.clone()
        }
        _ => {
            // 自动生成提取码
            let generated = generate_random_pwd();
            info!("自动生成提取码: {}", generated);
            generated
        }
    };

    // 多账号路由：按 active_uid 取客户端（旧语义仅活跃账号）
    let client = match state.active_client().await {
        Some(c) => c,
        None => {
            return Ok(ShareApiResponse::error(401, NOT_LOGGED_IN_MESSAGE));
        }
    };

    // 调用分享API
    match client.share_set(&request.paths, request.period, &pwd).await {
        Ok(response) => {
            if response.is_success() {
                // 使用我们传入的 pwd，而不是 response.pwd（百度API可能不返回）
                let result = ShareResult {
                    link: response.link,
                    pwd: pwd.clone(),
                    shareid: response.shareid,
                };
                info!(
                    "分享创建成功: shareid={}, pwd={}",
                    result.shareid, result.pwd
                );
                Ok(ShareApiResponse::success(result))
            } else {
                // 检查是否需要预热重试 (errno=-6)
                if response.errno == -6 {
                    warn!("分享创建遇到 errno=-6，触发预热重试...");

                    // 触发预热
                    match state.trigger_warmup().await {
                        Ok(true) => {
                            info!("预热成功，重试创建分享...");
                            // 重新获取活跃账号客户端（cookies 已刷新）
                            if let Some(c) = state.active_client().await {
                                match c.share_set(&request.paths, request.period, &pwd).await {
                                    Ok(retry_response) => {
                                        if retry_response.is_success() {
                                            let result = ShareResult {
                                                link: retry_response.link,
                                                pwd: pwd.clone(),
                                                shareid: retry_response.shareid,
                                            };
                                            info!(
                                                "预热重试成功，分享创建: shareid={}, pwd={}",
                                                result.shareid, result.pwd
                                            );
                                            return Ok(ShareApiResponse::success(result));
                                        } else {
                                            error!(
                                                "预热重试后仍失败: errno={}, errmsg={}, show_msg={}",
                                                retry_response.errno,
                                                retry_response.errmsg,
                                                retry_response.show_msg
                                            );
                                            return Ok(ShareApiResponse::error(
                                                retry_response.errno,
                                                format!(
                                                    "创建分享失败（已重试）: {}",
                                                    retry_response.error_reason()
                                                ),
                                            ));
                                        }
                                    }
                                    Err(retry_err) => {
                                        error!("预热重试后请求失败: {}", retry_err);
                                        return Ok(ShareApiResponse::error(
                                            500,
                                            format!("创建分享失败（已重试）: {}", retry_err),
                                        ));
                                    }
                                }
                            }
                        }
                        Ok(false) => {
                            warn!("预热跳过（用户未登录）");
                        }
                        Err(warmup_err) => {
                            error!("预热失败: {}", warmup_err);
                        }
                    }
                }

                error!(
                    "创建分享失败: errno={}, errmsg={}, show_msg={}",
                    response.errno, response.errmsg, response.show_msg
                );
                Ok(ShareApiResponse::error(
                    response.errno,
                    format!("创建分享失败: {}", response.error_reason()),
                ))
            }
        }
        Err(e) => {
            error!("创建分享请求失败: {}", e);
            Ok(ShareApiResponse::error(500, format!("创建分享失败: {}", e)))
        }
    }
}

/// 取消分享
///
/// DELETE/POST /api/v1/shares/cancel
///
/// 支持单条与批量（原样透传 `share_ids`）；仅活跃账号；业务失败时 `code` 为百度 `errno`，
/// 文案使用 `取消分享失败: {errmsg}`（不做 -6 预热重试，保持旧行为）。
pub async fn cancel_share(
    state: &AppState,
    request: CancelShareRequest,
) -> CoreResult<ShareApiResponse<CancelShareResult>> {
    info!("API: 取消分享 share_ids={:?}", request.share_ids);

    // 验证 share_ids 非空
    if request.share_ids.is_empty() {
        return Ok(ShareApiResponse::error(400, "分享ID列表不能为空"));
    }

    // 多账号路由：按 active_uid 取客户端
    let client = match state.active_client().await {
        Some(c) => c,
        None => {
            return Ok(ShareApiResponse::error(401, NOT_LOGGED_IN_MESSAGE));
        }
    };

    // 调用取消分享API
    match client.share_cancel(&request.share_ids).await {
        Ok(response) => {
            if response.is_success() {
                info!("取消分享成功: {:?}", request.share_ids);
                Ok(ShareApiResponse::success(CancelShareResult {
                    success: true,
                }))
            } else {
                error!(
                    "取消分享失败: errno={}, errmsg={}",
                    response.errno, response.errmsg
                );
                Ok(ShareApiResponse::error(
                    response.errno,
                    format!("取消分享失败: {}", response.errmsg),
                ))
            }
        }
        Err(e) => {
            error!("取消分享请求失败: {}", e);
            Ok(ShareApiResponse::error(500, format!("取消分享失败: {}", e)))
        }
    }
}

/// 修改分享有效期（单条或批量）
///
/// POST /api/v1/shares/expire  `{ "share_ids": [..], "days": 1|3|7|30|-1 }`
///
/// 先校验 days（仅 1/3/7/30/-1）与去重后的 ID 列表（非空、≤100）→ 活跃账号 →
/// 逐条调用百度 `share/mexpire`；返回每条的结果（部分失败不影响其它条，整体仍 HTTP 200
/// `code=0`）。单条失败时 `error` 为百度原因或 `请求失败：{:#}`。
pub async fn modify_share_expire(
    state: &AppState,
    request: ModifyShareExpireRequest,
) -> CoreResult<ShareApiResponse<ModifyShareExpireResult>> {
    info!(
        "API: 修改分享有效期 share_ids={:?}, days={}",
        request.share_ids, request.days
    );

    let ids = match validate_modify_expire_request(&request) {
        Ok(ids) => ids,
        Err(msg) => return Ok(ShareApiResponse::error(400, msg)),
    };

    // 多账号路由：按 active_uid 取客户端
    let client = match state.active_client().await {
        Some(c) => c,
        None => {
            return Ok(ShareApiResponse::error(401, NOT_LOGGED_IN_MESSAGE));
        }
    };

    let mut results = Vec::with_capacity(ids.len());
    for share_id in ids {
        let outcome = client.share_mexpire(share_id, request.days).await;
        let item = share_expire_item_result(
            share_id,
            request.days,
            chrono::Utc::now().timestamp(),
            outcome,
        );
        if let Some(err) = &item.error {
            warn!("修改分享有效期失败: share_id={}, {}", share_id, err);
        }
        results.push(item);
    }

    let success_count = results.iter().filter(|r| r.success).count();
    let failed_count = results.len() - success_count;
    info!(
        "修改分享有效期完成: 成功 {}, 失败 {}",
        success_count, failed_count
    );
    Ok(ShareApiResponse::success(ModifyShareExpireResult {
        results,
        success_count,
        failed_count,
    }))
}

/// 获取分享列表
///
/// GET /api/v1/shares?page=1
///
/// 仅活跃账号；成功时把百度记录的 `expiredTime`（剩余秒数）换算为过期时间点并保留
/// `expiredType` 等失效标注与可选计数（`dCnt`/`tCnt` 缺省时省略字段）。
pub async fn get_share_list(
    state: &AppState,
    query: ShareListQuery,
) -> CoreResult<ShareApiResponse<ShareListData>> {
    info!("API: 获取分享列表 page={}", query.page);

    // 多账号路由：按 active_uid 取客户端
    let client = match state.active_client().await {
        Some(c) => c,
        None => {
            return Ok(ShareApiResponse::error(401, NOT_LOGGED_IN_MESSAGE));
        }
    };

    // 调用分享列表API
    match client.share_list(query.page).await {
        Ok(response) => {
            if response.is_success() {
                // 百度返回的 expiredTime 是剩余秒数，这里统一转成过期时间点
                let data = share_list_data(response, query.page, chrono::Utc::now().timestamp());
                info!(
                    "获取分享列表成功: page={}, count={}, has_more={}",
                    data.page, data.count, data.has_more
                );
                Ok(ShareApiResponse::success(data))
            } else {
                error!(
                    "获取分享列表失败: errno={}, errmsg={}",
                    response.errno, response.errmsg
                );
                Ok(ShareApiResponse::error(
                    response.errno,
                    format!("获取分享列表失败: {}", response.errmsg),
                ))
            }
        }
        Err(e) => {
            error!("获取分享列表请求失败: {}", e);
            Ok(ShareApiResponse::error(
                500,
                format!("获取分享列表失败: {}", e),
            ))
        }
    }
}

/// 获取分享详情
///
/// GET /api/v1/shares/:id
///
/// 仅活跃账号；成功时 `pwd` 通过 `actual_pwd()` 把百度无密码哨兵 `"0"` 归一化为空串。
pub async fn get_share_detail(
    state: &AppState,
    share_id: u64,
) -> CoreResult<ShareApiResponse<ShareDetailData>> {
    info!("API: 获取分享详情 share_id={}", share_id);

    // 多账号路由：按 active_uid 取客户端
    let client = match state.active_client().await {
        Some(c) => c,
        None => {
            return Ok(ShareApiResponse::error(401, NOT_LOGGED_IN_MESSAGE));
        }
    };

    // 调用分享详情API
    match client.share_surl_info(share_id).await {
        Ok(response) => {
            if response.is_success() {
                let data = ShareDetailData {
                    // 使用 actual_pwd() 处理 "0" 转空字符串
                    pwd: response.actual_pwd().to_string(),
                    shorturl: response.shorturl,
                };

                info!(
                    "获取分享详情成功: share_id={}, has_pwd={}",
                    share_id,
                    !data.pwd.is_empty()
                );
                Ok(ShareApiResponse::success(data))
            } else {
                error!(
                    "获取分享详情失败: errno={}, errmsg={}",
                    response.errno, response.errmsg
                );
                Ok(ShareApiResponse::error(
                    response.errno,
                    format!("获取分享详情失败: {}", response.errmsg),
                ))
            }
        }
        Err(e) => {
            error!("获取分享详情请求失败: {}", e);
            Ok(ShareApiResponse::error(
                500,
                format!("获取分享详情失败: {}", e),
            ))
        }
    }
}

// =====================================================
// Core 门面（FFI / HTTP 统一入口；均带 `ensure_running` 守卫）
// =====================================================

impl Core {
    /// 创建分享用例（`POST /api/v1/shares`）。
    pub async fn create_share(
        &self,
        request: CreateShareRequest,
    ) -> CoreResult<ShareApiResponse<ShareResult>> {
        self.ensure_running()?;
        create_share(self.state(), request).await
    }

    /// 取消分享用例（`POST /api/v1/shares/cancel`）。
    pub async fn cancel_share(
        &self,
        request: CancelShareRequest,
    ) -> CoreResult<ShareApiResponse<CancelShareResult>> {
        self.ensure_running()?;
        cancel_share(self.state(), request).await
    }

    /// 修改分享有效期用例（`POST /api/v1/shares/expire`）。
    pub async fn modify_share_expire(
        &self,
        request: ModifyShareExpireRequest,
    ) -> CoreResult<ShareApiResponse<ModifyShareExpireResult>> {
        self.ensure_running()?;
        modify_share_expire(self.state(), request).await
    }

    /// 分享列表用例（`GET /api/v1/shares?page=1`）。
    pub async fn get_share_list(
        &self,
        query: ShareListQuery,
    ) -> CoreResult<ShareApiResponse<ShareListData>> {
        self.ensure_running()?;
        get_share_list(self.state(), query).await
    }

    /// 分享详情用例（`GET /api/v1/shares/:id`）。
    pub async fn get_share_detail(
        &self,
        share_id: u64,
    ) -> CoreResult<ShareApiResponse<ShareDetailData>> {
        self.ensure_running()?;
        get_share_detail(self.state(), share_id).await
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::netdisk::ShareMexpireResponse;

    fn req(ids: Vec<u64>, days: i32) -> ModifyShareExpireRequest {
        ModifyShareExpireRequest {
            share_ids: ids,
            days,
        }
    }

    // ------------------------------------------------------------------
    // 纯校验函数 / 随机密码（旧公开 API 行为逐字保留）
    // ------------------------------------------------------------------

    #[test]
    fn valid_periods_accept_expected_values_and_reject_others_with_legacy_message() {
        assert_eq!(VALID_PERIODS, [0, 1, 7, 30]);
        for p in [0, 1, 7, 30] {
            assert_eq!(validate_period(p), Ok(()));
        }
        for p in [-1, 2, 3, 14, 365] {
            assert_eq!(
                validate_period(p).unwrap_err(),
                format!(
                    "无效的有效期参数: {}，有效值为 0(永久), 1(1天), 7(7天), 30(30天)",
                    p
                )
            );
        }
    }

    #[test]
    fn validate_pwd_checks_byte_length_and_ascii_alnum() {
        for ok in ["abcd", "ABCD", "a1B2", "0000", "zz99"] {
            assert_eq!(validate_pwd(ok), Ok(()), "pwd={ok}");
        }
        assert_eq!(
            validate_pwd("").unwrap_err(),
            "提取码必须为4位字符，当前长度: 0"
        );
        assert_eq!(
            validate_pwd("abc").unwrap_err(),
            "提取码必须为4位字符，当前长度: 3"
        );
        assert_eq!(
            validate_pwd("abcde").unwrap_err(),
            "提取码必须为4位字符，当前长度: 5"
        );
        // 长度按字节数计算（与旧实现 `pwd.len()` 一致）：两个中文字符 = 6 字节
        assert_eq!(
            validate_pwd("提取").unwrap_err(),
            "提取码必须为4位字符，当前长度: 6"
        );
        assert_eq!(
            validate_pwd("ab_c").unwrap_err(),
            "提取码只能包含字母和数字"
        );
        assert_eq!(
            validate_pwd("ab c").unwrap_err(),
            "提取码只能包含字母和数字"
        );
        // 恰好 4 字节但含非 ASCII 字母数字：通过长度检查后命中字符集检查
        assert_eq!(validate_pwd("a中").unwrap_err(), "提取码只能包含字母和数字");
        // 超长（按字节）仍优先报长度错误，与旧实现一致
        assert_eq!(
            validate_pwd("ab中文").unwrap_err(),
            "提取码必须为4位字符，当前长度: 8"
        );
    }

    #[test]
    fn generate_random_pwd_is_four_lowercase_alnum_chars() {
        for _ in 0..200 {
            let pwd = generate_random_pwd();
            assert_eq!(pwd.len(), 4);
            assert!(
                pwd.chars()
                    .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit()),
                "unexpected pwd: {pwd}"
            );
            assert_eq!(validate_pwd(&pwd), Ok(()));
        }
    }

    // ------------------------------------------------------------------
    // 请求 DTO / 线缆兼容
    // ------------------------------------------------------------------

    #[test]
    fn request_dtos_deserialize_legacy_shapes_and_defaults() {
        let create: CreateShareRequest =
            serde_json::from_str(r#"{"paths":["/a.txt","/b"],"period":7}"#).unwrap();
        assert_eq!(create.paths, vec!["/a.txt".to_string(), "/b".to_string()]);
        assert_eq!(create.period, 7);
        assert_eq!(create.pwd, None);

        let create_with_pwd: CreateShareRequest =
            serde_json::from_str(r#"{"paths":["/a"],"period":0,"pwd":"ab12"}"#).unwrap();
        assert_eq!(create_with_pwd.pwd.as_deref(), Some("ab12"));

        let cancel: CancelShareRequest = serde_json::from_str(r#"{"share_ids":[1]}"#).unwrap();
        assert_eq!(cancel.share_ids, vec![1]);

        let cancel_many: CancelShareRequest =
            serde_json::from_str(r#"{"share_ids":[1,2,3]}"#).unwrap();
        assert_eq!(cancel_many.share_ids, vec![1, 2, 3]);

        // 旧查询参数缺省 page=1
        let q: ShareListQuery = serde_json::from_str("{}").unwrap();
        assert_eq!(q.page, 1);
        let q: ShareListQuery = serde_json::from_str(r#"{"page":3}"#).unwrap();
        assert_eq!(q.page, 3);

        // 请求 DTO 也可序列化往返（FFI 镜像）
        let round: CreateShareRequest =
            serde_json::from_value(serde_json::to_value(&create).unwrap()).unwrap();
        assert_eq!(round.paths, create.paths);
        assert_eq!(round.period, create.period);
        assert_eq!(round.pwd, None);
    }

    #[test]
    fn deserialize_request_body() {
        let r: ModifyShareExpireRequest =
            serde_json::from_str(r#"{"share_ids":[41865092248],"days":-1}"#).unwrap();
        assert_eq!(r.share_ids, vec![41865092248]);
        assert_eq!(r.days, -1);
    }

    // ------------------------------------------------------------------
    // 修改有效期校验 / 单条结果映射
    // ------------------------------------------------------------------

    #[test]
    fn validate_expire_request_days_and_ids() {
        for d in [1, 3, 7, 30, -1] {
            assert_eq!(
                validate_modify_expire_request(&req(vec![5], d)),
                Ok(vec![5])
            );
        }
        for d in [0, 2, 14, 365, -2] {
            assert!(validate_modify_expire_request(&req(vec![5], d))
                .unwrap_err()
                .contains("仅支持"));
        }
        assert_eq!(
            validate_modify_expire_request(&req(vec![], 7)).unwrap_err(),
            "分享ID列表不能为空"
        );
        // 去重且保持顺序
        assert_eq!(
            validate_modify_expire_request(&req(vec![3, 1, 3, 2, 1], 7)),
            Ok(vec![3, 1, 2])
        );
        let too_many: Vec<u64> = (0..=MAX_BATCH_SHARE_EXPIRE as u64).collect();
        assert!(validate_modify_expire_request(&req(too_many, 7))
            .unwrap_err()
            .contains("最多"));
        // 恰好上限（含重复项去重后不超限）允许
        let at_limit: Vec<u64> = (0..MAX_BATCH_SHARE_EXPIRE as u64).collect();
        assert_eq!(
            validate_modify_expire_request(&req(at_limit, 7))
                .unwrap()
                .len(),
            MAX_BATCH_SHARE_EXPIRE
        );
        let mut with_dup = (0..(MAX_BATCH_SHARE_EXPIRE as u64 - 1)).collect::<Vec<_>>();
        with_dup.push(0);
        assert_eq!(
            validate_modify_expire_request(&req(with_dup, 7))
                .unwrap()
                .len(),
            MAX_BATCH_SHARE_EXPIRE - 1
        );
    }

    #[test]
    fn validate_expire_request_reports_days_error_before_ids_error() {
        let err = validate_modify_expire_request(&req(vec![], 0)).unwrap_err();
        assert!(err.contains("仅支持"), "{err}");
        let err = validate_modify_expire_request(&req(vec![], 3)).unwrap_err();
        assert_eq!(err, "分享ID列表不能为空");
    }

    #[test]
    fn item_result_success_uses_server_time() {
        let resp: ShareMexpireResponse = serde_json::from_str(
            r#"{"ExpireDate":"2026-11-05 15:29:11","ExpireTime":1793863751,"ExpireType":0,"errno":0,"show_msg":""}"#,
        )
        .unwrap();
        let item = share_expire_item_result(1, 3, 1_793_604_566, Ok(resp));
        assert_eq!(
            item,
            ShareExpireItemResult {
                share_id: 1,
                success: true,
                expired_type: Some(0),
                expired_time: Some(1_793_863_751),
                expire_date: Some("2026-11-05 15:29:11".to_string()),
                error: None,
            }
        );
        let json = serde_json::to_value(&item).unwrap();
        assert_eq!(json["shareId"], 1);
        assert_eq!(json["expiredTime"], 1_793_863_751i64);
        assert_eq!(json["expiredType"], 0);
        assert_eq!(json["expireDate"], "2026-11-05 15:29:11");
        assert!(json.get("error").is_none());
    }

    #[test]
    fn item_result_success_without_expire_date_omits_field() {
        // 服务端未返回 ExpireTime 时按 now + 天数推算；空 ExpireDate 省略字段
        let item = share_expire_item_result(9, 7, 100, Ok(ShareMexpireResponse::default()));
        assert!(item.success);
        assert_eq!(item.expired_type, Some(0));
        assert_eq!(item.expired_time, Some(100 + 7 * 86_400));
        assert_eq!(item.expire_date, None);
        let json = serde_json::to_value(&item).unwrap();
        assert!(json.get("expireDate").is_none());
        assert!(json.get("error").is_none());
    }

    #[test]
    fn item_result_permanent() {
        let item = share_expire_item_result(2, -1, 100, Ok(ShareMexpireResponse::default()));
        assert!(item.success);
        assert_eq!(item.expired_type, Some(1));
        assert_eq!(item.expired_time, Some(0));
        assert_eq!(item.expire_date, None);
    }

    #[test]
    fn item_result_errors() {
        let resp: ShareMexpireResponse = serde_json::from_str(r#"{"errno":24}"#).unwrap();
        let item = share_expire_item_result(3, 7, 0, Ok(resp));
        assert!(!item.success);
        assert_eq!(item.expired_type, None);
        assert_eq!(
            item.error.as_deref(),
            Some("分享链接不存在（可能已被取消）（errno=24）")
        );

        let item = share_expire_item_result(4, 7, 0, Err(anyhow::anyhow!("timeout")));
        assert_eq!(item.error.as_deref(), Some("请求失败：timeout"));
        let json = serde_json::to_value(&item).unwrap();
        assert!(json.get("expiredType").is_none());
        assert!(json.get("expiredTime").is_none());
        assert!(json.get("expireDate").is_none());
        assert_eq!(json["error"], "请求失败：timeout");
        assert_eq!(json["success"], false);
        assert_eq!(json["shareId"], 4);
    }

    #[test]
    fn item_result_error_keeps_anyhow_cause_chain() {
        let err = anyhow::anyhow!("inner").context("outer");
        let item = share_expire_item_result(5, 7, 0, Err(err));
        assert_eq!(item.error.as_deref(), Some("请求失败：outer: inner"));
    }

    // ------------------------------------------------------------------
    // 分享列表 / 响应 DTO 线缆形状
    // ------------------------------------------------------------------

    #[test]
    fn share_list_data_uses_count_and_nextpage() {
        let resp: ShareListResponse =
            serde_json::from_str(include_str!("../netdisk/testdata/share_record_page1.json"))
                .unwrap();
        let data = share_list_data(resp, 1, 1_761_000_000);
        assert_eq!(
            (data.total, data.count, data.has_more, data.nextpage),
            (0, 4, false, 0)
        );
        assert_eq!(data.list[0].expired_time, 1_764_592_000);
        let v = serde_json::to_value(&data).unwrap();
        assert_eq!(v["count"], 4);
        assert_eq!(v["has_more"], false);
        assert_eq!(v["list"][3]["typicalPath"], "分享的文件已被删除");
        assert_eq!(v["list"][1]["downloadCount"], 0);
        assert_eq!(v["list"][0]["shareId"], data.list[0].share_id);
        assert_eq!(
            v["list"][0]["fsIds"],
            serde_json::json!(data.list[0].fs_ids)
        );

        let more: ShareListResponse =
            serde_json::from_str(r#"{"errno":0,"list":[],"count":50,"nextpage":2}"#).unwrap();
        let data = share_list_data(more, 1, 0);
        assert!(data.has_more);
        assert_eq!(data.nextpage, 2);
    }

    #[test]
    fn share_list_data_keeps_expired_marker_and_omits_missing_counts() {
        let resp: ShareListResponse = serde_json::from_str(
            r#"{"errno":0,"list":[{"shareId":7,"fsIds":[1,2],"shortlink":"1abc","status":0,"public":1,"typicalCategory":2,"typicalPath":"/x","expiredType":-1,"expiredTime":99,"lastExpireTime":12345,"vCnt":8}],"count":1}"#,
        )
        .unwrap();
        let data = share_list_data(resp, 2, 100);
        assert_eq!(data.list[0].expired_type, -1);
        // 已过期（-1）统一换算为 0
        assert_eq!(data.list[0].expired_time, 0);
        assert_eq!(data.list[0].download_count, None);
        assert_eq!(data.list[0].transfer_count, None);
        let v = serde_json::to_value(&data).unwrap();
        assert_eq!(v["page"], 2);
        assert_eq!(v["list"][0]["expiredType"], -1);
        assert_eq!(v["list"][0]["viewCount"], 8);
        assert!(v["list"][0].get("downloadCount").is_none());
        assert!(v["list"][0].get("transferCount").is_none());
        // 响应 DTO 可反序列化往返
        let back: ShareListData = serde_json::from_value(v).unwrap();
        assert_eq!(back, data);
    }

    #[test]
    fn share_response_dtos_keep_wire_shapes_and_roundtrip() {
        let created = ShareApiResponse::success(ShareResult {
            link: "https://pan.baidu.com/s/1abc".to_string(),
            pwd: "ab12".to_string(),
            shareid: 42,
        });
        assert_eq!(
            serde_json::to_value(&created).unwrap(),
            serde_json::json!({
                "code": 0,
                "message": "Success",
                "data": {"link": "https://pan.baidu.com/s/1abc", "pwd": "ab12", "shareid": 42}
            })
        );
        let back: ShareApiResponse<ShareResult> =
            serde_json::from_value(serde_json::to_value(&created).unwrap()).unwrap();
        assert_eq!(back, created);

        let cancelled = ShareApiResponse::success(CancelShareResult { success: true });
        assert_eq!(
            serde_json::to_value(&cancelled).unwrap(),
            serde_json::json!({"code": 0, "message": "Success", "data": {"success": true}})
        );

        let detail = ShareApiResponse::success(ShareDetailData {
            pwd: String::new(),
            shorturl: "1abc".to_string(),
        });
        assert_eq!(
            serde_json::to_value(&detail).unwrap(),
            serde_json::json!({"code": 0, "message": "Success", "data": {"pwd": "", "shorturl": "1abc"}})
        );

        let expire = ShareApiResponse::success(ModifyShareExpireResult {
            results: vec![ShareExpireItemResult {
                share_id: 5,
                success: true,
                expired_type: Some(0),
                expired_time: Some(123),
                expire_date: None,
                error: None,
            }],
            success_count: 1,
            failed_count: 0,
        });
        let v = serde_json::to_value(&expire).unwrap();
        assert_eq!(
            v,
            serde_json::json!({
                "code": 0,
                "message": "Success",
                "data": {
                    "results": [{"shareId":5,"success":true,"expiredType":0,"expiredTime":123}],
                    "successCount": 1,
                    "failedCount": 0
                }
            })
        );
        let back: ShareApiResponse<ModifyShareExpireResult> = serde_json::from_value(v).unwrap();
        assert_eq!(back, expire);
    }

    #[test]
    fn share_api_error_response_keeps_errno_and_omits_data() {
        let err: ShareApiResponse<ShareResult> =
            ShareApiResponse::error(110, "创建分享失败: 今日分享次数已达上限（errno=110）");
        assert!(!err.is_success());
        let v = serde_json::to_value(&err).unwrap();
        assert_eq!(
            v,
            serde_json::json!({
                "code": 110,
                "message": "创建分享失败: 今日分享次数已达上限（errno=110）"
            })
        );
        assert!(v.get("data").is_none(), "data=None 必须省略");
        let back: ShareApiResponse<ShareResult> = serde_json::from_value(v).unwrap();
        assert_eq!(back, err);

        // 校验 400 / 未登录 401 / 请求失败 500：都是响应体内的业务 code
        for (code, msg) in [
            (400, "文件路径列表不能为空"),
            (400, "分享ID列表不能为空"),
            (401, NOT_LOGGED_IN_MESSAGE),
            (500, "创建分享失败: timeout"),
        ] {
            let resp: ShareApiResponse<ShareResult> = ShareApiResponse::error(code, msg);
            let v = serde_json::to_value(&resp).unwrap();
            assert_eq!(v["code"], code);
            assert_eq!(v["message"], msg);
            assert!(v.get("data").is_none());
        }
    }
}
