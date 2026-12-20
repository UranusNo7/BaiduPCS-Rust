//! 分享管理域 Core 用例集成测试（单测试串行，避免进程工作目录切换互相干扰）。
//!
//! 不 mock 百度网络接口：覆盖无需登录即可判定的参数校验顺序/文案、未登录响应、
//! 响应信封/业务码/DTO 线缆形状，以及 Core 关闭后的拒绝语义。
//! 旧 HTTP 契约：所有分享接口的预期内结果都是 HTTP 200 + `ApiResponse<T>`
//! （`ShareApiResponse<T>` 与之字段完全一致），验证失败/未登录也一样。

use baidu_netdisk_rust::core::share::{
    CancelShareRequest, CreateShareRequest, ModifyShareExpireRequest, ShareApiResponse,
    ShareDetailData, ShareExpireItemResult, ShareListData, ShareListQuery, ShareRecordData,
    ShareResult,
};
use baidu_netdisk_rust::core::{Core, CoreInitOptions};
use serde_json::json;

fn create_req(paths: Vec<&str>, period: i32, pwd: Option<&str>) -> CreateShareRequest {
    CreateShareRequest {
        paths: paths.into_iter().map(str::to_string).collect(),
        period,
        pwd: pwd.map(str::to_string),
    }
}

fn assert_error_shape<T: serde::Serialize>(resp: &ShareApiResponse<T>, code: i32, message: &str) {
    assert_eq!(resp.code, code, "message={}", resp.message);
    assert_eq!(resp.message, message);
    assert!(resp.data.is_none());
    let value = serde_json::to_value(resp).expect("响应可序列化");
    assert_eq!(value, json!({"code": code, "message": message}));
    assert!(
        value.get("data").is_none(),
        "失败响应必须省略 data 字段: {value}"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn share_core_use_cases_keep_legacy_validation_auth_and_dto_contract() {
    let original_cwd = std::env::current_dir().expect("读取原始工作目录");
    let temp_root = tempfile::tempdir().expect("创建临时目录");
    let home = temp_root.path().join("pcs-home");

    let core = Core::start(CoreInitOptions {
        home_dir: Some(home.to_string_lossy().to_string()),
    })
    .await
    .expect("Core 应在空数据目录上成功启动");

    // ------------------------------------------------------------------
    // create_share：校验顺序 路径非空 → 有效期 → 提取码 → 活跃账号（全部在响应体内）
    // ------------------------------------------------------------------
    let resp = core
        .create_share(create_req(vec![], 99, Some("bad")))
        .await
        .expect("校验失败仍是 Ok(ShareApiResponse)");
    assert_error_shape(&resp, 400, "文件路径列表不能为空");

    let resp = core
        .create_share(create_req(vec!["/a.txt"], 2, Some("bad")))
        .await
        .unwrap();
    assert_error_shape(
        &resp,
        400,
        "无效的有效期参数: 2，有效值为 0(永久), 1(1天), 7(7天), 30(30天)",
    );

    let resp = core
        .create_share(create_req(vec!["/a.txt"], 1, Some("bad")))
        .await
        .unwrap();
    assert_error_shape(&resp, 400, "提取码必须为4位字符，当前长度: 3");

    let resp = core
        .create_share(create_req(vec!["/a.txt"], 1, Some("ab_c")))
        .await
        .unwrap();
    assert_error_shape(&resp, 400, "提取码只能包含字母和数字");

    // 空提取码等同未提供 → 自动生成，随后在空账号状态命中 401
    let resp = core
        .create_share(create_req(vec!["/a.txt"], 0, Some("")))
        .await
        .unwrap();
    assert_error_shape(&resp, 401, "未登录或客户端未初始化");

    let resp = core
        .create_share(create_req(vec!["/a.txt", "/b"], 30, Some("ab12")))
        .await
        .unwrap();
    assert_error_shape(&resp, 401, "未登录或客户端未初始化");

    let resp = core
        .create_share(create_req(vec!["/a.txt"], 7, None))
        .await
        .unwrap();
    assert_error_shape(&resp, 401, "未登录或客户端未初始化");

    // ------------------------------------------------------------------
    // cancel_share：空列表 400 → 校验通过后未登录 401（单个/批量同语义）
    // ------------------------------------------------------------------
    let resp = core
        .cancel_share(CancelShareRequest { share_ids: vec![] })
        .await
        .unwrap();
    assert_error_shape(&resp, 400, "分享ID列表不能为空");

    for ids in [vec![41865092248u64], vec![1u64, 2, 3]] {
        let resp = core
            .cancel_share(CancelShareRequest { share_ids: ids })
            .await
            .unwrap();
        assert_error_shape(&resp, 401, "未登录或客户端未初始化");
    }

    // ------------------------------------------------------------------
    // modify_share_expire：days 校验先于 ID 列表；上限 100；去重后计数
    // ------------------------------------------------------------------
    let resp = core
        .modify_share_expire(ModifyShareExpireRequest {
            share_ids: vec![],
            days: 0,
        })
        .await
        .unwrap();
    assert_eq!(resp.code, 400);
    assert!(resp.message.contains("仅支持"), "{}", resp.message);
    assert!(resp.data.is_none());

    let resp = core
        .modify_share_expire(ModifyShareExpireRequest {
            share_ids: vec![],
            days: 7,
        })
        .await
        .unwrap();
    assert_error_shape(&resp, 400, "分享ID列表不能为空");

    let too_many: Vec<u64> = (0..=100u64).collect();
    let resp = core
        .modify_share_expire(ModifyShareExpireRequest {
            share_ids: too_many,
            days: 7,
        })
        .await
        .unwrap();
    assert_error_shape(&resp, 400, "一次最多修改 100 个分享的有效期");

    // 超过 100 条但去重后不超限 → 通过校验，进入未登录分支
    let mut with_dups: Vec<u64> = (0..100u64).collect();
    with_dups.extend([0u64, 1, 2, 3]);
    let resp = core
        .modify_share_expire(ModifyShareExpireRequest {
            share_ids: with_dups.clone(),
            days: -1,
        })
        .await
        .unwrap();
    assert_error_shape(&resp, 401, "未登录或客户端未初始化");

    // 单条与批量合法请求 → 未登录
    for ids in [vec![41865092248u64], vec![1u64, 2, 3]] {
        let resp = core
            .modify_share_expire(ModifyShareExpireRequest {
                share_ids: ids,
                days: 3,
            })
            .await
            .unwrap();
        assert_error_shape(&resp, 401, "未登录或客户端未初始化");
    }

    // ------------------------------------------------------------------
    // get_share_list / get_share_detail：空账号状态 401；查询参数默认 page=1
    // ------------------------------------------------------------------
    let query: ShareListQuery = serde_json::from_str("{}").unwrap();
    assert_eq!(query.page, 1);
    for page in [1u32, 5] {
        let resp = core.get_share_list(ShareListQuery { page }).await.unwrap();
        assert_error_shape(&resp, 401, "未登录或客户端未初始化");
    }

    let resp = core.get_share_detail(41865092248).await.unwrap();
    assert_error_shape(&resp, 401, "未登录或客户端未初始化");

    // ------------------------------------------------------------------
    // DTO 线缆形状（成功响应 message 固定 "Success"；可选字段省略规则）
    // ------------------------------------------------------------------
    let created = ShareApiResponse::success(ShareResult {
        link: "https://pan.baidu.com/s/1abc".to_string(),
        pwd: "ab12".to_string(),
        shareid: 42,
    });
    assert_eq!(
        serde_json::to_value(&created).unwrap(),
        json!({
            "code": 0,
            "message": "Success",
            "data": {"link": "https://pan.baidu.com/s/1abc", "pwd": "ab12", "shareid": 42}
        })
    );
    let back: ShareApiResponse<ShareResult> =
        serde_json::from_value(serde_json::to_value(&created).unwrap()).unwrap();
    assert_eq!(back, created);

    let detail = ShareDetailData {
        pwd: String::new(),
        shorturl: "1abc".to_string(),
    };
    assert_eq!(
        serde_json::to_value(&detail).unwrap(),
        json!({"pwd": "", "shorturl": "1abc"})
    );

    let list = ShareListData {
        list: vec![ShareRecordData {
            share_id: 7,
            fs_ids: vec![11, 22],
            shortlink: "1abc".to_string(),
            status: 0,
            public: 1,
            typical_category: 2,
            typical_path: "/a.txt".to_string(),
            expired_type: -1,
            expired_time: 0,
            view_count: 8,
            download_count: None,
            transfer_count: Some(3),
        }],
        total: 0,
        count: 1,
        has_more: false,
        nextpage: 0,
        page: 1,
    };
    let list_json = serde_json::to_value(&list).unwrap();
    assert_eq!(list_json["list"][0]["shareId"], 7);
    assert_eq!(list_json["list"][0]["expiredType"], -1);
    assert_eq!(list_json["list"][0]["viewCount"], 8);
    assert!(
        list_json["list"][0].get("downloadCount").is_none(),
        "download_count=None 必须省略"
    );
    assert_eq!(list_json["list"][0]["transferCount"], 3);
    assert_eq!(list_json["has_more"], false);
    let list_back: ShareListData = serde_json::from_value(list_json).unwrap();
    assert_eq!(list_back, list);

    let item = ShareExpireItemResult {
        share_id: 9,
        success: false,
        expired_type: None,
        expired_time: None,
        expire_date: None,
        error: Some("请求失败：timeout".to_string()),
    };
    let item_json = serde_json::to_value(&item).unwrap();
    assert_eq!(
        item_json,
        json!({"shareId": 9, "success": false, "error": "请求失败：timeout"})
    );

    // 旧公开校验辅助函数仍可从 Core 直接调用
    assert_eq!(baidu_netdisk_rust::core::share::validate_period(0), Ok(()));
    assert_eq!(
        baidu_netdisk_rust::core::share::validate_pwd("a1B2"),
        Ok(())
    );
    let random = baidu_netdisk_rust::core::share::generate_random_pwd();
    assert_eq!(
        baidu_netdisk_rust::core::share::validate_pwd(&random),
        Ok(())
    );

    // ------------------------------------------------------------------
    // 关闭后 Core 方法统一拒绝（ensure_running 守卫）→ Err(Internal)
    // ------------------------------------------------------------------
    core.shutdown().await.expect("关闭 Core");

    let closed = [
        core.create_share(create_req(vec!["/a.txt"], 7, Some("ab12")))
            .await
            .unwrap_err(),
        core.cancel_share(CancelShareRequest { share_ids: vec![1] })
            .await
            .unwrap_err(),
        core.modify_share_expire(ModifyShareExpireRequest {
            share_ids: vec![1],
            days: 7,
        })
        .await
        .unwrap_err(),
        core.get_share_list(ShareListQuery { page: 1 })
            .await
            .unwrap_err(),
        core.get_share_detail(1).await.unwrap_err(),
    ];
    for err in closed {
        assert_eq!(err.code, baidu_netdisk_rust::core::CoreErrorCode::Internal);
        assert_eq!(err.message, "Core 已关闭");
    }

    // 恢复工作目录后再清理临时目录（Windows 不允许删除仍在使用的当前目录）
    std::env::set_current_dir(&original_cwd).expect("恢复原始工作目录");
    drop(temp_root);
}
