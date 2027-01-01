# BaiduPCS Flutter 客户端 · 阶段 3 应用底座 + Windows 桌面集成

Windows + Android 双端客户端，体验优先；业务能力由 Rust Core 经
`flutter_rust_bridge`（FFI）提供。当前目录是阶段 3 应用底座 + **真实 FFI
数据与认证层**：设计系统、自适应导航外壳、Riverpod 状态层、仓库接口均已就绪；
生产启动时 Core 生命周期、登录认证、文件域、下载域、上传域与离线下载（CloudDl）
走真实 FFI，转存与分享/自动备份/分享同步仍是占位；真实模式下传输页订阅 Core
事件流，按 400ms 窗口合并高频事件后静默刷新下载/上传列表；下载列表来自 Core
混合接口（单文件 + 文件夹下载任务按 created_at 倒序混排，文件夹卡片支持暂停/
继续/重试/取消并保留已下载文件）；`/offline` 为真实
离线下载任务页面（列表/刷新/添加/取消/删除/清空，可选消费 `cloud_dl` 事件自动
刷新）。侧栏账号卡与设置页可打开「账号管理」弹层：本机保存的账号可切换、
添加（扫码/Cookie add 模式）或删除（含运行中任务冲突的强删确认）；账号切换/登录/
登出/活跃账号删除会重建文件、传输与离线下载仓库/控制器，彻底丢弃旧账号的
fs_id↔path 缓存与旧任务列表并回到文件根目录。Widget 测试和 Core 初始化失败
回退使用 in-memory fake Core（fake
账号默认已登录一个示例用户，既有测试与演示流程不变）。

**Windows 桌面集成已接入**：窗口尺寸/位置/最大化状态记忆、系统托盘（左键恢复 +
右键菜单「显示主窗口 / 退出应用」）、默认开启的关闭到托盘、单实例（第二次启动
激活已有窗口后退出，不创建第二个托盘）、开机自启（当前用户启动项）以及设置页
「桌面」分区（中英双语）；详见下文「Windows 桌面集成」。**二阶段桌面体验（最新）**
新增任务栏进度（下载/上传/转存聚合，确定/不确定/清理）、文件页拖拽本地上传
（文件/文件夹/混合，沿用当前目录与上传选项及扫描跟踪）以及可复现的 Inno Setup
安装包（已编译并完成静默安装/启动/卸载验证），详见「Windows 桌面体验二阶段」。
**最新（桌面系统通知）**：任务完成/失败的原生 Windows Toast 通知与设置开关（默认开、
持久化、双语）已接入并完成真实原生冒烟，详见文末「Windows 桌面系统通知（最新）」。
全局快捷键、自动更新与代码签名仍未做。

## 快速开始

环境：Flutter 3.44.6 / Dart 3.12.2；Windows 需 VS 2022 生成工具，Android 需
Android SDK。首次运行先拉依赖（`pub get` 由 Flutter 自动触发亦可）：

```powershell
cd app
flutter pub get
flutter run -d windows
flutter run -d <android-device-id>     # 需要已连接的设备或模拟器
```

质量门禁：

```powershell
flutter analyze
flutter test
flutter build windows --debug
```

真实 FFI 的集成冒烟（需要 Windows 桌面构建工具链，单独 launch，不参与
`flutter test` 单元/Widget 套件）：

```powershell
flutter test integration_test/core_smoke_test.dart -d windows    # Core 生命周期/事件流
flutter test integration_test/ffi_data_smoke_test.dart -d windows # 数据仓库：未登录错误、空混合下载/上传列表、离线列表未登录拒绝、任务缺失错误映射
flutter test integration_test/ffi_auth_smoke_test.dart -d windows # 认证边界：未登录→null、空白 Cookie 校验、空账号、幂等登出（不联网）
flutter test integration_test/ffi_events_smoke_test.dart -d windows # 真实事件桥：过滤心跳、取消订阅完成（不联网）
```

## 目录结构

```text
app/
├─ lib/
│  ├─ main.dart                    入口：加载界面偏好 → 启动 Core/FFI 状态仓库 → ProviderScope（真实模式含认证/数据 FFI 与事件源）
│  ├─ app/
│  │  ├─ app.dart                  MaterialApp.router + 认证门禁（加载/错误/LoginPage/AppShell）
│  │  ├─ router.dart               go_router + StatefulShellRoute.indexedStack（8 个分支）
│  │  └─ shell/                    AppShell、桌面侧边栏/图标栏、移动底部导航、导航清单
│  ├─ core/
│  │  ├─ theme/                    app_tokens.dart（间距/圆角/动效/断点/字号）
│  │  │                            app_palette.dart（ThemeExtension 语义色）、app_theme.dart
│  │  ├─ l10n/app_strings.dart     集中式 AppStrings（中/英，含桌面/托盘文案）
│  │  ├─ settings/                 AppPreferences、SettingsStore、PreferencesController
│  │  ├─ desktop/                 Windows 桌面集成：WindowState/放置解析/存储、DesktopPlatform 抽象、
│  │  │                           DesktopShellController、Windows 实现（窗口/托盘/自启/单实例）
│  │  └─ utils/app_formatters.dart 字节/速度/百分比/时间格式化
│  ├─ data/
│  │  ├─ models.dart               CoreStatus、FileEntry、TransferTask（含 isFolder/扫描/文件计数/失败原因/时间戳等可选元数据）、AuthUser、QrLoginSession/Status、CookieLoginResult、CloudDlTask、OfflineTaskStatus、OfflineOperationResult、CoreException 等
│  │  ├─ repositories.dart         CoreStatus / Files / Transfers / Auth / Offline 仓库接口
│  │  ├─ core_events.dart          CoreEvent/CoreEventsSource 模型、CoreEventsFeed（共享订阅/重连续传）、coreEventsFeedProvider
│  │  ├─ fake_core_events_source.dart FakeCoreEventsSource（测试用可控事件源）
│  │  ├─ remote_paths.dart         远端路径规范化/拼接、本地路径 basename（跨 Windows/POSIX 分隔符）
│  │  ├─ file_kind_inference.dart  扩展名 → FileKind 推断（真实条目复用）
│  │  ├─ fake_backend.dart         in-memory "假 Core"（节点树、任务、上传创建、演示场景；文件夹任务/操作支持，测试可注入 extraTasks，默认种子不变）
│  │  ├─ fake_repositories.dart    仓库接口的 fake 实现 + FakeCoreStatusRepository
│  │  ├─ fake_auth_repository.dart  FakeAuthRepository + 示例账号/装饰二维码，可控 QR 序列、延迟、切换/删除失败与强删脚本
│  │  ├─ fake_offline_repository.dart FakeOfflineRepository：演示离线任务（进行中/已完成/失败/已取消）、增删改查、脚本化错误与调用计数
│  │  ├─ providers.dart            authRepositoryProvider、demoDataEnabledProvider、fake 装配、演示场景、Core 状态控制器
│  │  └─ ffi/                      FFI adapter 层
│  │     ├─ ffi_errors.dart            BridgeError → CoreException、guardFfi
│  │     ├─ ffi_mappers.dart           DTO → 模型纯映射、路径规范/安全 BigInt 转换
│  │     ├─ ffi_core_events_source.dart FfiCoreEventsSource + mapCoreEventDto（订阅生成流、心跳过滤、seq 安全转换）
│  │     ├─ ffi_auth_repository.dart   FfiAuthRepository + FfiAuthApi（可注入生成函数集）
│  │     ├─ ffi_files_repository.dart  FfiFilesRepository + FfiFilesApi（可注入函数集）
│  │     ├─ ffi_transfers_repository.dart FfiTransfersRepository + FfiTransfersApi（混合下载列表/文件与文件夹控制分派/上传/创建/目录解析）
│  │     ├─ ffi_offline_repository.dart FfiOfflineRepository + FfiOfflineApi（CloudDl 列表/刷新/添加/取消/删除/清空）
│  │     └─ ffi_core_status_repository.dart FfiCoreStatusRepository（Core 生命周期）
│  ├─ features/
│  │  ├─ auth/                     login_page.dart（含添加账号模式）、auth_controller.dart、account_manager_sheet.dart、auth_gate_views.dart、widgets/user_avatar.dart
│  │  ├─ files/                    files_controller.dart、files_page.dart（含上传入口/来源选择）、upload_file_picker.dart、widgets/
│  │  ├─ transfers/                transfers_controller.dart（事件节流/静默刷新/操作协调）、transfers_page.dart、widgets/
│  │  ├─ offline/                  offline_controller.dart（CloudDl 列表/动作/事件节流）、offline_page.dart（/offline 真实页面）
│  │  ├─ settings/settings_page.dart
│  │  ├─ more/more_page.dart       移动端「更多」自动化枢纽
│  │  ├─ placeholders/             shares/backup/shareSync 的统一占位页 + More 枢纽文案/配色（offline 仅保留枢纽内容，路由已指向真实页面）
│  │  └─ not_found/not_found_page.dart
│  ├─ shared/widgets/              BrandMark、Core 状态横幅、空/错/骨架态、页头、SnackBar
│  └─ src/rust/                    FRB 生成代码（勿手改）
├─ test/                           Widget/单元测试 + helpers（test_app.dart、ffi_fixtures.dart）
├─ integration_test/               core_smoke_test.dart、ffi_data_smoke_test.dart、ffi_auth_smoke_test.dart、ffi_events_smoke_test.dart（真实 FFI 冒烟）
├─ lib/data/ffi/、rust/、rust_builder/、flutter_rust_bridge.yaml   FFI 桥（生成/维护）
├─ windows/、android/              平台宿主工程
└─ analysis_options.yaml           flutter_lints + strict-casts / strict-raw-types
```

## 设计决策

### 1. 设计系统与主题

- **品牌感**：克制的「靛蓝 + 青绿」——主色 `#1F5FE0`，辅色 `#0C9384`，
  中性色偏冷灰蓝；只在高亮、选中、状态处使用彩色，大量留白与细边框。
- **Token 集中管理**：[app_tokens.dart](lib/core/theme/app_tokens.dart) 定义
  `AppSpacing`（4 基准）、`AppRadii`、`AppMotion`（80–340 ms）、
  `AppBreakpoints`、`AppSizes`、`AppTypography`（全部 15 个 TextTheme 样式，
  数字用 tabular figures）。页面不写零散魔数。
- **完整 Material 3 light/dark ThemeData**：[app_theme.dart](lib/core/theme/app_theme.dart)
  用 `ColorScheme.fromSeed + copyWith` 显式定义两套配色，并主题化按钮、输入框、
  菜单、对话框、SnackBar、Tooltip、Checkbox、SegmentedButton、Progress、
  Scrollbar、NavigationBar、Badge、BottomSheet 等组件。
  [app_palette.dart](lib/core/theme/app_palette.dart) 以 `ThemeExtension` 提供
  canvas/sidebar/surfaceSubtle/状态色/骨架色等自定义表面 token。
- **桌面紧凑密度**：`app.dart` 在窗口宽度 ≥ 720 时通过 `VisualDensity.compact`
  收紧 Material 组件；移动端保持标准触控尺寸（任务按钮 44dp）。
- **外观偏好**：`AppPreferences(themeMode, locale)` 由 `PreferencesController`
  同步更新并异步写入 `FileSettingsStore`（应用支持目录下的
  `ui_preferences.json`）；读取失败时静默回退默认值，偏好不会阻塞启动。
- 字体不打包外部字体：Windows 走系统 Segoe UI/微软雅黑回退，Android 走
  Roboto/Noto CJK，避免为中文引入数 MB 资源。

### 2. 自适应导航与外壳

- [router.dart](lib/app/router.dart) 用 `StatefulShellRoute.indexedStack` 维护
  8 个独立分支，切换保留各分支页面状态：`/files`、`/transfers/downloads|uploads`、
  `/shares`、`/backup`、`/share-sync`、`/offline`、`/more`、`/settings`。
  `/transfers` 与非法 tab 会重定向；未知地址进入 NotFound。
- [app_shell.dart](lib/app/shell/app_shell.dart) 按窗口宽度切换三档：
  - `< 720`：单栏 + 底部 `NavigationBar`（文件 / 传输 / 更多 / 设置）；
    自动化域收进 `/more` 枢纽，点卡片进入各自路由（底栏仍保留并高亮「更多」）。
  - `720–1079`：76px 图标栏（Tooltip 提示），单内容栏。
  - `≥ 1080`：232px 展开侧边栏，含「工作区 / 自动化」分组与示例账号卡片。
- **任务可见**：运行中的下载/上传数量聚合为 `runningTransferCountProvider`，
  显示在侧边栏「传输」徽标与移动底栏 `Badge` 上；暂停后即时减少。
- **可扩展多栏**：页面用 `LayoutBuilder` 在内容宽度足够时才增加右侧栏——文件页
  ≥ 880 显示「文件详情 / 目录概览」，传输页 ≥ 860 显示「队列概览」；窄窗口
  自动收起，不挤占主列表。

### 3. 状态管理（Riverpod 3.5）

- `ProviderScope` 在入口注入仓库与偏好；页面只 `watch` 控制器状态，不直接触碰
  fake 后端。
- 文件：`FilesController extends Notifier<FilesState>` 显式建模
  `loading / ready / error`、当前位置、搜索词、选中集合；请求带单调
  `requestId`，过期响应被丢弃；仓库变更（切换演示场景）时 `ref.watch`
  自动重建并重载。
- 传输：`transferListProvider` 是 `AsyncNotifierProvider.autoDispose.family<…, TransferKind>`，
  下载/上传互不重建；暂停/继续/重试/移除先调用仓库，再用返回的 DTO 精准替换/
  移除列表项（下载列表为文件 + 文件夹混合；`TransferListController` 把任务
  `isFolder` 透传给仓库，文件夹控制返回乐观任务，随后由 `folder` 事件静默刷新
  权威进度/计数）。初始加载保持 loading/error；事件触发的后续刷新是静默的（不进入
  loading、失败保留旧列表），详见下文「传输实时事件与自动刷新」。
  `runningTransferCountProvider` 同样 autoDispose：外壳（侧栏/底栏角标）存活期间
  持续监听下载与上传两个列表并让事件订阅链保持活跃，工作区卸载后整条链自动回收。
  **关闭了 Riverpod 3 的自动重试**（`retry: … => null`），首次加载失败立即进入
  可重试错误态，避免后台静默循环与状态歧义。
- 离线下载：`offlineTasksProvider` 是
  `AsyncNotifierProvider.autoDispose<OfflineController, List<CloudDlTask>>`。
  `build()` 调 `repository.list()` 做初始加载（loading 骨架 / error 重试态）；
  手动/下拉刷新调 `repository.list(refresh: true)`，失败保留旧列表并由页面
  SnackBar 提示；增/删/改成功后静默 `reloadAfterChange()`；可选消费
  `coreEventsFeedProvider` 的 `cloud_dl` 事件按 400ms 固定窗口合并为一次静默
  `list()`（`lagged`/`resync` 立即刷新）；请求序号 + 操作计数避免过期响应覆盖
  操作结果。`authController` 切换账号/登录/登出时 invalidate 仓库与控制器；
  页面在 `AsyncLoading` 期间始终只显示骨架，不显示任何旧账号任务。
- 局部 UI 状态（搜索防抖/输入、双击判定、悬停、滚动控制）留在页面 State；
  hover、右键菜单、复选框仅影响离屏重建范围。

### 4. 本地化：集中式 AppStrings（未用 ARB / flutter_gen-l10n）

- 选择 [app_strings.dart](lib/core/l10n/app_strings.dart) 的 `AppStrings` +
  自定义 `LocalizationsDelegate`：几十条短文案用 `_t('中文', 'English')`
  就近维护，无需额外 codegen/生成文件，双端构建更简单；中英均为完整文案
  （英文不是仅 key 骨架）。
- 接线：`MaterialApp.router` 的 `locale` 来自 `localePreferenceProvider`；
  `supportedLocales = [zh, en]`，`localeResolutionCallback` 对不支持的系统语言
  **回退简体中文**（中文优先），英文由偏好或英文系统触发。
- 设置页即时切换「跟随系统 / 简体中文 / English」并持久化；日期/字节等格式
  集中在 `AppFormatters`（与语言无关的紧凑数值格式）。
- 新增语言：加一个 `Locale` 到 `supportedLocales`、在 `_t` 增加分支并补测试。

### 5. 仓库接口与真实 FFI 数据层

#### 接口与错误

- [repositories.dart](lib/data/repositories.dart)：
  - `CoreStatusRepository`：`current` 同步首帧值、`watch()` 生命周期流、`reconnect()`。
  - `FilesRepository`：`listDirectory`（返回面包屑 + 条目）、`search`、`rename`、
    `delete`、`createFolder`、`remotePathForFolder(folderId)`（把当前 `folderId`
    解析为规范化远端路径，根为 `/`，供上传目标目录使用；不暴露实现内部缓存）。
  - `TransfersRepository`：`list(kind)`、`pause`/`resume`/`retry`/`remove`、
    `enqueueDownloads`、`enqueueUploadFiles({localPaths, remoteDirectory})`、
    `enqueueFolderUpload({localFolder, remoteFolder})`。四个任务操作带可选 `kind`
    （默认 `download`）和可选 `isFolder`（默认 `false`），`TransferListController`
    把当前 tab 的 kind 与任务是否文件夹传入，仓库分发到下载（文件旧 FFI / 文件夹
    folder FFI）或上传对应的 FFI。
- FFI 错误：[ffi_errors.dart](lib/data/ffi/ffi_errors.dart) 的
  `mapBridgeError` / `guardFfi` 把生成的 `BridgeError{code,message,retryable,details}`
  映射为 `CoreException(code,message,retryable)`（`details` 仅诊断用，不进入模型）；
  非桥接异常不被吞掉。
- 真实仓库都依赖可注入的「API 函数集合」：`FfiFilesApi` / `FfiTransfersApi` / `FfiAuthApi`
  默认指向生成的顶层函数，单元测试注入 fake 闭包即可覆盖成功、错误与参数映射，
  **不加载原生 Rust 库**。

#### FfiFilesRepository：folderId 语义与 id↔path 缓存

- 内部维护 `fs_id ↔ 规范化远端路径` 双向缓存；`listDirectory` 与 `search` 的每条
  结果都会写入缓存（含条目是否为目录）。缓存只在内存中，随仓库实例存活。
- `listDirectory(folderId)` 接受三种标识：
  - `'root'` 或 `'/'` → 调用 `listFiles(dir: '/')`；
  - 绝对路径（如 `'/工作文档'`，容忍重复/末尾 `/`）→ 规范化后调用 Core；
  - 之前在列表/搜索里出现过的 `fs_id` 十进制字符串 → 从缓存取路径。
  未知的非路径 id 直接在本地抛 `CoreException('not_found')`，不触碰 FFI。
- 返回的 `DirectoryListing.folderId` 可原样再次传入 `listDirectory`：根目录统一为
  `'root'`；子目录若在缓存中（通常由父目录列表或搜索写入）返回其 `fs_id` 字符串，
  否则返回规范化绝对路径（沿用同一套解析规则，后续从路径/缓存都能继续打开）。
- `breadcrumbs` 由 Core 返回的 `resp.dir` 拆段生成（不含根，UI 固定补根面包屑）：
  `name` 为路径段，祖先的 `id` 在缓存命中时用 `fs_id`，否则回退该祖先的绝对路径。
- `FileEntry` 映射：`id = fsId.toString()`（保留大整数精度）；`name =
  originalName ?? name`（加密条目显示解密后的原名，空串也回退）；`kind` 目录为
  `folder`，文件按**展示名**的最后一个扩展名推断（[file_kind_inference.dart](lib/data/file_kind_inference.dart)）；
  `size` 取 DTO 的 `size`；`modifiedAt = serverMtime 秒`；`path` 为条目 DTO 的
  `path`；列表条目的 `location` 为当前目录路径、`parentId` 为当前目录标识
  （`folderId`）；搜索结果 `location`/`parentId` 都为 `path` 的父目录路径。
  `BigInt` 字节数/速度统一经 `bigIntToSafeInt` 转 `int`（负数归零、超过有符号
  64 位上限则截断），不会因异常 `u64` 溢出。
- `rename(fileId,newName)`：按 id 查缓存（未知 → `not_found`），调用
  `renameFile(path,newname,id)`；`kind != 'success'` 或 `failedItems` 非空都抛
  `CoreException('rename_failed', message ?? '重命名失败')`。成功后优先用返回的
  `items[].to`，否则本地拼接父目录+新名，并同步迁移该文件/文件夹及其已缓存后代
  的路径（反向映射一并更新）。
- `delete(ids)`：全部 id 先解析为缓存路径（任一未知 → `not_found` 且不调 FFI），
  调 `deleteFiles(paths)`；`failedPaths` 非空一律抛 `CoreException('delete_failed')`
  并带上失败路径（全部失败显示「删除失败：…」，部分失败显示「部分项目删除失败：…」）。
  成功删除的条目连同已缓存的后代从缓存移除；失败项保留以便重试。
- `createFolder(parentId,name)`：解析父路径（根 → `/`），拼接时不会出现双斜杠；
  空名称抛 `invalid_name`；调用 `createFolder(path)` 后把返回的 `fsId/path`
  写入缓存，因此新目录马上可以用 `fs_id` 打开、面包屑也带 `fs_id`。
- **分页边界**：`FilesRepository` 尚未暴露分页；`listFiles` 只传 `dir`、`searchFiles`
  只传 `key`，即使用 Core 默认第一页（目录 50 条 / 搜索 100 条）并忽略 `hasMore`，
  完整分页/加载更多留给后续迭代。

#### FfiTransfersRepository：混合下载（文件 + 文件夹）与上传均已接入

- `list(download)`：调用 Core 新的混合接口 `getAllDownloadsMixed()`（`filterUid`
  为 null，即当前账号；由 Core 过滤 backup 隐藏项、跨账号按 id 去重并按
  `created_at` 倒序）→ `TransferTask(kind: download)` 列表。**保持 Core 返回顺序，
  不把文件/文件夹拆开分组**；`kind` 经 trim+小写匹配 `"file"` / `"folder"`，
  未知/未来 kind 单条跳过（返回 null）而不拖垮整个列表。映射在
  [ffi_mappers.dart](lib/data/ffi/ffi_mappers.dart) 的 `mapMixedDownloadItem`
  （返回 nullable）与 `downloadFolderStatusToTransferStatus`。
  - **文件项 `kind == "file"`**：保持既有单文件字段语义——状态
    `pending → queued`、`downloading`/`decrypting → running`、`paused → paused`、
    `completed → completed`、`failed → failed`、未知 → `queued`；`id`、`name`、
    `bytesDone = downloadedSize`、`bytesTotal = totalSize`、
    `speedBytesPerSecond = speed`、`location = localPath`、`errorMessage = error`
    （均经安全 `BigInt→int` 转换），`isFolder = false`，无文件夹元数据；新增
    `createdAtSeconds / completedAtSeconds`（`PlatformInt64` 秒经安全转换；负值→0）
    与 `createdAt / completedAt` 本地 `DateTime?` getter（`<=0` 或超 year 9999 →
    null）；旧 `mapDownloadTask(DownloadTaskDto)` 仍用于文件 pause/resume 返回的
    旧 DTO，并同步补齐时间字段。
  - **文件夹项 `kind == "folder"`**：`id/name` 原样；`location = remotePath`
    （网盘文件夹，卡片用「网盘文件夹 · …」而非「保存到」展示），
    `bytesDone/bytesTotal/speed` = 聚合 `downloadedSize/totalSize/speed`（安全转换）。
    状态映射：`scanning`/`downloading → running`、`paused → paused`、
    `completed → completed`、`failed`/`cancelled → failed`（**cancelled 不显示为
    运行中**；正常取消后 Core 会尽力清理记录，这条映射是防御性兜底）、未知 →
    `queued`。`isFolder = true`；`completedFiles/totalFiles/createdCount` 安全转
    int（保留可空）；`scanning` 仅当原始状态为 `scanning`；`scanCompleted`、
    `scanProgress`（trim 空→null）保留；`isScanning` getter = 文件夹且 running
    且（`scanning` 或 `scanCompleted == false`），暂停/失败/完成态永不显示扫描中。
    失败文案：`error`（trim 非空）优先，否则回退 `failureReason`（trim）；
    `errorMessage` = `error ?? failureReason`，同时保留原始 `failureReason` 供 UI
    本地化（`account_deleted → 所属账号已删除，无法继续下载`；`cancelled` 兜底 →
    已取消；未知原因原样展示）。`createdAt/completedAt` 同文件项。
- `list(upload)`：`listUploads()` → `TransferTask(kind: upload)`。状态映射：
  `pending → queued`；`checking_rapid` / `encrypting` / `uploading → running`；
  `paused → paused`；`completed` / `rapid_upload_success → completed`；`failed → failed`；
  未知未来状态回退 `queued`。`name = fileName`、`bytesDone = uploadedSize`、
  `bytesTotal = totalSize`、`speed` 转 `double`、`location = remotePath`、
  `errorMessage = error`（均用安全 BigInt 转换）；`isRapidUpload` / `encryptEnabled`
  / `localPath` / `groupId` 等字段当前 `TransferTask` 未承载，UI 不单独展示。
- **下载/文件夹控制分派**：`pause / resume / retry / remove` 在 `download` kind 下
  按 `isFolder`（由 `TransferListController` 从页面任务对象透传；
  `FfiTransfersRepository` 还维护最近一次混合列表的 `_folderTasksById`，即使调用方
  未传 `isFolder` 也能按记住的文件夹 id 分派）：
  - **文件任务（旧 FFI 不变）**：`pause → pauseDownload`、`resume → resumeDownload`，
    把返回的最新 `DownloadTaskDto` 映射为结果；`retry → resumeDownload`（能否恢复
    由 Core 决定，拒绝映射为 `CoreException`）；`remove → deleteDownload(deleteFile:
    false)`，只移除任务、保留本地文件。
  - **文件夹任务**：`pause → pauseFolderDownload(folderId:)`、`resume`/`retry →
    resumeFolderDownload(folderId:)`（失败文件夹重试也走 resume）、`remove →
    cancelFolderDownload(folderId:, deleteFiles: false)`（取消记录并保留已下载的
    本地文件）。folder FFI 返回 `void`，因此仓库用最近缓存（或显式 `isFolder:true`
    且无缓存时的占位 `TransferTask`）构造乐观结果：pause → paused/速度 0；resume
    → running/速度 0；retry → running 且清除 `errorMessage`/`failureReason`，保留
    聚合进度、文件计数、扫描元数据；cancel 成功后从缓存移除。Controller 仍以返回
    任务精准替换列表项、保持防回滚序号/操作计数；真实进度、计数与权威状态由
    Core 的 `folder` 事件（已接 400ms 静默刷新）或下一次列表刷新更新；**folder
    控制命令本身不触发额外的一次 list**。folder 底层错误（不存在/状态不正确/
    管理器未初始化）在 Core 统一为 `internal`，经 `guardFfi` 保留
    code/message/retryable 交给页面 SnackBar 原样展示（不再固定 `not_found`）。
- 上传操作：`pause → pauseUpload`、`resume → resumeUpload`、`retry → resumeUpload`
  （失败上传同样由 Core 判定能否恢复）、`remove → deleteUpload`（不删除本地源文件），
  返回 DTO 映射为 upload `TransferTask`；`list` / pause / resume / retry / remove
  全部经 `guardFfi` 将 `BridgeError` 映射为 `CoreException`。`FfiTransfersApi`
  的对应默认函数为生成绑定 `listUploads / pauseUpload / resumeUpload / deleteUpload /
  createUploadFile / createFolderUpload`（全部可注入）。`FfiTransfersApi` 默认的
  下载相关生成函数为 `getAllDownloadsMixed / pauseFolderDownload /
  resumeFolderDownload / cancelFolderDownload / pauseDownload / resumeDownload /
  deleteDownload / createBatchDownload`（全部可注入）；旧的 `listDownloads` 不再
  作为下载列表来源。
- `enqueueDownloads(entries)`：
  - `fsId = BigInt.tryParse(entry.id)`（非数字 id 抛 `invalid_argument`），同时传
    `path / name / isDir / size` 生成 `BatchDownloadItemInput` 列表。
  - 目标目录用 path_provider：`getDownloadsDirectory()`；为 null（或平台插件不可用）
    时退回 `<ApplicationDocuments>/downloads`，并 `create(recursive: true)` 确保存在
    （解析函数 `resolveDefaultDownloadDirectory` 可注入、其回退分支可单测）。
  - 调 `createBatchDownload(items, targetDir)`。全部失败（没有 `taskIds`、没有
    `folderTaskIds` 且 `failed` 非空）抛 `CoreException('download_create_failed')`，
    message 汇总失败项的 `path：reason`；全部跳过/无任务（两类 ID 都为空）时返回
    空列表且不再调用列表接口。
  - 只要有文件或文件夹任务创建成功，就再次调用 `getAllDownloadsMixed()`，把返回
    任务映射后按 `result.taskIds ∪ result.folderTaskIds` 过滤返回——**文件夹任务
    现在也会返回**（文件/文件夹混合顺序保持 Core 顺序），文件页提示「已加入下载
    队列 N 个任务」的数量同时包含文件夹任务；同时用完整混合列表刷新
    `_folderTasksById` 以便后续控制分派。部分失败时仍返回已创建的任务（界面不会
    单独列出部分失败项，见遗留边界）。
- `enqueueUploadFiles(localPaths, remoteDirectory)`（模型 `UploadFilesResult` +
  `UploadFailure`）：
  - 输入 `remoteDirectory` 是当前网盘目录完整路径（如 `/` 或 `/工作文档`）；
    对每个本地路径取 `fileName = localBaseName(localPath)`（[remote_paths.dart](lib/data/remote_paths.dart)，
    同时识别 Windows `\` 与 POSIX `/`、忽略末尾分隔符与首尾空格），目标
    `remotePath = remoteChildPath(remoteDirectory, fileName)`（根目录 → `/name`，
    不会出现 `//`；空 `remoteDirectory` 按根处理）。
  - 逐个调用 `createUploadFile(localPath:, remotePath:, encrypt: false)`；`conflictStrategy`
    / `skipRapidUpload` / `uid` 保持 null，由 Core 使用全局默认（如 smart_dedup、
    是否尝试秒传等）。不调用需要整批成败的 `createBatchUpload`，从而单文件失败
    不影响其它文件。
  - 去除首尾空白、跳过空路径并按本地路径去重；单个文件抛 `CoreException`
    （`BridgeError` 已映射）时记录 `UploadFailure(fileName, message: error.message,
    code: error.code)` 并继续下一个；`createUploadFile` 返回空/空白任务 ID 记为
    `upload_create_failed` 失败项。返回 `UploadFilesResult(createdTaskIds, failures)`，
    提供 `createdCount / failedCount / hasFailures / allFailed`。
- `enqueueFolderUpload(localFolder, remoteFolder)`：调用 `createFolderUpload(
  localFolder:, remoteFolder:, encrypt: false)`（其余可选参数为 null，走 Core 默认），
  返回 `scanTaskId`；返回空白扫描 ID 时抛 `CoreException('upload_scan_failed', retryable: true)`。
  扫描由 Core 异步递归执行并自动创建子任务；本仓库不轮询 `getScanStatus`、不提供
  `cancelScan` UI。

#### 离线下载数据层：CloudDlTask / OfflineRepository / FfiOfflineRepository / FakeOfflineRepository

- **模型**（[models.dart](lib/data/models.dart)）：
  - `OfflineTaskStatus { running, completed, failed, cancelled, unknown }` +
    纯函数 `fromStatusCode(int)`，按后端 `netdisk::cloud_dl::CloudDlTaskStatus`：
    `0` Success → `completed`；`1` Running → `running`（**唯一** active/可取消态）；
    `2/3/4/5/6`（SystemError/ResourceNotFound/Timeout/DownloadFailed/
    InsufficientSpace）→ `failed`；`7` Cancelled → `cancelled`；其它未知码 →
    `unknown`（不崩，按终态处理：可删除、不可取消）。`isActive/canCancel` 仅
    running 为真；`isTerminal/canDelete` 为其余状态。
  - `CloudDlTask { taskId(int), status, statusText, fileSize, finishedSize,
    createTimeSeconds, startTimeSeconds, finishTimeSeconds, savePath, sourceUrl,
    taskName, odType, result, ownerUid? }`。`taskId` 由生成 DTO 的
    `PlatformInt64.toInt()` 得到（native i64 → Dart int）；字节数/时间戳经
    `bigIntToSafeInt`（负→0、超大→signed 64 max）；`ownerUid` 保留十进制字符串。
    `createdAt/startedAt/finishedAt` 由 Unix 秒转本地 `DateTime?`（`<=0` 或超出
    year 9999 → null）；`progress`：`fileSize<=0` → null（页面显示「大小未知」且
    不画进度条），completed → 1，其它按 `finishedSize/fileSize` clamp `0..1`；
    `displayName`：优先 trim 后 `taskName`，否则源链接文件名回退（HTTP(S) path
    末段、magnet `dn` 参数、ed2k `|file|<name>|`），再回退 `savePath` 末段，
    都没有时为空（页面用本地化「离线任务 #id」）；`displaySavePath` 空→`/`。
  - `OfflineOperationResult { bool success, String? message }`：cancel/delete
    的业务失败载体（`success=false` 不抛异常，message 可空，UI 回退通用失败文案）。
- **仓库接口**（[repositories.dart](lib/data/repositories.dart)）`OfflineRepository`：
  - `Future<List<CloudDlTask>> list({bool refresh = false})`：`refresh=false` 调
    `listCloudDlTasks()`；`refresh=true` 调 `refreshCloudDlTasks()`（Core refresh
    语义），映射 DTO；
  - `Future<int> add({required sourceUrl, required savePath})`：调
    `addCloudDlTask(sourceUrl:, savePath:, autoDownload: false,
    localDownloadPath: null, askDownloadPath: false, uid: null)`——固定不自动下载、
    不询问下载路径、不指定本地路径，`uid=null` 用 active 账号；返回新 `taskId`；
    Core 的「任务创建成功但自动下载监控注册失败」半成功错误会作为
    `CoreException` 抛出（message 保留 task_id），由页面展示并刷新列表；
  - `Future<OfflineOperationResult> cancel(int taskId)` → `cancelCloudDlTask`；
    `Future<OfflineOperationResult> delete(int taskId)` → `deleteCloudDlTask`
    （只删任务记录，不删除网盘文件）；`Future<int> clear()` →
    `clearCloudDlTasks()` 返回清理数量。
- **FFI adapter**（[ffi_offline_repository.dart](lib/data/ffi/ffi_offline_repository.dart)）：
  `FfiOfflineApi` 可注入 6 个函数（`listCloudDlTasks / refreshCloudDlTasks /
  clearCloudDlTasks / addCloudDlTask / cancelCloudDlTask / deleteCloudDlTask`），
  默认指向生成绑定；单测注入闭包不加载原生库。全部调用经 `guardFfi` 把
  `BridgeError` 映射为 `CoreException`（`not_authenticated / invalid_argument /
  not_found / internal` 的 code/message/retryable 保留；非桥接异常原样透传）；
  `CloudDlOperationDto.message` trim，空转向 null。`queryCloudDlTask` 暂未接入
  （无单任务详情 UI）。离线任务列表严格由 Core 按 active 账号隔离，本仓库无
  本地缓存。
- **Fake**（[fake_offline_repository.dart](lib/data/fake_offline_repository.dart)）：
  `FakeOfflineRepository({initialTasks, latency})` 默认 4 条确定性演示任务：
  `90001` 进行中（4 GiB 中 1 GiB，25%）、`90002` 已完成、`90003` 失败、
  `90004` 已取消；`initialTasks: []` 起始空态。`list/refresh` 返回当前内存列表，
  `add` 在头部插入新的 running 任务（id 自 `91000` 递增，`fileSize=0`，
  `taskName=''` 由 URL 回退名称，`createTimeSeconds` 取当前时间）并记录
  `addedSourceUrls/addedSavePaths/lastAddedTaskId/addCalls`；`cancel` 仅把
  running 改为 cancelled/「已取消」；`delete` 移除记录；`clear` 清空并返回数量；
  记录 `listCalls/refreshCalls/cancelCalls/deleteCalls/clearCalls/
  cancelledTaskIds/deletedTaskIds`，`replaceTasks` 可模拟服务端变化。脚本字段：
  `listError / refreshError（refresh 时优先于 listError）/ addError（创建前抛）/
  addAfterCreateError（先插入任务再抛，模拟半成功）/ cancelError / deleteError /
  clearError`，以及一次性 `cancelResultOverride / deleteResultOverride`
  （`success=false` 不改列表）。`offlineRepositoryProvider` 默认
  `FakeOfflineRepository(latency: fakeLatencyProvider)`；真实 Core 可用时
  `main.dart` 用 `overrideWith((Ref ref) => FfiOfflineRepository())` 工厂覆盖。
- **账号隔离**：`AuthController._refreshDataCaches()` 在登录（含添加账号）、
  切换账号、删除活跃账号、登出时同时 `invalidate(offlineRepositoryProvider)` 与
  `invalidate(offlineTasksProvider)`。真实的 FfiOfflineRepository 每次会话新建；
  autoDispose 的 `OfflineController` 重建后从 `repository.list()` 重新加载，
  页面在 `isLoading`（包括 Riverpod 在新加载上保留旧值的情况）始终显示骨架，
  **绝不短暂展示旧账号任务**；旧仓库随 provider 释放，旧控制器订阅/定时器取消。

#### 离线下载页面（`/offline` → OfflinePage）

- **路由**：[router.dart](lib/app/router.dart) 的 `/offline` 分支改为
  `const OfflinePage()`（[offline_page.dart](lib/features/offline/offline_page.dart)），
  `/shares`、`/backup`、`/share-sync` 仍渲染 `FeaturePlaceholderPage`。
  `SectionContent.automation` 保留 offline 条目仅供 `/more` 枢纽卡片使用其标题/
  说明/配色，不再用于 `/offline` 页面。
- **布局与状态**：`offline-page` 外层使用与其它页一致的页内边距，宽屏内容
  `maxWidth: 1120` 居中；`PageHeader` 标题「离线下载」、桌面副标题、操作：
  `offline-refresh-button`（桌面 `OutlinedButton.icon`「刷新」/手机 `IconButton`
  tooltip，pending 时 spinner + 禁用）与 `offline-add-button`（桌面
  `FilledButton.icon`「添加任务」/手机 `IconButton` tooltip）。初始/重建 loading
  显示 4 张卡片骨架 `offline-skeleton`（`SkeletonBox`，无旧数据）；首次加载错误
  显示 `offline-error-state`（`AppErrorState`：标题「离线下载任务加载失败」、
  Core `CoreException.message` 或通用文案、重试按钮 → `ref.invalidate(offlineTasksProvider)`；
  无可用快照时刷新按钮禁用、添加仍可用）；空列表显示 `offline-empty-state`
  （`AppEmptyState`：引导添加任务，CTA「添加任务」打开同一添加对话框）。列表
  非空时顶部工具条显示 `offline-task-count`「N 个任务」与
  `offline-clear-button`「清空记录」。
- **刷新**：`RefreshIndicator` 同时包裹非空 `ListView.builder`
  (`offline-list`, `AlwaysScrollableScrollPhysics`) 与空态 `CustomScrollView`；
  下拉或点刷新 → `OfflineController.refresh()` → `repository.list(refresh: true)`
  → 成功替换列表；失败保留旧列表（不改 error 状态、无骨架），页面 SnackBar
  展示 Core message（或通用错误）。刷新期间刷新/添加/清除/任务操作按钮禁用，
  重复点击被 `_locked` 忽略。`_refreshing` 结束（无论成败）恢复。
- **任务卡片** `offline-task-<taskId>`（`ListView.builder` 懒构建）：状态图标与
  胶囊 `offline-status-<id>`，文案优先 `statusText.trim()`，为空时按分类回退
  本地化「进行中/已完成/失败/已取消/未知状态」；颜色按分类：进行中 primary、
  完成 success、失败 danger、取消 textSecondary、未知 warning。`taskName` /
  文件名回退名称 `offline-task-name-<id>`；`fileSize>0` 时显示
  `offline-task-size-<id>`「已下载 / 总大小」（`AppFormatters.bytes`）、
  `offline-task-percent-<id>` 百分比与确定值 `LinearProgressIndicator`
  （`offline-task-progress-<id>`）；`fileSize<=0` 显示「大小未知」且不画进度条。
  保存路径 `offline-task-path-<id>`、源链接 `offline-task-source-<id>`（单行
  截断 + Tooltip 完整 URL）、有 `createdAt` 时 `offline-task-created-<id>`
  「创建于 MM-dd HH:mm」（`AppFormatters.shortDateTime`，无有效秒数则省略）；
  `ownerUid/odType/result/startedAt/finishedAt` 不直接展示。
- **任务操作**：仅 running（`status == 1`）显示 `offline-cancel-<id>`「取消任务」；
  completed/failed/cancelled/unknown 显示 `offline-delete-<id>`「删除记录」。
  操作中对应按钮 spinner + 全部任务/刷新/添加/清空按钮禁用（`_locked`），
  重复点击被 guard 忽略。取消成功：控制器 `cancelTask` → `repository.cancel`，
  `success=true` 后静默 `list()` 重载，SnackBar「已取消离线下载任务「name」」；
  卡片变为已取消（出现删除按钮）。`success=false` 或 `CoreException`：SnackBar
  显示 `message`（空回退通用失败）/ Core message，不刷新、不改卡片，恢复按钮。
  删除先弹确认对话框（`offline-delete-confirm` / `offline-delete-cancel`，
  标题「删除离线下载任务？」、正文说明仅移除记录不删网盘文件）；确认后
  `deleteTask`，成功重载列表 + SnackBar；`success=false`/异常显示 message 并
  保留任务。清空先弹确认（`offline-clear-confirm` / `offline-clear-cancel`），
  成功后 SnackBar「已清空 N 条离线下载记录」并进入空态；失败保留旧列表。
- **添加任务对话框**（`offline-add-dialog`，`AlertDialog(scrollable: true)`）：
  标题「添加离线下载任务」、说明；源链接 `TextField`
  `offline-add-url-field`（label「源链接」，hint `https://…、magnet:?… 或
  ed2k://…`），保存路径 `offline-add-path-field`（label「保存到网盘目录」，
  默认 `/`）；说明文字「当前仅保存到网盘，不自动下载到本地（自动下载固定关闭）」；
  按钮 `offline-add-cancel` / `offline-add-submit`。客户端校验（提交时，编辑会
  清相应错误与服务器错误）：链接 trim 后非空、不能含空白；仅接受
  `http/https` 且 host 非空、`magnet:?` 且带 `xt` 查询参数、`ed2k://|file|...|`
  形式，否则 `offlineSourceRequired` / `offlineSourceInvalid` 显示在字段下方；
  路径 trim 后为空回退 `/`，非 `/` 开头显示 `offlineSavePathInvalid`，合法值经
  `normalizeRemotePath` 规范化（去尾斜杠/重复斜杠，保留 `/`）。校验失败不调用
  仓库、保留输入。提交时 `_submitting` 禁用字段/按钮/spinner +「正在添加…」，
  重复提交被 guard 忽略。成功：`controller.addTask` → `repository.add` 后
  SnackBar「已添加离线下载任务」、关闭对话框、`unawaited(reloadAfterChange())`
  静默刷新列表（新任务出现在顶部）。失败：保留对话框与输入、字段可编辑，
  `offline-add-error` 内联显示 `CoreException.message`（或通用错误），并同样
  触发静默刷新（覆盖 Core 半成功：任务已创建但抛错时新任务会出现在刷新后的列表
  中，关闭对话框即可见）。
- **事件自动刷新（可选加分已实现）**：[offline_controller.dart](lib/features/offline/offline_controller.dart)
  订阅共享 `coreEventsFeedProvider.events`（与传输控制器共用一条上游订阅）；
  `category == 'cloud_dl'` 的事件按固定 400ms 窗口
  （`kOfflineEventRefreshWindow`）合并为一次静默 `list()`（非 refresh 语义），
  窗口内多条 progress/终态事件只打一次 list；`core/lagged` 与 `core/resync`
  取消待执行窗口并立即静默 `list()`；其它类别/心跳忽略（心跳在事件源/feed/
  控制器多层过滤）。操作进行中（`_actionDepth>0`）到期的事件刷新只置 pending，
  操作结束且未成功重载时再调度；请求序号防止旧事件响应覆盖动作结果。控制器
  autoDispose：页面/应用卸载时 `ref.onDispose` 取消 Timer 与事件订阅；状态
  更新走 `AsyncData` 不显示骨架/错误态，失败保留当前列表。全 App 唯一共享
  `CoreEventsFeed`，不会重复订阅。

#### 传输实时事件与自动刷新（CoreEventsFeed / TransferListController）

- **模型与来源**（[core_events.dart](lib/data/core_events.dart)）：
  `CoreEvent { seq(int), category, eventType, taskId, isActive, payloadJson }`
  + `CoreEventsSource.watch() → Stream<CoreEvent>`。`normalizedCategory/EventType`
  做 trim + 小写；`isHeartbeat`（`core/heartbeat`）、`isLagged`（`core/lagged`）、
  `isResync`（内部合成的 `core/resync`）。`skipped` 只对 `lagged` 解析
  `payloadJson` 的 `{"skipped": n}`：空串/非 JSON/非 Map/负数/非法字符串都回退 0，
  **未知 category/eventType/状态一律不抛异常**，作为普通数据传给上层忽略。
- **真实事件桥**（[ffi_core_events_source.dart](lib/data/ffi/ffi_core_events_source.dart)）：
  `FfiCoreEventsSource({SubscribeCoreEventsCall subscribe = rust.subscribeCoreEvents})`
  包装生成的 `subscribeCoreEvents()`；`mapCoreEventDto` 把 `CoreEventDto` 转成
  `CoreEvent`：`seq` 经 `bigIntToSafeInt`（负值 → 0，超大 → 有符号 64 位最大值），
  `core/heartbeat`（含大小写/空白变体）返回 `null` 并在 `watch()` 中过滤，
  **心跳绝不外泄**；解析/过滤规则集中在 FFI 桥这一层。`FfiCoreEventsSource`
  可注入 fake `subscribe` 做纯单测，不加载原生库。
- **可注入/默认禁用**：`coreEventsSourceProvider` 默认返回 `null`（`CoreEventsFeed`
  状态 `disabled`，无订阅、无定时器、无原生库调用），因此旧 Widget 测试、演示
  模式和 fake 后备模式默认不连事件流；测试需要时 override 为
  `FakeCoreEventsSource`（可控 `emit/emitError/emitDone`，记录 `watchCalls/
  cancelCalls/isSubscribed`）。[main.dart](lib/main.dart) 仅在真实 Core 可用
  （`initCore` 成功）时 override `coreEventsSourceProvider → const FfiCoreEventsSource()`。
- **共享单订阅与生命周期**：`coreEventsFeedProvider` 是
  `Provider.autoDispose<CoreEventsFeed>`，由活跃的 `TransferListController`
  `ref.watch`；下载/上传两个控制器共享同一条上游 FFI 订阅（不是每个 kind 一条）。
  只有至少一个传输列表被监听（即 shell 已挂载并渲染）时才建立订阅；登出/门控
  回到 LoginPage、应用销毁或 `ProviderContainer.dispose` 后，控制器 →
  `runningTransferCountProvider` → feed 全部 autoDispose，上游订阅与定时器一并
  取消。**ProviderScope 在真实 Core 已就绪但用户尚未登录（LoginPage）时不会建立
  事件订阅**；登录进入 shell 后首次建立，登出即释放。
- **重连与状态**（`CoreEventsFeed`）：上游 `onError`、正常 `onDone` 或
  `watch()` 同步抛错都不会冒泡到 UI；feed 记录
  `currentStatus/status (ValueListenable<CoreEventsFeedStatus>)`：
  `{state: disabled|connecting|connected|reconnecting|disposed, lastError,
  reconnectAttempts}`，取消旧订阅（不等待），按
  `coreEventsReconnectDelayProvider`（默认 **2 秒固定间隔**，测试可 override 或
  直接构造短 delay）自动重试，直到成功或 dispose。重连成功会广播一条
  **合成 `core/resync`** 事件，两个列表据此立即全量重拉；`reconnectNow()` 可手动
  立即重连并取消待执行的重试定时器。目前没有把 `reconnecting/lastError` 展示到
  UI（状态已可监听，供后续提示条/降级 UI 使用）。feed 在转发时再次丢弃心跳
  （纵深防御）。`dispose()` 同步执行：取消重连 timer，调用
  `subscription.cancel()` 但**不 await**（真实 FFI 取消可能要等下一次心跳，约
  ≤2 秒；不阻塞 teardown），随后关闭广播流。
- **Controller 静默刷新**（[transfers_controller.dart](lib/features/transfers/transfers_controller.dart)）：
  `TransferListController` 在 `build()` 中订阅 `feed.events` 并用 `ref.onDispose`
  取消；`build` 本身仍返回 `repository.list(kind)`，**初始加载保持原有
  `AsyncLoading → AsyncData/AsyncError`**。事件触发 `_silentRefresh()` 直接
  `await repository.list(kind)` 后 `state = AsyncData(unmodifiable(latest))`：
  - **不进入 loading**：保留当前列表渲染，不闪骨架屏；refresh 在途时旧进度继续
    显示。
  - **失败保留旧数据**：静默刷新抛任何异常（`CoreException`/瞬态错误）都只放弃
    本次更新，不改成 `AsyncError`、不弹错；首次加载失败仍由 `build` 抛错并显示
    原错误态与重试按钮。首次错误态下 `state.value == null`，事件/`lagged` 不会
    触发刷新（避免掩盖首次失败），手动重试成功后恢复事件刷新。
  - **请求序号**：`_requestSeq` 在每个 list 请求与每次用户变更开始时递增；静默
    响应返回时若 `seq != _requestSeq`（被更新请求或用户操作超越）则丢弃，旧快照
    不会覆盖新数据。
- **事件 → 刷新路由与 400ms 窗口**：
  | 事件 category | download 列表 | upload 列表 | 说明 |
  | --- | --- | --- | --- |
  | `download` / `folder` | 刷新 | — | 下载及文件夹下载任务 |
  | `upload` / `scan` | — | 刷新 | 上传任务及上传文件夹扫描 |
  | `core/lagged`、`core/resync` | **立即** | **立即** | 取消当前窗口定时器并立即静默刷新两边 |
| `core/heartbeat`、`transfer`、`account`、`backup`、`cloud_dl`、`share_sync`、未知 | — | — | 传输列表暂不触发（`transfer`/账号自动刷新未接；文件事件不处理；`cloud_dl` 由离线下载控制器单独消费，见上节） |
  - `kTransferEventRefreshWindow = 400ms`：某个 kind 的首个相关事件开启一个
    **固定窗口**（不是每次事件重置的 trailing debounce）；窗口内到达的所有相关
    事件——无论 `progress`、`status_changed` 还是 `completed/failed/paused/created/
    deleted` 等终态——只合并为窗口结束时的**一次** `repository.list(kind)` 调用。
    因此高频进度不会每个事件都打 FFI（至多约每 400ms 一次，窗口期间持续有事件也
    不会饿死刷新）；终态事件最多延迟到当前窗口结束（≤400ms，另加 list 往返），
    满足「不要被长时间延迟」；多个终态落在同一窗口同样合并一次。
  - `lagged`/`resync` 走 `_refreshImmediately()`：取消未到期的窗口 timer 并立刻
    调用静默刷新（两个 kind 的控制器各收到广播，各刷新一次）；之后原窗口不会再
    补一次。`lagged.skipped` 已安全解析但仅作诊断数据，不用于估算丢失量。
- **活跃判定与页面不可见策略**：刷新只发生在控制器存活（被监听）时。Shell 内的
  侧栏/底栏 `runningTransferCountProvider`（已改 autoDispose）同时 watch
  download/upload 两个 kind，所以**登录后的 shell 挂载期间两者始终活跃**：
  即使当前停在文件页或其他 Tab、传输页不可见，相关事件仍按同一 400ms 窗口静默
  刷新两边（好处是侧栏/底栏运行数角标与返回传输页时的数据保持最新，且不丢事件）。
  登出/门控卸载 shell 后没有任何监听者，控制器与 feed 自动释放，**不会在后台
  刷新**；再次登录/进入时重新走初始加载。测试也可用只监听一个 kind 的
  `ProviderContainer` 验证另一个 kind 不订阅、不刷新。
- **与用户操作协调（防回滚）**：`pause/resume/retry/remove` 开始前
  `_beginMutation()` 递增 `_requestSeq` 并使在途静默刷新响应失效；操作未完成
  （`_mutationCount > 0`）时到期的窗口刷新或 `lagged` 只置 `_refreshQueued`，
  **不发起 list**；操作把返回 DTO 精准应用到列表后 `_endMutation()` 若发现队列中
  有被推迟的事件刷新，就立即静默刷新一次（拿到 Core 操作后的最新快照，不会把
  「已暂停」覆盖回旧的「进行中」）。若静默刷新正在途时用户开始操作，该刷新同样
  因序号失效被丢弃；操作失败时不会额外触发未请求的刷新（仍按事件队列决定）。
  并发多个操作在最后一个结束时统一处理。
  文件夹任务同样走 `_beginMutation/_endMutation`：folder 控制 FFI 成功时仓库返回
  乐观任务（暂停/继续/重试清错）供 controller 替换，`folder` 事件随后触发一次
  400ms 合并的静默 list 更新 Core 权威进度/计数/扫描状态；控制失败
  （`CoreException`，含 `internal` 诊断）不修改列表并把 message 交给页面 SnackBar。

#### 上传发起 UI（文件页 → 本地文件/文件夹选择）

- **依赖**：`pubspec.yaml` 新增 `file_picker: ^13.6.3`（Android 侧自动带入
  `android_file_picker`，Windows 为 Dart FFI 实现；`flutter pub get` 同时更新了
  `pubspec.lock` 与 Android 生成插件注册文件，无其它手写原生改动）。
- **选择服务抽象**（[upload_file_picker.dart](lib/features/files/upload_file_picker.dart)）：
  `UploadFilePicker { Future<List<String>> pickFiles(); Future<String?> pickFolder(); }`；
  生产实现 `SystemUploadFilePicker` 调 `FilePicker.pickFiles(type: FileType.any)`
  （多选、仅收集非空 `PlatformFile.path`）与 `FilePicker.pickDirectory()`
  （`file://` URI → `toFilePath()`）。通过 `uploadFilePickerProvider` 注入，Widget
  测试 override 为 fake，不弹原生对话框、不依赖平台通道。
- **当前目录解析**：`FilesState` 仍只保存 `folderId` 等视图状态；`_startUploadFlow`
  调 `FilesRepository.remotePathForFolder(folderId)` 得到 `remoteDirectory`。
  `FfiFilesRepository` 直接复用内部 folderId 解析（root/路径/缓存 fs_id，无额外
  FFI 调用）；`FakeBackend` 用节点路径映射（root → `/`，未知/非目录抛
  `CoreException('NOT_FOUND')`）。弹层顶部显示「目标目录：<path>」。
- **入口**：文件页 `PageHeader` actions 增加上传按钮（`ValueKey('files-upload-button')`）：
  桌面为 `FilledButton.icon`「上传」，手机为 `IconButton`（tooltip 上传）；点击先解析
  当前目录，再弹出底部选择面板（`上传到网盘` + 目标目录 + 两个选项）：
  `upload-source-files`「选择文件（可多选，逐个创建上传任务）」与
  `upload-source-folder`「选择文件夹（递归扫描并自动创建任务）」。
- **创建与反馈**（`_runUpload`）：
  - 进入流程即设 `_uploadBusy = true`：上传按钮禁用（桌面显示 spinner +「正在上传…」，
    手机显示 spinner），重复触发在 `_startUploadFlow` / `_runUpload` 入口被忽略；
    取消选择（空列表 / null）静默结束；`finally` 在组件仍挂载时恢复按钮。
  - 文件：`enqueueUploadFiles(localPaths:, remoteDirectory:)`。有成功任务即
    `invalidate(transferListProvider(TransferKind.upload))`（传输页/sidebar 角标
    重新拉取）；全部成功 SnackBar「已添加 N 个上传任务」；部分失败 SnackBar
    （error 样式）「已添加 X 个上传任务，Y 个失败：file.pdf (Core message); …」；
    全部失败「上传失败：file.pdf (message); …」。
  - 文件夹：`localBaseName(localFolder)` 得文件夹名，`remoteFolder =
    remoteChildPath(remoteDirectory, folderName)`（根下 `/folder`，不会 `//`），调
    `enqueueFolderUpload`；成功后 invalidate 上传列表并 SnackBar「已开始扫描文件夹
    「name」，任务创建后会自动上传」。启动失败的 `CoreException`（含 `DEMO_UNAVAILABLE`
    用演示错误文案）直接以 SnackBar 展示 Core message；选择器/仓库的非 Core 异常
    以「上传失败：<detail>」展示。
  - 文件与文件夹创建均未传加密/冲突策略/秒传开关，使用 Core 默认（`encrypt=false`）。
- **Fake 模式**：`FakeTransfersRepository` 转发到 `FakeBackend.enqueueUploadFiles`
  （为每个有效文件插入一条 queued 上传任务 `up-local-N`，`location` 为拼接后的
  `remotePath`，`bytesTotal=0` 因不读本地文件，返回真实 `UploadFilesResult`）与
  `enqueueFolderUpload`（插入一条 queued 占位任务 `up-folder-N` 并返回
  `scan-local-N` 作为扫描 ID；真实 Core 则在后台扫描后生成子文件任务）。
  `DemoScenario.error` 下两者抛 `DEMO_UNAVAILABLE`；fake 自身不构造单文件失败，
  部分/全部失败由测试注入的 spy 结果模拟。
- **上传 Tab / 文案**：传输页上传分段已读取真实 `listUploads` 结果并支持暂停/继续/
  重试/移除；空态正文改为「从文件页点击「上传」，选择本地文件或文件夹，任务会出现在
  这里。」，CTA 仍回文件页。队列概览里的「演示数据不会产生真实流量」脚注只在
  `demoDataEnabledProvider == true`（fake 模式）显示，真实数据模式隐藏。

#### 认证：AuthRepository / FfiAuthRepository / FakeAuthRepository

- [models.dart](lib/data/models.dart) 新增：
  - `AuthUser { uid(String), username, nickname?, avatarUrl?, vipType?, vipLevel?,
    totalSpace?, usedSpace?, loginTime }`（`totalSpace/usedSpace` 为字节 `int`，
    `loginTime` 为 Unix 秒；提供 `displayName` / `initial` / `vipBadge` /
    `storageUsage` 展示辅助）。UID 全程用十进制字符串，保留 64 位精度。
  - `QrLoginSession { sign, imageBase64, qrcodeUrl, createdAt }`，`decodeImageBytes()`
    同时兼容 Core 的 `data:image/png;base64,...` data URI 与原始 base64（忽略
    空白/换行）；非法载荷返回 null。
  - `QrLoginState { waiting, scanned, success, expired, failed }`、
    `QrLoginStatus { state, user?, reason? }`、`CookieLoginResult { user, message? }`。
- [repositories.dart](lib/data/repositories.dart) 的 `AuthRepository`：
  `currentUser()`（无登录返回 null）、`startQrLogin()`、`pollQrLogin(sign,
  {addAccount=false})`、`loginWithCookies(cookies)`、`logout()`，以及账号管理
  `listAccountsForSwitch()`、`switchAccount(uid)`、`deleteAccount(uid,
  {force=false})`。
- **FfiAuthRepository**（[ffi_auth_repository.dart](lib/data/ffi/ffi_auth_repository.dart)）：
  依赖可注入的 `FfiAuthApi`（默认指向生成的 `generateQrLogin` / `pollQrLogin` /
  `getCurrentUser` / `cookieLogin` / `logout` / `listAccounts` / `switchAccount` /
  `deleteAccount`；纯单测注入 fake 闭包，不加载原生库）。
  - `currentUser()`：`getCurrentUser()` 成功 → `mapAuthUser`；**只有**
    `BridgeError.code == 'not_authenticated'` 映射为 `null`（门禁显示登录页）；
    `session_expired`、Core 未初始化等其它 `BridgeError` 映射为 `CoreException`
    抛给门禁错误态（message/retryable 保留）。
  - `startQrLogin()`：`generateQrLogin()`；`createdAt` 秒 → `DateTime`，
    `imageBase64` 原样保留（data URI）。`pollQrLogin(sign, addAccount)` 透传参数，
    状态经 `mapQrLoginState` 映射（大小写/空白宽容；未知状态按 `failed` 停止轮询），
    透传 `user` 与 `reason`。`loginWithCookies` 调 `cookieLogin`，`message.trim()`
    为空映射 null、否则原样返回（预热提示由控制器判定）。`logout` 调 `logout`。
  - `listAccountsForSwitch()` 调 `listAccounts()`，`AccountInfoDto → AuthUser`
    （`mapAccountInfo`，uid `BigInt.toString()`、配额安全转 `int`）。
    `switchAccount/deleteAccount` 先校验 UID 为非负十进制 `BigInt`（非法/负数本地抛
    `CoreException('invalid_argument')`，不触达 FFI），再通过 `guardFfi` 调生成的
    函数（`deleteAccount` 透传 `force`）。所有非 `currentUser` 的桥接调用统一
    `BridgeError → CoreException`；映射函数 `mapAuthUser/mapAccountInfo/mapQrLoginState`
    位于 [ffi_mappers.dart](lib/data/ffi/ffi_mappers.dart)。
- **FakeAuthRepository**（[fake_auth_repository.dart](lib/data/fake_auth_repository.dart)）：
  默认已登录 `demoAuthUser`（`uid: '100001'`、`username: 'baidupcs_demo'`、昵称
  「示例账号」、`VIP 2`、2 TiB / ~386 GiB 用量），保证旧测试与演示流程不变。
  `initialUser: null` 可模拟未登录；`additionalAccounts`、`loginUser`、`cookieUser`、
  `cookieLoginMessage`、`cookieLoginError`、`currentUserError`、`startQrError`、
  `qrPollError`、`switchAccountError`、`deleteAccountError`、`listAccountsError`
  （后七者可在过程中改写）用于脚本化失败；`switchDelay` / `deleteDelay` 仅在切换/
  删除上叠加额外延迟（不拖慢登录门禁），`latency` 控制常规延迟，`qrPollDelay`
  只控制轮询延迟；`runningTaskAccountUids` 集合让指定账号首次
  `deleteAccount(uid)` 抛 `CoreException('conflict')`、`force: true` 或清空该集合
  后成功。账号列表初始为 `[initialUser, ...additionalAccounts]`，QR/Cookie 登录
  会 upsert 并激活返回用户、删除会移除并（若删的是活跃账号）回退到首个剩余账号
  或 null。QR 轮询记录每次 `addAccount` 实参。`qrSequence` 按轮询次数依次返回
  （最后一项重复，不因刷新重置），默认 `waiting → scanned → success`；空列表恒为
  waiting。
  暴露 `qrStartCalls / qrPollCalls / maxConcurrentQrPolls / logoutCalls /
  attemptedCookies / startedSigns / polledSigns / qrAddAccountFlags /
  switchedUids / deleteAttempts（`'<uid>|force=<bool>'`）/ accounts 等供断言。
  Cookie 仅要求
  非空（不联网校验）；内置二维码是装饰性 PNG（非真实可扫）。
- **登录门禁与状态**（[auth_controller.dart](lib/features/auth/auth_controller.dart)、
  [app.dart](lib/app/app.dart)）：
  - `authControllerProvider = AsyncNotifierProvider<AuthController, AuthUser?>`：
    `build()` 调 `currentUser()`；QR 轮询成功时优先用 `status.user`，缺失则补查
    `currentUser()`，两者都为空抛 `CoreException('auth_failed')`；Cookie 成功取
    `result.user`；`logout()` 调仓库后将状态置为 `AsyncData(null)`。
  - `AuthController` 的账号管理 API：
    - `listAccountsForSwitch()`：直接读仓库的已保存账号列表，供账号管理弹层展示。
    - `switchAccount(uid)`：先 `repository.switchAccount(uid)`，成功后再次
      `currentUser()` 回读 Core 的真实活跃账号；任何一步失败都在更新 state 前抛出
      （`CoreException.message` 原样交给 UI），旧账号、旧文件/传输数据保持不变。
      成功则清空一次性提示、刷新全部数据缓存、`state = AsyncData(newUser)` 并返回
      新用户。
    - `deleteAccount(uid, {force})`：调用仓库删除（`force` 透传）；成功后回读
      `currentUser()`。删除非活跃账号时当前用户不变、不重置文件/传输数据；删除
      活跃账号导致 active 变化时刷新全部数据缓存并更新 state；若已无账号（Core
      返回 null）则清空提示、`AsyncData(null)` → 门禁回 LoginPage。`conflict`
      等异常原样抛出给弹层处理。
    - `reconcileAfterExternalAuth()`：添加账号页返回后与 Core 的 `currentUser()`
      对齐；若当前 state 与 Core 实际活跃账号不同则刷新缓存并更新 state，相同则
      不重复失效（登录成功已由 `_setAuthenticated` 刷新过）。
  - `_refreshDataCaches()` 在登录成功（含 QR/Cookie/添加账号）、切换账号、删除
    活跃账号、登出时调用：
    1. 先 `invalidate(filesRepositoryProvider)` / `invalidate(transfersRepositoryProvider)`。
       真实模式 `main.dart` 以 `overrideWith((Ref ref) => FfiFilesRepository())` /
       `overrideWith((Ref ref) => FfiTransfersRepository())` 工厂覆盖，因此失效会
       释放旧仓库实例、下次读取创建全新实例：**旧 `FfiFilesRepository` 的
       `fs_id↔path` 内存缓存随实例一起丢弃**，不会污染新账号；旧
       `FfiTransfersRepository` 同样换成新实例（连同其最近混合列表的文件夹 id
       分派缓存 `_folderTasksById` 一并丢弃，新账号重新从 `getAllDownloadsMixed`
       建立）。
    2. 再 `invalidate(filesControllerProvider)`：`FilesController.build()` 重新返回
       `FilesState.initial()`（`folderId: root`、loading、entries/query/selection 清空）
       并从新仓库重新列根目录。
    3. `invalidate` 两个 `transferListProvider`：清掉旧列表并各自从新仓库重载；
       共享 `coreEventsFeedProvider` 仍被新控制器监听（上游订阅保持单条，不重复、
       不泄旧数据）。
    登出时 invalidate 与门禁卸载在同一轮事件循环里，可能瞬时构造一个随后不再使用
    的新仓库；但旧实例已 `onDispose`、绝不复用。`authUserProvider` 是给 shell 内
    账号区使用的只读投影。
  - `BaiduPcsApp` 监听认证状态：`AsyncLoading`（无值）→ `AuthLoadingView` 品牌
    加载页；`AsyncError`（无值）→ `AuthErrorView`（标题「无法读取账号状态」+
    Core message + 提示 + 「重试」按钮，重试即 `ref.invalidate(authControllerProvider)`）；
    `AsyncData(null)` → 用普通 `MaterialApp(home: LoginPage())` 替换路由应用（未登录
    时不构建 AppShell / 文件页，避免无谓的 `not_authenticated` 请求，LoginPage 仍有
    自己的 Navigator / SnackBar / 主题 / 语言）；`AsyncData(user)` → 正常
    `MaterialApp.router`。`ref.listen` 在「未登录 → 已登录」时 `router.go('/files')`，
    所以从设置页退出后重新登录也会回到文件主页。
  - `main()` 启动时 `RustLib.init()`、准备 `<app support>/core` 并 `await
    rust.initCore(homeDir: home)`，避免门禁第一次 `getCurrentUser()` 与 Core 初始化
    竞争；成功后注入 `FfiAuthRepository()` 等真实仓库；失败则回退 fake（此时 fake
    为已登录示例账号 + fake 文件/传输）并保留 unavailable 错误横幅。
- **LoginPage**（[login_page.dart](lib/features/auth/login_page.dart)）：
  - 宽度 ≥ 900 为双栏卡片（388px 品牌/卖点渐变侧栏 + 表单），否则单列可滚动卡片；
    SafeArea、`SingleChildScrollView`、深浅色主题 token、中英 AppStrings、品牌标识
    `BrandMark`；无额外图片资源，装饰二维码由内存 `Image.memory` 渲染。
  - 「扫码登录 / Cookie 登录」分段 Tab，切换即销毁另一面板状态。
  - **扫码 Tab**：挂载自动 `startQrLogin()`（失败显示 Core message + 刷新，不显示
    打开链接）；成功解码并显示 `Image.memory`（解码/渲染失败显示占位文案 +
    「刷新二维码」与「打开登录链接」）。每 2 秒轮询一次，采用「上一次完成后再
    排下一次」的单次 `Timer`，并用 `_activePolls` 防止刷新期间旧请求与新请求重叠；
    `waiting`（请用百度网盘 App 扫码 + 操作提示）、`scanned`（已扫码请在手机上确认，
    二维码覆盖「已扫码」）、`success`（交回控制器→门禁进入主界面）、`expired`
    （覆盖「已过期」+ 提示刷新并自动停止轮询）、`failed`（覆盖「登录失败」+ 展示
    Core `reason`，缺失则本地化兜底，停止轮询）五态；刷新按钮递增 generation、取消
    旧 Timer、重新生成二维码并重置状态。切 Tab / 离开页面 / dispose 会取消 Timer，
    旧世代响应被丢弃。
  - **Cookie Tab**：多行 `TextField`（提示从浏览器 DevTools 复制完整 Cookie，含
    BDUSS/PTOKEN/STOKEN 等字段）、「粘贴」读取系统剪贴板（空/失败 SnackBar）、
    「登录」提交。空或全空白在本地校验并显示字段错误（不调用仓库），输入即清错；
    提交时按钮禁用 + 内联 loading「正在登录…」，输入会 trim；失败显示
    `CoreException.message` 错误条（编辑即清除，可重试）；成功后由控制器切换门禁。
    若返回 message 含「未预热」或「预热失败」，控制器写入 `authNoticeProvider`，
    主界面 Core 状态横幅下方显示可关闭的暖色提示条 `AuthNoticeBar`
    （`ValueKey('auth-warmup-notice')`，关闭键 `auth-warmup-dismiss`）；普通成功
    提示（如「账号已预热」）不显示提示条。
  - **添加账号模式**（`LoginPage(addAccount: true)`）：由账号管理弹层通过
    `Navigator.push` 推入（覆盖在 shell 之上，不替换门禁）；标题/副标题改为
    「添加账号」及说明，顶部有 `login-add-account-back`「返回」按钮。QR 轮询调用
    `AuthController.pollQrLogin(sign, addAccount: true)` → FFI `pollQrLogin(...,
    addAccount: true)`（跳过已有活跃账号的防呆短路）；Cookie Tab 仍走
    `loginWithCookies` 的 Core 现有语义。成功时控制器 `_setAuthenticated` 已更新
    当前用户并重置缓存，页面通过 `Navigator.pop(user)` 回到账号管理弹层；返回/取消
    也回到弹层并由其刷新 `listAccountsForSwitch()`/当前用户。普通门禁登录模式
    （`addAccount: false`）行为与文案保持不变。
- **账号区域**：
  - 侧栏 `_AccountCard` 读取 `authUserProvider`：头像（`UserAvatar`：网络头像
    失败/缺失时用展示名首字符渐变圆）、`displayName`、第二行 `VIP N · UID 100001`
    （非 VIP 仅 UID）与展开指示；**整张账号卡（桌面展开侧栏与图标栏头像，
    `sidebar-account-card`）可点击**打开账号管理弹层，图标栏 Tooltip 含「管理账号」，
    桌面展开模式 Tooltip 同为「管理账号」。
  - 设置页顶部新增「账号」分区：`UserAvatar`（54px）、昵称、VIP 胶囊、`@username ·
    UID`、可选存储用量条（`totalSpace/usedSpace` 存在时）、「切换账号」按钮
    （`settings-account-manage-button`，桌面与手机共用入口）以及危险色描边
    「退出登录」按钮（`settings-logout-button`）。点击弹出确认对话框（`logout-confirm`
    / `logout-cancel`）：取消保持会话；确认后 `await AuthController.logout()`，期间
    按钮禁用显示 spinner，成功后门禁回到 LoginPage；失败保持登录并用 SnackBar 展示
    Core 错误 message。`logout()` 为幂等操作。

#### 账号管理弹层（[account_manager_sheet.dart](lib/features/auth/account_manager_sheet.dart)）

- **入口与形态**：[showAccountManagerSheet] 打开 `showModalBottomSheet`（
  `isScrollControlled`、`useSafeArea`、`showDragHandle`、最大宽度 560、最大高度
  `0.86 × 屏高`、内容可滚动）。桌面 1440 展开侧栏账号卡、960 图标栏头像、设置页
  「切换账号」按钮、手机 400×860 设置页按钮均打开同一 `AccountManagerSheet`
  （`account-manager-sheet`）。标题「账号管理」+ 副标题 + 关闭按钮
  `account-manager-close`；主体为账号列表，底部固定「添加账号」
  `account-add-button` 与说明；加载中显示 spinner `account-manager-loading`，
  列表读取失败显示 `account-manager-load-error` + Core/通用 message + 重试
  `account-manager-retry`，空列表有专用空态。
- **账号条目**（`account-item-<uid>`）：`UserAvatar`、`displayName`
  （`account-name-<uid>`）、VIP 胶囊（`vipBadge` 有值时才显示）、`@username ·
  UID <uid>`（`account-meta-<uid>`）。**不展示/不臆造运行中或未知任务状态**；
  仅根据 `authUserProvider?.uid == account.uid` 标记「当前账号」徽标
  `account-active-badge-<uid>`。活跃账号没有切换按钮；非活跃账号提供「切换」按钮
  `account-switch-button-<uid>`。每个账号（含活跃）都有删除图标按钮
  `account-delete-button-<uid>`（tooltip「删除账号」）。
- **切换**：点非活跃账号「切换」→ `_switchingUid` 置位，目标按钮内 spinner、文本
  「切换中…」，全部切换/删除/添加/关闭按钮禁用（重复点击被入口 guard 忽略），
  `AuthController.switchAccount(uid)`。成功：`AuthController` 更新当前用户并重建
  所有仓库/控制器，弹层 `GoRouter.go('/files')` 回到新账号文件根目录、关闭弹层，
  SnackBar「已切换到 <displayName>」；侧栏/设置立即显示新用户与 UID。失败
  （如 Core 会话体检/网络拒绝 `CoreException`）：弹层保持打开，内联错误条
  `account-manager-error` 显示 `authErrorText`（优先 Core message），目标按钮恢复，
  原账号/徽标/列表/仓库缓存均不变（不触发失效或重载）。切换前若在嵌套文件夹或
  搜索中，`FilesController` 重建为根目录 loading，列表清空；`FilesPage` 监听状态
  重置时会清掉旧搜索框文字与待执行防抖，旧查询不会落到新账号。
- **添加账号**：点 `account-add-button` 推入 `LoginPage(addAccount: true)`（见上）。
  返回后弹层调用 `AuthController.reconcileAfterExternalAuth()` 对齐 Core 当前用户，
  并重读 `listAccountsForSwitch()` 刷新列表/活跃徽标。若新增登录使 active 改变：
  `AuthController._setAuthenticated` 已刷新所有缓存，弹层再 `go('/files')` 并提示
  「已添加账号 <name>，并切换到该账号」；若 active 未变但有返回用户则提示
  「已添加账号 <name>」。用户点返回取消：不新增、不改 active，弹层保留并刷新
  列表；添加页的 QR 轮询 Timer 随路由销毁取消（测试确认返回后不再轮询）。
- **删除**：
  - 点删除 → 确认对话框（`account-delete-confirm` / `account-delete-cancel`）：
    标题「删除账号？」、展示昵称的说明；若为当前活跃账号额外显示
    `account-delete-active-warning`（说明删除后会切到其他已保存账号，没有其他账号
    则回登录页）。确认后 `AuthController.deleteAccount(uid)`（不传 force）。
  - 成功且当前仍登录：重新拉取账号列表并刷新活跃徽标；删除非活跃账号时弹层保持
    打开、不动文件/传输数据；删除活跃账号且 Core 激活了另一个账号时更新当前用户、
    重建缓存、`go('/files')`、SnackBar「已切换到 <newActiveName>」；若 Core 返回
    无人登录（删掉最后一个/活跃账号且无其他账号）→ 清空提示、状态 `AsyncData(null)`，
    门禁切换到 LoginPage，不显示错误态。
  - `CoreException.code == 'conflict'`（Core 报告该账号有运行中任务）：弹出二次
    确认 `account-force-delete-confirm` / `account-force-delete-cancel`，标题「该账号
    仍有运行中的任务」，展示当前账号名与 Core 的冲突 message（
    `account-force-delete-detail`）。取消保持账号与列表不变；确认后调用
    `deleteAccount(uid, force: true)`，成功按上面的删除成功流程刷新。其他删除错误
    （或强删仍失败）显示内联 `account-manager-error`（Core message），账号保留。
- Fake 模式默认已登录示例账号（列表仅 `[demoAuthUser]`），打开弹层即可看到合法
  active 账号；传入 `additionalAccounts` 可脚本多账号、`runningTaskAccountUids`
  可脚本冲突强删、`switchAccountError` / `deleteAccountError` 可脚本失败。

#### 生产装配（`main.dart`）与演示模式开关

- [providers.dart](lib/data/providers.dart) 的 `demoDataEnabledProvider` 默认 `true`：
  `authRepositoryProvider` 默认 `FakeAuthRepository()`（已登录示例用户），
  `filesRepositoryProvider` / `transfersRepositoryProvider` /
  `offlineRepositoryProvider` 仍是 fake（离线为带演示任务的
  `FakeOfflineRepository`），所有既有 Widget 测试保持原样。
- [main.dart](lib/main.dart) 启动时 `RustLib.init()` + 准备
  `<app support>/core` 目录 + `await rust.initCore(homeDir: home)`，再创建
  `FfiCoreStatusRepository`；bridge 加载、目录准备与 `initCore` 成功时用
  `ProviderScope.overrides` 注入：
  `coreStatusRepositoryProvider → FfiCoreStatusRepository`、
  `authRepositoryProvider → FfiAuthRepository()`、
  `demoDataEnabledProvider → false`、
  `coreEventsSourceProvider → const FfiCoreEventsSource()`（真实事件源，仅此时启用；
  默认 `null` 不订阅）、
  `filesRepositoryProvider.overrideWith((Ref ref) => FfiFilesRepository())`、
  `transfersRepositoryProvider.overrideWith((Ref ref) => FfiTransfersRepository())`
  、`offlineRepositoryProvider.overrideWith((Ref ref) => FfiOfflineRepository())`
  （**工厂覆盖而非 `overrideWithValue`**：这样 `AuthController` 在账号切换/登录/
  活跃账号删除/登出后 `invalidate` 这些 provider 才会真正创建新仓库实例，旧
  `FfiFilesRepository` 的 fs_id↔path 进程内缓存随旧实例丢弃；`overrideWithValue`
  的固定单例无法清空该缓存；离线任务严格按 active 账号隔离，失效仓库/控制器
  后重新拉取，不残留旧账号列表）。
  `RustLib.init()`、目录准备或 `initCore` 抛错时返回
  `FfiCoreStatusRepository.unavailable(...)`（message 含 Core 的 message/code），
  `demoDataEnabledProvider` 保持 `true`，`coreEventsSourceProvider` 保持默认
  `null`（禁用事件订阅），认证/文件/传输/离线继续用 fake 作为回退，错误横幅可见。
- [core_status_banner.dart](lib/shared/widgets/core_status_banner.dart) 监听该 flag：
  演示模式显示可交互的「示例数据」场景菜单（行为不变）；真实数据模式隐藏菜单，
  改为不可交互的「实时数据」小标签（`ValueKey('live-data-chip')`），重连按钮保留。
- **无登录账号时的真实表现**：全新数据目录没有活跃账号，Core 的 `getCurrentUser`
  抛 `BridgeError(code: 'not_authenticated')`，`FfiAuthRepository.currentUser()`
  将其映射为 `null`，门禁直接显示 `LoginPage`（不构建 AppShell，因此不会先闪
  文件页的 `not_authenticated` 错误）；扫码或 Cookie 登录成功后进入 `/files`，
  文件/传输数据重新拉取。若 `getCurrentUser` 返回其它错误（如 `session_expired`、
  `not_ready`），门禁显示 `AuthErrorView` 的 Core message 与重试。未登录/无账号时
  `list(download)`（`getAllDownloadsMixed` 混合文件+文件夹）/ `list(upload)` 为空；
  登录后两者及上传创建均走真实 FFI（上传创建需要有效账号与网络）。真实的文件/
  下载/上传 FFI 仓库对未登录错误态的
  实现保持不变（仍由 `FfiFilesRepository` / `FfiTransfersRepository` 映射
  `CoreException`，供登录后的会话失效等场景使用）。
- **演示场景**（`demoDataEnabledProvider == true` 时）：状态横幅右侧「示例数据」菜单
  切换 `正常示例 / 空数据 / 加载失败`，切换会重建 `fakeBackendProvider`（文件与
  传输共享同一 fake backend，因此文件页下载会出现在传输页）；错误场景数据请求抛
  `DEMO_UNAVAILABLE`，展示可重试错误态。UI 测试 override
  `fakeLatencyProvider` / `fakeStatusDelayProvider` 为 0 获得确定性。

## 页面速览

- **登录 / 门禁**：未登录时全屏登录页（桌面双栏品牌卡 / 手机单列可滚动）、扫码与
  Cookie 双 Tab、二维码加载/过期/失败占位、每 2 秒串行轮询与刷新、剪贴板粘贴、
  提交 loading 与 Core 错误条、预热异常提示条；已登录进入 AppShell，设置页账号
  分区与侧栏账号卡显示当前用户，退出登录带确认对话框；侧栏账号卡（展开侧栏/图标栏
  头像）与设置页「切换账号」按钮打开账号管理底部弹层，可查看全部已保存账号与
  当前活跃徽标、切换、添加（扫码/Cookie add 模式）或删除（活跃账号二次说明、
  运行中任务冲突强删确认）。
- **文件**：面包屑（可回任意上级）、220ms 防抖搜索（跨目录，结果带所在目录）、
  `ListView.builder + itemExtent` 虚拟化列表、多选（桌面悬停复选框、单击选中、
  双击打开文件夹、Ctrl/Shift 多选；移动长按进入多选）、桌面工具栏（下载 / 重命名 /
  删除 / 新建文件夹 / 刷新）、页面头部「上传」入口（桌面文字按钮 / 手机图标按钮；
  底部面板选择本地文件多选或文件夹并显示当前目标目录）、悬停快捷操作、右键菜单、重命名/新建/删除对话框、
  加载骨架、目录/搜索空态、错误重试、移动吸底操作栏（下载 / 删除 / 取消）。
  宽屏右栏显示目录统计或单文件详情。
- **传输**：下载/上传分段 Tab（URL 可直达 `/transfers/downloads|uploads`）、
  下载列表为 Core `getAllDownloadsMixed` 的文件 + 文件夹混合任务（保持
  created_at 倒序，不分区分组；Tab 个数与运行中角标包含文件夹任务，scanning/
  downloading 计入 running），上传仍为真实 `listUploads`。任务卡片显示状态胶囊、
  进度条与百分比、已传/总量、速度、保存/上传位置、失败原因；**文件夹卡片**额外
  使用文件夹图标与「文件夹」徽标，位置显示「网盘文件夹 · remotePath」，聚合
  已下载/总大小与速度，显示「x / y 个文件」，扫描中显示「正在扫描… · 当前目录」
  （`scanCompleted=false` 时 running 也视为扫描中；暂停/失败/完成不显示扫描），
  失败原因 `error` 优先、否则 `failureReason` 本地化（`account_deleted` → 「所属
  账号已删除，无法继续下载」，`cancelled` 兜底 → 「已取消」，未知原样）。真实
  文件任务沿用旧单文件 FFI 操作；文件夹任务：running 暂停→`pauseFolderDownload`、
  paused 继续→`resumeFolderDownload`、failed 重试→`resumeFolderDownload`（清错
  后乐观 running）、completed/failed 移除→确认对话框「取消文件夹下载？」（说明
  已下载文件会保留）→`cancelFolderDownload(deleteFiles: false)` 并移除记录，成功
  SnackBar 明确「已取消文件夹下载…，已下载的文件已保留」；文件移除仍无确认并走
  `deleteDownload`。folder 控制失败（Core `internal` / `CoreException`）SnackBar
  原样展示诊断、不修改任务；队列概览与运行速度按状态/速度统计（包含文件夹），
  空态引导、错误重试、上传空态引导回文件页。任务列表随 Core 事件（`download`/
  `folder` 等）在 400ms 窗口内自动静默刷新（保留当前列表、不闪骨架、不因刷新失败
  进入错误态；文件夹进度/文件计数更新依赖这些事件或下一次列表加载）。
- **设置**：外观（跟随系统/浅色/深色，带说明）、语言（系统/中文/English）、
  关于（版本、Core 版本占位、通信方式、阶段、开源许可）。
- **离线下载**（`/offline`）：真实 CloudDl 页面。桌面页头「刷新 / 添加任务」、
  手机图标按钮；骨架首载/重建不闪旧数据、空态引导、错误态 Core message + 重试、
  下拉刷新与按钮刷新（Core refresh 语义）、列表懒构建任务卡片（名称、状态胶囊、
  大小/已下载/百分比/进度条或大小未知、保存路径、截断源链接 + Tooltip、创建时间）、
  进行中「取消任务」、终态「删除记录」确认对话框、清空记录确认、操作 loading/
  禁用防重复/失败保留列表并提示；「添加离线下载任务」对话框（源链接必填并校验
  HTTP(S)/magnet/ed2k、保存路径默认 `/` 且必须以 `/` 开头、自动下载固定关闭说明、
  提交 loading、失败保留输入并显示 Core message、半成功仍刷新列表）；监听
  `cloud_dl` 事件 400ms 合并静默刷新。桌面 1440 宽屏内容最大 1120 居中，手机
  400×860 布局与对话框无溢出。
- **转存与分享 / 自动备份 / 分享同步**：统一但各有配色与图标的占位页（说明、
  计划能力、即将接入 Core、去文件页/查看全部功能）；桌面由侧边栏直接进入，移动
  经 `/more` 枢纽（枢纽中的「离线下载」卡片仍与其它自动化域并列，点击进入上述
  真实页面）。

## Windows 桌面集成（托盘 / 窗口记忆 / 单实例 / 开机自启）

真实 Windows 桌面启动（`main.dart` 中 `!kIsWeb && Platform.isWindows`）时，应用在
Flutter 首帧前装配桌面壳层；Android、Web 与 `flutter test` 不进入该分支。

### 模块与依赖

| 依赖 | 版本 | 用途 |
| --- | --- | --- |
| `window_manager` | ^0.5.2（现有） | 窗口尺寸/最小尺寸/位置/最大化、关闭拦截、隐藏与恢复 |
| `tray_manager` | ^0.5.3（现有） | 托盘图标（`assets/tray.ico`，由 `windows/runner/resources/app_icon.ico` 复制）与右键菜单 |
| `screen_retriever` | ^0.2.2（改为直接依赖，原先经 window_manager 传递） | 读取各显示器工作区，校验/夹取恢复的窗口位置 |
| `windows_single_instance` | ^1.2.0（新增） | 原生命名互斥体 + 命名管道单实例；第二实例通知主实例并退出 |
| `win32_registry` | ^3.0.3（新增） | 读写当前用户 `Run` 启动项（见「开机自启」） |

`pubspec.yaml` 新增 `assets: [assets/tray.ico]`；`flutter pub get` 自动重新生成
`windows/flutter/generated_plugins.cmake` / `generated_plugin_registrant.cc`（新增
`windows_single_instance` 插件注册）。Debug 构建产物已确认
`windows_single_instance_plugin.dll` 与 `data/flutter_assets/assets/tray.ico` 被打包。

分层与测试隔离（`lib/core/desktop/`）：

- `desktop_shell_controller.dart`：`DesktopShellController` 纯 Dart 编排（初始化顺序、
  关闭→隐藏/退出决策、退出清理、防抖持久化、退出前 flush、托盘标签更新、自启开关），
  所有原生调用经 `desktop_platform.dart` 的 `DesktopPlatform` 接口。
- `windows_desktop_platform.dart`：真实 Windows 实现，封装 window_manager /
  tray_manager / screen_retriever，`events` 流把原生回调转成 `DesktopShellEvent`。
- `windows_auto_start.dart`：`AutoStartService` 与 `WindowsRegistryAutoStart`。
- `windows_single_instance.dart`：`SingleInstanceGate` 与 `WindowsSingleInstanceGate`。
- `window_state.dart`：`DesktopWindowState` / `WindowBounds` JSON、`resolveWindowPlacement`
  纯函数、`FileWindowStateStore` / `InMemoryWindowStateStore`。
- `desktop_providers.dart`：`desktopShellControllerProvider` 默认 `null`；`main()` 真实
  桌面启动成功才 override 为实际 controller，设置页据此决定是否显示「桌面」分区。
- 测试只构造 controller + `test/helpers/fake_desktop_platform.dart`（记录调用、注入
  失败/延迟、推送原生事件），不创建真实窗口/托盘，不写注册表；旧 154 个测试零改动。

### 窗口体验

- 首次启动：1280×820 逻辑像素、最小 1000×680、主显示器工作区居中（本机主工作区
  1707×912 下为逻辑 (214,46)）、标题 `BaiduPCS`，保留系统原生标题栏/按钮。
- 记忆：`%APPDATA%\com.baidupcs\BaiduPCS\window_state.json`（与
  `ui_preferences.json` 同目录，不写工作目录），内容
  `{version:1, normalBounds:{left,top,width,height}, maximized}`。最大化时保留最大化前
  的 normal bounds；最小化时的窗口矩形不会覆盖 normal bounds。恢复时夹取到仍可见的
  显示器工作区（要求至少可见 160×96），小于最小尺寸则抬到最小尺寸，大于工作区则夹到
  工作区；保存位置已不在当前显示器（如外接屏断开）或完全不可见时回退到主工作区居中
  的默认尺寸；没有显示器信息时保留尺寸并让系统居中。正常布局最大化/还原/最小化不覆盖
  已记住的普通尺寸。
- 保存时机：用户拖动/缩放（window_manager 的 `move/resize/moved/resized` 事件）与
  最大化/还原触发 450ms 防抖保存；关闭到托盘/退出前立即 flush 当前放置（取消待执行
  防抖，串行化写入避免旧状态覆盖新状态）。窗口被程序性移动而未产生 window_manager
  事件时，也会在下一次关闭到托盘或退出时被 flush 保存。
- 首帧修正：Flutter Windows runner 原本在首帧 `ShowWindow(SW_SHOWNORMAL)`，会把启动时
  已恢复的最大化窗口还原为普通大小；`windows/runner/win32_window.cpp` 的
  `Win32Window::Show()` 改为 `SW_SHOW`（按当前状态显示/激活），启动恢复最大化才能保持
  （进程级冒烟已验证）。

### 托盘与关闭行为

- 托盘图标：`assets/tray.ico`（`tray_manager` 相对 `data/flutter_assets` 解析）；tooltip
  与菜单项来自 `AppStrings`（「显示主窗口 / 退出应用」；英文 `Show main window /
  Quit BaiduPCS`），切换界面语言时通过 `app.dart` 的 `localePreferenceProvider` 监听
  即时更新菜单/tooltip。
- 交互：左键点击托盘图标恢复并聚焦窗口（隐藏/最小化时先恢复）；右键弹出菜单；
  「显示主窗口」恢复并聚焦；「退出应用」真正退出。
- 关闭到托盘：偏好 `closeToTray` 默认 **true**。开启时点击关闭按钮/Alt+F4：先 flush
  窗口状态再 `hide()`，进程、托盘与 Core 继续运行。设置页关闭该开关后**立即生效**
  （下一次关闭请求直接退出，无需重启），并持久化到 `ui_preferences.json`。
- 真正退出流程（托盘「退出应用」或 `closeToTray=false` 的关闭）：置 `_quitting` 防止
  重入 → flush 窗口状态 → 取消事件订阅 → `trayManager.destroy()` 移除托盘图标 →
  `setPreventClose(false)` 后 `windowManager.close()` 走正常 `WM_CLOSE` 路径销毁窗口，
  进程以退出码 0 结束。**踩坑记录**：最初直接 `windowManager.destroy()`
  （`PostQuitMessage`），在本机 Flutter 3.44.6 Debug 构建中会在 `flutter_windows.dll`
  的引擎析构阶段以 `0xC0000005` / `0xC000041D` 崩溃（窗口销毁挂起、Application Error
  事件）；改为正常关闭窗口路径后退出码 0、无崩溃事件、托盘图标移除。
- 降级：托盘创建失败（如资源缺失）时 `isTrayAvailable=false`、解除关闭拦截并记录日志，
  此后关闭窗口直接走退出流程，不会让窗口隐藏后无法找回。

### 单实例

- `main()` 在加载偏好、初始化 Core/窗口/托盘**之前**调用
  `WindowsSingleInstanceGate.acquire`（`windows_single_instance` 1.2.0；互斥体名/管道名
  `BaiduPCS-Rust-Desktop`）。第一实例持有命名互斥体并启动命名管道读取 isolate；第二实例
  把启动参数写入管道、触发第一实例的 `onSecondWindow` → `controller.handleSecondInstance`
  → 恢复/显示并聚焦主窗口（隐藏到托盘时同样恢复；原生 `bringToFront` + Dart 侧
  `show()/focus()` 双保险），随后在 `main()` 中 `exit(0)`，**不会**创建托盘、加载偏好或
  启动 Core。
- 为什么显式 `exit(0)`：Windows runner 的消息循环不会因 Dart `main()` 返回而结束；库
  默认的 `exit(0)` 改为可捕获的信号，由 `main()` 显式退出（退出码 0）。
- 互斥体由进程持有、进程结束由系统释放，不写锁文件、不留下僵尸锁；管道尚未就绪的短暂
  启动竞态会重试（6×120ms），仍不可达则按第二实例退出而不叠出第二个托盘；
  `MissingPluginException` 时降级为正常启动（仅记录，不阻塞）。二次启动传入的参数目前
  只用于触发激活，尚未做深链/文件打开等分发。

### 开机自启

- 未能直接使用 `launch_at_startup`：0.6.0 要求 Flutter ≥ 3.50（本机 3.44.6）；0.5.1 依赖
  `win32_registry ^2.0.0` → `win32 ^5.x`，与本应用 `file_picker` 的 Windows 实现所需的
  `win32 6.4.0` 冲突。因此用 `win32_registry ^3.0.3` 实现等价逻辑
  （`WindowsRegistryAutoStart`，经 `AutoStartService` 注入）：在当前用户
  `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` 写字符串值 `BaiduPCS` = 当前
  `Platform.resolvedExecutable` 绝对路径，并在
  `...\Explorer\StartupApproved\Run` 写 12 字节 `02 00 ...` 标记启用；关闭时删除这两个
  值。只操作 HKCU，无需管理员权限。
- 应用启动时按持久化的 `launchAtStartup` 同步注册表（开启则写入当前 exe 路径、覆盖旧
  路径；关闭则删除）。设置页开关切换时**先调用原生服务**：成功才持久化偏好并更新开关；
  失败（返回 false/抛错）保持原偏好与开关位置，并 SnackBar 提示「无法更新开机自启设置，
  请检查系统权限后重试。」，可重试。单元/Widget 测试只注入 fake `DesktopPlatform`，
  不触碰真实注册表。

### 设置页「桌面」分区

- 位于「外观/语言」与「关于」之间；仅在 `desktopShellControllerProvider != null` 时渲染
  （真实 Windows 桌面启动成功，或测试注入 fake）。两个 `Switch`：
  `settings-close-to-tray`（关闭窗口时最小化到托盘）与 `settings-launch-at-startup`
  （开机自启，带忙碌态与失败回滚），下方有窗口记忆/再次启动激活已有窗口的说明；中英
  双语（`AppStrings` 新增 `settingsDesktop`、`desktopCloseToTray*`、`tray*` 等文案）。
- 托盘菜单与 tooltip 的语言跟随 `localePreference`；真实桌面切换语言后菜单即时更新。

### 进程级冒烟（Debug 构建，2026-12-17，本机 150% DPI / 1707×912 主工作区）

用 PowerShell + Win32 P/Invoke 启动 `build\windows\x64\runner\Debug\baidupcs_app.exe`，
**44 项检查全部通过**（窗口/托盘/单实例/退出/注册表/崩溃日志）：

- 初始窗口物理像素 `321,69,1920×1230`（= 逻辑 `214,46,1280×820`，居中）；
  `Shell_NotifyIconGetRect` 成功返回托盘图标矩形。
- 移动/缩放为物理 `90,60,1560×1050`（逻辑 `60,40,1040×700`）→ `WM_CLOSE` 后窗口隐藏、
  进程存活、托盘图标仍在，`window_state.json` 写入该 normal bounds 且 `maximized:false`。
- 托盘左键回调（`WM_USER+1` + `WM_LBUTTONUP`）→ 窗口恢复可见且保持移动后的 bounds；
  再次隐藏后发送托盘菜单命令 `WM_COMMAND 1024`（显示主窗口）→ 窗口可见。
- 再次启动 exe → 第二进程约 0.7s 内以退出码 0 结束，仅剩主进程；隐藏后再次启动 → 主窗口
  恢复可见且成为前台窗口（`GetForegroundWindow`）；两次都只有一个 `baidupcs_app` 进程。
- 托盘「退出应用」（`WM_COMMAND 1026`）→ 退出码 0、无残留进程、托盘图标已移除
  （`Shell_NotifyIconGetRect` 返回失败）；退出前窗口放置已 flush。
- 重启 → 位置/大小恢复为 `60,40,1040×700`；最大化 → 保存 `maximized:true` 且 normal
  bounds 保留；重启 → 仍最大化（`IsZoomed`、`showCmd=3`、normal 仍为移动后的 bounds）；
  还原 → 保存 `maximized:false`。
- `closeToTray=false + launchAtStartup=true` 启动 → `HKCU\...\Run\BaiduPCS` 等于当前 exe
  路径、`StartupApproved\Run\BaiduPCS` = `02-00-...`（12 字节）；`WM_CLOSE` 直接退出码 0
  且窗口放置仍被 flush。`launchAtStartup=false` 重启 → 两处注册表值均被删除；
  `closeToTray=true` 时关闭又隐藏、托盘退出正常。
- 全程 Application Error（Id 1000）0 条；结束后无 `baidupcs_app` 进程；测试产生的
  `ui_preferences.json`、`window_state.json` 与注册表值均已清理并恢复原状。

### 手工验证步骤

1. `cd app && flutter run -d windows`：首次应居中 1280×820；拖动/缩放后点击关闭 → 窗口
   消失、进程与托盘图标保留；托盘左键 → 按上次位置恢复；右键 →「显示主窗口 / 退出应用」；
   退出应用 → 进程结束、托盘图标消失。
2. 重启 → 恢复上次位置/大小；最大化后退出再启动 → 仍最大化，还原后回到之前的普通尺寸。
3. 应用运行中再次执行 exe → 新进程很快退出，已有窗口被激活到前台（即使此前隐藏到托盘）。
4. 设置 → 桌面：关闭「关闭窗口时最小化到托盘」→ 点关闭按钮直接退出（无需重启）；重开
   后恢复关闭到托盘。切换「开机自启」→ `reg query
   HKCU\Software\Microsoft\Windows\CurrentVersion\Run /v BaiduPCS` 应有当前 exe 路径；
   关闭后再查应消失。切换界面语言 → 托盘右键菜单文案应随之变化。
5. 数据位置：`%APPDATA%\com.baidupcs\BaiduPCS\ui_preferences.json`（主题/语言/桌面偏好）
   与同目录 `window_state.json`（窗口放置）。

### 未做 / 未验证

- 本节写于桌面集成第一阶段。任务栏进度、拖拽上传与 Inno Setup 安装包已在
  「Windows 桌面体验二阶段」完成并验证；系统通知（下载完成提醒等）已在后续轮次实现，
  见文末「Windows 桌面系统通知（最新）」。任务栏缩略图按钮/托盘气泡、全局快捷键、
  文件预览、自动更新、代码签名仍未做。
- 真实鼠标右键弹出菜单并用鼠标/键盘选择菜单项未自动化；进程级冒烟通过向主窗口
  `PostMessage` 托盘回调消息（`WM_USER+1` 左键、`WM_COMMAND` 菜单项 id）验证了
  「原生消息 → tray_manager → Dart 菜单项 → 行为」的完整接线。多显示器热插拔、运行中
  切换 DPI 等由纯函数/单元测试覆盖，未做真机手工矩阵。
- Android 未重新构建/实机验证；桌面原生代码由 `Platform.isWindows` 守卫，Android 启动
  不进入该分支，也不调用任何桌面插件平台通道（纯 Dart 单测与 Widget 测试同样不调用）。

## 测试

> 注：本节的 291 为较早轮次的历史明细；后续各最新章节与最新总数见文末
> 「Windows 桌面体验二阶段（最新）」——当前 `flutter test --no-pub` 为 **468 passed**。

`flutter test` 共 **291** 个用例（该轮全部通过）：此前 267 个（底座页面/主题/表单、
FFI 数据层与真实模式 UI、Core 状态仓库、认证层、上传发起、传输页交互与事件刷新、
60 个 Windows 桌面集成测试、19 个多账号管理与缓存隔离测试、34 个离线下载测试）
全部保留；随下载列表来源切换，仅 `test/ffi_transfers_repository_test.dart` 中
原注入 `listDownloads` 的下载列表/批量创建用例改为注入混合源
`getAllDownloadsMixed`，并更新「文件夹任务不返回」的旧期望为「返回文件+文件夹
混合任务（文件夹任务计入结果）」（`test/navigation_test.dart` 的离线真实页面断言
沿用上轮更新）；传输仓库测试替身补充可选 `isFolder` 参数。本轮新增 **24** 个
文件夹下载测试：`test/ffi_mixed_downloads_test.dart` 16 个 +
`test/folder_downloads_test.dart` 8 个。
全部只注入 fake API 函数、fake 仓库、fake 事件源或 fake `DesktopPlatform`，**不加载
原生 Rust 库，也不调用 window_manager / tray_manager / 注册表的平台通道**：

| 文件 | 覆盖 |
| --- | --- |
| `test/navigation_test.dart` | 桌面侧栏遍历全部功能域、图标栏、直接路由与重定向、NotFound、移动底栏 + More 枢纽、Core 横幅 初始化→已连接→重连；`/offline` 断言已更新为真实 `offline-page` 与演示任务卡片（其余占位域断言不变） |
| `test/theme_test.dart` | 设置页切换 浅色/深色/跟随系统 并校验亮度与持久化、持久化深色+英文首帧生效、切换语言即时生效与持久化 |
| `test/files_page_test.dart` | 样例展示/双击进目录/面包屑返回、搜索防抖与清除/空结果、悬停多选 + 工具栏下载联动传输列表、右键重命名、删除确认、新建文件夹、骨架与演示场景（空/错/恢复）、移动长按多选/吸底栏下载/点击开目录、移动搜索空态 |
| `test/transfers_page_test.dart` | 下载页暂停/继续/重试/移除与进度、速度、徽标联动；Tab 切换路由与上传任务控制；空/错/恢复；移动端任务控制 |
| `test/formatters_test.dart` | 字节/速度/百分比/时间格式与 `AppPreferences` JSON 往返、非法值回退 |
| `test/ffi_core_status_repository_test.dart` | FFI 层：注入 init 连接/版本、桥接错误映射与重连、启动不可用错误态（Lead 维护） |
| `test/ffi_mappers_test.dart` | 扩展名→FileKind、远端路径规范化/父子拼接、`localBaseName`（Windows `\`/POSIX `/`、末尾分隔符、盘符根）、BigInt 安全转换、FileItemDto→FileEntry（originalName、时区/时间戳、大 fsId）、下载与上传（8 种状态、DTO 字段）映射、BridgeError→CoreException、guardFfi |
| `test/ffi_files_repository_test.dart` | FfiFilesRepository：root/fs_id/绝对路径三种 folderId、id↔path 缓存与面包屑 fs_id、搜索父目录、重命名成功/失败/缓存跟随、删除部分失败与缓存驱逐、新建目录路径拼接与缓存、not_authenticated/session_expired/未知 id/未知文件夹错误 |
| `test/ffi_transfers_repository_test.dart` | FfiTransfersRepository：混合下载列表（`getAllDownloadsMixed`）文件/文件夹状态与 DTO 映射、BigInt 截断、文件和上传的暂停/继续/重试/移除分派（上传 retry→resumeUpload、remove→deleteUpload）、上传 BridgeError 映射、enqueueDownloads 参数/目录/混合来源/文件和文件夹 ID 过滤/文件夹任务返回/失败策略、enqueueUploadFiles 远端路径/去重/参数/部分与全部失败/空输入/根目录无双斜杠、enqueueFolderUpload 参数/scanTaskId/失败/空 ID、下载目录回退 |
| `test/ffi_mixed_downloads_test.dart` | 16 个：`downloadFolderStatusToTransferStatus` scanning/downloading→running、paused/completed/failed/cancelled/未知映射及 `isScanning` 仅 active；`mapMixedDownloadItem` 文件旧语义 + createdAt/completedAt、下载中文件夹聚合计数/速度/文件计数/扫描元数据、扫描中文件夹与暂停扫描状态；failed 的 error 优先/ failureReason 回退与 trim/未知原因原样；cancelled 映射 failed + cancelled 原因且不为 running；未知/空/大小写/空白 kind 容错；BigInt 字节/速度/文件计数截断与无效时间戳；旧 `mapDownloadTask` 回归；`FfiTransfersRepository.list(download)` 调用 `getAllDownloadsMixed(null)` 保持 Core 顺序并跳过未知 kind；文件与文件夹暂停/继续/重试/移除分派到各自 FFI、文件夹 `isFolder` 显式/最近列表缓存两种识别路径、乐观结果保留元数据/重试清错、无缓存占位、folder 调用 `deleteFiles:false`；folder internal BridgeError→CoreException 诊断文案与 retryable、非桥接异常透传；FakeBackend 默认种子不变（无文件夹）、`extraTasks` opt-in 在最前、FakeTransfersRepository 文件夹暂停/继续/试错重试保留聚合进度且清错、移除、文件重试仍归零 |
| `test/folder_downloads_test.dart` | 8 个 Widget 测试（真实 `FfiTransfersRepository` + 注入 folder FFI 闭包 + `FakeCoreEventsSource`）：Downloads Tab 混排文件/文件夹保持 Core 顺序与文件夹图标/徽标/聚合进度/速度/文件计数/扫描中文案/本地化失败原因/重试+移除按钮、文件卡片原样；运行数量角标含 running 文件夹且 Tab 数含文件夹；文件夹暂停→`pauseFolderDownload`、继续→`resumeFolderDownload`（乐观状态，不主动 list），`folder` 事件 400ms 合并一次静默刷新更新聚合进度/文件计数/速度且不闪骨架；failed 文件夹重试→`resumeFolderDownload` 失败 SnackBar 原样 Core internal message 并保留失败卡/错误、成功后清错转 running；error 优先于 failureReason、未知原因原样、cancelled 显示失败/已取消且不为 running；完成文件夹移除确认对话框（保留已下载文件文案）取消/确认→`cancelFolderDownload(deleteFiles:false)`+SnackBar、失败保留卡片、文件移除仍走旧 `deleteDownload` 无文件夹确认框；暂停失败提示并保留 running、重试成功；混排中文件暂停/继续仍走旧 FFI；手机 400×860 长文件夹名/扫描进度/失败原因/取消对话框无溢出 |
| `test/demo_mode_test.dart` | `demoDataEnabledProvider=false` 隐藏示例菜单并显示实时数据标签（桌面与手机宽度）；真实 FfiFilesRepository 返回 not_authenticated 时文件页展示 Core 错误态与重试 |
| `test/ffi_auth_repository_test.dart` | FfiAuthRepository：AuthUserDto 映射与大 UID/配额截断、`not_authenticated→null` 与其它 BridgeError、二维码会话/状态/poll 参数与未知状态、Cookie 登录 message/错误、logout、账号列表映射、switch/delete 的 BigInt UID 校验与 force 透传 |
| `test/auth_models_test.dart` | AuthUser displayName/initial/VIP/用量、base64 与 data URI 解码及非法载荷、QrLoginStatus 终态、预热文案识别、FakeAuthRepository 默认登录/延迟/QR 序列/刷新游标/并发计数/错误开关/Cookie/账号切换删除 |
| `test/auth_flow_test.dart` | 门禁 loading/错误重试/未登录 LoginPage；QR waiting→scanned→success 进主界面并停轮询、过期停轮询与刷新新会话、failed 原因、启动失败重试、非法二维码占位与 data URI 渲染、慢轮询不重叠、切 Tab 取消 Timer；Cookie 空校验/粘贴/失败重试/loading/成功/预热提示条；侧栏与设置账号区（头像/VIP/UID/存储/退出确认取消与确认）、退出后 Cookie 重登回 /files 并重新拉取文件与传输、手机 400×860 与 360×640 布局、英文深色布局 |
| `test/upload_flow_test.dart` | 文件页上传入口（桌面按钮 / 手机图标）与来源底部面板；进入子目录上传多文件→`remotePathForFolder` 目标目录、逐个创建、同目录展示与上传 Tab 刷新出新任务；根目录单斜杠与单数提示；选择文件夹→`enqueueFolderUpload` 参数与占位任务；扫描启动失败显示 Core message；部分失败成功/失败数量与 Core message；全失败结果与抛出的 CoreException；创建中按钮禁用/防重复触发/完成后恢复；取消选择静默恢复；手机上传并入上传 Tab；真实 `FfiTransfersRepository` 注入 fake 上传 FFI 后传输页列出上传任务并暂停/继续/重试/移除 |
| `test/core_events_test.dart` | `CoreEvent` 分类、`lagged.skipped` 安全解析（非法/负数/字符串）；`mapCoreEventDto` 心跳过滤（含大小写/空白）、字段映射、`seq` BigInt 安全截断、未知事件/坏 payload 不崩；`FfiCoreEventsSource` 注入订阅过滤心跳/转发/取消后不再收到/错误传播；`FakeCoreEventsSource` 订阅计数与关闭；`CoreEventsFeed` 广播与纵深心跳过滤、上游错误/正常 done/同步 `watch()` 抛错 → `status`(reconnecting/lastError/reconnectAttempts) → 定时重连成功 → 合成 `resync` 且原监听者继续收事件、`reconnectNow()` 立即重连、`dispose` 取消重连 timer 与上游订阅且无事件外泄、null 源 disabled 无定时器 |
| `test/transfer_events_test.dart` | `TransferListController` 静默刷新：下载 progress 事件后旧进度保留至刷新完成（无 `SkeletonBox`/错误态）→更新为新进度；12 条高频 progress 在 400ms 窗口内仅 1 次 `list`、窗口末尾合并 progress+completed 终态并更新 UI；`upload/scan` 只刷新上传、`download/folder` 只刷新下载、`transfer/account/backup/cloud_dl/share_sync/未知` 与心跳忽略；`lagged`/`resync` 立即刷新两边并取消待执行窗口（不重复刷新）；持久失败保留旧列表与进度、不显示错误/骨架、恢复后正常更新；首次加载失败仍显示错误态且事件不触发拉取、重试成功后恢复；旧静默刷新在途时 pause 的结果不被过期快照回滚；pause 在途时事件刷新被延后、操作完成后刷新操作后快照；两 kind 共享一条上游订阅、卸载 App 后取消且不再刷新；`ProviderContainer` 仅监听一个 kind 时另一个 kind 不订阅/不刷新、监听全部移除后自动释放 |
| `test/window_placement_test.dart` | 24 个纯单测：首次居中 1280×820、恢复保存位置与最大化、部分离屏夹取、过小抬到最小尺寸、过大夹到工作区、副屏/跨双屏、副屏断开回退、可见面积过小回退、无显示器信息保留尺寸并委托居中、无效工作区忽略；`WindowBounds`/`DesktopWindowState` JSON 宽容解析；`InMemory`/`FileWindowStateStore` 往返、损坏文件回退、目录失败吞错 |
| `test/desktop_preferences_test.dart` | 8 个：`closeToTray` 默认 true / `launchAtStartup` 默认 false、JSON 往返、旧 JSON 默认值、非法值回退、`copyWith`；`PreferencesController` 持久化两个桌面偏好并保留主题/语言、重复设置不重复写；中英桌面/托盘文案；托盘标签语言解析（显式偏好优先、系统语言中文优先回退） |
| `test/desktop_shell_controller_test.dart` | 20 个：初始化恢复放置/标题/关闭拦截/托盘标签、首次居中、显示器查询失败回退、窗口初始化失败传播并取消订阅；关闭→隐藏并保存、运行中关闭关闭到托盘立即改走退出、托盘退出、托盘不可用降级；托盘点击/二次启动显示聚焦、启动中二次启动延后回放、初始化前激活延后；显示/隐藏失败日志；移动/缩放/最大化事件防抖合并、退出立即 flush 并取消防抖、`dispose` 停定时器、持久化失败日志；自启成功/失败/抛错、托盘标签仅在托盘存在时更新 |
| `test/settings_desktop_test.dart` | 8 个 Widget 测试：未注入 controller 时不显示桌面分区；注入后两个开关与说明位于外观与关于之间；关闭到托盘切换持久化+立即生效（false→关闭退出、true→隐藏）；开机自启切换调用 fake 平台并持久化/回显、取消回滚；平台失败时开关不变、显示错误 SnackBar、可重试成功；英文文案与切换语言时托盘标签更新；窄窗口（420×820）滚动后开关可用 |
| `test/account_manager_test.dart` | 19 个：FakeAuthRepository 脚本（switchDelay/失败保留活跃账号、`runningTaskAccountUids` 冲突→force 成功、`listAccountsError`、`deleteAttempts`/`switchedUids`、QR `addAccount` 实参记录）；真实 `FfiFilesRepository` 两个实例不共享 fs_id↔path 缓存（新实例查旧 fs_id → `not_found`，各自列目录后互不污染）；通过 `overrideWith` 工厂探针验证切换账号成功（弹层关闭、SnackBar、侧栏/设置当前用户与 UID 更新、`go('/files')` 根目录、旧仓库 `onDispose` 且不再被调用、新仓库/新列表与新上传下载数据、共享事件流仍仅 1 条订阅）、嵌套文件夹+搜索结果在切换后重置为根目录且清空搜索框、登录/登出重建新仓库不复用旧缓存实例；弹层桌面侧栏展开列表（头像/昵称/用户名/VIP/UID/仅活跃账号有当前徽标与无切换按钮）、960 图标栏 tooltip 与设置页入口、手机 400×860 无溢出布局并用设置入口切换；切换 loading spinner 与重复点击/删除/添加/关闭全部禁用、成功后提示并更新；切换失败显示 Core message 且账号/徽标/仓库与列表调用数不变、可重试；添加账号页标题/返回按钮、QR 轮询 `addAccount=true` 成功后返回弹层新账号 active 且工厂探针确认缓存重建与 `/files` 根目录、返回取消不新增且 2s Timer 不再轮询、Cookie 添加成功按现有登录语义返回；删除非活跃账号不 delete force、活跃账号带当前登录警告并切到新活跃账号、删除最后一个活跃账号回 LoginPage 无错误态、冲突取消保留/确认以 `force=true` 删除、其它删除错误内联展示并保留账号 |
| `test/offline_repository_test.dart` | 14 个：`OfflineTaskStatus` 0/1/2–6/7/未知码分类及 active/canCancel/canDelete；`mapCloudDlTask` 全字段、BigInt 字节/时间戳截断、无效时间→null、`progress`（大小未知/0..1/已完成 100%）、`displayName` 回退（HTTP 文件名、magnet dn、ed2k 文件名、保存路径末段、空）、`displaySavePath`；`FfiOfflineRepository` list vs refresh 分派与映射、add 参数（autoDownload=false/localDownloadPath=null/askDownloadPath=false/uid=null）及 taskId 返回、cancel/delete/clear 参数与 success/message/清理数映射、所有方法 BridgeError→CoreException 保 code/message/retryable、非桥接异常透传、invalid_argument/not_found/internal 文案保留；`FakeOfflineRepository` 默认 4 状态任务/空列表构造、各操作状态变化与计数/参数记录、add 前置失败不改列表、半成功先插入再抛、refreshError/一次性 result override/各操作错误脚本 |
| `test/offline_page_test.dart` | 20 个 Widget 测试：桌面渲染头/刷新/添加/任务数/清空、4 个演示任务的名称/状态胶囊（优先 statusText）/大小/百分比/进度条/路径/完整源链接/创建时间、仅进行中可取消且终态可删除；statusText 空时本地化回退（进行中/已完成/失败/已取消/未知状态）与未知状态可删除不可取消；初始 loading 骨架、provider 失效重建时骨架隐藏旧任务后显示新列表；空态 CTA 与页头添加打开对话框；首载 Core 错误 + 重试恢复、无快照刷新禁用；刷新按钮 Core refresh 语义/loading 禁用/重复点击忽略/动作按钮同时禁用；下拉刷新触发 refresh 并显示新任务、刷新失败保留旧列表 + SnackBar；添加对话框空/非法源链接/无效 HTTP/HTTPS/相对路径校验与规范化、magnet/ed2k 接受、空路径回退 `/`、新任务大小未知无进度条；添加失败保留输入显示 Core message、编辑清除错误后重试成功、pending 禁用字段/按钮防重复；半成功 Core 错误原样显示 + 保留输入 + 列表已刷新出新任务；取消 loading/防重复/成功后变已取消并可删除 + SnackBar、`success=false`/异常保留 running；删除确认取消/确认移除 + SnackBar、业务失败/异常保留任务；清空确认取消/失败保留/成功清空进空态与 SnackBar；手机 400×860 无溢出与 dialog 提交；`cloud_dl` 事件 400ms 合并一次 list、无关类别/心跳忽略、`lagged` 立即刷新、卸载后取消订阅不再刷新；切账号与登出重登经 `overrideWith` 工厂探针验证旧离线仓库释放、新仓库重新拉取且只显示新账号/新会话任务 |

测试辅助 [test/helpers/test_app.dart](test/helpers/test_app.dart) 用真实 App、
真实路由、真实主题与 fake 仓库（零延迟、中文测试环境；`authRepositoryProvider`
默认 fake 已登录示例用户，旧测试无需改动；可用 `overrides` 注入未登录/脚本化
AuthRepository）。事件源默认 `coreEventsSourceProvider == null`（禁用，不加载
原生事件流），自动刷新测试通过 override 注入 `FakeCoreEventsSource`；通过
`tester.view.physicalSize` 控制逻辑窗口尺寸，模拟 1440×900 桌面、960×800
图标栏与 400×860 手机。桌面集成测试使用 [test/helpers/fake_desktop_platform.dart](test/helpers/fake_desktop_platform.dart)
（内存 `DesktopPlatform`：记录调用、可注入失败/延迟、推送原生事件），通过
`desktopShellControllerProvider.overrideWithValue(...)` 注入真实 `DesktopShellController`；
默认测试环境该 provider 为 `null`，不显示桌面分区、不进行任何原生调用。

真实 Windows 集成冒烟（独立 launch，需要桌面构建工具链）：

- `core_smoke_test.dart`：Rust 桥初始化、账号列表、事件流订阅/取消、关闭后报错。
- `ffi_data_smoke_test.dart`：真实数据仓库的未登录/空下载/空上传列表边界；
  `FfiTransfersRepository.list(TransferKind.download)` 已走 `getAllDownloadsMixed`
  （文件+文件夹），无账号/未登录时 Core 返回空列表 `[]`（不是 `not_authenticated`，
  不触网）；`list(upload)` 仍为空；
  `FfiOfflineRepository.list()` 与 `list(refresh: true)` 在未登录时由 Core 本地
  拒绝并映射为 `CoreException('not_authenticated')`（message 含「未登录」、
  retryable=false，不触网、不创建任务）；以及对缺失上传任务的 pause / retry /
  remove 映射为 `CoreException('not_found')`（message 含「上传任务不存在」）；
  **不调用**需要登录/网络的上传创建、离线下载添加/取消/删除/清空接口。
- `ffi_auth_smoke_test.dart`（不联网）：临时 home 下真实 `initCore`；原始
  `getCurrentUser()` → `BridgeError('not_authenticated')`；`FfiAuthRepository.currentUser()`
  → `null`；`loginWithCookies('   ')` → `CoreException('invalid_argument')`（空白
  Cookie 由 Core 本地校验拒绝，不触发网络）；`listAccounts()` /
  `listAccountsForSwitch()` 为空且 `activeUid == null`；非法 UID 的
  `switchAccount/deleteAccount` 本地拒绝；`logout()` 连续两次不崩且仍保持未登录。
  **不调用** `generateQrLogin` / `pollQrLogin`，不使用假 Cookie 做真实网络校验。
- `ffi_events_smoke_test.dart`（不联网、不创建任务）：临时 home 下真实
  `initCore` 后同时订阅原始 `subscribeCoreEvents()`（仅用于观测心跳确实发生）与
  `FfiCoreEventsSource.watch()`；约 3.2 秒窗口内原始流收到 2 个心跳，而事件桥
  输出的 `CoreEvent` 为 0 条（心跳被过滤、没有假事件）；取消事件桥订阅在 5 秒
  超时内完成（实测约 0.8 秒），随后取消原始观测订阅并 `shutdownCore`。
  **不调用**任何百度网络接口，也不依赖登录态/下载上传任务产生业务事件。

## 已知边界（阶段 3 范围）

- **真实登录网络链路未纳入自动冒烟**：`generateQrLogin` / `pollQrLogin` 与真实
  Cookie 校验需要访问百度服务与真实账号，自动测试只覆盖注入函数的单测与不联网的
  未登录/空白 Cookie 边界；真实扫码与有效 Cookie 的端到端需用真实账号手工验证。
- **真实账号管理链路未纳入真实账号自动验证**：真实 QR/Cookie 添加账号、真实
  `switchAccount` 会话体检/网络切换、真实 `deleteAccount`（含运行中任务冲突→
  force）需要百度账号与网络/真实任务；自动测试用 `FakeAuthRepository` 脚本 +
  `FfiAuthRepository` 注入闭包单测（参数透传/错误映射）+ 真实 `FfiFilesRepository`
  注入 `listFiles` 的缓存隔离单测覆盖，不使用真实账号。若 `switchAccount` 在 Core
  已写入 active 之后回读 `currentUser()` 失败（罕见），界面会保留旧账号直到重试/
  重新进入；真实 Core 删除活跃账号后选择哪个新活跃账号由 Core 决定（Fake 为剩余
  首个），UI 只回读 `currentUser()` 并按结果更新/回登录页；`force: true` 的停任务
  行为由 Core 完成，弹层仅展示 Core 冲突 message 并二次确认。
- **账号管理范围**：弹层仅展示持久化账号的 `AuthUser` 摘要（头像/昵称/@username/
  VIP/UID/当前活跃徽标），**不展示也不臆造运行中或未知任务状态**；没有排序、编辑
  资料、重新登录失效账号、批量删除或重命名等操作（失效账号可由 Core 体检拒绝切换
  并展示 message，用户可添加/重新登录该账号）。添加账号沿用现有 QR/Cookie 语义并
  激活新账号；弹层不订阅 `account` 事件（外部账号变化不会自动刷新弹层/当前用户，
  需通过本弹层操作或重新进入）。
- **离线下载（CloudDl）真实链路边界**：真实列表/刷新/添加/取消/删除/清空需要
  已登录百度账号与网络，自动冒烟只验证真实未登录拒绝（`list()`/`list(refresh:
  true)` → `not_authenticated`）与注入闭包单测；真实账号产生的任务状态流转、
  上游失败文案与「创建成功但自动下载监控失败」半成功未用真实账号验证，界面按
  Core message 原样展示。添加固定 `autoDownload=false`、`askDownloadPath=false`、
  `localDownloadPath=null`、`uid=null`（active 账号），**无自动下载开关/本地保存
  路径选择 UI**；源链接仅做简单客户端校验（HTTP/HTTPS 需 host、magnet 需 `xt`、
  ed2k 需 `|file|...|`，不接受其它 scheme 或含空白），保存路径只校验以 `/` 开头
  并经 `normalizeRemotePath` 规范化，不验证目录是否存在/可写（由 Core/上游报错）。
  没有 `queryCloudDlTask` 单任务详情/自动本地下载/离线容量配额展示；列表一次取
  Core 返回的全部任务（无分页/加载更多，仅 `ListView.builder` 懒构建 UI）；
  `odType/result/ownerUid/startTime/finishTime` 仅保留在模型不展示，创建时间本地
  显示 `MM-dd HH:mm`（无效/0 省略）。
  操作 `success=false` 不修改列表并显示 `message`，异常保留列表/任务并显示 Core
  message；刷新失败保留旧列表仅 SnackBar；动作成功后的静默重载失败被吞掉（保留
  旧列表，需手动刷新）；清空由 Core 上游语义执行，UI 文案只承诺清空任务记录。
  `cloud_dl` 事件自动刷新（400ms 合并，`lagged`/`resync` 立即）是可选加分：
  payload 不解析、无事件时依赖手动/下拉刷新；离屏但 StatefulShell 分支保活时
  订阅可能继续（无页面可见性节流），应用后台 timer 受系统节流。
- **预热提示判定**：提示条依据 Cookie 登录返回 `message` 包含「未预热」/「预热失败」
  触发（`isWarmupWarningMessage`）；`warmupOk` 未直接参与判断，若 Core 调整提示
  文案需同步更新该函数。普通成功提示不显示。
- **事件刷新为整表快照，而非字段级增量**：每个 400ms 窗口结束触发一次完整的
  `repository.list(kind)`，用返回列表整体替换（不会按 `taskId` 局部 patch）；
  `payloadJson` 仍是过渡 JSON，当前仅用于分类/节流与 `lagged.skipped` 诊断，不
  解析进度/错误字段，也未校验 `seq` 连续性或去重（`seq` 已安全转换但仅透传）。
  同一窗口内的进度/终态事件合并到窗口结束才反映到 UI（最多约 400ms + list 往返），
  高频事件窗口内只刷新一次；若 list 本身很慢，在途的多次 `lagged` 可能并发多个
  请求（按序号只采纳最新响应）。
- **页面不可见/后台策略**：登录后的 shell 挂载期间 `runningTransferCountProvider`
  始终监听两个 kind，因此**即使传输页不可见，两边仍按同一 400ms 窗口刷新**（没有
  切到更慢的节流）；仅当 shell 卸载/无监听者时停止订阅与刷新，再次进入时走初始
  加载（会显示骨架）。未处理应用进入后台/恢复前台（`AppLifecycleState`）：系统
  可能节流 Dart timer，恢复后的刷新时机依赖下一事件或下一次进入页面。
- **事件连接降级无 UI 提示**：事件流错误/结束时 `CoreEventsFeed` 只在内部
  `status (ValueListenable)` 记录 `reconnecting / lastError / reconnectAttempts`，
  **不在界面展示断线或重连中状态**；按固定 2 秒间隔在控制器活跃期间无限重试
  （无指数退避/最大次数，不显示错误 toast），重连成功靠合成 `resync` 全量重拉。
  在事件流不可用但 `repository.list` 可用的降级期间，列表仍可通过 400ms 刷新
  拿到的快照/操作结果更新，但不会收到实时推送，需手动重试/重新进入才能看到后台
  变化；没有独立的手动重连 UI（`CoreEventsFeed.reconnectNow()` 已提供，供后续
  状态条或操作按钮调用）。
- **尚未接入的事件类别**：传输列表不消费 `transfer`、`account`、`backup`、
  `cloud_dl`、`share_sync` 与未知类别；其中 `cloud_dl` 由离线下载控制器单独
  消费（见上节），`account` 不自动刷新当前用户/账号用量，文件事件不自动刷新
  文件页（文件页仍靠手动刷新/操作后重新拉取）。
  文件夹上传仍**没有 `getScanStatus` 进度轮询或 `cancelScan` UI**：能否在子任务
  陆续创建/扫描完成时自动更新上传 Tab 取决于 Core 是否发布 `scan`/`upload` 事件
  并被 400ms 窗口合并；扫描的细粒度进度与失败提示未展示，极端情况下若核心未发
  对应事件仍需重新进入传输页才能看到新任务。
- **分页/加载更多**：目录列表与搜索目前只取 Core 默认第一页，`hasMore` 被忽略。
- **上传创建的选项与规模**：`createUploadFile` / `createFolderUpload` 目前固定
  `encrypt=false`、`conflictStrategy=null`、`skipRapidUpload=null`、`uid=null`（走
  Core 全局默认）；UI 尚无加密、冲突策略、秒传开关选择；未接
  `createBatchUpload`、`getScanStatus` / `cancelScan` 的进度/取消 UI，以及
  `clearCompletedUploads` / `clearFailedUploads` / `batchPauseUploads` /
  `batchResumeUploads` / `batchDeleteUploads` 的清理/批量操作入口。
- **上传部分失败提示**：失败明细仅在 SnackBar 中一次性展示（含成功/失败数量与
  Core message），没有持久化失败列表或单独重试失败文件的入口；大幅多选时逐文件
  串行 `createUploadFile` 的耗时随文件数增长。
- **本地文件选择平台差异**：Windows 构建通过 `file_picker ^13.6.3` 使用系统对话框
  （原生对话框本身未纳入自动化测试，Widget 测试注入 fake picker）；移动端
  `pickDirectory()` 返回 Android SAF `content://` 树 URI，Core 的文件夹扫描目前
  需要本地文件系统路径，因此 **Android 选择文件夹上传可能失败**（错误会按 Core/
  选择器异常提示，需后续增加 SAF 复制/桥接）；Android 单文件选择默认复制到应用
  缓存（大文件会额外占用缓存空间）。Android 端整体未实机验证。
- **Fake 与真实上传的表示差异**：fake 文件任务不读取本地大小（`bytesTotal=0`），
  fake 文件夹上传只添加一条 queued 占位任务并立即返回 scan id；真实 Core 的
  文件夹扫描会在后台生成多个子任务，且上传进度/速度/秒传等以 Core 返回为准；
  `rapid_upload_success` 统一展示为「已完成」。
- **批量下载部分失败**：批量下载全部失败会报错，但部分失败/被跳过的条目没有
  独立提示（SnackBar 只给已创建数量）；加密条目的 `originalSize` 暂未用于展示
  大小（名称已用 `originalName`）。
- **文件夹下载（CloudDl folder）展示与控制边界**：
  - 列表来自 Core `getAllDownloadsMixed` 的一次全量快照（`filterUid=null` 当前
    账号、Core 已过滤 backup 隐藏项/去重/created_at 倒序）；不分组、不分页；
    未知/未来 `kind` 单条跳过（不崩）；不做单文件夹详情/子文件清单、无分任务
    列表，仅卡片聚合进度/速度/`x / y 个文件`/扫描进度；`createdCount` 只保留
    在模型不展示，`createdAt/completedAt` 已映射（秒+本地 DateTime getter）但
    卡片未展示时间；`scanProgress` 原样显示在单行省略的扫描文案中（窄屏超长
    路径会截断，无 Tooltip/完整目录查看）；`ownerUid/transferTaskId/groupId/
    startedAt` 未映射到 `TransferTask` 或不展示。
  - 文件夹状态 `cancelled` 防御性映射为 `failed`，并用合成原因 `cancelled` 显示
    「已取消」；正常取消后 Core 尽力清理记录，因此通常直接消失。未知文件夹
    状态回退 `queued`（非 running，仅移除）。暂停/继续/失败重试都走 folder FFI；
    completed 文件夹只提供移除；取消确认后固定 `deleteFiles:false`（保留本次已
    下载的本地文件），**UI 不提供「同时删除已下载文件」选项**；没有继续已完成
    文件夹、批量操作、暂停全部/恢复全部等入口。
  - folder `pause/resume/cancel` FFI 返回 `void`，仓库返回乐观 `TransferTask`
    即时更新卡片；Controller 不会在 folder 控制成功后额外拉 list，**权威进度/
    计数/扫描状态依赖 Core 的 `folder` 事件（400ms 合并静默刷新）或下一次列表
    加载**；事件缺失/延迟时卡片暂显示乐观状态（running 速度可能暂为 0 B/s），
    直到下次刷新。乐观结果保留缓存元数据；重试清错但不会重置聚合进度；若 Core
    实际状态与乐观假设不同，以随后事件/列表为准。控制失败不修改列表；folder
    底层错误统一为 Core `internal`，SnackBar 原样展示诊断信息（无结构化
    `not_found` 分支/专门重试按钮），对话框确认取消也遵循同一错误处理。
  - 失败原因优先 `error` 原文，其次 `failureReason`；仅 `account_deleted` 与
    `cancelled` 有本地化映射，其余 `failureReason` 原样展示；没有更细的错误
    分类/复制诊断/details 展示。
  - 真实账号下的混合列表/文件夹 pause/resume/cancel 未做联网端到端（自动冒烟
    只验证真实未登录 `list(download)` 混合接口返回 `[]`，不创建任务；folder
    FFI 通过注入闭包单测/Widget 测试覆盖）。真实 Core 的 folder 事件 payload
    未被本仓库解析（仅用 category 触发全量 list）；folder 进度/计数最终以 Core
    为准，真实文件夹取消后的记录清理与文件保留由 Core 负责。
  - 默认 FakeBackend 种子保持不变（仍 6 条文件下载，无文件夹演示任务，避免旧
    267 个用例数量/名称断言变化）；`FakeBackend(extraTasks: [...])` 仅测试/显式
    注入时在列表前插入文件夹任务，Fake 的 `pauseTask/resumeTask/retryTask/
    removeTask` 已支持文件夹语义（folder retry 保留聚合进度并清错，file retry
    仍归零）；默认演示模式不会凭空出现文件夹任务。
- **缓存生命周期**：账号切换/登录（含添加账号）/活跃账号删除/登出会让文件、传输
  与离线下载仓库及数据控制器失效：真实 `main.dart` 的工厂覆盖会释放旧
  `FfiFilesRepository`（连同其进程内 id↔path 缓存）与旧 `FfiTransfersRepository`，
  并为新会话创建空缓存的新实例；旧缓存不跨账号复用；`FfiOfflineRepository`
  一并重建且 `offlineTasksProvider` 重建，旧账号离线任务列表被清空并以骨架重新
  加载（仓库本身无本地缓存）。登出瞬间可能与门禁卸载竞争而构造一个随后未使用的
  新仓库实例，但旧实例已 `onDispose`、不会回头复用。Widget 测试/演示若用
  `overrideWithValue` 固定单个仓库替身，失效不会替换该实例（但控制器仍会重载）；
  真实装配使用 `overrideWith` 工厂。真实 Core 内部可能仍有自己的账号级缓存，由 Core
  按 active_uid 隔离；这里清理的是 Flutter 进程内仓库/控制器缓存。
- 文件预览、缩略图/图片缓存、全局快捷键、自动更新等尚未实现；托盘/关闭到
  托盘/开机自启/单实例/窗口记忆已接入（见「Windows 桌面集成」），任务栏进度/拖拽上传/
  安装包已接入（见「Windows 桌面体验二阶段」），桌面系统通知已接入（见文末「Windows
  桌面系统通知（最新）」）。除离线下载、转存、分享等已真实化
  的功能域外，自动备份/分享同步仍只保证路由与统一占位空态；More 枢纽的离线下载卡片
  继续使用 `SectionContent` 的标题/说明文案但点击进入真实页面。
- Android 端未在本机实机/模拟器验证或打包（仓库未提供设备）；界面使用同一套
  响应式 shell 与 Material 3 主题，原生配置只调整了应用显示名。
- `lib/src/rust/**`、`rust/**`、`rust_builder/**`、`flutter_rust_bridge.yaml`
  为生成/FFI 桥层（勿手改），生成代码目录在 `analysis_options.yaml` 中排除；
  `lib/data/ffi/**` 下的手写 adapter 与业务代码仍纳入 `flutter analyze`
  （`strict-casts` / `strict-raw-types`）。

## 分享管理接入（最新，优先于上文部分旧说明）

- **数据层**：`ShareRecord/SharePage/ShareCreated/ShareExpireResult/ShareExpireItemResult/ShareDetail` 模型与 `ShareRepository`；`FfiShareRepository` 走 Core `share` 域绑定（`getShareList/createShare/cancelShare/modifyShareExpire/getShareDetail`，可注入 `FfiShareApi` 便于单测），`BridgeError` 统一映射为 `CoreException`（旧业务码 400→`invalid_argument`、401→`not_authenticated`、403→`account_unavailable`、404→`not_found`、409→`conflict`、其余/百度 errno→`internal`，message 保留旧文案）。`FakeShareRepository`（演示 3 条分享、分页、创建/取消/改期/部分失败脚本、延迟、调用记录）默认用于演示与 Widget 测试；真实 `main.dart` 用 `overrideWith((ref) => FfiShareRepository())`，`AuthController._refreshDataCaches()` 同时失效分享仓库与分享列表控制器（切账号/登录/登出后不串号）。
- **`/shares` 真实页面（`SharesPage`）**：替换占位页；`/backup`、`/share-sync` 仍为占位。支持首载骨架/空态/错误重试、刷新与下拉刷新、分页「加载更多」（`hasMore && nextpage>0`，追加去重、失败保留旧列表）、卡片展示 `typicalPath`、短链、正常/异常状态、私密/公开、已过期/永久有效/有期限到期时间、浏览/下载/保存次数（可空字段不显示为 0 错误）；操作：复制链接（可注入 `AppClipboard`，测试用 fake 不触平台通道）、复制/查看链接+提取码（按需 `getShareDetail`，loading 防重复）、修改有效期（1/3/7/30 天或永久 `-1`；部分失败展示失败项并刷新成功项）、取消分享（确认对话框、成功移除/空页回退、失败保留并提示）；操作中禁用对应按钮。
- **文件页发起分享**：Files 页对选中文件/文件夹（工具栏/右键菜单/手机底栏）提供「分享」入口，按当前网盘目录 + 条目名生成去重后的绝对路径；对话框可选有效期（永久/1/7/30，默认 7 天）与可选 4 位提取码（留空交 Core/百度生成）；提交 loading 防重复、失败内联 `CoreException.message` 并保留输入；成功后显示结果对话框（链接/提取码与两种复制动作），关闭后失效分享列表，进入 `/shares` 即可看到新分享；取消不请求。
- **测试**：`test/share_repository_test.dart`（映射/分页/错误/部分失败）、`test/shares_page_test.dart`、`test/files_share_test.dart` 共 50 个新测试；全量 `flutter test --no-pub` **341 passed**。`integration_test/ffi_data_smoke_test.dart` 新增真实无账号 `FfiShareRepository.list()` → `CoreException('not_authenticated')`（不联网、不创建分享），Lead 实测通过。
- **边界**：真实账号下的创建/取消/改期/提取码详情未联网端到端验证（仅未登录真实冒烟 + 注入 FFI/Fake Widget 测试）；分享列表固定百度页大小、无搜索/筛选/批量选择改期或取消（接口支持多 id，当前 UI 单条操作）；分享密码不缓存在列表，按需 `detail` 请求；修改有效期选项按旧前端 `1/3/7/30/-1`；`shortlink` 若为相对/无协议形式由 `displayUrl` 补全 `https://pan.baidu.com`（按现有数据形态）；`backup`/`share-sync` 仍为占位，转存、配置等 FFI 与页面尚未接入。上文 "除离线下载已真实化外，转存与分享/自动备份/分享同步..." 及 "Android 未验证/未打包" 等较早描述已被后续实现（含 Android Debug APK 构建与模拟器登录页冒烟、离线页与分享页真实化、下载 Tab 文件夹任务）取代，最新状态以根目录 `plan.md` 为准。

## 设置页「传输与存储」配置接入（最新）

- **数据模型（`lib/data/models.dart`）**：`ClientConfig`（完整 `rawMap`/`rawJson` + `transferStorage`）与 `TransferStorageConfig`（`downloadDir`、`DownloadConflictStrategy` overwrite/skip/auto_rename、`UploadConflictStrategy` smart_dedup/auto_rename/overwrite、`downloadMaxConcurrentTasks`、`uploadMaxConcurrentTasks`，以及只读附带的 `downloadMaxGlobalThreads`/`uploadMaxGlobalThreads`/`askEachTime`）。解析严格校验 `download`/`upload`/`conflict_strategy` 对象、`download_dir` 非空字符串、并发数为正整数；缺失/类型错误/非法 JSON 统一抛 `CoreException(code: 'config_invalid')` 并带明确字段 message。未知策略字符串回退到 Core 默认值（下载 `overwrite`、上传 `smart_dedup`），原始 `rawMap` 仍保留原字符串、直到下一次保存用已知值覆盖这两个绑定键。除 5 个可编辑字段外的所有顶级/嵌套未知字段与原始值都保留。
- **深拷贝与 JSON 透传**：`buildUpdatedConfigMap()/buildUpdatedConfigJson()` 每次深拷贝 `rawMap`，只替换 `download.download_dir`、`download.max_concurrent_tasks`、`upload.max_concurrent_tasks`、`conflict_strategy.default_download_strategy`、`conflict_strategy.default_upload_strategy`，不会原地修改原 map；未知字段（例如 `network`/`filesystem`/`ui` 及 `download`/`upload`/`conflict_strategy` 内的额外键）原样回传 Core。
- **仓库**：`SettingsRepository.load()/save(TransferStorageConfig)`；`FfiSettingsRepository` 经 `FfiSettingsApi`（默认生成绑定 `getConfigJson`/`updateConfigJson`，测试可注入闭包）调用，`guardFfi` 将 `BridgeError` 映射为 `CoreException`（保留 code/message/retryable）。`ConfigSaveResult{message,valid,exists,isWritable,isDirectory,isMount,validationMessage,details?}`：`valid=false` 是「已保存但有目录警告」，不是异常。FFI/`FakeSettingsRepository` 保存前本地校验空下载目录/非正并发数并抛 `invalid_argument`；`FakeSettingsRepository` 提供演示完整 raw config、`loadError`/`saveError`/`latency`/`saveResultOverride`、调用记录与保存后的状态。没有接入 `resetConfigToRecommended`（未暴露 UI，不调用该 FFI；真实账号推荐配置可能依赖 VIP 且会重置多个分区）。
- **装配**：`settingsRepositoryProvider = Provider<SettingsRepository?>((ref) => null)` 默认 null（演示/回退模式和旧测试不显示分区）；[main.dart](lib/main.dart) 仅在真实 Core 可用分支 `overrideWith((Ref ref) => FfiSettingsRepository())` 注入工厂。未接入账号缓存失效：Core 配置是全局的，不随观察账号切换重建。
- **设置页分区**：仅当 provider 非 null 时在账号分区后渲染「传输与存储」。首次/重新加载显示局部 spinner（不阻塞账号/外观/语言/关于）；加载失败显示内联 Core message + 「重试」。表单：下载目录 `settings-transfer-dir-field`；下载/上传冲突策略 `ChoiceChip`（键 `settings-transfer-download-strategy-{wire}`、`settings-transfer-upload-strategy-{wire}`）；最大同时下载/上传任务数两个数字输入框（桌面并排、窄屏堆叠）。本地校验空目录/非整数/≤0 显示字段内联错误并阻止仓库调用。仅 dirty 时启用 `settings-transfer-save` 与 `settings-transfer-revert`（撤销/恢复为已加载或最近成功保存的基线），`settings-transfer-reload` 可在非保存中重新加载；加载/保存中字段、策略、按钮均禁用并防重复，保存按钮显示 spinner + 「正在保存…」。
- **保存结果与警告**：成功（`valid=true`）用 Core `message`（空则本地「已保存」）SnackBar，基线更新为已保存值、dirty 清除；`valid=false` 同样更新基线并清除 dirty，分区内持久显示 `settings-transfer-warning`（`validationMessage`，为空用兜底文案；`details` 非空附带显示）并 SnackBar 提示「已保存，但有需要检查的警告」。编辑下载目录或成功 `valid=true` 保存、撤销/重载时清除旧警告；只改非目录字段时保留警告。保存抛 `CoreException` 时保留输入/dirty/旧基线，分区内联 `settings-transfer-save-error-text` + SnackBar 显示 Core message，可重试；不修改 Fake/Core 状态。表单底部注明只更新 5 个字段、其余原样保留。
- **测试**：新增 `test/settings_repository_test.dart`（15 个：解析/边界/未知字段保留/未知策略回退/FFI 注入/BridgeError/警告结果/Fake 行为）与 `test/settings_config_test.dart`（10 个 Widget：默认隐藏、加载/错误重试、5 项编辑与 JSON 深比较、本地校验/撤销、valid=false 警告、保存失败、保存 loading 防重复/重载、英文、400×860 长警告不溢出）。全量 `flutter test --no-pub` **366 passed**（旧 341 全保留通过 + 25 个设置测试）。真实冒烟 `ffi_data_smoke_test.dart` 新增未登录 `FfiSettingsRepository.load()`：只读 `getConfigJson`，断言下载目录非空、并发数 >0、两个策略可解析；**不调用 save/updateConfigJson/reset**。
- **边界/未做**：没有文件夹选择器（目录由用户输入，Core 在保存时做存在/可写/目录/挂载校验并返回 warning）；没有 `resetConfigToRecommended` UI；`maxGlobalThreads`/`askEachTime`/chunk/retry 等字段只读不编辑、原样保留；保存后未重新 `load()` 以取得 Core 规范化结果，基线直接采用已提交编辑值（Core 若做规范化，下次重新加载/进入页面时显示服务端值）；真实账号成功保存/只读错误/目录警告只由注入 FFI 单测与 Fake Widget 测试覆盖，未联网端到端；Android 实机未验证。

## 上传体验补齐（最新）：选项、文件夹扫描跟踪/取消、清理与徽标

### 上传选项（文件 / 文件夹共用）
- 文件页「上传到网盘」底部面板新增 `upload-options-section`：加密上传 `Switch`（`upload-option-encrypt-switch`，默认关）、冲突策略 ChoiceChip（`upload-option-conflict-global` 默认跟随全局 + `smart_dedup` / `auto_rename` / `overwrite`）、跳过秒传 ChoiceChip（`upload-option-skip-rapid-global` 默认跟随全局 + `true` 跳过秒传 / `false` 允许秒传）。文件夹与文件共用同一面板与选择；底部面板 `isScrollControlled` + 可滚动，400×860 不溢出。
- 选择结果随来源一起返回；`_FilesPageState._uploadOptions` 记住页面本次会话最后一次选择（重新打开面板仍保留；页面销毁/登出重置）。发起上传期间既有 `_uploadBusy` 禁用上传按钮/防重复，选择在发起前生效。
- `TransfersRepository.enqueueUploadFiles/enqueueFolderUpload` 增加命名可选 `encrypt=false`、`String? conflictStrategy`、`bool? skipRapidUpload`（默认值保持旧调用兼容）；`FfiTransfersRepository` 透传给 `createUploadFile/createFolderUpload`，本地校验冲突策略只接受 `smart_dedup|auto_rename|overwrite`（trim 后；其它值抛 `CoreException('invalid_argument')` 且不调 FFI；合法值以 wire 值传递），不做静默 fallback。`FakeTransfersRepository/FakeBackend` 接收并记录到 `uploadFileEnqueueCalls/uploadFolderEnqueueCalls`，创建任务时写入 `encryptEnabled`。

### 文件夹扫描跟踪与取消（`lib/features/transfers/upload_scan_controller.dart`）
- 文件夹 `enqueueFolderUpload` 成功后，FilesPage 调 `uploadScansProvider.notifier.startScan(scanTaskId, folderName, remoteFolder, localFolder)`；旧的「已开始扫描文件夹…」SnackBar 保留。FilesPage 与 TransfersPage 的扫描横幅都 watch `uploadScansProvider`（autoDispose），页面卸载/登出自动 dispose 并取消所有 Timer；`AuthController._refreshDataCaches()` 额外 `ref.invalidate(uploadScansProvider)`，账号切换/登录/登出清空扫描状态，不跨账号泄漏。
- `UploadScanController` 按 `scanTaskId` 独立维护状态与 timer，支持多个文件夹同时跟踪；轮询严格串行（上一个 `getScanStatus` 完成后才排下一次 Timer，间隔由 `uploadScanPollIntervalProvider` 注入，默认 1 秒，测试可 override）。状态字符串按 Core 实际序列化：`scanning` 进行中；`completed` / `failed` / `cancelled` 为终态，立即停止该 scan 的 timer 并 `ref.invalidate(transferListProvider(TransferKind.upload))` 刷新上传列表；未知字符串先按非终态继续轮询，但连续 3 次未知（`kUploadScanMaxUnknownPolls`）后停止并进入可重试/可取消的 error 状态。连续轮询失败最多容忍 3 次（`kUploadScanMaxConsecutiveFailures`）：首次/第二次保留 spinner 同时展示 errorMessage 告警并继续重试，第三次停止进入 error 状态并保留 Core message；error 状态可 `retryScan`（重置失败/未知计数并立即重试）或取消/关闭。
- `cancelScan`：同一条取消中（`cancelling`）重复调用忽略；调用 Core `cancelScan` 成功后置为 cancelled、停止 timer、刷新上传列表，卡片显示「扫描已取消，已创建的任务不受影响」并可手动关闭；失败时清 `cancelling`、保留原扫描卡与轮询计时器、写入 Core message 并 rethrow，由 UI SnackBar 显示。`dismissScan` 仅允许关闭非扫描中且非取消中的卡片（终态/error 可关闭；主动扫描必须先取消，不能仅隐藏导致后台继续扫描）。
- 上传 Tab 顶部 `UploadScanBanners`（桌面/手机、列表上方）：展示文件夹名、目标路径、Spinner/状态图标、`正在扫描… 已扫描 X 个文件，已创建 Y 个任务，跳过 Z 个重复，累计大小 …`、完成/失败/取消摘要、transient 轮询告警、error 文本以及 `取消扫描`（loading 中 `正在取消…` + 禁用）/`重试`/`关闭`。完成摘要保留到用户手动关闭（不自动消失，但不会永久占用——可关闭）。

### 上传 Tab 清理与徽标
- `TransfersRepository` 新增 `getScanStatus({scanTaskId}) → UploadScanStatus`、`cancelScan({scanTaskId})`、`clearCompletedUploads() → int`、`clearFailedUploads() → int`；`FfiTransfersRepository` 经 `FfiTransfersApi`（默认 `rust.getScanStatus/cancelScan/clearCompletedUploads/clearFailedUploads`，可注入闭包）调用；空/空白 scan id 本地抛 `invalid_argument`，`BridgeError` 统一 `guardFfi → CoreException`，清理返回负值防御性归 0。`UploadScanStatus` 保留 raw `status` 与计数/累计大小（`bigIntToSafeInt`，负数归 0）/可选 `ownerUid` 字符串。`FakeBackend` 提供默认两阶段（先 scanning 后 completed）扫描进度、`setScanStatus` 脚本、`cancelScan`、`clearCompletedUploads/clearFailedUploads` 与调用计数。
- 仅上传 Tab 显示清理操作：桌面在 `PageHeader.actions`，手机在 Tab 下方右侧 Wrap 中；按钮 `upload-clear-completed-button` / `upload-clear-failed-button` 只在列表非 loading 且存在对应状态任务（completed 含秒传完成；failed）时可用，任一清理进行中两者都禁用并显示 spinner/「正在清理…」防重复。点击弹出确认对话框 `upload-clear-dialog`（标题按类型，内容显示数量并明确说明**仅清除上传任务记录，不删除本地文件或网盘中的文件**——与 Core `clear_completed_uploads/clear_failed_uploads` 语义一致，只从上传管理器移除记录和去重项）。`upload-clear-dismiss` 取消不发请求；确认后调用对应 FFI，成功 SnackBar 显示「已清理 N 个已完成/失败的上传任务记录」并 invalidate 上传列表刷新（成功后完成/失败对应按钮重新按剩余任务禁用/启用）；失败 SnackBar 显示 Core message（`DEMO_UNAVAILABLE` 用本地示例 Core 文案），不 invalidate，保留当前列表、按钮可重试。下载 Tab 不渲染清理操作。
- `TransferTask` 新增命名可选 `isRapidUpload=false`、`encryptEnabled=false`（旧构造/测试兼容，copyWith 支持）；`mapUploadTask` 映射 `UploadTaskDto.isRapidUpload`（`rapid_upload_success` 状态也置真）与 `encryptEnabled`；`FakeBackend` 创建任务带 `encryptEnabled`。`TransferCard` 在标题行显示紧凑徽标 `transfer-rapid-badge-{id}`（秒传）与 `transfer-encrypt-badge-{id}`（加密），旧任务/无标志不显示，徽标只在对应字段为真时出现。

### 测试与验证
- 新增 `test/upload_enhance_repository_test.dart`（12 个：选项透传/非法策略本地拒绝、Upload DTO 徽标映射、`TransferTask` 默认/copyWith、`mapScanStatus` 边界、`getScanStatus/cancelScan/clear*` 注入映射与错误、FakeBackend 记录/清除/脚本扫描进度）与 `test/upload_enhance_page_test.dart`（13 个：面板默认/切换/记住选择、文件夹选项与扫描启动、手机面板、控制器多扫描独立性/未知状态与连续失败上限/重试/销毁取消 timer/取消成功与失败/保留轮询、扫描横幅进度→完成→刷新→关闭、轮询失败告警/error/重试、取消失败/成功、清理确认/loading 防重复/失败/成功及徽标、手机徽标与清理不溢出、手机长扫描横幅不溢出、切账号停止旧 timer 清空扫描）。所需旧测试替身（account_manager/auth_flow/transfer_events/upload_flow）仅同步新增签名/转发方法，旧断言未改弱。
- 全量 `flutter test --no-pub`：**391 passed**（旧 366 + 25 个上传增强测试）。`flutter analyze --no-pub` 无问题；`flutter build windows --debug` 成功；`flutter test integration_test/ffi_data_smoke_test.dart -d windows --no-pub` 通过（未新增/修改真实联网调用；创建/扫描成功/清理的真实账号路径未做联网 e2e，均由可注入 FFI 单测与 Fake/Widget 覆盖）。

### 边界/未做
- 未做真实账号下加密上传、冲突策略/跳过秒传的参数生效端到端、真实文件夹扫描进度轮询/取消/清理（这些需要登录+网络；真实冒烟继续保持空上传列表与缺失任务错误检查）；FFI 参数映射/错误映射由闭包注入测试覆盖，FakeBackend 只模拟两阶段进度与任务记录删除。
- `FakeBackend` 文件夹扫描不会真正创建子上传任务/上传文件，只保留占位任务并模拟进度；真实 Core 的扫描子任务创建与进度以 `getScanStatus`/事件/刷新为准。完成卡片不自动消失，需要手动关闭（或离开/重新进入页面后状态随 autoDispose 清除）。
- 上传选项只保存在 FilesPage 页面状态（同一页面会话内记住，登录/注销重建重置；不跨应用重启持久化）；面板关闭后无独立确认界面。选项在提交前选择，提交中由 `_uploadBusy` 禁止再次打开/发起；面板内 Switch/Chip 在面板打开期间可改，但选中来源后立即关闭，不存在提交中修改选项的竞态。
- 清理仅按当前上传 Tab 列表判断可用性；`clearCompletedUploads/clearFailedUploads` 不传 uid（跟随 Core 活跃账号）。尚未加批量选择/批量暂停/恢复/删除 UI；未接 `batchPauseUploads/batchResumeUploads/batchDeleteUploads`。
- 未知状态/连续失败上限固定为 3（非 provider 可配），`UploadScanController` 的 UI 文案未知状态使用本地化 `无法识别扫描状态「raw」`；轮询失败/取消错误 message 原样显示 Core 文案。没有 `cancelScan` 后立即移除卡片，而是保留「已取消」摘要直到关闭；没有扫描完成提示 SnackBar（由顶部可关闭结果条承担提示，终态主动刷新列表）。
- `resetConfigToRecommended` 与设置配置未改动；Android 实机未验证。

## 转存接入（最新，优先于上文较早的占位描述）

### 数据层与仓库
- 模型（`lib/data/models.dart`）：`SharePreviewItem`（`fsId/isDir/path/size/name` + 空名时由路径兜底的 `displayName`）、`SharePreview{files, shareInfo?}`、`ShareInfo`（shortKey/shareid/uk/bdstoken/kind/token，仅内存；`toString` 脱敏不输出凭据）、`CreatedTransfer{taskId?, status?, needPassword}`、`TransferJobStatus`（queued / checkingShare / transferring / transferFailed / transferred / downloading / downloadFailed / cleaning / completed / unknown，原串保留在 `TransferJob.rawStatus`；`isActive/isTerminal/isFailed/isSuccessful`）与 `TransferJob`（文件名/分享链接/保存目录/自动下载/下载派生任务 ID/失败与完成下载 ID/计数/时间/选择 fsId/ownerUid/等完整字段，时间经安全秒值转换、计数负值归零、`progress` 夹在 0..1；`displayName` 依次取 fileName → 首个文件名称 → 分享链接 → id；与旧下载/上传 `TransferTask` 分开不撞名）。
- `TransferRepository`（`lib/data/repositories.dart`）：`previewShareFiles`、`previewShareDir`、`createTransfer`、`list`、`get`、`cancel`、`delete`。`FfiTransferRepository`（`lib/data/ffi/ffi_transfer_repository.dart`）经可注入的 `FfiTransferApi` 调用生成绑定 `previewShareFiles/previewShareDir/createTransfer/getAllTransfers/getTransfer/cancelTransfer/deleteTransfer`；`guardFfi` 保留 Core 自定义业务 code/message/retryable（`need_password` / `invalid_password` / `share_expired` / `share_not_found` / `manager_not_ready` / `not_found` / `insufficient_space` / `transfer_failed` / `download_failed` / `internal` 等）。本地校验：分享链接 trim 非空、密码 trim 空→null；创建要求保存目录非空、`saveFsId >= 0`，`selectedFsIds == null` 表示全部，非 null 空列表或含负 fsId 直接 `CoreException(code: invalid_argument)` 不调 FFI；非 null 选择转成 FRB generalized `Uint64List`（BigInt 元素，支持 >32 位 fs_id）；`autoDownload`/`localDownloadPath`/`isShareDirectDownload` 透传，`uid` 不传（跟随 Core 活跃账号）；`list()` 调 `getAllTransfers()` 不传参（Core 跨账号聚合、按 id 去重、created_at 降序）；`get/cancel/delete` trim id 后调 FFI，空 id 本地拒绝。`previewShareDir` 已实现并单测，但当前 UI 不做目录下钻。
- `FakeTransferRepository`（`lib/data/fake_transfer_repository.dart`）：默认 6 个演示转存任务覆盖 transferring / checking_share / transferred / download_failed / transfer_failed / completed（含派生下载提示、错误、时间、目录与 fsId）；`demoSharePreview()` 4 条（文件/文件夹混合）；可脚本 `previewError/previewErrorWithoutPassword/previewResultsByPassword/previewResult/previewDirResult/previewDirError/createError/createErrorWithoutPassword/createResultOverride/cancelError/deleteError/listError/getError/latency` 与 `replaceJobs`；记录 preview/previewDir/create/list/get/cancel/delete 调用参数；创建成功按选择条目（顺序取预览顺序）真实插入 queued 任务，取消 active 任务变为 transfer_failed + error「用户取消」并保留已转存计数，删除仅移除任务记录，取消终态/不存在或删除不存在抛 `CoreException`（`transfer_failed`/`not_found`）。
- 装配：`transferRepositoryProvider` 默认 `FakeTransferRepository(latency: fakeLatency)`；[main.dart](lib/main.dart) 在真实 Core 可用分支 `overrideWith((ref) => FfiTransferRepository())`（工厂，账号切换可重建）；`AuthController._refreshDataCaches()` 额外 invalidate `transferRepositoryProvider` 与 `transferJobsProvider`，切换/登录/登出/删除活跃账号后清空并重建转存列表，旧订阅/timer 随 autoDispose 释放，不串号。

### 文件页「转存」对话框（`lib/features/files/transfer_dialog.dart`）
- 入口：桌面 Files 页头部工具栏 `files-transfer-button`（`OutlinedButton`「转存」）与手机头部操作区同名 `IconButton`，不依赖文件选择；点击先读当前 `FilesState.folderId/folderFsId`（源码 `DirectoryListing.fsId` 新增、`FilesState.folderFsId` 新增；Fake 由 `_fsIdForFolder` 映射，真实 Ffi 非根目录为数字 fs_id），用 `filesRepositoryProvider.remotePathForFolder(folderId)` 取目标网盘路径；根目录 fsId 0、保存路径 `/`。
- 对话框（`transfer-dialog`，`AlertDialog(scrollable: true)` + 内容 Column，400×860 不溢出；提交中 `barrierDismissible: false` 且取消/字段/复选/预览/创建均禁用防重复）：分享链接 `transfer-url-field` + 粘贴 `transfer-paste-button`（`AppClipboard` 新增 `Future<String?> readText()`，系统实现读 `Clipboard.getData(kTextPlain)`，测试 fake 可设 `clipboardText/error`；空剪贴板/读取失败 SnackBar 提示）、可选提取码 `transfer-password-field`、`transfer-preview-button`（解析 loading spinner/「正在解析…」防重复）。链接先本地校验：非空且为 http(s) 或含 baidu.com 分享形式，否则 `transfer-url-required`/`transfer-url-invalid` 内联且不调仓库。
- 预览：调用 `previewShareFiles(shareUrl: trim, password: trim空→null, num: 100)`；成功 `transfer-preview-section` 展示全部条目（文件夹/文件类型图标、名称、大小或「文件夹」）、默认全选；`transfer-toggle-all` 在「全选/取消全选」间切换；每行 Checkbox `transfer-file-checkbox-{fsId}` + 整行 `transfer-file-item-{fsId}` 可点，`transfer-selected-count` 实时显示已选/总数；空预览 `transfer-preview-empty` 提示且隐藏全选、禁用创建。编辑链接或提取码立即清空旧预览/选择（`transfer-preview-stale` 提示需重新解析），创建按钮保持禁用直到重新解析成功，避免提交旧参数结果。
- 错误/业务码：`need_password`（预览或创建返回）在 `transfer-error` 内联显示 Core message 并在提取码字段下方提示「该分享需要提取码，请输入提取码」；`invalid_password` 内联并作为字段错误，保留输入与原 message；`share_expired/share_not_found/internal/insufficient_space/manager_not_ready/transfer_failed/...` 均内联显示 Core `message`（空时 generic），保留链接/密码/已有预览/勾选/滚动位置，可重试；成功创建才关闭。
- 目标目录区域 `transfer-target-section` 展示「保存到当前网盘目录」与 `transfer-target-path`（`目标目录：/...`）。`transfer-create-button` 仅当非 loading 且有预览/有选择时可用，提交中「正在创建…」+ spinner；调用 `createTransfer(shareUrl, password, savePath: 当前网盘目录, saveFsId: 当前目录 fsId（根 0；真实目录列表 fs_id；旧数字 folderId 兜底）, autoDownload: null, localDownloadPath: null, isShareDirectDownload: false, selectedFsIds: 按预览顺序筛选的 List<int>)`；`needPassword=true` 或 `need_password` 错误不关闭、转为提取码提示；失败保留预览/选择与输入。
- 成功：对话框关闭后 FilesPage 显示 SnackBar「转存任务已创建（taskId）」（无 taskId 用简短文案），invalidate `transferJobsProvider`，跳转 `/transfers/transfer`；新任务出现在转存 tab。取消按钮不发 preview/create 请求。

### 传输页第三 Tab「转存」与实时刷新
- 路由：`TransfersPage` 改用 `TransferTab { downloads(downloads/download), uploads(uploads/upload), transfer(transfer) }`；`/transfers` 与 `/transfers/whatever` 仍回 downloads，单数别名 canonical redirect；旧 `TransfersPage.kind` 只读 getter 保留用于既有测试（transfer 时映射 downloads），旧 downloads/uploads 列表、清理、扫描、队列概览逻辑不变；`TransferKind` 不加 transfer 值。顶部三个 tab keys `transfer-tab-downloads/uploads/transfer`，窄屏横向可滚，Android 手机 400×860 不溢出；仅激活转存 tab 时 watch `transferJobsProvider` 并以 `transfer-jobs-count` 显示数量。转存 tab 不显示上传清理/扫描横幅或下载/上传右侧概览。
- `transferJobsProvider`（autoDispose AsyncNotifier，`lib/features/transfers/transfer_jobs_controller.dart`）：初始 `repository.list()` 进入 loading（页面显示 `transfer-jobs-skeleton`）；监听 `coreEventsFeedProvider` 的共享事件流，只处理 `normalizedCategory == 'transfer'` 的普通事件，以 `kTransferEventRefreshWindow`（400ms）固定窗口合并为一次静默刷新；`core/lagged`、`core/resync` 立即取消待刷新窗口并静默重拉；heartbeat/其它类别忽略；静默失败保留旧列表、不显示骨架/错误；请求序号防止过期响应覆盖新数据或操作结果；dispose 取消 timer/订阅。`refresh()` 手动刷新保留旧数据，失败向上抛；`cancelJob/deleteJob` 按 id 防重入，操作成功后再拉取列表；旧 `transferListProvider`、`runningTransferCountProvider` 不动。
- `TransferJobsView`（`lib/features/transfers/transfer_jobs_view.dart`）：顶部计数 + `transfer-jobs-refresh-button`（桌面 `OutlinedButton`、手机 `IconButton`；刷新中 spinner/禁用/防重复；失败保留旧列表+错误 SnackBar，成功替换数据），空态 `transfer-jobs-empty-state`（引导「去文件页转存」→ `/files`）、错误态 `transfer-jobs-error` + Core message + 重试 invalidate、支持下拉 RefreshIndicator；卡片 `transfer-job-card-{id}` 展示 `transfer-job-name-{id}`（displayName，长文本省略+Tooltip）、`transfer-job-save-path-{id}`（保存至 · path）、`transfer-job-status-{id}`（全部状态本地化；未知显示原串「未知状态（raw）」）、有总数时进度条 + `transfer-job-percent-{id}`（`AppFormatters.percent(progress)`）+ `transfer-job-progress-{id}`「已转存 X/Y 个文件」，total=0 时显示「共 N 个文件」且不画进度条；`transfer-job-error-{id}`/`transfer-job-error-text-{id}` 显示 Core 错误原文；`transfer-job-created-{id}` 展示创建时间；派生下载提示 `transfer-job-download-hint-{id}`「同时下载 N 项」与 `transfer-job-failed-downloads-{id}`「下载失败 N 项」仅在数据存在时显示。
- 操作：仅 active 状态（queued/checking_share/transferring/downloading/cleaning）显示「取消任务」`transfer-job-cancel-{id}`（文本按钮），终态（transferred/completed/transfer_failed/download_failed/unknown）显示「删除记录」`transfer-job-delete-{id}`。取消确认对话框 `transfer-job-cancel-dialog`（`transfer-job-cancel-dismiss`/`transfer-job-cancel-confirm`，说明已转存内容保留、未完成停止、任务变失败）；删除确认 `transfer-job-delete-dialog`（`transfer-job-delete-dismiss`/`transfer-job-delete-confirm`，明确仅删除任务记录，不删除网盘/本地已下载文件）。确认后对应按钮显示 spinner +「正在取消…/正在删除…」并禁用防重复，成功后 SnackBar（已取消转存任务/已删除转存记录）并刷新列表（取消后卡片转 `transfer_failed` + error「用户取消」、保留已转存进度、出现删除；删除后卡片消失），失败 SnackBar 原样显示 Core message 并保留卡片/按钮可重试。单卡操作中仅对应按钮禁用；刷新中禁用操作。
- 账号隔离：`AuthController` invalidate 转存仓库与 `transferJobsProvider`；autoDispose 释放旧事件订阅/timer，新账号用新仓库实例重新 loading 并只显示新列表。事件刷新全链路用 `FakeCoreEventsSource` 验证固定 400ms 合并、lagged/resync 立即、失败静默保留旧卡片。

### 测试与验证
- 新增 `test/transfer_repository_test.dart`（11：模型/全部状态/安全整数与空值/ShareInfo 脱敏、Ffi preview/创建/列表/获取/取消/删除参数与本地校验、全部业务错误码透传、previewShareDir、Fake 全脚本/默认数据/变更语义）、`test/transfer_jobs_page_test.dart`（13：第三 tab 路由/别名/旧 tab 回归、空态/骨架/错误重试、各字段与全部状态文案、刷新 loading/失败/下拉、取消与删除确认/loading 防重复/成功/失败、400ms 事件合并/lagged/resync/静默失败保留、手机 400×860 长文本与对话框不溢出、账号切换与登出重登隔离）、`test/files_transfer_test.dart`（11：桌/手机入口与响应式、本地链接校验与粘贴/空/失败、预览全选/取消全选/子集/提交 loading 防重复/参数透传/成功 SnackBar+invalidate+导航+新卡片、编辑失效重解析、空预览、need_password/invalid_password/过期/不存在、创建 insufficient_space 保留状态与重试、创建 need_password、子目录保存路径与 fsId、手机全流程不溢出）。
- 全量 `flutter test --no-pub`：**426 passed**（旧 391 全保留 + 35 个新增转存测试）；`flutter analyze --no-pub` 无问题；`flutter build windows --debug` 成功；`flutter test integration_test/ffi_data_smoke_test.dart -d windows --no-pub` 通过——新增真实未登录 `FfiTransferRepository().list()` 只读检查：`getAllTransfers()` 跨账号聚合在无 manager 时返回 **0 jobs（空列表，不报未登录）**，不发起预览/创建/取消/删除、不联网。

### 边界/未做
- 真实账号下的分享预览、创建转存、取消、删除、事件刷新与自动下载派生任务未做联网端到端（仅未登录真实空列表冒烟 + 注入 FFI 单测 + Fake/Widget 全流程）；真实 Core 的 `need_password/invalid_password/...` 业务码映射由 BridgeError 注入单测覆盖，未用真实失效/加密分享联网验证。
- 预览不做目录下钻（`previewShareDir` 仅有仓库与单测，未接 UI），不做分页「加载更多」；一次 `num: 100`，按 Core 返回展示；文件列表在对话框的同一滚动区内整体渲染（不另设内嵌虚拟列表）。
- `autoDownload` 暂不暴露 UI，固定传 `null`（由 Core 默认语义处理）；`isShareDirectDownload` 固定 `false`；`uid` 不传（活跃账号）；不提供批量取消/删除/清理；不提供分享链接历史或二维码/口令解析。
- 取消依赖 Core 的取消语义（成功后通常转 `transfer_failed`）；取消/删除后均重新 `list()`；删除只删任务记录，不删网盘文件/本地下载/临时目录（不调用 `cleanupOrphanedTempDirs`）。未知状态按终态展示原始串并允许删除，不自动探测；`get` 在 UI 层未使用（列表/操作刷新足以展示）。
- `list()` 不传 uid 以镜像旧前端并遵循 Core 跨账号聚合（真实 Core 无 manager 时安全空列表）；若未来需要在多账号下只显示当前账号，应改传 `uid`（当前未做）；旧 downloads/uploads 历史标签与转存 tab 无统一总数徽标。Android 实机未验证（界面响应式已有手机 widget 覆盖）。

## Windows 桌面体验二阶段（最新，优先于上文较早说明）：任务栏进度 / 拖拽上传 / 安装包

> 本轮完成 A 任务栏进度、B 拖拽上传、C Inno Setup 安装包（均已真实验证）；
> D 系统通知（可选）明确跳过。旧 426 个测试全部保留通过，新增 42 个测试，
> `flutter test --no-pub` 共 **468 passed**。

### A. 任务栏进度

**纯聚合（`lib/core/desktop/taskbar_progress.dart`，无平台/Flutter 依赖）**

- `TaskbarProgress` 值对象：`hidden`（平台值 `-1` 清除）、`normal(fraction)`
  （clamp 到 `0..1`，NaN/∞ 归 0）、`indeterminate`（平台值 `2.0`，即 `>1`）。
- `computeTaskbarProgress(downloads, uploads, {transferJobs = const []})` 策略
  （全部由 `test/taskbar_progress_test.dart` 锁定）：
  1. **下载/上传 running 任务为主**：只统计 `TransferStatus.running`；`paused`、
     `queued`、`completed`、`failed` 不计（也不会稀释 running 进度）。全部 running
     任务 `bytesTotal > 0` 时返回 `normal(sum(bytesDone) / sum(bytesTotal))`——
     按字节大小加权、下载与上传合计、`bytesDone < 0` 记为 0、最终比例 clamp
     `0..1`；任一 running 任务 `bytesTotal <= 0`（未知总大小）→ `indeterminate`。
  2. **转存任务仅在无 running 下载/上传时参与**：`TransferJob.status.isActive`
     （queued / checkingShare / transferring / downloading / cleaning）按
     `sum(transferredCount) / sum(totalCount)` 加权（文件数），任一活跃任务
     `totalCount <= 0` → `indeterminate`；终态（transferred/completed/
     transferFailed/downloadFailed）忽略。
  3. 两者皆无活跃 → `hidden`（清除）。
  - 字节总量与转存文件数单位不可比，因此 running 下载/上传存在时优先于
    transfer jobs，不做跨单位混算；仅有 paused 传输任务但存在 active transfer job
    时显示该 job 进度（已测）。
  - 仅 paused/queued/completed/failed 任务、全部完成/失败/移除、空列表 → 隐藏清除，
    不会残留进度条。
- `TaskbarProgressController`：值未变化不发平台调用（`_lastRequested` 去重）；
  更新经 `_chain.then` 串行化，慢的旧调用不会覆盖新值；平台异常/抛错被吞掉，首次
  失败记一条日志直到恢复（不刷屏、不崩 UI）；`clear()` 发送 hidden；`dispose()`
  在最后一次可见状态时补发 hidden 并忽略后续更新。
- `WindowsTaskbarProgressService`（`lib/core/desktop/windows_taskbar_progress.dart`）：
  使用 runner 的 `baidupcs/taskbar_progress` channel；`MissingPluginException` 缓存
  并降级，`PlatformException` 或原生返回 `false` 时本次回退到
  `windowManager.setProgressBar(progress.value)`。
- **原生修正（`windows/runner/taskbar_progress.{h,cpp}`，FlutterWindow 注册/销毁）**：
  `window_manager` 0.5.2 的 Windows 原生 `SetProgressBar` 有缺陷——`0..1` 分支也调用
  `SetProgressState(TBPF_INDETERMINATE)`，确定进度会显示成来回滚动的跑马灯而不是
  填充进度。runner 自有的 `baidupcs/taskbar_progress` channel 按语义正确调用
  `ITaskbarList3`：`<0` → `TBPF_NOPROGRESS`，`0..1` → `TBPF_NORMAL` +
  `SetProgressValue(value*1000, 1000)`，`>1` → `TBPF_INDETERMINATE`；所有 COM/无效
  窗口错误返回 `false` 不抛异常。监听 `TaskbarButtonCreated` 重放最后一次可见状态
  （托盘隐藏后重新显示或 Explorer 重启时重新出现进度条），`OnDestroy` 释放 COM 与
  channel handler。runner `CMakeLists.txt` 增编 `taskbar_progress.cpp` 并链接
  `ole32.lib`/`uuid.lib`。未新增依赖。

**挂载与生命周期（`lib/core/desktop/taskbar_progress_bridge.dart`）**

- `taskbarProgressControllerProvider` 默认 `null`（Android/Web/测试/demo 回退不触平台）。
  真实桌面启动且 Core 可用时，`main()` 创建 `TaskbarProgressController`（注入
  `WindowsTaskbarProgressService`），同时挂到 `DesktopShellController`（退出清理）并通过
  Provider 注入；`demoDataEnabledProvider == true` 或 Core 不可用时保持 `null`。
- `taskbarProgressProvider`（autoDispose）在非 demo 模式同时 watch
  `transferListProvider(download)`、`transferListProvider(upload)`、
  `transferJobsProvider`，计算聚合；`AsyncLoading/AsyncError` 无值时按空列表，
  已加载过的数据在静默刷新失败时保留 `AsyncValue.value`；demo 回退直接返回 hidden
  且不订阅 fake 任务列表。
- `TaskbarProgressBridge` 是挂在 `AppShell` 中的零尺寸 Widget：发布当前聚合值到
  controller（`controller` 去重 + 串行，重建不重复调用）；`dispose`（登出/门禁卸载）
  调用 `controller.clear()`；`DesktopShellController.exitApplication` 在销毁窗口前
  `dispose()` controller，清掉覆盖层并拒绝退出期间的后续更新；窗口隐藏到托盘时
  `AppShell`/bridge 仍挂载，进度继续更新并依赖 runner 的 `TaskbarButtonCreated`
  重放恢复显示。
- 未做：任务栏缩略图工具栏按钮、跳转列表/最近文件、托盘气泡；均不影响进度条。

**测试与真实验证**：`test/taskbar_progress_test.dart` 26 个（聚合全分支、值对象、
controller 去重/串行/失败日志一次/恢复/dispose、service 的 runner channel 与三种
fallback、`DesktopShellController` 隐藏→退出清理集成）；`test/taskbar_progress_bridge_test.dart`
5 个 Widget 测试（下载+上传加权与重建去重、全部完成后清除再启动恢复、transfer jobs
仅在无 running 传输时生效、demo 回退只清不显、登出卸载清理、平台失败不崩并恢复）。
`integration_test/taskbar_progress_smoke_test.dart` 在真实 Windows App 上运行
`flutter test integration_test/taskbar_progress_smoke_test.dart -d windows --no-pub`
**1 passed**：runner channel 对 `0.42`（normal）、`2.0`（indeterminate）、`-1.0`/
`0.0`/`1.0` 均返回 `true`（`ITaskbarList3` 调用成功），`WindowsTaskbarProgressService`
走原生 channel 未触发 fallback。

### B. 桌面向文件页拖拽上传

- 依赖：`desktop_drop: ^0.8.4`（实际解析 0.8.4；0.9.x 需 Flutter ≥3.47.7，本机 3.44.6
  不兼容）。`flutter pub get` 自动把 `desktop_drop_plugin.dll` 注册进
  `windows/flutter/generated_plugins.cmake` / `generated_plugin_registrant.cc` 并打入
  Release/Debug 构建；Android 端未重新构建验证。
- 可注入抽象（`lib/features/files/upload_drop_target.dart`）：
  - `uploadDropTargetBuilderProvider` 默认 `buildDesktopUploadDropTarget`（用
    `desktop_drop` 的 `DropTarget` 包裹整页，拖入/离开/释放分别转成回调并只转发本地
    路径）；Widget 测试 override 为 `_FakeDropRegion` 直接触发回调，不触平台通道。
  - `droppedPathClassifierProvider` 默认 `FileSystemDroppedPathClassifier`
    （`FileSystemEntity.isDirectory/isFile`；不存在/异常返回 `null` 忽略）；测试用
    fake 分类，不要求路径真实存在。
- 文件页（`lib/features/files/files_page.dart`）：整个页面（含头部/列表/搜索/空态）
  被 drop 区域包裹；拖入时 `_dropHovering=true`，在文件面板 Stack 顶层显示
  `files-drop-overlay` 高亮遮罩与 `files-drop-hint`「松开以上传到 <当前目录>」+
  「支持同时拖入多个文件或文件夹」；拖离/释放/被拒绝后立即移除。目录文案取当前
  `breadcrumbs`（搜索状态保留当前目录，覆盖层仍显示当前目录）。
- 行为：`_handleDrop` 清理空/空白路径并去重，分类后文件走
  `enqueueUploadFiles(localPaths, remoteDirectory, encrypt, conflictStrategy:
  options.conflictStrategy?.wireValue, skipRapidUpload)`，目录走
  `enqueueFolderUpload(localFolder, remoteFolder: remoteChildPath(remoteDirectory,
  basename || 'upload'), 同选项)` 并注册 `uploadScansProvider.startScan(...)`、
  invalidate 上传列表；与上传按钮共用 `_enqueueUploads`（`_runUpload` 也改为复用），
  成功/部分失败/全部失败/文件夹扫描开始的 SnackBar 文案与逻辑完全沿用；drop 不会
  自动跳转页面（SnackBar 告知，上传 Tab/扫描卡片/事件刷新照常更新）。
- 当前上传选项：`_uploadOptions`（打开上传来源面板时修改并记住的 encrypt /
  conflictStrategy / skipRapidUpload）直接用于拖入，测试覆盖自定义选项。
- 边界策略：`_uploadBusy` 时拒绝并 SnackBar「正在上传中，请等待当前上传完成后再拖入
  文件。」（在分类之前及异步解析目录后各检查一次，不入队、不防抖）；demo/离线回退
  （`demoDataEnabledProvider == true`）拒绝并 SnackBar「当前处于演示或离线回退模式，
  拖入的文件不会上传。」；Core 异常（文件/扫描启动失败）按既有 `CoreException` 文案
  SnackBar 并恢复按钮可用；不存在/不可读/分类抛错的路径静默忽略；过滤后无有效路径
  不调用仓库。
- 测试：`test/upload_drop_test.dart` 11 个 Widget 测试（多文件上传到当前工作目录并
  刷新 Uploads、拖入/离开与空/消失/拒绝路径安全忽略、沿用上传面板选项、文件+目录+
  重复+缺失混合、busy 拒绝并可再次拖入、demo 回退拒绝、Core 异常/部分失败/全失败/
  扫描启动失败提示、搜索状态下仍用当前目录、400×860 手机宽度）。真实 `desktop_drop`
  的鼠标拖拽未自动化（插件注册与 DLL 打包已验证，Widget 层用 fake builder 覆盖
  回调接线）；需按下方手工步骤在 Explorer 实际拖拽确认。

### C. Windows 安装包（Inno Setup，已真实编译并验证）

- 工具：通过官方 winget 包 `JRSoftware.InnoSetup` 安装 **Inno Setup 6.7.3**（per-user
  安装于 `%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe`）。
- 更新 `installer/baidupcs.iss`：版本号默认 `1.0.0`，可由 `/DMyAppVersion=<version>`
  覆盖；版本资源 `1.0.0.0`；`SetupIconFile` 使用 runner 的 `app_icon.ico`；包含
  `baidupcs_app.exe`、全部 `*.dll`（`flutter_windows.dll`、`pcs_bridge.dll`、
  `desktop_drop_plugin.dll`、`window_manager_plugin.dll`、`tray_manager_plugin.dll`、
  `windows_single_instance_plugin.dll`、`screen_retriever_windows_plugin.dll`、
  `url_launcher_windows_plugin.dll`、`dartjni.dll`）、`data\*`（递归，含 `app.so`、
  `icudtl.dat`、`flutter_assets\assets\tray.ico`）与仓库根 `LICENSE`（装为
  `LICENSE.txt`）；`PrivilegesRequired=lowest` 默认当前用户安装；创建开始菜单组，
  桌面快捷方式任务默认不勾选；`[UninstallRun]` 以 `taskkill` 结束仍运行的
  `baidupcs_app.exe`，`[Code]` 卸载后删除 HKCU Run / StartupApproved 的 `BaiduPCS`
  值（保留 `%APPDATA%` 偏好）。
- 可复现脚本 `installer/build_installer.ps1`：从 `pubspec.yaml` 解析版本
  （`1.0.0+1` → `1.0.0`）、自动定位 ISCC、默认运行 `flutter build windows --release`
  （`-SkipReleaseBuild` 可复用现有 Release 产物）、校验 exe/关键 DLL/tray.ico、调用
  ISCC 输出到 `app/build/installer/BaiduPCS-Setup-<version>.exe` 并打印大小、
  FileVersion/ProductVersion 与 SHA256。安装包输出位于 `app/build/`，被
  `app/.gitignore` 的 `/build/` 忽略，不提交。
- **真实构建结果**：
  - `flutter build windows --release` 成功（冷缓存含 Rust release/AOT，约 509s）；
    Release 目录含上述 9 个 DLL 与 `data\app.so`/`data\icudtl.dat`/flutter_assets。
  - `powershell -NoProfile -ExecutionPolicy Bypass -File installer\build_installer.ps1
    -SkipReleaseBuild` → ISCC 编译成功（18.9s）：
    `app/build/installer/BaiduPCS-Setup-1.0.0.exe`，**20,118,145 字节（19.19 MB）**，
    FileVersionRaw/ProductVersionRaw `1.0.0.0`（资源管理器属性显示 `1.0.0`），SHA256
    `E982DE6B5D95C59453FF450DCF225A90A0A58A0EE9028E122B83A0651369572C`。
  - **最新刷新（2026-12-18 23:2x，包含设置增强/文件分页/上传批量等后续功能）**：
    `flutter build windows --release --no-pub` 增量构建 195.9s 成功；
    `installer\build_installer.ps1 -SkipReleaseBuild` 重新编译 →
    `BaiduPCS-Setup-1.0.0.exe` **20,523,719 字节（19.57 MB）**，FileVersion `1.0.0.0`，
    SHA256 `6638C832C13E3051E4233FDB78608CD7718E68EF6E4F0FC8A6FCBF310111D84C`；
    静默安装到 `D:\TempReal\BaiduPCSInstallCheck` 退出码 0，含 exe、9 个 DLL、tray.ico；
    静默卸载退出码 0，安装目录与开始菜单项已移除、无残留进程（本次未重复托盘右键交互测试，沿用上方同配置安装器的启动/托盘退出验证）。上方旧哈希为 01:54 首次构建的历史记录。
  - **再次刷新（2026-12-19 01:03，包含实时静默刷新与转存增强等最新代码）**：
    `flutter build windows --release --no-pub` 增量 32.4s 成功；ISCC 重编 →
    `BaiduPCS-Setup-1.0.0.exe` **20,565,266 字节（19.61 MB）**，FileVersion `1.0.0.0`，
    SHA256 `1D03F109FCC71E71A3EB1A9DD9C9D1919E731052622A404A6CC9674DC6F6BA31`；
    静默安装到 `D:\TempReal\BaiduPCSInstallCheck2` 退出码 0（exe、9 DLL、tray.ico 齐全），
    静默卸载退出码 0、目录完全移除。此前 19.57MB / `6638C832...` 为 23:22 构建的历史记录。
  - **最终汇总刷新（2026-12-19 02:59，包含编辑对话框、系统通知、下载批量等全部最新代码）**：
    `flutter build windows --release --no-pub` 增量 98.5s 成功；ISCC 重编 →
    `BaiduPCS-Setup-1.0.0.exe` **20,704,079 字节（19.74 MB）**，FileVersion `1.0.0.0`，
    SHA256 `173A79446A2ED0D5114D4417E0954E3765DC96CCDDC86D130FC31BDFD1439E78`；
    静默安装到 `D:\TempReal\BaiduPCSInstallCheck3` 退出码 0（exe、10 个 DLL 含 `local_notifier_plugin.dll`、tray.ico 齐全），
    静默卸载退出码 0、目录完全移除。此前 20,654,054 bytes / `5D6E31F7...` 为 02:15 构建（不含下载批量）的历史记录。
  - **统一最新汇总刷新（2026-12-19 19:16，包含自动备份密钥管理、分享同步高级轮询/过滤、Windows 全局快捷键，以及此前编辑/通知/下载批量等全部代码）**：
    `flutter build windows --release --no-pub` 增量 167.0s 成功；ISCC 重编 →
    `BaiduPCS-Setup-1.0.0.exe` **20,779,568 字节（19.82 MB）**，FileVersion `1.0.0.0`，
    SHA256 `52C77BBB9BF89F33DA542A05694839DC345E34E8BCCDA6D944F340E3E1D2A046`；
    静默安装到 `D:\TempReal\BaiduPCSInstallCheck4` 退出码 0（exe、10 个 DLL 含 `local_notifier_plugin.dll`、tray.ico 齐全），
    静默卸载退出码 0、目录完全移除。此前 20,704,079 bytes / `173A7944...` 为 02:59 构建（不含密钥管理/高级分享同步/全局快捷键）的历史记录。
    本轮未重复托盘交互与真实物理按键验证，沿用前面同配置安装器的启动/托盘退出结论与下文全局快捷键章节的手工步骤。
  - **最终统一刷新（2026-12-19 20:13，含自动备份高级配置 UI 与 `smart_dedup` wire 修正）**：
    `flutter build windows --release --no-pub` 增量 33.2s 成功；ISCC 重编 →
    `BaiduPCS-Setup-1.0.0.exe` **20,810,010 字节（19.85 MB）**，SHA256 `1FB31DAF34445FBDBFBD60A5B976F33D394B7CB4CED728701E9B80EDCEB8E4F0`；
    静默安装到 `D:\TempReal\BaiduPCSInstallCheck5` 退出码 0（exe、10 DLL 含 `local_notifier_plugin.dll`、tray.ico 齐全），静默卸载退出码 0、目录移除。
    此前 20,779,568 bytes / `52C77BBB...` 为 19:16 构建历史记录。
  - **最终最新汇总刷新（2026-12-20 13:56，包含备份记录统计/清理与下载任务「打开所在文件夹」FFI/UI）**：
    `flutter build windows --release --no-pub` 增量 125.9s 成功；ISCC 重编（13.594s）→
    `BaiduPCS-Setup-1.0.0.exe` **20,846,436 字节（19.88 MB）**，FileVersion `1.0.0.0`，SHA256 `A19D8CEB19AA89C13819B7F85F0D4117D98108E2F29D5E50343301996131758A`；
    静默安装到 `D:\TempReal\BaiduPCSInstallCheck6` 退出码 0（exe、10 DLL 含 `local_notifier_plugin.dll`、`pcs_bridge.dll`、tray.ico 齐全），静默卸载退出码 0、目录移除。
    该包与以下 2026-12-20 Android 产物均为含截至第三十四轮全部代码的最新统一包；未重复托盘交互/物理按键验证。
- **Android 生产 upload 密钥已生成并用于最终签名（2026-12-20 14:51–14:52）**：
  - 按用户明确授权（「你直接生成吧」），在仓库外 `D:\Keys` 生成项目专用 upload keystore：`D:\Keys\pcs-upload.jks`（PKCS12，RSA 4096，alias `upload`，有效期 10000 天，DN `CN=BaiduPCS Upload, O=BaiduPCS-Rust, C=CN`；证书 SHA-256 `82:6C:37:96:B6:69:83:58:FE:77:FB:88:E2:3F:6E:CA:0D:8D:CF:DE:45:2F:64:2A:84:13:2A:FE:B1:1D:09:5B`；keystore 文件 SHA-256 `24D44BE7A4E89815CD428BC642F5D0C3B0C854901BBF7C683A3EABEA06B5A22E`）。
  - 随机强密码与别名等备份在仓库外 `D:\Keys\pcs-upload.credentials.txt`（已限制为当前用户/SYSTEM ACL；**密码未写入 README、源码、日志或对话**）。`app/android/key.properties` 已写入并 gitignored（`git check-ignore` 确认）。**请立即把 `D:\Keys` 的 keystore 与凭据文件备份到安全离线介质/密码管理器；不要提交 git 或发送给他人**。迁移机器后需修改 `key.properties` 的 `storeFile` 路径并保留同一 keystore。
  - `flutter build appbundle --release`（`bundleRelease` 8.4s）→ `app/build/app/outputs/bundle/release/app-release.aab` **138,242,746 字节**，2026-12-20 14:51:35，SHA256 `881EE65BEBA96CAE87A6CFB066D5712A224FBAA6F33610F3FE2A932A41D6E9A9`；`keytool -printcert -jarfile` 确认签名者为 `CN=BaiduPCS Upload, O=BaiduPCS-Rust, C=CN`（非 Android Debug），SHA-256 `82:6C:37…095b`。
  - `flutter build apk --release`（`assembleRelease` 6.1s）→ `app/build/app/outputs/flutter-apk/app-release.apk` **150,703,109 字节（143.7 MiB）**，2026-12-20 14:51:53，SHA256 `3DC071DF97739C399A571DC58639CF19A9B32391702450AFC908C284185E86CA`；`apksigner verify --print-certs` 确认 `CN=BaiduPCS Upload`、证书 SHA-256 `826c3796…095b`、SHA-1 `6027cada…e305`。
  - 使用该 upload 签名 APK 重新做 Android 15 x86_64 模拟器冒烟：先卸载旧 Debug 签名应用（签名不同不能覆盖安装），全新安装成功；冷启动 **1.982s**；pid 2761 存活、`topResumedActivity` 正确、logcat 无 FATAL/AndroidRuntime/SIGSEGV/UnsatisfiedLinkError/E.flutter；真实 Rust Core 二维码渲染成功（截图 `app/build/android-smoke-release-login.png` 已更新），模拟器已关闭。
  - 之前 14:06:02 的 `B03D425F…` AAB 与 14:05:16 的 `06A5D0EB…` APK 均为 Debug 证书预演包历史记录（文件已被上述 upload 签名产物覆盖）。分发给曾安装旧 Debug 签名 APK 的设备前需先卸载旧包；Google Play 上传使用最新 `app-release.aab` 并启用 Play App Signing（本 keystore 为 upload key，Play 生成/保管 app signing key）。未做 Play Console 实际上传/审核。
- **用户真机验收与直接分发模式（2026-12-20 17:39，用户报告）**：
  - 用户确认：Windows 安装包与 Android 签名 Release APK 均已安装成功，在真实账号下正常登录、正常下载文件。
  - 用户没有 Google Play 开发者身份，明确**不启用 Play App Signing、不上架 Play，按现有安装包直接分发即可**。因此 Play Console/内部测试轨道/Play App Signing/bundletool 商店验证不再是当前待办；AAB 仅作为附带产物。
  - **直接分发正式产物**：Windows `app/build/installer/BaiduPCS-Setup-1.0.0.exe`（20,846,436 bytes，SHA256 `A19D8CEB19AA89C13819B7F85F0D4117D98108E2F29D5E50343301996131758A`）；Android `app/build/app/outputs/flutter-apk/app-release.apk`（150,703,109 bytes，SHA256 `3DC071DF97739C399A571DC58639CF19A9B32391702450AFC908C284185E86CA`，项目密钥证书 `CN=BaiduPCS Upload`，SHA-256 `82:6C:37…095B`）。**不要分发 `app-debug.apk`**。
  - 后续 Android 升级包必须继续用同一 `D:\Keys\pcs-upload.jks` 签名（否则旧安装无法覆盖升级，只能卸载重装）；请把 `D:\Keys` 的 keystore/凭据离线备份。直接分发意味着 Android 需用户允许安装未知来源应用、Windows 未签名安装器可能出现 SmartScreen 提示，且没有商店自动更新/安全扫描；分发给他人时请一并提供 SHA-256 便于校验。
- **Android 最终统一刷新（2026-12-20 14:06，含备份记录清理与打开所在文件夹）**：
  - `flutter build apk --debug --no-pub`（Gradle `assembleDebug` 203.3s）→ `app-debug.apk` **359,516,864 字节（约 359.5MB）**，2026-12-20 13:59:42。
  - `flutter build apk --release`（不加 `--no-pub`；Gradle `assembleRelease` 324.5s）→ `app-release.apk` **150,703,109 字节（143.7 MiB）**，2026-12-20 14:05:16，SHA256 `06A5D0EB22C8613DF3C81B96D47EE5FEE2A0425B619EF9B4614F629860718EEA`，含三 ABI `libflutter.so`+`libpcs_bridge.so`，`apksigner` 确认为 `CN=Android Debug` 签名（SHA256 `5811537e…`，非生产）。
  - Release 模拟器复验：Android 15 x86_64 `pcs_test` 全新安装成功、冷启动 **2.665s**、pid 存活（2463）、`topResumedActivity` 为应用、logcat 无 FATAL/AndroidRuntime/SIGSEGV/UnsatisfiedLinkError/E.flutter，真实 Rust Core 二维码成功渲染（截图 `app/build/android-smoke-release-login.png` 已更新），模拟器已关闭。
  - `flutter build appbundle --release`（不加 `--no-pub`；`bundleRelease` 34.7s）→ `app-release.aab` **138,241,903 字节（131.8MB）**，2026-12-20 14:06:02，SHA256 `B03D425F1291E13E211AFE531DD81F9B12BCE2D354F6CF95F9174DC0D9A41EC7`；`keytool -printcert -jarfile` 确认为 `CN=Android Debug` 签名的**预演 AAB（不能上传 Play 正式发布）**；`android/key.properties` 不存在、无测试密钥残留。
- **Android Release AOT 首次构建与模拟器冒烟（2026-12-19 20:32，重要修复）**：
  - Release 构建曾因调试遗留的 `GeneratedPluginRegistrant.java` 含 `IntegrationTestPlugin`（dev 依赖不在 release classpath）编译失败；删除后若只跑 `--no-pub` 会缺失整份 registrant，安装后启动即因插件未注册/JNI 未初始化 SIGSEGV。
  - 正确流程：`flutter pub get --offline` 可重建 registrant（含 integration_test）；**`flutter build apk --release`（不要加 `--no-pub`）** 会重新生成 release registrant（仅 file_picker/desktop_drop/jni/jni_flutter/url_launcher，不含 integration_test）。最终 `assembleRelease` 成功；产物 `app/build/app/outputs/flutter-apk/app-release.apk` **150,273,345 字节（143.3 MiB / 约 150.3MB）**，SHA256 `0161A13E6C9D0E28C2E1515005D280069F8E1C8607F3632D78A04701D5273AA9`，含 arm64-v8a/armeabi-v7a/x86_64 的 `libflutter.so` 与 `libpcs_bridge.so`；**仍用 Android Debug 证书签名**（`CN=Android Debug`，apksigner SHA256 `5811537e...`），不是生产发布签名。
  - **Release 专用缺陷**：Flutter 模板只在 debug/profile manifest 声明 `INTERNET`，release 启动后 QR 获取失败 `Failed to fetch qrcode sign`；已在 `android/app/src/main/AndroidManifest.xml` 添加 `<uses-permission android:name="android.permission.INTERNET"/>`，aapt2 确认 release APK 含该权限。
  - 修复后 Android 15 x86_64 模拟器 `pcs_test`：全新安装成功、冷启动 **1.165s**、pid 存活（3268）、`topResumedActivity` 正确、logcat 无 FATAL/AndroidRuntime/SIGSEGV/UnsatisfiedLinkError/E.flutter；真实 Rust Core 二维码正常渲染（截图 `app/build/android-smoke-release-login.png`），模拟器已关闭。未做 release 真实登录/真机/上架；AAB 构建与可选生产签名见下。
  - 同日 20:13:58 的 `app-debug.apk` **359,197,348 字节**为含 `smart_dedup` 修正的最新 Debug 包（历史 19:19 359,122,487 bytes 早于该修正）。
- **Android 可选生产签名与 AAB 预演（2026-12-19 20:39）**：
  - `android/app/build.gradle.kts` 现在读取 `android/key.properties`（已 gitignore）：`storePassword`、`keyPassword`、`keyAlias`、`storeFile`（绝对路径或相对 `app/android/app`）。存在时 release/appbundle 使用 `signingConfigs.release`；不存在时回退 debug 证书仅供本地 AOT 预演，**Store 发布必须提供自己的 upload keystore**。模板见 `android/key.properties.example`。仓库不包含任何真实 keystore/密码。
  - 路径验证：临时在 `D:/TempReal/pcs-test-upload.jks` 生成一次性测试 upload 证书并写 `key.properties`，`flutter build appbundle --release`（Gradle `bundleRelease` 15.1s）成功产出 **137,817,009 字节（131.4MB）** AAB，`keytool -printcert -jarfile` 确认签名者为 `CN=BaiduPCS Temp Upload`（非 Debug）；随后**删除临时 keystore、key.properties 与该测试 AAB**，未留任何测试私钥。
  - 回退验证：移除 `key.properties` 后再次 `flutter build appbundle --release`（7.7s）成功：`app/build/app/outputs/bundle/release/app-release.aab` **137,816,959 字节（131.4MB）**，SHA256 `6534CC06B988917208122C2532879312C54F4E03FBDD58D96CF40478A9F047A0`，`keytool` 确认为 `CN=Android Debug` 签名的**预演 AAB（不能上传 Play 正式发布）**。
  - 可选生产签名验证不代表正式发布：真实 upload keystore/密码需用户或 CI 秘密管理提供；未做 Play Console 上传/内部测试轨道/真机/App Bundle 安装测试（可用 bundletool 从 AAB 生成 APK，但当前未安装该工具）。
- **真实静默安装/启动/卸载验证**（临时目录 `D:\TempReal\BaiduPCSTest`）：
  - `Start-Process BaiduPCS-Setup-1.0.0.exe -ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES',
    '/NORESTART','/DIR=D:\TempReal\BaiduPCSTest' -Wait` → 退出码 0（约 2s）。
  - 安装目录含 exe、9 个随包 DLL、`LICENSE.txt`、`unins000.exe/.dat`、`data`
    （`tray.ico` 存在）；exe VersionInfo `1.0.0+1` / `BaiduPCS`；开始菜单生成
    `Programs\BaiduPCS` 组；默认未创建桌面快捷方式（任务未勾选）。
  - 启动已安装的 Release `baidupcs_app.exe`：窗口标题 `BaiduPCS`、可见、物理
    `321,69,1920×1230`（150% DPI 下逻辑 1280×820 居中）；托盘图标注册成功
    （`Shell_NotifyIconGetRect` 有效，rect `1935,1368,48,72`）；发送托盘退出菜单命令
    后退出码 **0**，无残留进程。
  - `unins000.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART` → 退出码 0；安装目录被
    完全移除，开始菜单组、卸载注册表项、桌面快捷方式均为 0 残留；安装/启动过程产生的
    `window_state.json` 与临时目录已清理（`%APPDATA%\com.baidupcs\BaiduPCS` 仅保留
    既有 `core`）。未在干净虚拟机验证，也未做升级安装/覆盖安装测试。

### D. 系统通知（二阶段曾跳过；已由后续轮次实现）

> 更新：系统通知已在下一轮以 `local_notifier 0.1.6` 实现并通过真实原生冒烟，映射、
> 开关、持久化、验证结果与边界见文末「Windows 桌面系统通知（最新）」。以下保留二阶段
> 当时的决定记录，不再代表当前状态。

- **二阶段当时未引入** `local_notifier` 或其它通知插件，不发送下载/上传/转存完成或失败的系统
  Toast。原因：二阶段把时间用于确保 A/B/C 的构建与真实进程验证；Windows Toast 需额外
  的 COM/AppUserModelID/快捷方式（开始菜单 AppID）与通知生命周期验证，且当前依赖集
  下新原生插件的兼容性未验证，按任务说明「风险高/时间不足可跳过」处理。应用内任务
  状态、SnackBar 与事件刷新不受影响。后续若做：优先选择支持 Windows shortcut + AUMID
  的成熟包，并只在真实桌面且用户开启通知偏好时触发，测试仅注入 fake。

### 二阶段改动文件与验证总结

- 新增：`lib/core/desktop/taskbar_progress.dart`、
  `lib/core/desktop/windows_taskbar_progress.dart`、
  `lib/core/desktop/taskbar_progress_bridge.dart`、
  `lib/features/files/upload_drop_target.dart`、
  `windows/runner/taskbar_progress.{h,cpp}`、
  `test/taskbar_progress_test.dart`、`test/taskbar_progress_bridge_test.dart`、
  `test/upload_drop_test.dart`、`integration_test/taskbar_progress_smoke_test.dart`、
  `installer/build_installer.ps1`。
- 修改：`pubspec.yaml` / `pubspec.lock`（+`desktop_drop ^0.8.4` 及传递依赖）、
  `lib/main.dart`、`lib/app/shell/app_shell.dart`、`lib/core/desktop/desktop_shell_controller.dart`
  （可选 taskbar 清理）、`lib/features/files/files_page.dart`（共享 `_enqueueUploads`、
  drop 区域/遮罩/分类与上传选项）、`lib/core/l10n/app_strings.dart`（拖拽中英文文案）、
  `windows/runner/flutter_window.{h,cpp}`、`windows/runner/CMakeLists.txt`、
  `windows/flutter/generated_plugins.cmake` / `generated_plugin_registrant.cc`（pub get
  自动生成，新增 desktop_drop 注册）、`installer/baidupcs.iss`、`README.md`。
- 验证命令结果：`flutter analyze --no-pub` **No issues found**；`flutter test --no-pub`
  **468 passed**（原 426 全部保留通过，无旧测试断言改动；新增 42 = 26 taskbar + 5 bridge
  + 11 drop）；`flutter build windows --debug` 成功；`flutter build windows --release`
  成功；`integration_test/taskbar_progress_smoke_test.dart -d windows --no-pub`
  **1 passed**。既有 4 项 FFI Windows 集成冒烟本轮未重跑（未改 FFI/Core/桥接代码）。
  未执行 commit / `flutter clean`；无残留 Flutter/CMake/MSBuild/baidupcs_app 进程。

### 手工验证步骤（二阶段）

1. **任务栏进度**：`cd app && flutter run -d windows`（或安装后的 Release exe），登录
   真实账号并开始下载/上传：Windows 任务栏应用按钮出现**绿色确定进度填充**并随
   `bytesDone/bytesTotal` 增长；同时开始多个下载+上传时按总字节加权；若存在总大小
   未知（`bytesTotal=0`）的 running 任务则显示滚动/不确定状态；转存任务仅在无
   running 下载/上传时显示文件数进度；暂停全部→清除，全部完成/失败/删除→清除；
   运行中关闭到托盘再显示（或 Explorer 重启）后进度仍在；退出应用/注销后无残留。
2. **拖拽上传**：文件页（桌面或手机宽度）用资源管理器拖入多个文件、文件夹或混合：
   拖入时整页出现高亮遮罩「松开以上传到 <当前目录>」；松开后文件进入上传 Tab，文件夹
   出现扫描跟踪卡片并在完成后生成上传任务；在子目录/搜索状态中拖入仍上传到当前目录；
   先在上传面板选中加密/冲突策略/跳过秒传再拖入，Transfers 中参数应与所选一致；上传
   进行中再次拖入应提示「正在上传中…」且不入队；演示/离线回退模式拖入应提示不会上传；
   拖入不存在的路径安全忽略。
3. **安装包**：`cd app && powershell -ExecutionPolicy Bypass -File installer\build_installer.ps1`
   （已安装 Inno Setup 6 时可加 `-SkipReleaseBuild` 复用 Release 产物）；在临时目录
   静默安装验证后运行 `unins000.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART` 卸载，
   确认安装目录/快捷方式/卸载项/HKCU 启动项无残留。
4. **系统通知**：二阶段当时未实现；后续轮次已实现，手工步骤见文末「Windows 桌面系统通知（最新）」。

## 自动备份 `/backup` 真实化（最新，优先于上文较早的占位描述）

### 数据模型与 JSON 解析
- [models.dart](lib/data/models.dart) 新增：`BackupDirection`（upload/download/sync/unknown）、`BackupTaskStatus`（queued/preparing/transferring/completed/partially_completed/cancelled/failed/paused/unknown，wire 值来自 Rust `BackupTaskStatus` 的 `snake_case` serde）、`BackupTriggerType`（watch/poll/manual/unknown）、`BackupConfig`（id/name/localPath/remotePath/direction/rawDirection/watchEnabled/watchDebounceMs/pollEnabled/pollMode/pollIntervalMinutes/pollScheduleHour/pollScheduleMinute/filterIncludeExtensions/filterExcludeExtensions/filterExcludeDirectories/maxFileSizeBytes/minFileSizeBytes/encryptEnabled/uploadConflictStrategy/downloadConflictStrategy/syncConflictStrategy/syncInitMode/needsFullSync/enabled/createdAt/updatedAt/ownerUid，并保留原始 `rawMap`；`copyWith` 支持 enabled/encrypt/updatedAt 并同步 rawMap 对应键）、`BackupCreateOutcome{config,warnings}`、`BackupTask`（id/configId/status/rawStatus/subPhase/triggerType/rawTriggerType/completedCount/failedCount/skippedCount/totalCount/transferredBytes/totalBytes/scanProgress?/createdAt?/startedAt?/completedAt?/errorMessage?/ownerUid?；`progress` 在 totalBytes>0 时按字节、否则按文件数、completed 恒为 1；`hasError`/`hasScanProgress`/`hasProgressTotals`）、`BackupScanProgress`、`BackupTaskPage{tasks,total,page,pageSize,hasMore,nextPage}`、`BackupManagerStatus`、`BackupEncryptionStatus`（`displayAlgorithm` 将 Core Debug 串 `Aes256Gcm`/`ChaCha20Poly1305` 映射为 `AES-256-GCM`/`ChaCha20-Poly1305`，未知原样显示）。
- [ffi_backup_repository.dart](lib/data/ffi/ffi_backup_repository.dart)：公开容忍式解析函数 `parseBackupConfigJson` / `parseBackupConfigListJson` / `parseBackupCreateOutcomeJson` / `parseBackupTaskJson` / `parseBackupTaskPageJson` / `parseBackupDateTime`。JSON 语法错误、顶层类型不符（期望对象/数组）、`tasks` 非数组、任务项非对象、创建结果缺少 `config` 对象统一抛 `CoreException(code: 'backup_invalid', retryable: false)` 并带字段/原因说明，不让 `FormatException`/类型错泄漏。配置缺省字段按 Core serde 默认（watch enabled true/debounce 3000、poll enabled true/mode interval/interval 30、filter 空数组/0、encrypt false、enabled true）；未知 direction/strategy 原样保留（未知 direction → `BackupDirection.unknown`，UI 显示「未知方向（raw）」）；未知任务状态保留 `rawStatus`。计数字段负数归 0、缺省 0；`owner_uid` 非数字/负数/缺失 → null；时间字段接受 RFC3339 字符串（含偏移、小数秒）、秒/毫秒整数或数字字符串；缺省/空/非法月份日期/越界时间/超范围/NaN/其他类型一律返回 null 不抛错；合法 RFC3339 字符串先用正则校验日历日期（避免 Dart normalize 溢出日期）再 `DateTime.tryParse`。
- `BackupRepository` 抽象（[repositories.dart](lib/data/repositories.dart)）：`managerStatus()`、`encryptionStatus()`、`listConfigs()`、`createConfig({name, localPath, remotePath, direction, encryptEnabled})`、`enableConfig(id)`、`disableConfig(id)`、`deleteConfig(id)`、`trigger(configId)`、`listTasks(configId,{page=1,pageSize=10})`、`pauseTask(id)`、`resumeTask(id)`、`cancelTask(id)`、`deleteTask(id)`。`FfiBackupRepository({FfiBackupApi? api})` 经可注入 `FfiBackupApi`（默认生成绑定 `listBackupConfigsJson/createBackupConfigJson/enableBackupConfigJson/disableBackupConfigJson/deleteBackupConfig/triggerBackup/listBackupTasksJson/pauseBackupTask/resumeBackupTask/cancelBackupTask/deleteBackupTask/getBackupManagerStatus/getBackupEncryptionStatus`），全部经 `guardFfi` 保留 Core `code/message/retryable`；空 id/空名称/空本地或云端路径/未知方向/`page<1`/`pageSize<1` 本地抛 `invalid_argument` 且不调 FFI。`createConfig` 仅发送最小 JSON：`{name, local_path, remote_path, direction, encrypt_enabled}`（字符串 trim；watch/poll/filter/冲突策略由 Core 默认填充），解析返回 `{config,warnings}`。`listTasks` 传 `page/page_size`；`trigger` 返回 trim 后的 `taskId`；manager/encryption DTO 负计数防御性归 0，`keyCreatedAt` 字符串解析为 DateTime?；不请求/不持有加密密钥明文。
- [fake_backup_repository.dart](lib/data/fake_backup_repository.dart)：`FakeBackupRepository({seedDemo=true, initialConfigs?, initialTasks?, latency=Duration.zero})`，`seedDemo:false` 或传入 `initialConfigs` 可关闭默认演示数据。默认 2 配置（upload「工作文档自动备份」enabled+加密、sync「设计素材双向同步」disabled+needsFullSync）；upload 12 个任务（默认分页 10，可测加载更多）覆盖全部 8 个状态，sync 3 个历史任务；`managerStatus()` 无 override 时按当前数据计算（configCount、active+paused 数、enabled 且 watch 的配置数与 watcherRunning、enabled+poll 且 mode≠disabled 的配置数、encryptionEnabled）；加密状态字段可改（默认 enabled/hasKey true、`Aes256Gcm`、固定 keyCreatedAt）；`managerStatusOverride/encryptionStatusOverride` 可固定状态；各类 `*Error` 脚本、`createWarnings`、`latency`、调用计数与参数记录（`createHistory/enableIds/disableIds/deleteConfigIds/triggerIds/listTasksHistory/pauseTaskIds/resumeTaskIds/cancelTaskIds/deleteTaskIds` 等）、`tasksOf/setTasksForConfig/replaceConfigs`。变更语义：创建生成 `backup-90001+`（trim 输入、默认 enabled、按方向填策略、sync needsFullSync、插入列表并初始化空任务表）、启停返回更新后配置（updatedAt=now）、trigger 插入队首 manual/queued 任务 `bt-95001+` 并返回 id、删除配置移除配置与任务记录；任务操作按 Core 状态限制（paused→resume 在 fake 中回到 queued；cancel 设 cancelled+completedAt；delete 仅 terminal 移除；违反约束抛 `invalid_argument`；脚本错误优先原样抛出）。Fake 仅用于演示/Widget 测试，不模拟真实扫描/传输、trigger 冲突检测、事件流或延时状态推进。
- 装配：`backupRepositoryProvider` 默认 `FakeBackupRepository(latency: fakeLatency)`；[main.dart](lib/main.dart) 真实 Core 可用分支 `overrideWith((Ref ref) => FfiBackupRepository())`。`AuthController._refreshDataCaches()` 额外 invalidate `backupRepositoryProvider`、`backupManagerStatusProvider`、`backupEncryptionStatusProvider`、`backupConfigsProvider` 与整个 `backupTasksProvider` family，切账号/登录/登出释放旧状态并重载；页面同时监听 `authUserProvider` uid 变化清空展开项/操作中标记。

### 控制器与页面（`lib/features/backup/`）
- [backup_controller.dart](lib/features/backup/backup_controller.dart)：三个独立 autoDispose `AsyncNotifier`：`backupManagerStatusProvider`、`backupEncryptionStatusProvider`、`backupConfigsProvider`（首载 loading/error；`refresh()` 手动静默刷新、失败抛错保留旧快照；`setEnabled/deleteConfig/trigger/createConfig` 带 defensive busy guard，成功后用 Core 返回配置乐观更新并静默重载配置、按需 invalidate manager 状态，失败原样抛 `CoreException` 不改列表）；`backupTasksProvider(configId)` autoDispose family 返回 `BackupTaskListState{tasks,total,page,pageSize,loadingMore,loadMoreError,hasMore}`：首载 page1 size10，`refresh()` 重载 page1（保留旧快照直到成功），`loadMore()` page+1 合并按 id 去重、`total` 至少为累积长度、失败保留已有 tasks 并把错误放 `loadMoreError`；`pauseTask/resumeTask/cancelTask/deleteTask` 成功后 invalidate manager 状态并 `refresh()` page1。无 timer/轮询，无需释放计时器；autoDispose 离开页面/收起配置/切账号即释放。
- [backup_page.dart](lib/features/backup/backup_page.dart)：替换 `/backup` 占位（[router.dart](lib/app/router.dart) 构建 `BackupPage`；`/share-sync` 保持 `FeaturePlaceholderPage`）。`PageHeader` 桌面 `backup-refresh-button`（OutlinedButton）+ `backup-new-button`（FilledButton），手机同名两枚 IconButton；页面列表 `backup-list` 支持 RefreshIndicator 下拉刷新与顶部刷新按钮（整体刷新 manager/encryption/configs 与当前所有已展开任务；加载中禁用/防重复；任一区域失败用 SnackBar 显示首个 Core 错误并保留旧数据）。顶部桌面并排/手机纵向两个概览卡：
  - `backup-manager-status-panel`：标题「备份服务状态」，指标 `backup-status-config-count` / `backup-status-active-count` / `backup-status-watcher`（运行中/已停止）/ `backup-status-watched-paths` / `backup-status-poll-count`；加载 `backup-manager-status-loading` 骨架；失败 `backup-manager-status-error` 内联 Core message + `backup-manager-status-retry` 重试（invalidate 该区域），不阻塞其余区域。
  - `backup-encryption-status-panel`：标题「备份加密」，`backup-status-encryption-enabled`（已启用/未启用）、`backup-status-encryption-key`（已有密钥/无密钥）、`backup-status-encryption-algorithm`（友好算法名或 —）、`backup-status-encryption-key-created`（格式化时间或 —）；无密钥时显示 `backup-encryption-no-key-hint` 提示；独立 loading/error/`backup-encryption-status-retry`。
  - 配置区标题 `backup-configs-section-title`（含数量）；loading `backup-configs-skeleton`；失败 `backup-configs-error` + `backup-configs-retry`；空态 `backup-configs-empty` 引导新建，带 `backup-empty-create-button`（打开新建对话框）。配置卡片 `backup-config-card-{id}`：方向图标与本地化 `backup-config-direction-{id}`（上传备份/下载备份/双向同步；未知显示 raw）、名称 `backup-config-name-{id}`、`backup-config-encrypt-badge-{id}`（仅加密开启）、`backup-config-enabled-label-{id}`（已启用/已停用）、`backup-config-updated-{id}`（更新时间）、本地/云端路径 `backup-config-local-path-{id}` / `backup-config-remote-path-{id}`（单行截断 + Tooltip 全路径，中置方向箭头）、`backup-config-enabled-switch-{id}` 开关（启停时 `backup-config-toggle-spinner-{id}`、其余操作禁用）。操作：`backup-config-trigger-{id}`「立即备份」（loading「正在触发…」+ spinner 防重复；成功 SnackBar「已创建备份任务（taskId）」并刷新/自动展开该配置任务区，invalidate 概览；失败 SnackBar Core message 不展开）、`backup-config-delete-{id}`「删除配置」（确认对话框 `backup-config-delete-dialog`，`backup-config-delete-dismiss/confirm`，说明删除配置及全部任务记录、停止运行中的备份、不删除网盘/本地文件；确认后卡片按钮 loading「正在删除…」防重复，成功移除并 SnackBar，失败保留+Core message；目标配置 busy 时开关/触发/删除互相禁用）、`backup-config-toggle-tasks-{id}`「查看任务/收起任务」。
  - 展开任务区 `_BackupTasksSection`：`backup-tasks-section-{id}` 内 loading `backup-tasks-loading-{id}` 骨架；初始错误 `backup-tasks-error-{id}` + `backup-tasks-retry-{id}`；空态 `backup-tasks-empty-{id}`「暂无备份任务」；有数据时 `backup-tasks-count-{id}`「任务记录（共 N 条）」；每任务 `backup-task-card-{taskId}` 展示：`backup-task-status-{id}`（全部本地化状态，未知显示「未知状态（raw）」）、`backup-task-trigger-{id}`（监听触发/轮询触发/手动触发；未知原串）、`backup-task-subphase-{id}`（已知 subPhase 本地化，未知原串，无则不显示）、`backup-task-created-{id}`/`backup-task-completed-{id}`、`backup-task-error-{id}`+`backup-task-error-text-{id}`（有 errorMessage 时）、进度条+`backup-task-percent-{id}`（字节优先，completed=100%）、`backup-task-counts-{id}`「已完成 X/Y 个文件」、`backup-task-failed-{id}`「失败 N」、`backup-task-skipped-{id}`「跳过 N」、`backup-task-bytes-{id}`「已传输 done / total」；`scan_progress` 存在时 `backup-task-scan-{id}` 展示 `backup-task-scan-count-{id}`（已扫描目录/文件）、可选 `backup-task-scan-dir-{id}`（截断+Tooltip）、`backup-task-scan-last-{id}`。
  - 任务操作严格按 Core manager 状态约束显示（见 `BackupTaskStatus` helper）：active（queued/preparing/transferring）显示「暂停」`backup-task-pause-{id}` +「取消任务」`backup-task-cancel-{id}`；paused 显示「恢复」`backup-task-resume-{id}` +「取消任务」（**不显示删除**，Core 仅允许删除终态）；terminal（completed/partially_completed/cancelled/failed）仅显示「删除记录」`backup-task-delete-{id}`；unknown 不显示任何操作，只显示 `backup-task-unsupported-{id}` 提示。取消为直接操作+loading（「正在取消…」），删除有确认对话框 `backup-task-delete-dialog`（dismiss `backup-task-delete-dismiss` / confirm `backup-task-delete-confirm`，说明仅删任务记录、不删已备份/本地文件）。操作中对应按钮 spinner+「正在暂停/恢复/删除…」且禁用、防重复；其他任务操作同时禁用避免交叉；成功后 SnackBar（已暂停/恢复/取消备份任务、已删除任务记录）并刷新 page1、invalidate 概览；失败 SnackBar Core message，保留任务/状态/按钮可重试。分页：`backup-tasks-load-more-{id}`（loading「正在加载更多…」+ spinner 防重复；失败保留已有条目、显示 `backup-tasks-load-more-error-{id}` 与「重试加载更多」，重试成功追加去重并隐藏按钮；`hasMore` 以累积 tasks.length < total 判断）。收起任务区 dispose 对应 autoDispose provider，再次展开重新加载 page1。
- [backup_create_dialog.dart](lib/features/backup/backup_create_dialog.dart)：`backup-create-dialog`（`AlertDialog(scrollable: true)`、桌面最大宽 580、手机 inset 12、400×860 不溢出、提交中不可 dismiss/`PopScope`）。字段：配置名称 `backup-create-name-field`（必填 trim 非空）、本地路径 `backup-create-local-path-field`（必填，绝对路径简单校验：`/`、盘符 `C:\`/`C:/` 或 UNC `\\` 开头）、云端路径 `backup-create-remote-path-field`（默认 `/`，必填且 `/` 开头）；方向 ChoiceChip `backup-create-direction-upload/download/sync` 默认 upload，`backup-create-direction-desc` 实时显示本地→云端/云端→本地/本地↔云端，始终显示 `backup-create-sync-note` 说明双向同步为高级特性及默认策略；`backup-create-encrypt-switch`「加密上传」默认关；若当前 `BackupEncryptionStatus.hasKey == false`，显示 `backup-create-no-key-hint` 说明可先创建配置但需先在密钥管理生成密钥、本页不生成（未提供任何生成/导入/导出密钥控件）；`backup-create-defaults-note` 说明其余 watch/poll/filter/冲突策略使用 Core 默认。校验失败在对应字段显示内联错误且不调仓库；提交 `backup-create-submit`（loading「正在创建…」+ spinner，字段/ChoiceChip/Switch/cancel 全禁用、重复提交忽略）成功关闭并返回 outcome；失败保留全部输入/方向/加密开关并在 `backup-create-error`/`backup-create-error-text` 内联显示 Core message。成功后页面 SnackBar「备份配置已创建」；`outcome.warnings` 非空时另弹 `backup-create-warnings-dialog` 逐条显示（`backup-create-warning-{i}`，`backup-create-warnings-close` 关闭），配置已乐观加入列表并重载/刷新 manager 概览。

### 测试与验证
- 新增 `test/backup_repository_test.dart`（**22** 个：配置/任务/分页/创建结果全字段与缺省容错、未知枚举、日期严格/数值/异常容错、progress/状态操作约束 helper；FFI manager/encryption 映射与负值；list/enable/disable/delete/trigger/listTasks 透传与 trim；create 最小 JSON 精确断言及本地校验；任务控制透传；JSON 形态错误 `backup_invalid`；全部 13 个调用 BridgeError code/message/retryable 保留；Fake 默认演示/分页/状态、创建校验与 warnings、启停/触发/删除配置、任务 pause/resume/cancel/delete 状态约束、全部脚本错误与调用记录、自定义种子/override/未知状态）与 `test/backup_page_test.dart`（**20** 个：初始骨架→概览/加密/配置渲染，三个区域独立失败+重试，空态引导与 download/unknown 方向；启停 loading 防重复/成功/失败回滚；触发自动展开/刷新/防重复/状态计数/失败；删除配置确认/取消/loading/成功/失败；展开首载/加载更多 loading/失败保留/重试/去重/空态/初始错误重试/收起；9 种状态/触发/subPhase/扫描/错误/字节计数渲染与状态对应操作矩阵；任务暂停/恢复/取消/删除成功及 loading 防重复/确认；任务操作失败保留+Core message；新建对话框默认/校验/取消/提交 loading/成功/刷新/warnings 弹层/失败保留/无密钥提示；刷新按钮与下拉刷新成功/失败保留旧数据；手机 400×860 概览/卡片/展开任务/加载更多/滚动新建对话框不溢出；切账号与登出重登释放旧仓库/状态并只显示新账号配置）。
- `test/navigation_test.dart` 仅按真实页面更新 `/backup` 旧占位断言（改为 `backup-page`、演示配置卡、刷新/新建入口；`/share-sync` 仍断言占位文案，并用其占位 CTA 返回文件页）；其余旧测试不改断言语义。
- 全量 `flutter test --no-pub`：**510 passed**（旧 **468** 全保留通过 + **42** 个新增备份测试：仓库 22 + 页面 20）；`flutter analyze --no-pub` 无问题；`flutter build windows --debug --no-pub` 成功；`flutter test integration_test/ffi_data_smoke_test.dart -d windows --no-pub` 通过。
- 真实 FFI 冒烟（未登录、只读、不联网）：先实测确认后断言 `FfiBackupRepository().managerStatus()`、`.encryptionStatus()`、`.listConfigs()` 三者均抛 `CoreException(code: 'internal', message: '自动备份管理器未初始化', retryable: false)`——Core 启动会创建自动备份单例，但无活跃账号时不向 per-uid 池注册，`get_manager` 返回该 internal 错误，**不是**空列表/零状态（与 `listBackupConfigsJson` 等三个只读 FFI 实际行为一致）。冒烟仅调用这三个只读入口并断言；不调用 create/update/enable/disable/delete/trigger/listTasks/pause/resume/cancel/deleteTask/密钥接口，不写盘、不联网。

### 边界/未做
- 真实登录账号下的配置读取、创建、启停、触发、任务列表/分页、暂停/恢复/取消/删除、Sync warnings 与加密状态未做联网端到端；由 `FfiBackupRepository` 注入闭包/JSON 单测 + Fake/Widget 全流程覆盖。Fake `trigger` 不模拟 Core「正在扫描/传输中拒绝重复触发」冲突校验，真实行为以 Core 返回的 `invalid_argument` + message 为准（页面原样显示并保留状态）。
- 不自动轮询任务进度：Core 自动备份没有接入本页的独立事件刷新（无 backup 分类事件消费/6 小时配置刷新）；页面如实依赖顶部刷新按钮、下拉刷新（含已展开任务）以及各操作后的自动重载（触发后任务列表刷新/展开、任务操作后 page1 重载、配置/创建后概览 invalidate）。离开页面或收起任务区会释放任务状态，不会在后台持续请求。
- `updateBackupConfigJson`/`getBackupConfigJson`/`getBackupTaskJson`/文件级任务列表/重试文件任务/清理记录/统计/健康检查/同步状态重置/触发配置/加密密钥生成·导入·导出·删除均未接入 UI；当前页面不编辑已有配置（仅启停/触发/删除/新建），不生成密钥，只展示状态与无密钥提示。新建仅支持名称/本地路径/云端路径/方向/encrypt_enabled，watch/poll/filter/冲突策略/初始化模式使用 Core 默认；没有文件夹选择器（本地/云端路径为文本输入 + 简单绝对路径/`/` 校验，目录存在性/可写性/冲突等交 Core 校验并保留错误）。
- 任务删除严格按 Core manager 限制仅 terminal（completed/partially_completed/cancelled/failed）可用；paused 仅恢复/取消，无删除（尽管任务需求文中提及 paused 删除问号，这里以实际 Core 代码为准）；unknown 任务无操作。Fake 中 paused→resume 回到 queued（Core 在仍有待处理子传输时会回 Transferring）；Fake cancel 只改任务状态/时间，不实际取消底层上传下载任务；Fake deleteConfig 不检查运行中任务也不模拟删除关联子任务，仅内存移除配置/记录；真实 Core 的删除/取消/空白与只读/管理器未初始化等错误文案由 FFI 注入测试覆盖。
- 真实未登录时页面本身被登录门禁挡住；真实只读冒烟证明三个概览/配置入口在无活跃账号下返回 internal 错误，而页面在演示/Fake 或真实已登录的 manager 存在时才可用。未验证真实账号下 `managerStatus` 的 activeTaskCount/ watcherRunning 语义与假数据差异；模型按 FFI DTO 原样映射（负值归 0）。Android 实机未验证（已有 400×860 手机 Widget 覆盖）。

## 分享同步 `/share-sync` 真实化（最新，最后一个导航占位替换）

### 范围与装配
- [router.dart](lib/app/router.dart) 的 `/share-sync` 已从 `FeaturePlaceholderPage` 改为真实 `ShareSyncPage`；`/more` hub、桌面侧栏、手机底栏均沿用既有路由，无其他导航占位（`router.dart` 不再引用占位页；占位页文件/旧双语文案仅保留未删除，供旧测试/潜在复用，不再由导航路由渲染）。
- 新增 `lib/features/share_sync/`（`share_sync_page.dart`、`share_sync_controller.dart`、`share_sync_create_dialog.dart`）、`lib/data/ffi/ffi_share_sync_repository.dart`、`lib/data/fake_share_sync_repository.dart`；`models.dart` 追加分享同步模型、`repositories.dart` 追加 `ShareSyncRepository`、`providers.dart` 默认 `FakeShareSyncRepository(latency: fakeLatencyProvider)`、`main.dart` 在真实 Core 可用时 `shareSyncRepositoryProvider.overrideWith((Ref ref) => FfiShareSyncRepository())`。
- `AuthController._refreshDataCaches()` 追加 invalidate `shareSyncRepositoryProvider`、`shareSyncSubscriptionsProvider`、`shareSyncRunsProvider`、`shareSyncRunDetailProvider`、`shareSyncSubtasksProvider`（后三者为 autoDispose family，整体失效）；`ShareSyncPage` 监听 `authUserProvider` uid 变化清空本地展开历史/运行明细/运行中标记/刷新中/对话框状态。切账号/登出/重登后仓库与页面状态重建，只显示新仓库返回的数据。

### 模型与 JSON 容错
- [models.dart](lib/data/models.dart) 追加：`ShareSyncTargetKind`（netdisk/local/unknown）、`ShareSyncLocalMode`（share_direct/transfer_and_download/unknown）、`ShareSyncConflictStrategy`（overwrite/versioned/skip/unknown）、`ShareSyncPollMode`（interval/scheduled/cron/disabled/unknown）、`ShareSyncRunStatus`（running/completed/completed_with_errors/failed/interrupted/cancelled/unknown，按 Rust `RunStatus::as_str()` 实际字符串）、`ShareSyncAction`、`ShareSyncItemStatus`、`ShareSyncTarget`（remotePath/localPath/saveFsId/accountUid/override strategy/downloadUid/useDefaultDownloadAccount/mode/rawMap；未知 kind 保留 rawKind）、`ShareSyncPollConfig`、`ShareSyncSubscription`（全部 Core 字段 + `rawMap`/`copyWith`）、`ShareSyncRun`（i64 started/finished、全部计数、excluded_truncated、phase/error、rawStatus/rawMap）、`ShareSyncRunFacets`、`ShareSyncRunItem`、`ShareSyncRunDetail`、`ShareSyncRunItemsPage`、`ShareSyncSubtask`、`ShareSyncCronPreview`、`ShareSyncSubscriptionPatch`，以及 `ShareSyncDeleteResult/ResumeResult/TriggerResult/CancelResult`。
- 解析位于 [ffi_share_sync_repository.dart](lib/data/ffi/ffi_share_sync_repository.dart)：`parseShareSyncSubscriptionJson/List`、`parseShareSyncRunJson/List`、`parseShareSyncRunDetailJson`、`parseShareSyncRunItemsPageJson`、`parseShareSyncSubtaskListJson`、`parseShareSyncCronPreviewJson`、结果解析与 `parseShareSyncDateTime`。
  - JSON 语法错、顶层类型不符、订阅/运行/任务数组元素非对象、`items` 非数组、任务项非对象、`RunDetailDto`/`RunItemsPageDto` 形态错统一抛 `CoreException(code: 'share_sync_invalid', retryable: false)`，不泄漏 `FormatException`/`TypeError`。
  - **RunDetailDto 实际是扁平 JSON**：Rust `#[serde(flatten)] run: RunRecord` 把 `id/started_at/status/...` 放在顶层，与 `items/item_total_count/item_page/item_page_size/item_facets` 同级；解析器优先接受这种真实扁平形态，也兼容额外包一层 `run` 的对象。`RunItemsPageDto` 的 `facets` 位于顶层。
  - 缺省/类型容错：缺失配置字段用 Core serde 默认（enabled true、conflict overwrite、delete_missing false、poll enabled true/mode interval/1800s、local mode share_direct、link_invalid false、consecutive 0、列表空）；未知 conflict/poll mode/目标 kind/动作/条目状态/运行状态保留 raw（未知运行状态原串展示）；计数/owner/失败次数等负值归 0（`poll.interval_secs` 负数回退默认 1800）；`max_concurrent_transfers` 缺失/负值 null；可选字符串 trim 后空转 null。`password` 仅保留于模型内存用于后续更新，**页面/日志/README 不展示明文**，卡片仅显示「已设提取码」徽标。
  - 日期：订阅 `created_at/updated_at` 接受 RFC3339（含偏移/小数秒），对年月日/时分秒做严格日历与范围校验（杜绝 2 月 30 日、25 时等 normalize 溢出），也容错数字时间戳；运行 `started_at/finished_at` 接受秒/毫秒整数或数字字符串，`> 1e12` 视为毫秒；0/负值/非法/NaN/Infinity/越界 → null，不抛错。
- [repositories.dart](lib/data/repositories.dart) 的 `ShareSyncRepository`：`listSubscriptions`、`createSubscription`、`updateSubscription(id, patch)`、`setEnabled`、`resume`、`trigger`、`cancelScan(id,{runId})`、`deleteSubscription`、`listRuns(id,{page,pageSize})`、`getRun(runId,{page,pageSize,status,action,q})`、`listRunItems(runId,{…})`、`listSubtasks(id)`、`previewCron(expr,{count})`。`FfiShareSyncRepository({FfiShareSyncApi? api})` 经可注入 `FfiShareSyncApi` 联调 13 个实际调用入口（`FfiShareSyncApi` 还暴露 `getSubscription` 绑定但仓库/页面未使用），全部经 `guardFfi` 保留 Core 业务错误的 `code/message/retryable`；不偷换/吞掉业务错误。本地参数校验（空 id/空 name/空 link/未知策略/未知目标、网盘目标非 `/` 开头、本地目标非绝对路径、轮询 <600、非法分页、update 空 patch/空 targets）抛 `invalid_argument` 且不调用 FFI。

### 创建/更新请求形状（与 Rust Core 对齐）
- 页面新建只调用 `createSubscription`，`FfiShareSyncRepository` 发送最小 JSON：
  ```json
  {
    "name": "追番合集同步",
    "share_url": "https://pan.baidu.com/s/1demoAnimeSync",
    "password": "ab12",
    "targets": [{"kind": "netdisk", "remote_path": "/同步/追番"}],
    "conflict_strategy": "versioned",
    "delete_missing": false
  }
  ```
  也可用本地目标 `{"kind":"local","local_path":"D:/ShareSync/New"}`；仅当目标 `mode=transfer_and_download`（或未知 rawMode 非 share_direct）时附带 `mode`，默认 `share_direct` 省略由 Core 默认；网盘 `save_fs_id` 默认 0 不发送，`account_uid/conflict_strategy/download_uid/use_default_download_account` 仅在目标模型显式提供时发送。`password` trim 后空则**省略键**（不发送空串/null）；`uid` 不发送（跟随活跃账号）；`poll_config` 仅当请求显式给 `pollIntervalSecs` 时发送 `{"enabled":true,"mode":"interval","interval_secs":N}`，留空时省略整个键，由 Core 默认 enabled=true/1800s；`pollIntervalSecs` 必须 ≥600（本地先校验）。
- `updateSubscription(id, patch)` 已实现并单测：只序列化 patch 中非 null 字段（name/share_url/targets/conflict_strategy/delete_missing/poll_config/enabled；targets 转换同上）；`password` 为 `Option<Option<String>>` 语义——`clearPassword:true` 发送 `"password": null` 清空；`password` 给定非空发送 trim 字符串、空串发送 null；**本轮无编辑现有订阅的 UI**。
- 新建对话框的冲突策略默认选 **`versioned`（版本化保留）**而非 Core 的 overwrite，说明文案 `share-sync-create-conflict-note` 明示为保护目标端已有文件；用户可切覆盖/跳过。`delete_missing` 默认关闭，并始终显示风险说明；不提供 `transfer_and_download`/多目标/高级规则/定时/cron 编辑（对话框只建单个网盘或本地 `share_direct` 目标）；其余 include/exclude、定时模式、并发限制由 Core 默认。

### FakeShareSyncRepository（演示/Widget 测试）
- [fake_share_sync_repository.dart](lib/data/fake_share_sync_repository.dart)：默认 3 个订阅：`ss-anime`「追番合集同步」（启用、已设密码、网盘目标 `/同步/追番`、versioned、轮询 1800s、include/exclude 规则齐备）、`ss-local`「设计素材到本地」（启用、无密码、网盘+本地 `D:/ShareSync/Design` 分享直下、overwrite、scheduled 每日 03:30、排除规则）、`ss-invalid`「失效分享订阅」（停用、`link_invalid=true` + 原因 + 连续失败 5 次、本地目标、skip、delete_missing=true、轮询 disabled/关闭）。默认运行覆盖全部 6 种 Core RunStatus（running/scanning、completed、completed_with_errors、failed、interrupted、cancelled），含 error/phase/计数/截断；`run-anime-completed` 12 条 items（覆盖 added/modified/removed/skipped/excluded × completed/skipped/excluded、transfer/download task id、versioned old path），`run-local-partial` 含 failed/error/reason；活动子任务 2+1 条（下载字节/进度/速度/ETA 与转存计数）。
- 构造 `FakeShareSyncRepository({seedDemo=true, initialSubscriptions?, initialRuns?, initialItems?, initialSubtasks?, latency=Duration.zero})`；`seedDemo:false` 空数据；显式 `initialSubscriptions` 时默认不再注入演示 runs/items/subtasks（需分别提供）。`latency` 为 0 时 `_wait()` 不创建 Timer（直接微任务完成），便于 `testWidgets` FakeAsync 中直接 await 仓库；非 0 才 `Future.delayed`。
- 脚本：`listSubscriptionsError/createError/updateError/setEnabledError/resumeError/triggerError/cancelError/deleteError/listRunsError/getRunError/listRunItemsError/listSubtasksError/previewCronError`、`triggerResultOverride`、`cronPreviewOverride`、可变 `latency`。调用计数与参数记录：`listSubscriptionsCalls/createCalls/updateCalls/setEnabledCalls/resumeCalls/triggerCalls/cancelCalls/deleteCalls/listRunsCalls/getRunCalls/listRunItemsCalls/listSubtasksCalls/previewCronCalls` 与 `createHistory/updateHistory/setEnabledHistory/resumeIds/triggerIds/cancelHistory/deleteIds/listRunsHistory/getRunHistory/listRunItemsHistory/listSubtasksIds/previewCronHistory`；可读/改 `subscriptions/runsOf/itemsOf/subtasksOf/replaceSubscriptions/setRunsForSubscription/setItemsForRun/setSubtasksForSubscription`。
- 语义（仅内存替身，不等同真实 Core）：create 生成 `share-sync-97001+`（trim、enabled true、owner 10001、空 runs/subtasks、password 空转 null、poll 未给则默认 1800）；update 逐字段；setEnabled 返 bool 并更新；resume 清 `link_invalid/reason/consecutive` 且**不修改 enabled**，并插入一条 running/scanning 新 run（镜像 Core resume 后立即触发）；trigger 对 `link_invalid` 抛 `invalid_argument`（override 可模拟 pending_resume/resumed_existing/triggered=false），否则插入 `run-98001+` running run；cancelScan 需要匹配的活动 run（显式 runId 必须存在且 `running`；`runId=null` 时仅当恰有活动 run 会选中它，否则抛 conflict「缺少 run_id…」），成功置 cancelled+finishedAt 并清空该订阅活动子任务；delete 移除订阅及其 runs/items/subtasks；listRuns 以数组分页（无 total）；getRun/listRunItems 支持大小写不敏感 status/action 过滤（`all`/空忽略）、路径关键字 q、全量 facets 与分页；listSubtasks 独立错误；previewCron 仅演示（`*/10 * * * *` valid true、`* * * * *` valid false 等，不计算真实时区时间）。脚本错误优先于存在性校验；真实 Core 的错误码/文案以 FFI 结果为准。

### 控制器与页面行为
- [share_sync_controller.dart](lib/features/share_sync/share_sync_controller.dart)：`shareSyncSubscriptionsProvider`（autoDispose AsyncNotifier，build 拉取列表；`refresh()` 保旧快照，失败原样抛出；`setEnabled/resume/trigger/cancelScan/deleteSubscription/createSubscription` 通过 `_busyIds`/`_creating` 防重入：setEnabled 使用 Core 返回 bool 更新本地并静默重载；resume 成功后清本地失效标记/失败数并静默重载；trigger/cancel/delete/create 成功后静默重载或本地移除/追加；所有失败抛出 `CoreException` 由页面提示）；`shareSyncRunsProvider(subId)`（`ShareSyncRunsState{runs,page,pageSize,hasMore,loadingMore,loadMoreError}`：首载 page1 size10；`refresh()` page1 替换；`loadMore()` 请求下一页按 run.id 去重追加，Core 只返回数组无 total，故 `hasMore = 本次返回条数 >= pageSize`，空/短页结束；失败保留已有 runs + `loadMoreError`；`seq` 防旧响应覆盖）；`shareSyncRunDetailProvider(runId)`（`getRun` 首载 page1 size10 提供 run+首屏 items+itemTotalCount+facets；后续 `listRunItems` 同 size 追加按 item.id 去重，`hasMore = 累积 items.length < total`，保留旧 items/错误内联，facets 用最新非空）；`shareSyncSubtasksProvider(subId)`（独立加载/刷新，失败不阻塞历史）。无任何 timer/轮询/WebSocket 订阅，离开页面/收起/切账号 autoDispose 释放。
- [share_sync_page.dart](lib/features/share_sync/share_sync_page.dart)：`PageHeader` 标题/副标题；桌面 `share-sync-refresh-button`（OutlinedButton）+`share-sync-new-button`（FilledButton.icon），手机同名两枚 IconButton。列表 `share-sync-list` 包 `RefreshIndicator`；顶部 `share-sync-overview-panel` 指标：`share-sync-overview-total`（订阅总数）、`-enabled`（enabled 订阅数）、`-invalid`（`link_invalid=true` 数）、`-running`（**已展开订阅已加载 runs 中所有 `isActive` 运行条数**）、`-subtasks`（已展开订阅已加载子任务数）；`-overview-note` 明示运行中/子任务仅统计已展开订阅的已加载数据（未展开时为 0，不是全局实时统计；概览随刷新/操作/运行或子任务加载更新）。初始加载 `share-sync-overview-skeleton` + `share-sync-subscriptions-skeleton` 且刷新/新建禁用；列表初载失败 `share-sync-subscriptions-error` + `share-sync-subscriptions-retry`（invalidate 重载），此时不渲染概览；空态 `share-sync-empty` + `share-sync-empty-create-button`。顶部刷新与下拉调用同一 `_refreshAll`：刷新订阅列表 + 所有已展开订阅的 runs/subtasks（跳过仍在初始 loading 的），刷新中禁用/防重复；任一失败在结束后以 SnackBar 显示首个 Core 错误并保留旧数据/不切骨架/不显示内联错误。**不会刷新已打开的运行明细**（收起再展开或明细内重试/加载更多会重新请求）。
- 订阅卡 `share-sync-subscription-card-{id}`：名称 `share-sync-subscription-name-{id}`、分享链接 `share-sync-subscription-link-{id}`（单行截断+Tooltip 全链接）、可选密码徽标 `share-sync-password-badge-{id}`（只显示「已设提取码」，不显示明文）、启用标签 `share-sync-enabled-label-{id}`+`share-sync-enabled-switch-{id}`（Switch；切换中 `share-sync-toggle-spinner-{id}`）。异常警示 `share-sync-link-warning-{id}`：`link_invalid` 时显示 `share-sync-link-warning-text-{id}`（原因 trim 非空则显示原因原文，否则默认「分享链接已失效…」）；连续失败 >0 时 `share-sync-consecutive-failures-{id}`「连续失败 N 次」；仅失败次数>0 或仅 reason 也显示 warning。目标 chips：`share-sync-target-{netdisk|local|unknown}-{id}-{i}`（圆角信息条、图标、单行省略+Tooltip），文案 `share-sync-target-text-{id}-{i}`「网盘 → /path」/「本地 → path · 分享直下/转存并下载/未知模式（raw）」/「未知目标（raw）→ path」。元信息：`share-sync-conflict-text-{id}`「冲突策略：覆盖/版本化保留/跳过/未知策略（raw）」、`share-sync-poll-summary-{id}`（轮询关闭；interval<60 或非整分「每 N 秒」、≥60 整分「每 N 分钟」；scheduled「每天 HH:MM」；cron「轮询：Cron expr」；未知模式 raw；`poll.enabled=false` 或 mode=disabled 显示「轮询：已关闭」）、`share-sync-delete-missing-{id}` 仅在 `delete_missing=true` 时显示「删除缺失文件：开」+Tooltip 风险、`share-sync-rules-summary-{id}`（仅当包含/排除规则总数>0：「包含规则 N 条 · 排除规则 M 条」，N=includePaths+includePatterns+includeRegexPatterns，M=excludePatterns+excludeRegexPatterns+excludePaths）、`share-sync-updated-{id}`「更新于 …」。
- 卡片操作（`_locked`/同卡 busy 时同卡开关与按钮互斥禁用，仅历史展开/收起保持可用；操作中在按钮内显示 spinner+临时文案并忽略重复点击）：`share-sync-trigger-{id}`「立即同步」→ 成功按 Core 结果提示「已开始同步（run_id）」「已恢复已有运行（run_id）」「当前运行结束后将自动恢复同步」「已触发同步」「同步未触发（可能已有运行）」；自动展开该卡（未展开则加载 runs/subtasks）或已展开则刷新 runs/subtasks；失败 SnackBar Core message 保留状态/不新建卡片外内容。`share-sync-cancel-scan-{id}`「取消扫描」仅在**已展开且已加载 runs 中存在 running 或已加载 subtasks 非空**时显示（折叠卡片不提前加载因此不显示）；点击传首个活动 run 的 `run.id`（只有 subtasks 无 active run 时传 null，让 Core 返回缺少 run_id 的 conflict）；成功刷新 runs/subtasks，提示「已取消扫描（runId）」或「取消扫描请求已提交」；失败提示 Core message，活动状态保留、按钮仍在。`share-sync-resume-{id}`「恢复订阅」在 `linkInvalid || consecutiveLinkFailures > 0` 时显示；成功 `resumed=true` 提示「已恢复订阅，将重新同步」并自动展开/刷新 runs/subtasks（Core resume 会清失效标记并触发运行，**不会把 enabled 改成 true**，卡片仍按真实 enabled 显示已停用/启用）；`resumed=false` 提示「订阅未恢复（当前状态无需恢复）」；失败提示 Core message，警示与按钮保留。`share-sync-toggle-runs-{id}`「查看运行历史/收起运行历史」切换按需加载区；`share-sync-delete-{id}`「删除订阅」→ 确认对话框 `share-sync-delete-dialog`（`share-sync-delete-dismiss`/`-confirm`，说明移除订阅及运行历史/快照并停止轮询，已同步到网盘/本地的文件不删除）→ 确认后 loading「正在删除…」，成功移除卡片、概览/空态更新并提示「已删除分享同步订阅」；失败保留卡片并提示 Core message。
- 展开区 `share-sync-subtasks-*`（独立消费 `shareSyncSubtasksProvider`）：loading `share-sync-subtasks-loading-{id}` 骨架；错误 `share-sync-subtasks-error-{id}`+`share-sync-subtasks-retry-{id}`（不影响 runs）；空 `share-sync-subtasks-empty-{id}`「暂无进行中的子任务」；非空 `share-sync-subtasks-{id}` + 标题 `share-sync-subtasks-title-{id}`「活动子任务（N）」。每任务 `share-sync-subtask-{taskId}`：名称、`-kind-{taskId}`（转存/下载/未知类型（raw））、`-status-{taskId}`（等待中/排队中/进行中/转存中/下载中/已完成/失败/已取消/已暂停/未知状态（raw））、进度条+`-percent-{taskId}`（Clamped 0–100%，AppFormatters.percent 取整）、`-progress-{taskId}`（download 显示字节 `done / total`；其他显示 `done / total 项`）、`-speed-{taskId}`「速度 …」、`-eta-{taskId}`「预计剩余 …」（仅 etaSeconds 非 null，≤0 也按原值显示为 0 秒；格式秒/分/时）。子任务区失败或为空不影响历史显示。
- 运行历史 `_ShareSyncRunsSection` 仅展开时加载：骨架 `share-sync-runs-skeleton`；初始错误 `share-sync-runs-error-{id}` + `share-sync-runs-retry-{id}`（invalidate 重载）；空态 `share-sync-runs-empty-{id}`；非空 `share-sync-runs-section-{id}` + `share-sync-runs-count-{id}`「运行历史（已加载 N 条）」。每 run `share-sync-run-card-{runId}`：`share-sync-run-status-{id}` 本地化（运行中/已完成/部分完成（有失败）/失败/已中断/已取消/未知状态（raw））；`share-sync-run-phase-{id}` 仅 phase 非空（scanning 扫描中、diffing 计算差异中、executing 执行中，其余「阶段：raw」）；`share-sync-run-started-{id}`/`share-sync-run-finished-{id}`（时间格式本地时区，结束时间仅存在时显示）；9 个统计 Text：`share-sync-run-total-{runId}`「总数 N」、`added`「新增」、`modified`「修改」、`removed`「删除」、`unchanged`「未变」、`failed`「失败」（>0 用 danger 色）、`skipped`「跳过」、`overwritten`「覆盖」、`excluded`「排除 N（明细已截断）」（excludedTruncated=true 时附注）；error 非空显示 `share-sync-run-error-{runId}`。列表底部 `share-sync-runs-load-more-{id}`（仅 hasMore 时显示；loading「正在加载更多…」spinner 禁用/防重；失败保旧 runs + `share-sync-runs-load-more-error-{id}` + 按钮文案「重试加载更多」，重试成功后追加去重并隐藏按钮；成功后按新页长度判定是否有更多）。
- 运行明细按需：每 run 有 `share-sync-run-toggle-detail-{runId}`「查看明细/收起明细」；展开才创建 `shareSyncRunDetailProvider(runId)`（收起后 dispose）。loading `share-sync-run-detail-loading-{runId}` 骨架；初始错误 `share-sync-run-detail-error-{runId}` + `share-sync-run-detail-retry-{runId}`（invalidate）；数据 `share-sync-run-detail-{runId}`：`share-sync-run-items-count-{runId}`「已加载明细 X / 共 Y 条」；facets `share-sync-run-facets-{runId}` 内含 `share-sync-run-facets-status-{runId}`（「状态分布：已完成 N · 失败 M · 未知状态（raw） K」等）与 `share-sync-run-facets-action-{runId}`（「动作分布：新增/修改/删除/跳过/排除/未知动作（raw） N…」）；无明细时 `share-sync-run-items-empty-{runId}`；有明细容器 `share-sync-run-items-{runId}`，每条 `share-sync-run-item-{item.id}`：路径（`-path-{id}`，2 行截断+Tooltip）、动作 `-action-{id}`（新增/修改/删除/跳过/排除/未知动作（raw））、状态 `-status-{id}`（等待中/传输中/下载中/删除中/已完成/失败/跳过/排除/未知状态（raw））、`-target-{id}`（目标：raw）、可选 `-versioned-old-path-{id}`（旧路径：…）、`-transfer-task-{id}`（转存任务：…）、`-download-task-{id}`（下载任务：…）、`-error-{id}`（错误：…）、`-reason-{id}`（原因：…，如 quota_full/local_disk_full/pattern:*.tmp）。加载更多按钮 `share-sync-run-detail-load-more-{runId}`（仅 hasMore；loading「正在加载更多明细…」spinner/禁用/防重；失败保旧 items + `share-sync-run-detail-load-more-error-{runId}`「加载更多明细失败：Core message」+「重试加载更多明细」；成功后按 id 合并、total 取 max、facets 更新、无更多隐藏）。
- 新建对话框 `showShareSyncCreateDialog` / [share_sync_create_dialog.dart](lib/features/share_sync/share_sync_create_dialog.dart)：`share-sync-create-dialog`（`AlertDialog(scrollable:true)`、maxWidth 600、手机 inset 12、`PopScope(canPop: !_submitting)`、barrierDismissible false、窄屏可滚动）。字段：名称 `share-sync-create-name-field`（必填 trim 非空）；分享链接 `share-sync-create-url-field`（必填，简单校验 http:// 或 https:// 开头，或包含 pan.baidu.com / baidu.com/s/，否则内联提示）；提取码 `share-sync-create-password-field`（可选，trim 后空不发送，保存后列表不显示明文）；目标类型 `share-sync-create-target-netdisk`/`-local`（ChoiceChip，默认网盘）；路径输入 `share-sync-create-path-field`（网盘与本地各保留独立 controller：网盘默认 `/`、必填且 `/` 开头；本地默认空、必填且绝对路径 `/`、盘符 `C:\`/`C:/` 或 UNC `\\`；切换类型换用对应 controller，不丢失另一类型已填值）；冲突策略 `share-sync-create-conflict-overwrite`/`-versioned`/`-skip`（默认 versioned，`share-sync-create-conflict-note` 说明）；删除缺失文件开关 `share-sync-create-delete-missing-switch`（默认关，`share-sync-create-delete-missing-risk` 始终显示风险提示）；轮询间隔 `share-sync-create-poll-interval-field`（可选数字；空=不发送 poll_config 跟随 Core 默认 1800s；非整数/≤0 提示有效整数，<600 提示不能小于 600 秒；=600 合法）。校验失败只内联显示、不调仓库、保留输入；提交 `share-sync-create-submit` loading「正在创建…」+spinner，取消/提交/字段/Chip/Switch 全禁用并忽略重复；失败保留全部输入、目标类型、冲突策略、删除开关并在 `share-sync-create-error`/`-text` 内联显示 Core message；取消 `share-sync-create-cancel` 不发请求；成功关闭返回新订阅，页面加入列表（controller 乐观追加+静默重载）并显示 SnackBar「分享同步订阅已创建」、概览计数更新。无 warnings 弹层（Core create 返回单个 subscription JSON，无 warnings 字段）。

### 测试与真实结果
- 新增 `test/share_sync_repository_test.dart`（**28** passed）：订阅全字段/双目标/规则/轮询；缺省默认/未知 enum/负值容错/空密码；日期 RFC3339 偏移、秒/毫秒/数字串/闰年/非法日历/NaN 等；畸形 JSON/错形态 `share_sync_invalid`；7 种运行状态（含未知 raw）、负计数、phase/error、毫秒时间；items/facets/扁平与嵌套 RunDetail/items page/Subtask 边界；FFI list 无 uid、create 最小 JSON（password 空省略、无 poll_config、无 uid）与本地目标显式 poll/password/strategy/delete_missing、非法输入零调用；update patch 与清空 password=null；enable/resume/trigger/cancel（runId trim/空→null）/delete 映射；listRuns/getRun/listRunItems/listSubtasks 分页与筛选 trim；previewCron 解析与透传；响应 JSON 错包装；全部 13 个仓库 FFI 调用入口 BridgeError code/message/retryable 保留；Fake 演示数据覆盖全 6 运行状态/12 items/子任务、seedDemo:false 与自定义种子、create/update/setEnabled/trigger/resume/cancel/delete、脚本错误与调用记录、分页/筛选/facets/错误独立、previewCron/延迟。
- 新增 `test/share_sync_page_test.dart`（**27** passed）：初始骨架与禁用 header→概览/3 卡片全字段本地化（密码不显示明文）；展开按需 runs/subtasks、概览 running/subtasks/取消按钮出现、下载/转存子任务与运行字段；所有运行状态/阶段/未知 enum/Cron/秒/分钟/每日/关闭/目标模式本地化；列表初载错误重试与无概览；空态创建入口/取消无请求；刷新 loading+防重/成功更新列表+runs+subtasks/订阅或历史失败 SnackBar 保旧；下拉刷新；启停 loading+防重+互斥+概览+失败保旧回滚+重试；触发 loading+防重+自动展开刷新+running 计数+提示 run_id；已展开触发刷新及 pending/resumed/no-run/not-triggered 各提示/失败不改状态；取消扫描已观察 runId/loading/防重/成功后标记 cancelled+清子任务+隐藏按钮；取消失败保活动、仅子任务时传 null 收到 Core「缺少 run_id」并保留；恢复 loading/防重/清 warning+按钮/保持停用/展开新 run/失败保状态；删除确认/取消/失败保留/loading 防重/成功移除+概览+提示；历史与子任务独立错误/骨架/重试且互不阻塞；runs 分页 loading 防重/跨页重复 id 去重/错误保旧/重试/结束 hasMore；明细初始 loading/error/retry、全部条目字段与任务 id/versioned path/error/reason/facets/未知 action/status；明细分页 10→12 loading 防重/失败保旧/重试/按钮消失；创建默认值/本地目标切换/取消无请求；名称/链接/网盘路径/本地绝对路径/轮询非整数·0·<600 校验与 600 边界；网盘创建 loading+防重/参数/关闭/提示/新卡/概览；本地 overwrite/无密码/无 delete_missing/省略 poll 默认；失败保留全部输入/选择并内联 Core message、重试成功与参数一致；手机 400×860 卡片/展开/明细/加载更多/滚动新建对话框不溢出；桌面 1440×900 三订阅全展开+明细不溢出；切账号释放旧仓库与状态只显示新账号；登出重登释放并重建。
- `test/navigation_test.dart` 仅更新 `/share-sync` 旧占位断言：桌面侧栏、路由直达、手机 More hub→真实 `ShareSyncPage`/演示卡/新建+刷新入口，并验证 shell/底栏保留；`/share-sync` 占位 CTA 断言删除。其余旧测试不改断言语义。
- 全量 `flutter test --no-pub`：**565 passed**（上一轮 **510** 全部保留通过 + 新增 **55**：仓库 28 + 页面 27）；`flutter analyze --no-pub`：**No issues found**；`flutter build windows --debug --no-pub`：成功 `√ Built build\windows\x64\runner\Debug\baidupcs_app.exe`；`flutter test integration_test/ffi_data_smoke_test.dart -d windows --no-pub`：**All tests passed**。
- 真实 FFI 冒烟新增 step 4f（未登录、只读/本地、不联网、不写盘；其他既有步骤不变）：
  - `FfiShareSyncRepository().listSubscriptions()` 实测**成功返回空列表**（不抛错）：Core 启动无条件初始化 ShareSyncManager，临时 home 主库无订阅，故数组为空；断言 `isEmpty`。
  - `previewCron('*/10 * * * *', count: 3)` 实测 `valid=true`、`error=null`、description 为 Core 本地化描述「每天 全天每 10 分钟一次」、`next_runs` 3 条形如 `2026-12-18 03:10` 的本地时间、`utc_offset_minutes=480`（测试机东八区）；断言 valid true、无 error、nextRuns 长度 3 且逐条匹配 `YYYY-MM-DD HH:mm`（不硬编码时间/时区）。
  - `previewCron('* * * * *', count: 3)` 实测 `valid=false`、error 含「触发过于频繁：00:00 与 00:01 仅相隔 1 分钟，两次检查之间至少需要 10 分钟」，但 Core 仍计算 upcoming：`next_runs` 实际返回 3 条；断言 valid false、error 非空且包含「至少需要 10 分钟」、nextRuns 长度 3。
  - 未调用 create/update/setEnabled/resume/trigger/cancelScan/delete/listRuns/getRun/listRunItems/listSubtasks/previewTree/加密密钥或任何写接口；未创建真实订阅/运行/文件；无主动网络请求。冒烟结束照常 `shutdownCore` 并清理临时目录。

### 边界与未做（如实说明）
- 真实登录账号下的完整端到端（创建/更新/启停/触发/取消/恢复/删除、真实运行历史与明细、子任务、Sync warnings、真实链接失败/配额/磁盘不足等错误）未做联网验证；由 13 入口的 FFI 注入映射单测 + Fake/Widget 全流程覆盖。真实 Core 的额外校验/错误文案（如重复触发冲突、取消时 run_id 必须为当前可取消轮次、已执行阶段不可取消、最小 cron 间隔）以 FFI 返回为准并在页面原样展示。
- **无自动刷新/轮询/事件消费**：未订阅 Core 的 ShareSync WebSocket 事件，也未设置轮询定时器；运行/子任务进度不会自动推进。页面只在首次加载、手动刷新按钮/下拉（订阅+已展开的 runs/subtasks）、触发/恢复/取消后（runs/subtasks）、展开时请求；已打开的运行明细不随顶部刷新更新，需收起重开或明细内重试/加载更多。
- `shareSyncSubscriptionsProvider` 的 `listSubscriptions()` 不传 uid（接口未暴露 uid 参数）：Core 文档中缺省 uid 会跨账号聚合。切账号/登出通过 invalidate 仓库+全部页面 provider 并清页面本地状态实现重建与重载，但真实 Core 下若返回其它账号订阅，当前 UI 不做 active uid 过滤；账号隔离只在 Fake/Widget 的替换仓库场景验证。
- `previewTree`、latestSnapshot、`getShareSyncSubscriptionJson`、排除规则能力/校验、`updateSubscription` 的编辑 UI、运行明细的 status/action 关键字筛选 UI、新建 cron/scheduled 模式 UI 均未接入页面；仓库已实现 `updateSubscription` 与 `previewCron`（单测覆盖），`previewCron` 仅用于真实冒烟，新建对话框不显示 cron 校验/下次运行时间。新建只支持单目标（网盘或本地分享直下），不支持一次创建多目标/转存并下载/包含排除规则编辑。取消扫描按钮仅在展开后已加载活动 run/subtasks 时出现（折叠卡不预取 runs/subtasks）。运行明细只读、无逐条重试/取消按钮；批量操作仅订阅级立即同步/取消扫描/恢复/启停/删除。
- 概览为客户端从已加载数据计算：异常链接只计 `link_invalid=true`（仅连续失败而未标记失效的卡不增加该计数）；running 计所有已加载且 isActive 的运行条数（不是去重订阅数）；未展开的订阅其运行/子任务不纳入统计（页面 note 已说明）；刷新失败保留的旧数据仍参与统计。`hasMore` 对运行历史以「本页返回数 == pageSize」推断（Core 无 total）；若最后一页恰为整页会先显示「加载更多」，再请求到空页才隐藏；明细使用真实 total，`hasMore = 累计条数 < total`。Fake `resume` 只内存清标记+加 running run，不模拟真实失败/挂起/pending_resume 状态；Fake `trigger` 只拒绝 link_invalid，不模拟真实「已有运行」冲突；Fake `cancelScan` 只改 run 状态+清本地子任务，不取消真实转存/下载任务；Fake `deleteSubscription` 不做运行中校验；Fake `previewCron` 不计算时区/真实时间。真实语义以 Core 为准。
- 密码仅在模型内存中（不持久化明文到页面/日志）；页面从不显示密码值仅显示「已设提取码」。无凭证/密钥导出导入。Android 实机未验证（已有 400×860 手机 Widget 覆盖）；不启动模拟器、不构建 Android。未 commit。

## 设置页「传输与存储」

客户端只显示下载目录、跳过隐藏文件和跳过秒传。默认由 Core 按账号等级分配上下行线程和并发任务数，失败默认重试 3 次，分片由传输引擎管理。已有账号自定义配置继续生效。修改目录或上传开关不会重置同名文件处理策略；单次上传仍可在上传面板选择冲突策略。恢复推荐配置只调整全局下载推荐参数。

### 历史版本：传输设置扩展（以下为精简前的控件和测试记录）

### 改动文件与范围
- 修改：`lib/data/models.dart`（新字段/限制/`ConfigResetResult`/共享校验）、`lib/data/repositories.dart`（`SettingsRepository.resetToRecommended`）、`lib/data/ffi/ffi_settings_repository.dart`（reset/config JSON 重载与扩展校验）、`lib/data/fake_settings_repository.dart`（推荐预设/重置/扩展校验）、`lib/data/providers.dart`（目录选择器 provider）、`lib/main.dart`（Windows 原生目录选择器注入）、`lib/features/settings/transfer_storage_section.dart`（分组、新字段、选择器、恢复推荐配置）、`lib/core/l10n/app_strings.dart`（新增双语文案）、`integration_test/ffi_data_smoke_test.dart`（扩展只读 settings 断言）、`test/settings_expand_repository_test.dart`、`test/settings_expand_test.dart`（新增），以及 `test/settings_repository_test.dart` 仅更新旧「新字段缺失/非法安全默认」断言（原 `isNull` → 默认值，不弱化其他旧断言）。`test/settings_config_test.dart` 未改且全部通过。README 本节。
- 未改 `app/rust/**`、`backend/**`、`plan.md`、`docs/**`、`pubspec.yaml`（无需新依赖）；使用已有 `file_picker` 与生成的 `getConfigJson`/`updateConfigJson`/`resetConfigToRecommended` 绑定。

### 字段与本地校验（可编辑 13 项）
- `TransferStorageConfig` 原 5 项保持不变：`download.download_dir`、`download.max_concurrent_tasks`、`upload.max_concurrent_tasks`、`conflict_strategy.default_download_strategy`、`conflict_strategy.default_upload_strategy`。新增 8 项：

| UI 分组 | 模型字段 | Core JSON 路径 | 本地合法范围 / 校验（UI、Ffi、Fake 一致） |
|---|---|---|---|
| 下载 | `downloadMaxGlobalThreads` | `download.max_global_threads` | 整数 1–64；默认/非法回退 15 |
| 下载 | `downloadChunkSizeMb` | `download.chunk_size_mb` | 整数 1–32（MB）；默认/非法回退 5 |
| 下载 | `downloadMaxRetries` | `download.max_retries` | 整数 0–100；**0 合法（不重试）**；默认/非法回退 3 |
| 上传 | `uploadMaxGlobalThreads` | `upload.max_global_threads` | 整数 1–64；默认/非法回退 10 |
| 上传 | `uploadChunkSizeMb` | `upload.chunk_size_mb` | 整数 4–32（MB）；默认/非法回退 4 |
| 上传 | `uploadMaxRetries` | `upload.max_retries` | 整数 0–100；默认/非法回退 3 |
| 上传 | `uploadSkipHiddenFiles`（Switch） | `upload.skip_hidden_files` | bool；缺失/非 bool 回退 false |
| 上传 | `uploadSkipRapidUpload`（Switch） | `upload.skip_rapid_upload` | bool；缺失/非 bool 回退 false |
- 限制常量：`TransferStorageLimits`（threads 1–64、downloadChunk 1–32 MB、uploadChunk 4–32 MB、retries 0–100）与安全默认常量 `kDefaultDownloadMaxGlobalThreads=15`、`kDefaultDownloadChunkSizeMb=5`、`kDefaultDownloadMaxRetries=3`、`kDefaultUploadMaxGlobalThreads=10`、`kDefaultUploadChunkSizeMb=4`、`kDefaultUploadMaxRetries=3`。
- **关于 Core 实际约束的说明**：按当前 `backend/src/config/mod.rs`/`backend/src/core/config.rs`，`updateConfig` 的 `validate_required_limits` 仅拒绝 `download/upload` 的 `max_global_threads`、`chunk_size_mb`、`max_concurrent_tasks` 为 0（Rust `usize/u64` 类型拒绝负数/小数/字符串）；`max_retries` 为 `u32`，Core 未校验 0 或上限（0 表示不重试），线程/分片/重试无 Core 上界（下载 `validate_for_vip` 只是警告不阻止）。因此上表上限是 **UI 侧保守上限**（参考默认配置/上传注释 4–32MB/常用安全值），可阻止超出上限的值与格式非法值；不拒绝上表内任意值（含边界 1/64、0/100、4/32）。原 `max_concurrent_tasks` 沿用旧行为：必须为大于 0 的整数，不新加上限。
- 解析：现有必需字段（download_dir 非空、download_strategy/upload_strategy 为 string、两个并发 >0 整数）继续严格抛 `config_invalid`；新字段缺失/类型错/超本地合法范围用安全默认，不崩。`rawMap` 保留原始 JSON（包括新字段的原始值），直到保存时写入规范化后的值。`askEachTime` 继续只读可选，不参与保存。
- 保存白名单：`buildUpdatedConfigMap`/`buildUpdatedConfigJson` 深拷贝 `rawMap` 后只替换以下 13 个键：`download.{download_dir,max_global_threads,chunk_size_mb,max_retries,max_concurrent_tasks}`、`upload.{max_global_threads,chunk_size_mb,max_retries,max_concurrent_tasks,skip_hidden_files,skip_rapid_upload}`、`conflict_strategy.{default_download_strategy,default_upload_strategy}`。`ask_each_time`、`download/upload` 内未知键、`conflict_strategy` 未知键及其他所有顶层段（server/network/filesystem/ui/autobackup/notification/...及未知段）原样保留；多次 build 不污染原始 `rawMap`，不共享嵌套引用。
- `FfiSettingsRepository.save`、`FakeSettingsRepository.save` 共用 `transferStorageValidationMessage`：新增 6 个数字范围检查 + 既有目录/并发检查；非法抛 `CoreException(code:'invalid_argument', retryable:false)` 且在 FFI 前/内存变更前拒绝。UI 用本地化字段级错误（见下）先校验，非法不调用 `save`。

### 恢复推荐配置（resetToRecommended）
- **实际绑定/源码语义（重点）**：当前生成绑定 `lib/src/rust/api/core_api.dart` 的文档写明 `resetConfigToRecommended() -> Future<String>`「保留 Core 旧语义/校验与文案，返回 Core 结果消息」，`app/rust/src/api/core_api.rs` 直接返回 `core.reset_to_recommended()` 的字符串；当前 `backend/src/core/config.rs::reset_to_recommended` 返回 `CoreResult<String>`（成功为 `"已恢复为推荐配置"`），并在 Core 内按当前用户 VIP 应用 `download.apply_recommended(vip)`（`max_global_threads`/`chunk_size_mb`/`max_concurrent_tasks` 三值）→ 校验保存 `app.toml` → 回写内存 → 更新各下载/上传/文件夹管理器（热应用）。它**不直接返回完整 AppConfig JSON**，当前实现也不会改写其它字段/只读透传项。
- 为兼容真实现状与未来可能的直接 JSON 返回，`FfiSettingsRepository.resetToRecommended()` 已做自适应：先 `guardFfi(resetConfigToRecommended())`；若返回是 JSON 对象（trim 后以 `{` 开头）尝试 `ClientConfig.fromRawJson` 直接作为新基线并跳过二次读取；否则按 Core 消息处理，再经 `guardFfi(getConfigJson())` 读取完整新配置并解析返回。结果类型 `ConfigResetResult{ClientConfig config, String message}`（message 为 Core 消息或直接 JSON 时的空串）。`GuardFfi` 保留 reset 的 `BridgeError` code/message/retryable；reset 成功但重读/解析失败包装为 `CoreException(code:'config_reset_reload_failed', retryable:true)`，消息说明「推荐配置已应用，但重新读取配置失败：…；请稍后重试加载」；JSON 语法/结构错来自 `ClientConfig` 的 `config_invalid` 并保留原因。
- 因此真实 Core 当前执行 reset 后，UI 以重新读到的完整配置为新基线：若 Core 只改了下载推荐三值，其它字段/只读透传项保持 Core 返回值（不被 UI 篡改）；若后端/绑定未来返回全量推荐配置 JSON，则直接采用该全量结果（只读透传项也随之更新）。对话框说明用「以 Core 返回的推荐配置为准，可能被重置」涵盖两种语义；README 如实记录当前后端实际只重置下载推荐三值。
- UI：`settings-reset-recommended`（OutlinedButton.icon、warning 前景色）位于表单底部操作区，始终在已加载表单可用（即使无 dirty）；点击弹 `settings-reset-recommended-dialog`（`settings-reset-recommended-cancel` / `-confirm`），说明将重置并立即应用、未保存修改会丢失、自定义设置（含只读透传项）以 Core 返回推荐配置为准/可能被重置。取消不发请求且保留输入/dirty/警告。确认后 `_resetting=true`，所有字段/Chip/Switch/保存/撤销/重新加载/选择目录/恢复按钮禁用并忽略重复；恢复按钮 spinner +「正在恢复推荐配置…」。成功用 `result.config.transferStorage` 整体替换 `_baseline` 并写回全部控制器、策略、开关，清除字段错误、dirty、旧 `valid=false` 警告及 reset 错误，SnackBar「已恢复推荐配置并立即应用」；不调用 save，Fake reset 本身不增 loadCalls/saveCalls；保存该新基线时使用 Core 返回的完整 rawMap（含只读透传项）。失败（reset 抛 CoreException，或成功但重读失败包装错误）保留当前输入/dirty/旧警告/旧基线（不误清），`_resetting=false` 恢复可操作，`settings-transfer-reset-error` + `settings-transfer-reset-error-text` 内联显示 Core message，并 SnackBar 同文案（`isError:true`）；再次确认重试成功清除该错误。`ConfigResetResult` 没有 `valid` 字段/警告列表，当前 reset 成功不产生 `valid=false` 警告；若返回配置某字段缺省/非法则按解析安全默认处理。
- Fake：`FakeSettingsRepository({recommendedRawConfig?, recommendedRawJson?, resetMessage='已恢复为推荐配置'})`；默认 `defaultSettingsRecommendedRawConfig()`（推荐下载：线程15/分片5/并发5/重试3；上传：线程10/分片4/并发5/重试3、skip 均 false；冲突 overwrite/smart_dedup；同时把 server.port→18888、custom_download_flag→recommended-download-flag、custom_upload_flag→420、custom_conflict_note、unknown_top_level.label 改为推荐预设值以验证全量基线替换）。`resetToRecommended()` 增 `resetCalls`，等待（latency=0 不建 Timer）、执行 `resetError` 脚本、解析并替换 `_rawJson` 为推荐 JSON，返回 `ConfigResetResult(config, resetMessage)`；解析失败不替换状态。`setRecommendedRawConfig(map)` 可在测试中替换预设；`recommendedRawJson` 可读；reset 后 `load()`/`save()` 基于新 rawMap；`resetError` 失败保留旧状态。Fake save 同样执行新范围校验。

### 下载目录选择器（可注入）
- `lib/data/providers.dart` 新增 `typedef DownloadDirectoryPicker = Future<String?> Function();` 与 `downloadDirectoryPickerProvider = Provider<DownloadDirectoryPicker?>((Ref ref) => null);`。默认 null：所有平台/测试默认不显示按钮，保持手工输入 + Core 校验。
- `lib/main.dart` 仅在 `core.available && !kIsWeb && Platform.isWindows` 时 `overrideWithValue(_pickDownloadDirectoryOnWindows)`；其它平台（Android/Linux/macOS/Web）不覆盖，保留 null（Android 不调用 content-URI 目录选择）。**【历史记录·Windows 初版】Android 的系统文件夹选择器与公共 Download/BaiduPCS 默认目录已在后续第三十八轮接入，见文末 §8；此处旧说明仅保留为 Windows 实现沿革。**本仓库 `file_picker 13.6.3` 的 `FilePicker.platform.getDirectoryPath` 已弃用/不存在，改用同包静态 `FilePicker.pickDirectory(dialogTitle: '选择下载目录') -> Future<Uri?>`，Windows 下返回 `file:` URI 经 `uri.toFilePath()` 转为 Core 需要的本地路径；用户取消返回 null；异常不吞，由 UI 捕获并 SnackBar 提示（测试通过注入 fake picker 覆盖异常）。不动 pubspec。
- UI：仅当 `widget.picker != null` 且 `settingsRepositoryProvider != null` 时在下载目录输入旁显示 `settings-pick-download-dir`（OutlinedButton.icon，文案「选择目录…」/「正在选择…」+ spinner）。宽屏（可用宽度≥560）与目录输入同一行（输入 Expanded + 按钮），手机/窄屏换行到下方左对齐，不溢出。点击 `_picking=true`（`_busy` 包含 saving/resetting/picking）：目录输入、所有新旧字段/Chip/Switch、保存/撤销/重载/恢复按钮、选择按钮全部禁用并忽略重复点击（`_busy`+`_loading` guard）。成功后 `raw?.trim()`：非空 → 写入 `_dirController`、清目录错误/保存错误/旧路径警告（旧警告针对旧目录）；不主动清 dirty（由输入 vs baseline 计算，选到不同于基线的路径即 dirty，选到相同路径不 dirty），**不调用 save/update/FFI**、不直接更新基线/警告对象；之后仍需用户点保存，走既有本地校验与 `save` 流程。返回 null 或 trim 后空串 → 仅结束 picking，不改输入/dirty/警告；异常 → `_picking=false`，保留原输入/dirty/警告，SnackBar 本地化「无法打开目录选择器，请检查系统权限或直接输入路径」（isError:true），不写任何状态。测试注入可选择路径/取消/空串/抛错/Completer 挂起以验证 loading 防重。

### UI：分组、新字段、dirty/校验/保存
- 表单保留下载目录、原下载/上传冲突策略、原并发字段的键与本地化标签；将下载相关控件放在 `下载参数` 分组，上传相关控件放在 `上传参数` 分组（圆角浅色面板）。分组内字段 `Wrap` 网格：可用宽度 ≥520 时两列，否则手机单列；新增数字字段 `TextField` 带数字键盘、`helperText` 常显合法范围（`helperMaxLines:2`、`errorMaxLines:3`），错误以内联 `InputDecoration.errorText` 显示（错误时替代 helper，不溢出）。
- 新字段键：`settings-transfer-download-threads-field`、`-download-chunk-size-field`、`-download-retries-field`、`-upload-threads-field`、`-upload-chunk-size-field`、`-upload-retries-field`；开关 `settings-transfer-upload-skip-hidden-switch`、`settings-transfer-upload-skip-rapid-switch`（带标题/说明的圆角行 + Switch）。
- 本地校验错误文案（中文/英文均有）：`最大全局下载线程数必须为 1–64 的整数`、`最大全局上传线程数必须为 1–64 的整数`、`下载分片大小必须为 1–32 的整数（MB）`、`上传分片大小必须为 4–32 的整数（MB）`、`下载失败重试次数必须为 0–100 的整数`、`上传失败重试次数必须为 0–100 的整数`。空/空白/非数字/小数（如 `1.5`）/负数/超上限或低于下限均视为非法；本地校验失败同时展示所有非法字段错误、保持输入、保持 dirty、`_saveError=null`、不调用仓库/FFI。原目录为空错误与两个并发非正整数错误文案/键保持旧测试要求。
- dirty 检测覆盖全部 13 项：目录/并发/6 个新数字输入 trim 后与基线字符串比较（规范化，保存/撤销/重载/重置后显示基线文本）；策略与两个上传开关比较值。任意新字段/开关改动立即计入 dirty、启用保存/撤销、显示 `settings-transfer-dirty-indicator`；只改回相同文本/值/开关后恢复非 dirty。`_onNumberChanged` 清理并发/新字段错误与保存错误但不清理旧警告（非目录编辑保留 valid=false 警告）；开关修改同样只清保存错误并保留旧警告；目录文本编辑/选择新目录清目录错误、保存错误与旧目录警告。`_onUploadSkipHiddenChanged`/`_onUploadSkipRapidChanged` 更新 bool 并标 dirty。
- `_submit`：`_busy` 时忽略；一次解析并校验全部 13 项，非法阻止并不调 save；合法时以基线 `copyWith` 全部字段（含两个开关）构造 `TransferStorageConfig` → `repository.save`；保存成功沿用既有语义（不额外 load）：以提交值更新基线与所有控制器、清 dirty/字段错误/旧 reset 错误、`valid=true` 清警告并 SnackBar Core message（空用「已保存」）/`valid=false` 更新基线且保留 `settings-transfer-warning` 警告条并 SnackBar「已保存，但有需要检查的警告」；保存失败保留提交输入/开关/dirty/旧警告，`_saving=false` 恢复可编辑，`settings-transfer-save-error`/`-text` 内联 + SnackBar Core message。`saving` 期间全部字段/Chip/Switch（含新加）/保存/撤销/重载/恢复/选择按钮禁用，Save 文案「正在保存…」+ spinner；`_saving/_resetting/_picking` 三者互斥由 `_busy` 统一锁定。
- `_revert` 恢复全部 13 项控件/开关到基线，清除所有字段错误、保存/reset 错误与警告；`_load` 重新加载（loading 隐藏表单、错误可重试）后同样以服务端配置重建全部 13 项控件/开关，清 dirty/警告/reset 错误，丢弃未保存改动；重载 guard `_busy`。设置是 Core 全局配置而非按账号数据：provider 不随账号切换 invalidate；表单 key 为 `ObjectKey(repository)`，仓库对象变化时重建；无跨账号状态复用（切账号后重载/重新进入设置读取当前全局配置）。
- 其它：旧 `settingsRepositoryProvider == null` 时整段隐藏（含 picker 非 null 也隐藏）；`TransferStorageSection` 只有设置页已有布局位置不变；旧 `valid=false`/Core 错误/英文/手机布局行为全部保留。新 reset 错误仅独立 `settings-transfer-reset-error` 容器，不覆盖 `settings-transfer-save-error`。

### 测试与真实结果
- 新增 `test/settings_expand_repository_test.dart`（**17** passed）：全字段解析/类型/缺失/非法安全默认/严格旧字段；copyWith 全部新字段；13 键白名单精确替换+嵌套 key 集合一致+深拷贝/不别名；默认 JSON 旧值保持；Ffi 保存上下界（1/64、1/32、4/32、0/100、开关）并核对发送 JSON；15 组本地非法值 `invalid_argument` 零 FFI 调用；reset 消息+reload 顺序/结果/message；reset 直接完整 JSON 响应不发额外 get；reset `readonly_mode` BridgeError 原样透传且不 reload；reset 成功但 reload 抛错/畸形 JSON/缺段 → `config_reset_reload_failed` retryable true 且保留原因；JSON-like 非配置回退 reload；Fake reset 默认预设（推荐值/只读透传字段变化/resetCalls/不增 load/save）；自定义 recommendedRawConfig/setRecommendedRawConfig/resetMessage/reset 后保存基于新 rawMap/未知字段；resetError 保留旧状态；畸形预设不替换；Fake save 新范围拒绝/边界保存；`downloadDirectoryPickerProvider` 默认 null + override 可注入调用。`test/settings_expand_test.dart`（**16** passed）：分组/新字段/默认值/范围 helper/恢复按钮/无 picker 隐藏；编辑 8 项标记 dirty/保存 JSON 全值+未知字段与只读透传保留+基线清除；撤销/重载；下载 3 字段与上传 3 字段各自空/非数字/0/负/小/超上限内联错误零 save；边界合法保存；保存失败 Core message 保留全部输入/开关/dirty 后重试成功；valid=false 警告跨新字段/开关编辑保留、撤销/重载/重置清除；reset 确认 body/取消无请求/确认成功字段全更新+清 dirty/警告+SnackBar+后续保存基于推荐 rawMap；reset loading 防重全禁用/重复点击 resetCalls 仍 1/成功后更新；reset 失败保留 dirty/输入/警告 + 内联/SnackBar Core message，重试成功清错；picker 只有注入才显示、选择 trim 填充+dirty+不直接 save/load、手动保存发送选中路径；取消/空白/抛错/脏状态取消、错误 SnackBar 保留原值、不 save、错误后可再选择；Completer loading 全禁用/防重/解析后 dirty；手机 400×860 有 picker 下新分组/字段/开关/内联错误/保存/重置对话框不溢出；英文新标签/范围/恢复/选择目录/校验文案。
- 更新 `test/settings_repository_test.dart` 1 个旧测试的 2 个断言：新可编辑字段缺失/非法不再为 `isNull`，现为安全默认（下载线程 15、上传线程 10），并将该测试描述改为新语义；其余旧断言不改。`test/settings_config_test.dart` 未改、10 个旧 widget 测试全通过（含原 5 项编辑/撤销/警告/失败/加载/保存 loading/英文/手机布局/默认隐藏分区）。
- 全量 `flutter test --no-pub`：**598 passed**（上一轮 **565** 全部保留 + 新增 **33**：仓库 17 + 页面 16）；`flutter analyze --no-pub`：**No issues found**；`flutter build windows --debug --no-pub`：成功 `√ Built build\windows\x64\runner\Debug\baidupcs_app.exe`；`flutter test integration_test/ffi_data_smoke_test.dart -d windows --no-pub`：**All tests passed**。
- 真实 FFI 只读冒烟（step 4c 扩展；未登录、只读，绝不调用 save/update/reset 写入）：`FfiSettingsRepository().load()` 成功；实测输出 `downloadThreads=15, downloadChunk=5MB, downloadRetries=3, uploadThreads=10, uploadChunk=4MB, uploadRetries=3, skipHidden=false, skipRapid=false`（下载/上传并发均 5、overwrite/smart_dedup；默认目录为临时 home 下 downloads）。断言这些值与 `rawMap.download/upload` 的对应字段一致、在本地范围内、两个 skip 原始值为 bool；无 save/reset/update 调用、无联网。

### 边界/未做
- 当前后端/绑定 reset **真实行为是返回消息并仅应用下载推荐三值**（见上），UI 依赖随后的 `getConfigJson` 取得完整新基线；若未来 Lead 改为直接返回完整推荐配置 JSON，仓库已兼容直接解析（不额外 get），但真实 reset 的写入/热应用/VIP 推荐/只读模式/落盘失败未做联网冒烟（按用户要求不调用真实 reset）；reset 成功/失败/loading/只读错误/完整 JSON 语义由注入 FFI + Fake/Widget 测试覆盖。
- 本地 UI 上限（线程 1–64、下载分片 1–32MB、上传分片 4–32MB、重试 0–100）比当前 Core `validate_required_limits` 更保守；Core 目前仅校验线程/分片/并发非 0、Rust 无符号类型隐含非负与整数上限、`max_retries` 0 合法，VIP 线程检查只是警告。若真实配置已有超出 UI 上限的线程/分片/重试值，解析会回退安全默认且保存其他字段时会写规范化值；因此不建议手工把 Core 值设到 UI 范围外后在界面保存。需要放宽范围时改 `TransferStorageLimits` 并同步 UI/仓库/测试与 README。原并发字段无上限校验（仅 >0，保留旧行为）。
- 下载目录选择器真实原生窗口只在实际 Windows 桌面 + `core.available` 的 `main.dart` 中启用；自动化测试仅验证注入 provider 行为与编译/构建，不打开真实系统对话框；其它平台/默认 provider 仍隐藏按钮（手动路径）。使用 `file_picker 13.6.3` 静态 `FilePicker.pickDirectory`（旧 `FilePicker.platform.getDirectoryPath` 已弃用），Windows 下把返回的 `Uri` 经 `toFilePath()` 转为路径；非 file scheme 异常由 UI SnackBar 兜底。选择目录不做 Core 路径存在性校验，仍由保存时 Core 校验/警告；选择后仅填输入框，不自动保存。
- 保存后仍采用提交值（不额外 load Core 规范化值）；reset 后直接采用完整返回配置/重读配置；未验证真实账号下 `valid=false` 路径警告与真实只读模式保存失败（由注入 FFI/Fake 覆盖，旧真实未登录 load 仍通过）。不启动模拟器/Android 构建、未 commit、自产日志清理。

## 文件列表与搜索分页 / 加载更多（最新）

### 改动文件与范围
- 修改：`lib/data/models.dart`（`DirectoryListing` 分页字段、`FileSearchPage`）、`lib/data/repositories.dart`（`kFilesPageSize=50`、独立 `PagedFilesRepository`）、`lib/data/ffi/ffi_files_repository.dart`（实现分页、传 page/pageSize/num、映射 metadata）、`lib/data/fake_backend.dart`（分页/切片/测试用 `extraEntries`/`defaultPageSize`/历史记录、`latency=0` 不建 Timer）、`lib/data/fake_repositories.dart`（`FakeFilesRepository` 转发分页能力）、`lib/features/files/files_controller.dart`（分页状态、`loadMore`、代际校验与重置）、`lib/features/files/files_page.dart`（滚动自动加载、footer/按钮/错误重试/完成摘要）、`lib/core/l10n/app_strings.dart`（分页双语文案）、`integration_test/ffi_data_smoke_test.dart`（未登录分页错误只读断言）。新增测试：`test/files_pagination_repository_test.dart`（10）、`test/files_pagination_controller_test.dart`（12）、`test/files_pagination_widget_test.dart`（5）、`test/helpers/pagination_support.dart`（测试支持，不是生产代码）。`test/ffi_files_repository_test.dart` 仅把两个旧调用入参断言从 `page/pageSize/num isNull` 更新为 `page=1,pageSize=50 / page=1,num=50`（旧的“不传可选参数”约定已因分页需求变为显式 page=1 默认第一页），其余旧断言不改。README 本节。
- 未改 `app/rust/**`、`backend/**`、`plan.md`、`docs/**`、`pubspec.yaml`（无新依赖）；未改 `FilesRepository` 抽象签名，旧测试替身不需要实现分页接口。
- 本节取代上文旧说明中「列表/搜索只取第一页、仓库未暴露分页」的现状描述；旧段保留作历史记录。

### 模型与仓库契约（向后兼容）
- `DirectoryListing` 原有必填字段/默认保持，新增 `page`（默认 1）、`hasMore`（默认 false）、`total`（可选构造参数；未传时 getter 返回 `entries.length`，可空实现保持 `const` 构造与旧调用兼容）、`nextPage => page + 1`。
- `FileSearchPage { List<FileEntry> entries; bool hasMore; int page=1; int get nextPage; }`；Core 的 `FileSearchDto` 只有 `items` 与 `hasMore`，没有搜索总数，因此搜索页不伪造 total。
- `PagedFilesRepository`（独立能力接口，不继承/不修改 `FilesRepository`）：
  - `Future<DirectoryListing> listDirectoryPage(String folderId, {required int page, int pageSize = 50})`
  - `Future<FileSearchPage> searchPage(String query, {required int page, int num = 50})`
  - 页码均从 1 开始；默认页大小 `kFilesPageSize=50`；非法 `page<1`、`pageSize<1` 或 `num<1` 本地抛 `CoreException(code:'invalid_argument', retryable:false)`，不调用 FFI/不改 Fake 历史；空/纯空白搜索 query 对 FFI 直接返回空 `FileSearchPage(page: 请求页, hasMore:false)` 且不调用 FFI（沿用旧 `search('   ')` 返回空列表的约定）；`listDirectory`/`search` 是 page=1 的便捷入口，分别委托给 `listDirectoryPage(folderId,page:1)` / `searchPage(query,page:1)`。
- `FfiFilesRepository implements FilesRepository, PagedFilesRepository`：
  - `listDirectory(folderId)` = `listDirectoryPage(folderId,page:1,pageSize:50)`；`search(query)` = `searchPage(query,page:1,num:50)`。因此旧入口现在也带 `page/total/hasMore`（page=1，total 来自 DTO，hasMore 来自 DTO；DTO total 小于实际 items.length 时以 items.length 兜底，DTO page<1 时回退请求 page）。
  - `listDirectoryPage` 复用原 `_resolveFolder`/`_remember`/`_breadcrumbsFor` 逻辑并显式传 `listFiles(dir: target.path, page: page, pageSize: pageSize)`（order/desc/uid 仍不传）。第 1 页或任一页返回的 items 都会缓存 fs_id↔path；用上一页返回的 `folderId` 请求下一页可解析同一目标（缓存的 fs_id→path、root→`/`、绝对路径规范化/未缓存路径直接使用均支持；直接以未缓存绝对路径请求时 page1 返回该规范路径作为 folderId，后续页继续按该 path 请求）；响应 `dir` 与请求缓存不一致时沿用旧逻辑同步缓存路径；`FileListDto.page/total/hasMore` 映射到 `DirectoryListing`；`fsId`/`folderId`/breadcrumbs 同旧行为。FFI `BridgeError` 经 `guardFfi` 原样映射为 `CoreException`（not_authenticated/session_expired/network_error 等）。
  - `searchPage` trim query 后传 `searchFiles(key: key, page: page, num: num)`（不传 recursion）；支持关键页映射 `FileEntry` 的 parentId/location/path/kind，并把结果（任意页）的 fs_id/path 写入文件夹缓存供后续打开；返回 unmodifiable entries、`hasMore: response.hasMore`、`page: 请求 page`。
- `FakeBackend implements FilesRepository, PagedFilesRepository`；`FakeFilesRepository implements FilesRepository, PagedFilesRepository` 转发所有分页参数。
  - 构造新增可选 `List<FileEntry>? extraEntries`（转换为可参与现有排序/搜索/重命名/删除的内存节点，默认种子完全不变，旧默认精确数量断言保持：root 7 项、folder-work 4 项等）与 `int defaultPageSize = 50`；`defaultPageSize` 只影响旧入口 `listDirectory/search`，显式 `listDirectoryPage/searchPage` 的 `pageSize/num` 优先。测试 `latency=Duration.zero` 时 `_delay` 直接返回，不创建 Timer；非零仍为 `Future.delayed(latency)`。
  - `listDirectoryPage` 对排序后的子项按 `(page-1)*pageSize` 切片，返回 `page`、`total`（完整匹配数，不随页变化）、`hasMore`（start+本页数<total）；超尾页码返回空 items、hasMore=false、page=请求页；未知文件夹/非文件夹仍 `NOT_FOUND`；`searchPage` 同样匹配全部名称、排序、按 `num` 切片并给 `hasMore/page`；空 query 返回空页；旧 `listDirectory/search` 走第 1 页（`defaultPageSize`），小种子或无 extras 默认页时与旧完全一致。记录 `listDirectoryPageHistory`/`searchPageHistory`（含 folderId/query/page/pageSize/num）供测试验证，不涉及认证/网络。

### 控制器状态与分页/竞态设计
- `FilesState` 新增：`page`（默认1）、`total`（默认0；文件夹来自 Core/Fake，搜索恒0）、`hasMore`（默认false）、`loadingMore`（默认false）、`loadMoreErrorCode`、`loadMoreErrorMessage`、`hasLoadMoreError` getter；`copyWith` 增加对应可选参数与 `clearLoadMoreError`（沿用 `clearError` 的显式清除语义；普通 `copyWith` 不误清既有错误）。首次加载/刷新/目录/搜索加载成功时写入分页状态；旧状态字段 `entries/selectedIds/status/query/errorCode/errorMessage` 语义保持。
- 仓库能力探测：`_fetchDirectoryPage`/`_fetchSearchPage` 若当前 `filesRepositoryProvider` 实现 `PagedFilesRepository` 则调用分页方法（pageSize/num=50）；否则回退旧 `listDirectory/search`，按 `FileSearchPage(entries:..., hasMore:false, page:1)` 或 `DirectoryListing` 默认 page1/total=entries.length/hasMore=false。旧 `_ProbeFilesRepository`/`_CountingFilesRepository` 等仅实现 `FilesRepository` 的替身完全兼容（单页、无 loadMore 请求）。
- 首载/刷新/切换：`_loadDirectory` 只请求 page1；`_search` 只请求 searchPage1；`refresh()` 保持旧行为——清空当前 entries/selection、status=loading（骨架），再按当前是否搜索请求第一页（非静默保留旧 entries）；`openFolder`、`setQuery`（非空且变更）、`clearSearch` 同样重置 `page=1,total=0,hasMore=false,loadingMore=false` 并清空 loadMore 错误；`refresh` 成功回到 page1，hasMore/total 按新第一页重新计算。搜索的 `total` 保持0；旧搜索首载 hasMore=false 时 UI 仍显示旧「N 个结果」，分页搜索显示「已加载 N 项」。
- `loadMore()`：
  - 仅当 `status == ready && state.hasMore && !state.loadingMore` 才执行，其余（loading/error/无更多/已在加载）立即 no-op；`hasLoadMoreError` 不阻止手工重试（但 UI 滚动自动触发在错误态会被抑制，必须点重试，避免自动重试风暴）。
  - 捕获当前 `_requestId` 与当前视图身份（`isSearching/query/folderId`）；目标 `nextPage = (page<1?1:page)+1`；先 `loadingMore=true, clearLoadMoreError:true`，然后按搜索/文件夹分别请求 `searchPage(query,page:nextPage,num:50)` / `listDirectoryPage(folderId,page:nextPage,pageSize:50)`。
  - 合并按 `id` 去重追加（保留已有顺序及第一次出现的旧条目；新增条目按返回顺序），返回 unmodifiable 合并列表；`selectedIds` 原样保留（包括追加条目的 id 一旦被选中也可正常参与 selectedEntries/多选/范围选择/操作）；更新 `page`（返回 page<1 时回退 nextPage）、`hasMore`、文件夹 `total`（若小于合并后条数则兜底为合并条数，否则 Core total），搜索不改 total（保持0）；清 `loadingMore/loadMoreError`。重复 id 导致显示条数可能小于 total，这是去重结果；不改写 Core 的 total/hasMore。
  - 失败：保留当前 entries/selectedIds/page/total/hasMore，仅 `loadingMore=false`、写入 `loadMoreErrorCode = error is CoreException ? error.code : null`、`loadMoreErrorMessage = error is CoreException ? error.message : error.toString()`（与首载错误的 code/message 提取一致，登录失效/会话过期等错误码保留）；不进入整页 error 状态，不清 query/选择。再次 `loadMore()` 即重试：开始时清除旧错误并保持同一 nextPage（失败未推进 page）。
  - 竞态/代际：`_requestId` 在 `openFolder/setQuery/clearSearch/refresh/build` 及 dispose 时递增；`loadMore` 捕获请求时的 requestId/view 身份，在 await 返回后（成功或 catch）必须 `ref.mounted && requestId == _requestId && state.isReady && state.query == 捕获 query && state.folderId == 捕获 folderId` 才提交，否则静默丢弃（响应和错误都丢弃，不污染新视图 entries/loadingMore/loadMoreError）。因此加载更多在途时切换文件夹、输入/改变搜索、清搜索、刷新、切换账号/登出（`AuthController` 失效 `filesRepositoryProvider`/`filesControllerProvider` 触发 Notifier dispose/rebuild，代际变化且旧 ref 不再 mounted）都会丢弃旧响应/错误；重建/重新初始化从 page1 的 loading 初始状态开始（entries/selection/分页/loadingMore/错误全清），并重新加载第 1 页。首载/刷新/loading 期间 `loadMore` 被 `status != ready`/`loadingMore` 守卫拒绝；首载/刷新默认 `hasMore=false` 直至第一页返回。账号切换的旧 `loadMore` 行为由 ProviderContainer invalidation 单测模拟（匹配现有 `AuthController` 的 invalidate 流程），旧账号真正登录态下的网络分页成功路径未在真机/真实 Core 验证。
  - 变更操作：`rename/deleteEntries(deleteSelected)/createFolder` 成功后仍调用 `refresh()`，因此刷新回 page1、清空已加载的后续页/选择/分页错误并按最新 Core 结果重算 total/hasMore；旧 UI 删除/重命名/新建流程不变。收件/上传/转存等入口不经过 FilesState 分页字段，保持原行为。

### UI（FilesPage）分页 footer
- 列表仍为同一 `ListView.builder`（新增稳定 key `files-list` 便于滚动测试），条目不再用 `itemExtent`，改为每个 `FileRow` 包在 `SizedBox(height: desktop ? 54 : 66)`（保持旧行高/布局）并在末尾追加 footer 项；桌面 Scrollbar/手机底栏/多选/右键/拖拽/上传/转存/分享/空态/错误态/骨架保持原样。footer 仅在 entries 非空时出现（不抢占空态/加载/整页错误）。
- footer 显示规则：
  - 有错误（`hasLoadMoreError`）：内联错误容器 `files-load-more-error`（Text：`加载更多失败：<Core message>`，保留已加载列表），右侧/下方 `files-load-more-retry` OutlinedButton.icon（刷新图标 +「重试加载更多」/`Retry load more`）；loadingMore 时按钮禁用。重试调 `loadMore()`，开始即清错误并进入 loading 状态；成功后回到正常 footer。
  - 正在加载（`loadingMore`）：`files-load-more-button` 禁用，按钮内 14px spinner +「正在加载更多…」/`Loading more…`；摘要 `files-pagination-summary` 仍显示当前已显示数；无重复触发。
  - `hasMore=true` 且空闲：显示摘要 + 可点击 `files-load-more-button`（OutlinedButton.icon「加载更多」/`Load more`）；摘要文件夹为「已显示 X / 共 Y 项」（X=entries.length，Y=state.total；total<=0 时用当前条数兜底），搜索为「已加载 X 项」。默认小目录/普通搜索（page=1、hasMore=false、total<=50）不渲染 footer，旧 UI 断言不受影响。
  - 全部加载（`hasMore=false` 且空闲）：文件夹在 `total > 50` 或 `page > 1` 或 `total > entries.length` 时显示轻量完成摘要 `files-pagination-summary`「已显示 X / 共 Y 项」（X=已加载条数，Y=Core total）；搜索在 `page > 1 && entries.isNotEmpty` 时显示「已全部加载（共 X 项）」；搜索第一页即全部（page=1/hasMore=false，如旧的 1 个结果）优雅隐藏 footer，不改旧断言；默认小文件夹无 footer。无按钮。
- 搜索头部 badge：`state.hasMore || state.page > 1` 时显示「已加载 N 项」（避免把已加载条数误称为总数），否则沿用旧「N 个结果 / 1 result」逻辑；因此旧的单页搜索断言保持，分页搜索头部随追加变为 50→70 等已加载数。
- 自动加载：`_FilesPageState` 在 `initState` 给 `_scrollController` 注册监听器 `_maybeLoadMore`。仅在 mounted、`hasClients`、state ready、hasMore、非 loadingMore、无 loadMoreError、`position.hasContentDimensions && maxScrollExtent > 0 && pixels > 0` 且 `pixels >= maxScrollExtent - 180`（距底部 180 逻辑像素阈值）时，通过 `Future.microtask` 在下一微任务再次读取最新 state 后调用 `_controller.loadMore()`；绝不在 build/布局中同步改 provider。重复滚动事件由 `loadingMore` 守卫忽略；加载完成后追加会让 maxScrollExtent 增大（用户不再处于近底部）不会自动链式请求下一页；错误态不自动重试。极短内容/高视口（maxScrollExtent=0 或 pixels=0，例如测试高视口）不自动触发，但 footer「加载更多」按钮始终可手动点击（满足自动触发失败/未滚到底的手动入口）；页面本身无下拉 RefreshIndicator，刷新仍用现有刷新按钮/操作后 refresh。
- 滚动/切换：沿用原 `ref.listen` 在 folderId/query 改变时跳回顶部；搜索输入 220ms debounce 后 `setQuery` 重置 page1；清空/清搜索回到当前文件夹 page1；追加条目保留选中，右键/多选/批量操作/操作按钮对新条目按 id 正常工作；手机 400×860 footer Wrap 自动换行、错误 Text Expanded 收缩、不溢出；桌面 1440 与手机 old 测试全部通过。

### 测试与真实结果
- 新增 `test/files_pagination_repository_test.dart`（**10 passed**）：FFI root→fs_id→page2/page3 复用缓存目录与显式 dir/page/pageSize/order/desc/uid 断言、直接未缓存绝对路径、DTO page/total/hasMore 映射、total=0 兜底、非法 page/pageSize 本地拒绝零 FFI 调用、search 旧入口 page1/num50 与 searchPage 任意页 page/num/hasMore/条目路径映射/缓存/空 query 短路/非法 num 拒绝/BridgeError 透传、searchPage 错误映射；Fake 默认 seed 精确数与 page1/total/hasMore 元数据、legacy/FakeFilesRepository 包装转发、extraEntries 根目录 65 项按 50/20 页切片及超尾空页、folder-work 4 种子+55 extras=59 的目录/搜索分页（num20 三页 20/20/15+空页）、`defaultPageSize` 影响 legacy 而显式 pageSize/num 优先、Fake 非法参数零历史/不存在文件夹 NOT_FOUND。
- 新增 `test/files_pagination_controller_test.dart`（**12 passed**）：首载元数据与 page2 追加/防重/顺序/选中保持/无更多不再请求；脚本仓库重叠 id 去重（目录+搜索）；失败保留列表/选中/错误码与 message、重试开始清错并成功（目录+搜索）；切文件夹丢弃旧在途响应、丢弃旧在途错误；输入搜索丢弃旧目录页、清搜索丢弃旧搜索页；刷新（目录/搜索）重置 page1 并丢弃旧页响应、刷新 loading 时 loadMore no-op；controller invalidate/重建（模拟账号切换/登出）后新状态 page1 且丢弃旧响应与旧错误；搜索 page1/page2 元数据/追加/选中保持/换词重置/旧 total0；无 Paged 能力的旧 FilesRepository 回退单页且 loadMore 零请求；rename/deleteSelected/createFolder 后刷新回 page1 并重算 total/hasMore、清选择、删除/改名生效、丢弃后续页缓存。
- 新增 `test/files_pagination_widget_test.dart`（**5 passed**）：正常桌面视口文件夹滚动到底自动触发（先 Completer 挂起验证 loadingMore spinner/按钮禁用/重复点击与重复 loadMore 均无额外请求/摘要，完成后 50→67 追加、选中行仍 selected、滚到新底部显示「已显示 67 / 共 67 项」且无按钮）；高视口手动点击按钮（目录 50→77、搜索 50→70、选中保持、完成摘要与无按钮、清搜索回目录 page1/选中清空）；自动失败内联错误 + 重试按钮成功后清错并显示全部加载（保留旧行）；UI 竞态（目录 loadMore 挂起时输入搜索、搜索 loadMore 挂起时清搜索、刷新丢弃挂起目录页）；手机 400×860 目录和搜索滚动自动分页、完成摘要可见、全程 `takeException()` 为 null、无溢出；测试使用零延迟 Fake/Completer，无真实 Timer。
- 旧 `test/ffi_files_repository_test.dart` 仅更新两个旧入参断言（`page/pageSize` 与 `page/num`，见上），其余文件旧测试不改。全量 `flutter test --no-pub`：**625 passed**（上一轮 **598** 全部保留 + 新增 **27** = 仓库 10 + 控制器 12 + 页面 5）；`flutter analyze --no-pub`：**No issues found**；`flutter build windows --debug --no-pub`：成功 `√ Built build\windows\x64\runner\Debug\baidupcs_app.exe`；`flutter test integration_test/ffi_data_smoke_test.dart -d windows --no-pub`：**All tests passed**。
- 真实 FFI 冒烟扩展（只读、不登录、不发起联网成功路径）：`expect(FfiFilesRepository(), isA<PagedFilesRepository>())`；新增 step 2b：未登录临时 Core 下 `files.listDirectoryPage('root', page:2, pageSize:50)` 与 `files.searchPage('报告', page:2, num:20)` 均在 Core/guardFfi 侧以 `CoreException(code:'not_authenticated', retryable:false)` 拒绝（与旧 listDirectory/search 未登录错误一致）；旧真实 settings 只读 load 与所有其它真实检查继续通过。未调用登录态成功分页/写操作。

### 边界/未做
- 真实已登录账号的多页 FFI 成功路径未在真实 Core 上验证（需要真实登录/网络，按要求不做）；真实冒烟只断言了分页方法存在且未登录错误映射。`FileListDto.page/total/hasMore` 的成功映射、路径缓存/多页目录与搜索分页由注入 `FfiFilesApi` 单测覆盖；真实 `listFiles/searchFiles` 传 page/pageSize/num 的生成函数/适配器已编译并冒烟未登录拒绝，未观察登录后实际返回分页数据。Fake/FakeBackend 默认 latency 420ms 未改，仅零延迟跳过 Timer。
- `FilesRepository` 抽象保持原样，未实现 `PagedFilesRepository` 的仓库/测试替身只显示单页（hasMore=false）不会触发加载更多；新增目录/搜索分页能力仅 `FfiFilesRepository`、`FakeFilesRepository`/`FakeBackend`（及其它显式实现该独立接口的仓库）可用。`FilesController._repository` 能力探测每次请求读取当前 provider；若自定义仓库在运行中从非分页变分页需 provider 重建。
- 搜索没有 Core 总数：头部/footer 只显示已加载条数，不显示「共 Y 项」；文件夹完成摘要的 Y 为 Core total；若后端返回重复 id 被去重，X 为去重后显示条数、Y 仍为 Core total。默认小数据（<=50、page1、hasMore=false）不显示 footer，不改变旧页面像素/Find 断言；只有分页过的视图才显示完成摘要。自动加载要求实际滚动过（pixels>0 且 maxScrollExtent>0，距底<=180px）；高视口/短内容不自动触发，需要点击「加载更多」；错误只手动重试（不自动重试）；初次滑到近底部触发一次后，后续页需用户继续滚动/点击按钮。无下拉刷新（沿用刷新按钮），无列表内分组/排序/网格切换新功能。
- 刷新/变更（rename/delete/createFolder）仍按旧语义清空 entries 显示骨架再从 page1 载入，不是静默保留旧 entries 的后台刷新；会重置已加载页与选择/滚动；刷新同一目录/查询不存在独立缓存，旧分页在途请求均按 requestId 丢弃。账号切换/登出不单独实现分页逻辑，依赖现有 `AuthController` invalidate repositories/controller 导致重建清理；控制器单测验证了 ProviderContainer invalidation 场景，未新增真实登录账号切换的端到端网络分页测试。真实删除/重命名/新建/上传/转存等旧 Files 测试全部继续通过；未在真实账号上验证分页后这些操作。
- 未启动模拟器/Android 构建、未 commit、未改 backend/rust/docs/plan/pubspec；README 本节记录实际实现与测试，自产 app 日志已清理。

## 上传任务批量操作（选择模式 + 批量暂停/继续/删除，最新）

### 改动文件与范围
- 修改：`lib/data/models.dart`（`UploadBatchAction`、`normalizeUploadBatchTaskIds`、`UploadBatchItem`、`UploadBatchResult`）、`lib/data/repositories.dart`（独立能力接口 `BatchUploadsRepository`）、`lib/data/ffi/ffi_mappers.dart`（`mapUploadBatchResult`）、`lib/data/ffi/ffi_transfers_repository.dart`（注入三个生成批量绑定、映射、本地空 ids 校验）、`lib/data/fake_backend.dart` / `lib/data/fake_repositories.dart`（Fake 批量实现/脚本/记录，`FakeTransfersRepository` 转发）、`lib/features/transfers/upload_batch_selection.dart`（新增，选择与 busy 状态/provider/eligibility 辅助）、`lib/features/transfers/transfers_controller.dart`（批量入口、选择/刷新协调）、`lib/features/transfers/transfers_page.dart`（上传 Tab 工具栏/选择/确认/结果/失败明细）、`lib/features/transfers/widgets/upload_batch_controls.dart`（新增，入口按钮与选择操作栏）、`lib/features/transfers/widgets/transfer_card.dart`（选择态复选框/卡片点击/隐藏单卡动作）、`lib/features/auth/auth_controller.dart`（账号缓存刷新时 invalidate 选择与 busy provider）、`lib/core/l10n/app_strings.dart`（批量双语标签/提示/确认/结果/明细 fallback）。
- 新增测试：`test/upload_batch_repository_test.dart`（10）、`test/upload_batch_controller_test.dart`（9）、`test/upload_batch_widget_test.dart`（12）；扩展真实冒烟 `integration_test/ffi_data_smoke_test.dart`。本轮**未改任何旧测试文件**（上一轮 625 个测试全部原样通过），README 追加本节。
- 未改 `app/rust/**`、`backend/**`、`plan.md`、`docs/**`、`pubspec.yaml`（无新依赖）；查询生成绑定 `lib/src/rust/api/core_api.dart` 的 `batchPauseUploads/batchResumeUploads/batchDeleteUploads({List<String>? taskIds, bool? all, BigInt? uid})` 与 `backend/src/core/upload.rs`、`backend/src/uploader/manager.rs` 的实际语义后实现。

### 仓库接口与模型
- `BatchUploadsRepository`（独立于 `TransfersRepository`，旧测试替身只需要继续实现原接口，UI/控制器检测能力后才启用批量入口）：
  - `Future<UploadBatchResult> batchPauseUploads(List<String> taskIds)`
  - `Future<UploadBatchResult> batchResumeUploads(List<String> taskIds)`
  - `Future<UploadBatchResult> batchDeleteUploads(List<String> taskIds)`
- `UploadBatchItem { taskId, success, error? }`；`UploadBatchResult { total, successCount, failedCount, items }`，提供 `hasFailures / isAllSuccess / isPartialFailure / isTotalFailure / failedItems / succeededTaskIds / failedTaskIds`。DTO 映射保留 Core 的 `total/successCount/failedCount` 与逐项 `taskId/success/error`（`error` 为 `null`、空串或带原空白均原样保留，不在 mapper trim/丢弃）。UI/控制器按 `taskId` 匹配，不依赖结果顺序。
- `normalizeUploadBatchTaskIds`：trim、过滤空/纯空白、按首次出现去重保序；FFI、FakeBackend、控制器共用。空结果一律本地 `CoreException(code:'invalid_argument', message:'请选择要操作的上传任务', retryable:false)`，不调用 FFI/Fake、不记录调用、不改任务。`FfiTransfersRepository` 实现 `TransfersRepository, BatchUploadsRepository`：调用生成函数时只传 `taskIds`（`all`/`uid` 保持未传/null），经 `guardFfi` 映射 `BridgeError`（code/message/retryable 原样）并转成 `UploadBatchResult`。
- `FakeBackend` / `FakeTransfersRepository` 同样实现 `BatchUploadsRepository`：
  - `batchCalls` 记录 `(action, taskIds)`（规范化后的唯一 id、请求顺序）；`latency=0` 不创建 Timer；等待现有 `latency` 后、在 `batchGate`（可选 `Completer<void>` 测试门）之前记录调用；`batchError` 非空时记录后抛该 `CoreException` 且不改任何任务；`batchResultOverride` 非空时直接返回该固定结果且不改任务（便于测 null error/自定义计数/部分结果）；成功后按脚本改状态并返回输入顺序的 `items/total/successCount/failedCount`。
  - `batchFailureReasons[taskId] = message` 为逐 id 失败脚本（持久到移除）：该 id 返回 `success:false,error:message` 且不改变对应任务；同批其它 id 照常成功。
  - Fake 状态规则对齐 Core：pause 仅 `running`(Uploading/CheckingRapid) 或 `queued`(Pending) 成功→`paused`、速度 0（记住之前速度），其它返回 `任务当前状态不支持暂停`；resume 仅 `paused` 或 `failed` 成功→`running`、恢复记住的速度（failed 无记忆时 2 MB/s）并清 `errorMessage`，其它返回 `任务当前状态不支持恢复: <CoreStatusName>`（如 `Uploading`/`Pending`）；delete 对任意状态的现有 upload 任务成功（移除记录/速度缓存），不存在或 download 任务返回 `任务不存在`。Fake 按输入顺序返回结果；真实 Core 的批量结果是 raw manager 结果在前、owner/backup/missing 拒绝项追加在后（见下），所以 UI/测试只按 taskId 关联，不假设顺序。

### Core 批量语义（按当前源码）
- `backend/src/core/upload.rs::batch_{pause,resume,delete}_uploads`：解析当前活跃账号（App 不传 `uid`），按 owner 过滤；`req.all == Some(true)` 才取全部可操作集合，本 App 总是显式 `taskIds`；`validate_task_ids_for_uid` 逐条校验：任务不存在→`任务不存在`；`owner_uid != 当前账号`→拒绝原因（说明 owner_uid 与请求 uid 不一致）；`is_backup`→`备份任务不允许通过上传管理批量接口操作`。**备份任务、跨账号 id 不会操作**，作为失败项进入结果（`success:false` + error）；结果总数为成功+失败条目数。
- `pause_uploads` 实际调用 `UploadManager::pause_task`：允许 `Uploading | CheckingRapid | Pending`；`Pending` 从等待队列移除并标 Paused，运行中取消/暂停当前任务并释放槽位，成功后尝试启动等待任务。其它状态（Paused/Completed/Failed/Encrypting/...）返回 `任务当前状态不支持暂停`；任务不存在返回 `任务不存在: <id>`。UI 的 `TransferStatus.running` 包含映射后的 `uploading/checking_rapid/encrypting`，而 Core pause 不接受 Encrypting，因此选到这种 running 任务时 UI 可能允许提交但 Core 返回逐项失败（错误展示在失败明细）。`TransferStatus.queued` 对应 Core Pending，支持暂停。
- `resume_uploads` 实际调用 `resume_task`：系统只允许 `Paused | Failed`（`Failed` 恢复为待上传并清失败状态），其余（如 `Pending`/Uploading/Completed）返回 `任务当前状态不支持恢复: <Rust Debug status>`；成功后尝试启动等待任务。UI 的 resume 仅对 `paused/failed` 选中项启用。注意单任务旧 Fake 的 `resumeTask` 还接受 `queued`，但批量 Fake 对齐 Core 批量规则，不接受 queued。
- `delete_uploads` 实际调用 `delete_task`：无状态前置限制（任何属于该账号、非备份的现有 upload 任务可删）；取消 cancel token、移出调度器、释放槽位、移除内存/DashMap 记录及持久化任务文件、去重索引并发送 Deleted 事件。**只删除上传任务记录并取消正在进行的上传；不删除本地源文件，也不调用网盘删除/不删除网盘中已上传的文件或已上传内容**。UI 删除确认文案据此说明（“进行中的上传会停止并取消…不会删除本地源文件，也不会删除网盘中已上传的文件或已上传内容”）；下载任务不受影响。
- 真实 `Core`/FFI 虽可返回部分失败，整体错误（如未登录、管理器不可用、读/写墓碑等）仍抛 `BridgeError`→`CoreException`；App 不对整体错误做重试，保留任务与选中供用户手动重试。

### 控制器批量入口、刷新与竞态
- `TransferListController` 新增 `batchPause/batchResume/batchDelete(Iterable<String> taskIds)`（列表/Set 均可）及别名 `batchPauseUploads/batchResumeUploads/batchDeleteUploads`；返回 `Future<UploadBatchResult>`。仅 `kind == upload` 且当前 repository `is BatchUploadsRepository` 才执行，否则本地抛 `CoreException(code:'unsupported', message:'仅上传任务支持批量操作' / '当前传输仓库不支持批量上传操作', retryable:false)`；空 ids 抛 `invalid_argument`；`_disposed/!ref.mounted` 抛 `batch_cancelled`；已有批量在途时抛 `CoreException(code:'batch_busy', message:'批量操作正在进行中，请稍候', retryable:false)`（不发第二个请求）；当前异步状态尚无值时抛 `not_ready`。
- 并发/刷新协调沿用并扩展现有 `_requestSeq/_mutationCount/_inFlightRefreshes/_refreshQueued`：
  - 起始 `_beginMutation()`：`_mutationCount++`、`_requestSeq++`，若有旧列表请求在途则标记 `_refreshQueued`；批量期间到达的 Core 事件（upload/scan 等）仍由 `_onEvent` 进入 400ms 窗口；窗口到期调用 `_silentRefresh` 时因 `_mutationCount > 0` 只置 `_refreshQueued=true`，不会用批次前快照覆盖。
  - 调用 repository 批量方法，成功后先用结果里的 succeeded ids 对当前列表做乐观更新（pause→paused/速度0；resume→running/清 error；delete→移除；只处理 upload 任务；失败项不变），随后在 mutation guard 内 `await repository.list(kind)` 获取权威快照并整体替换 state（用 `seq` 与批量 generation/token 校验，只有仍为当前操作才应用）；若此次 list 失败则保留乐观结果并仍返回成功 `UploadBatchResult`（不把已生效的批量变成整体异常）。完成后先调用选择控制器 `applyBatchResult`（succeeded 移除、failed 保留、无剩余则退出模式）并 prune，再 `_endMutation()`；如果期间有事件刷新被排队，此时启动一次 silent refresh，获取最新 Core 快照，权威状态不会被回滚。若旧列表刷新在批量前已经在途，其返回 seq 已过期，被丢弃。
  - 整体失败（repository 抛 `CoreException` 或其他错误）时不乐观更新、不拉 list、不改选择；异常向上抛给页面显示，`finally` 清 busy token/`_endMutation`，列表保持，可重试。批量 generation/token 在 `build` 重建与 `ref.onDispose` 递增/失效，旧操作返回后不再应用状态/选择或清掉新操作的 busy；账号切换/登出由 `AuthController._refreshDataCaches` invalidate `transferListProvider(download/upload)`、`uploadBatchSelectionProvider`、`uploadBatchBusyProvider`，旧账号响应被丢弃，新 controller 重新第一页加载。单任务 pause/resume/retry/remove 与批量共用原 mutation/seq 机制；`_pruneBatchSelection(tasks)` 在 upload controller 每次加载/静默刷新/单任务变更/批量对账后调用，清除列表中已不存在的选择 id。
- 选择状态独立于 controller 状态（因此列表可继续通过事件刷新而不丢已存在任务的选中）：`lib/features/transfers/upload_batch_selection.dart`：
  - `UploadBatchSelectionState{selectionMode, selectedIds}`；`UploadBatchSelectionController` 方法 `enterSelectionMode / exitSelectionMode / toggle(id) / selectAll(ids) / clearSelection / pruneTo(existingIds) / applyBatchResult(result)`。`toggle` 只在 selectionMode 内生效；`selectAll` 替换为传入的全部当前 upload id 并进入模式；`clearSelection` 清空 id 但保留模式；`pruneTo` 取交集，非空选择被删空时自动退出模式；`applyBatchResult` 只移除 `items.where(success)` 的 id，失败/未涉及项保留，剩余为空时退出模式，否则保持模式且失败项仍选中可重试。`uploadBatchSelectionProvider` 是 `NotifierProvider.autoDispose`；`TransfersPage` 只在 Uploads Tab 且仓库具备批量能力时 watch 它——切到 downloads/离开页面即自动销毁清空；它 `ref.watch(transfersRepositoryProvider)`，仓库替换/账号刷新重建为初始空状态；`AuthController` 账号切换/登录/登出也显式 invalidate 它。选择按 taskId（当前账号列表由 Core owner 过滤），不跨账号持久化。
  - 纯 eligibility 辅助（基于当前映射状态）：`isUploadBatchPauseEligible` = upload 且 `running || queued`；`isUploadBatchResumeEligible` = upload 且 `paused || failed`；`isUploadBatchDeleteEligible` = 任意 upload 任务。`canBatchPauseUploads/canBatchResumeUploads/canBatchDeleteUploads` 要求选中非空、选中 id 均存在于当前列表且全部满足对应 eligibility。**混合选择规则**：暂停/继续按钮仅当所选任务全部处于对应可操作状态时启用，否则禁用（不静默跳过选中项，也不把不适用状态发给 Core 制造状态失败；tooltip 提示范围）；删除对任何非空有效选择启用。Core 仍可能因 encrypting/backup/owner 等返回逐项失败，UI 照常展示失败明细。全选选中全部当前 upload 任务（模型没有 backup 标记/扫描占位；扫描横幅与扫描控制器是独立对象，不在任务列表里）。
  - `uploadBatchBusyProvider = NotifierProvider<UploadBatchBusyController, UploadBatchBusyState>`（`{action?, busy}`）；`begin(action)` 返回所有权 token，`end(token)` 只有当前 owner 才清为 idle；`ref.onDispose` 使旧 notifier inactive，invalidation 后新 provider 从 idle 开始，旧 finally 的 end 不会清掉新操作。controller 另有 `batchBusy` getter/`_activeBatchToken` 守卫本地并发。

### UI（仅上传 Tab）
- 能力入口：`TransfersPage` 只在 `tab == TransferTab.uploads` 且 `transfersRepositoryProvider is BatchUploadsRepository` 且当前上传任务非空（normal 模式）时显示 `upload-batch-toggle`（OutlinedButton.icon「选择任务」/`Select tasks`）。桌面（`width >= 720`）normal 模式放在 `PageHeader.actions`，与 `UploadCleanupActions`（清理已完成/失败）并排；手机 normal 模式在 Tab 下方右侧 Wrap 中与 compact 清理按钮并排；downloads 标签、transfer 标签、空列表、错误/加载态以及仅实现 `TransfersRepository` 的旧替身不显示任何批量入口/复选框。`FakeTransfersRepository` 已实现批量能力，所以默认演示/普通上传 Tab 会显示入口，但 normal 模式不新增单卡动作、不改变旧卡片按钮 keys/文案。
- 进入选择模式（`upload-batch-toggle` → 选择控制器）：`upload-batch-toolbar`（全宽 Wrap 面板）出现在 Tabs 下方（桌面与手机一致，宽度不够自动换行）；上传清理按钮此时隐藏（与批量选择互斥，退出/结束选择后恢复），`UploadScanBanners` 仍在其下方正常显示不参与选择。工具栏 children/keys：
  - `upload-batch-selected-count`：`已选 N 项`/`N selected`；
  - `upload-batch-select-all`（TextButton.icon「全选」）：选中当前全部 upload 任务；已全部选中、空列表或 busy 时禁用；
  - `upload-batch-clear-selection`（「清空所选」）：清所选但留在模式；无选择或 busy 禁用；
  - `upload-batch-pause`（OutlinedButton.icon「暂停所选」）：仅非 busy 且 `canBatchPauseUploads` 为真；禁用时 Tooltip 提示「仅运行中或排队中的任务可暂停」；busy 且 action==pause 时显示 14px spinner+「正在暂停…」；
  - `upload-batch-resume`（「继续所选」）：仅非 busy 且 `canBatchResumeUploads`；提示「仅已暂停或失败的任务可继续」；busy active 显示 spinner+「正在继续…」；
  - `upload-batch-delete`（danger 前景「删除所选」）：非 busy 且 `canBatchDeleteUploads`；busy active 显示 spinner+「正在删除…」；
  - `upload-batch-exit`（「退出选择」）：非 busy 时清空并离开选择模式；busy 时禁用。
  - busy 时全部操作栏按钮/checkbox/退出/单卡入口禁用并忽略重复点击/重复控制器调用；只有 active 动作显示 loading 文案/spinner，其它按钮保持标签但 disabled。
- 选择态卡片（`TransferCard` 新增可选参数，默认关闭不影响旧调用）：标题行最左侧出现 `Checkbox(key: upload-task-checkbox-<task.id>)`（选中 accent 填充、未选 outline，紧凑尺寸）；整张卡片用 `GestureDetector` 包裹，选择模式下点卡片正文切换该任务，点复选框只切换一次（子控件处理，无双重 toggle）；卡片 accent 色轻背景+1.6px accent 边框标示选中；选择模式下单卡 pause/resume/retry/remove 按钮完全不渲染（因此点击卡片不会误暂停/删除）；normal 模式不渲染复选框并恢复原有单卡动作按钮，`batchBusy` 时这些按钮禁用。进度条/百分比/速度/错误/文件夹/徽标等布局保持；卡片选中的状态会在事件刷新/列表更新后由 id 保留（任务仍存在时）。
- 点击暂停/继续所选：无确认直接调用对应 controller 方法；删除所选先弹 `AlertDialog` `upload-batch-delete-dialog`（danger 图标、标题「删除所选上传任务？」，正文说明数量、仅删除任务记录、进行中的上传会停止并取消、不删除本地源文件、也不删除网盘已上传的文件或已上传内容；取消 `upload-batch-delete-cancel` 返回 false 不发请求；确认 `upload-batch-delete-confirm`「删除任务」）；确认闭包用 `submitting` 标志防同一帧双击，确认后立即关闭对话框、请求期间由工具栏 busy 状态（spinner/禁用）防止重复；取消/关闭确认后任务/选择/调用数不变。
- 结果处理（`TransfersPage._handleBatchAction`）：开始时 busy 检查与选中读取；删除确认后再次读取选择/列表以捕获最新选中与任务名快照；`await controller.batch*`：
  - 无失败：按动作显示 SnackBar「已暂停 N 个上传任务」/「已继续 N 个上传任务」/「已删除 N 个上传任务记录」（N=result.successCount）；不弹明细。
  - `result.hasFailures`（部分或全部失败）：先 SnackBar `成功 X 个，失败 Y 个`（全失败 `isError:true`，部分失败为普通提示），再**自动弹** `upload-batch-failure-dialog`（scrollable、最大宽 460，手机可滚动）：图标 warning、标题「操作失败明细」、摘要 `upload-batch-failure-summary` 同 `成功 X 个，失败 Y 个`，逐项 `upload-batch-failure-item-<taskId>` 显示任务名（开始时快照的 `task.name`，找不到则显示 taskId）与错误文本 `upload-batch-failure-error-<taskId>`（`item.error` trim 后非空则原样显示，`null`/空白用本地化「未返回失败原因」/`No error details were provided`）；关闭按钮 `upload-batch-failure-close`「知道了」。此分支不限于部分成功：全失败同样显示摘要与明细。失败任务/已成功任务的状态由 Core 部分执行/Fake 脚本决定；失败 id 仍选中，已成功 id 已从选择移除；若选择因此为空则退出模式，否则留在选择模式显示剩余选择并可重试。
  - 整体异常（`CoreException` 或其他）：不弹失败明细，只 SnackBar 显示 Core message（`DEMO_UNAVAILABLE` 沿用 `s.demoCoreError`，空白 message 用 `s.genericError`；其他异常 generic），保留列表/选择、busy 已清理，可再次点击重试。取消删除不发请求；整体异常不重置选择。
  - 列表/概览/计数/清理按钮/Scan 横幅：控制器返回前已完成权威 list 对账和选择生效，Tab 上传计数、`队列概览`、清理已完成/失败按钮可用计数随任务列表更新；批量成功退出模式后清理按钮恢复；事件刷新不会使已删除任务回显或回滚暂停/继续状态；外层 SnackBar 用 `AppSnackBar.show`。

### 测试与真实结果
- 新增 `test/upload_batch_repository_test.dart`（**10 passed**）：FFI 三动作只传规范化 `taskIds`（trim/过滤/dedupe/保持顺序、all/uid 为 null）、完整 DTO 映射与总/成功/失败计数/null/空串/带空白 error 保留、部分/全失败/全成功 helpers、三动作空/空白 ids 本地 `invalid_argument` 零 FFI 调用、三动作 `BridgeError` code/message/retryable 透传；Fake pause 成功/不支持状态/缺失 id、resume paused/failed 成功与 running/queued 拒绝（含错误清除/速度恢复）、delete 任意状态移除但不碰 download 且 missing 失败、逐 id 失败脚本保留任务/其它成功、整体 `batchError` 不改任务但记录调用、`batchResultOverride` 原样返回且不改任务、清脚本后恢复、空 ids 不记录/不等待 gate、`batchGate` 挂起（无 Timer）、FakeTransfersRepository 能力与转发及旧单任务兼容。
- 新增 `test/upload_batch_controller_test.dart`（**9 passed**）：选择控制器模式/toggle/全选/清空/prune 自动退出/部分失败保留失败并退出仅空；busy token 所有权、旧 token 无法清 newer action、provider invalidation 后旧 end 安全；单任务 remove/外部重新加载后自动 prune 选中 id；download kind 与不支持能力的旧 `TransfersRepository` 替身抛 unsupported 且零批量调用；空 ids invalid_argument；batchPause gate 挂起时 busy 状态/重复调用 `batch_busy` 零第二请求/完成后状态与选择退出；部分 pause + 部分 delete 脚本失败保留失败项/记录并重试删除/恢复 paused+failed 成功退出；整体错误抛原 CoreException、busy 清、列表/选择保留、重试成功；批量别名；批量成功但随后 list 抛错时仍返回成功且保留乐观状态/清 busy（下一次 fetch 正常）。
- 新增 `test/upload_batch_widget_test.dart`（**12 passed**）：desktop 仅 uploads 有能力时显示入口、downloads 无批量 UI/复选框、normal 保留清理/单卡动作；选择模式工具栏/0 禁用/全选=5 混合禁用 pause/resume/delete 可用；清空仍留模式；点卡片只切换不触发单卡暂停、点 Checkbox 不双重切换；选中 queued/运行可暂停、paused/failed 可继续、混合态禁用、退出恢复清理/单卡动作；非批量旧仓库隐藏入口且单卡暂停仍工作；批量暂停成功 busy 全禁用/spinner/重复点击一次调用/完成后 SnackBar、卡片已暂停、退出选择、恢复清理；部分失败 SnackBar+自动失败明细（任务名/error/摘要/只含失败 id）、失败保留选中、关闭后重试成功；null error fallback + `batchResultOverride` 不后端改状态仍按 succeeded 移除选择；整体错误 SnackBar Core message、无明细、保留选择/任务、重试成功；删除确认正文精确语义、取消零调用、确认后 busy/防重/spinner、成功移除 3 个记录并保留其他、Snackbar；部分删除失败明细保留失败记录并重试删除退出；resume paused+failed 成功；切 downloads 再回 uploads 清空选择；logout invalidates/清空选择与 busy 并离开页面；FakeCoreEventsSource 下批量前在途刷新快照被 gate 挂起、批量删除 up-1 后释放旧快照不会回显已删任务；批量中事件 400ms 刷新被延迟、完成后保持 paused 不回滚；手机 400×860 全选/清空/单选、暂停失败明细、重试暂停成功、删除确认弹窗排版全程 `takeException()` null 无溢出。
- 全量 `flutter test --no-pub`：**656 passed**（上一轮 **625** 全部原样保留 + 新增 **31** = 仓库 10 + 控制器/选择 9 + 页面 12）；`flutter analyze --no-pub`：**No issues found**；`flutter build windows --debug --no-pub`：成功 `√ Built build\windows\x64\runner\Debug\baidupcs_app.exe`；`flutter test integration_test/ffi_data_smoke_test.dart -d windows --no-pub`：**All tests passed**。
- 真实 FFI 冒烟扩展（只读/本地检查，不登录、不发批量写调用）：断言 `FfiTransfersRepository` `is BatchUploadsRepository`，并调用 `batchPauseUploads([])`、`batchResumeUploads([' ', ''])`、`batchDeleteUploads([])` 均得到本地 `CoreException(code:'invalid_argument', retryable:false, message非空)`；原有未登录 files/search/files 分页 not_authenticated、settings 只读 load 等真实检查继续通过。**没有用非空 ids 调用真实 Core 批量写操作**。

### 边界/未做
- 真实登录账号下的 Core 批量成功/部分失败/删除落盘路径未在真实 FFI 上执行（需真实登录、网络/账号任务与写操作，按任务要求只做本地空 ids 守卫与能力断言）。当前批量语义来自对 `backend/src/core/upload.rs`、`uploader/manager.rs`、生成 DTO 代码的实读，以及 FFI 注入 mock/ FakeBackend/控制器/Widget 覆盖；真实 Core 对 backup/owner/encrypting 等的拒绝通过逐项 error 呈现（UI 模型无 raw 状态/is_backup 字段，无法预先排除，混合选择禁用规则只针对映射后的允许范围）。
- 真实 Core 结果顺序为 raw 允许项结果在前、被 `validate_task_ids_for_uid` 拒绝的项追加在后；FakeBackend 为输入顺序。UI 和测试按 `taskId` 关联，不依赖顺序；若需要严格还原 Core 顺序需真实 FFI 验证。`total/successCount/failedCount` 以 Core DTO 为准（可被 `batchResultOverride` 自定义，与 items 长度不一致时 UI 摘要显示 DTO 计数、失败明细按 `failedItems`）。
- 混合选择时 pause/resume 禁用而不发送；删除对任意选中上传任务启用；`all=true`/`uid` 路由、跨账号/备份任务、下载任务的批量操作没有扩展到 UI。旧 `FakeBackend.resumeTask` 单任务仍接受 queued，批量 Fake 与 UI 按 Core 的 paused/failed 规则处理 queued 会拒绝。Encrypting 映射为 running 时 UI 允许点暂停，Core 实际拒绝并以失败明细展示。
- 批量删除只删记录并取消进行中上传，不删本地文件/网盘已上传内容；确认文案已按源码表述；未在真实文件系统/网盘上验证删除前后本地/云端文件保留（Fake 不建模实际文件/云端内容删除，只建模任务集合）。
- busy 与选择通过 provider/代际/token 协调，账号切换/登出在控制器/Widget 测试中以真实 `AuthController.logout()` + invalidate 验证；登录切换另一账号复用同一 `_refreshDataCaches` 与 selection watch repository 逻辑，未额外写真实双账号切换 UI 测试。离开上传 Tab 自动销毁选择已在切 downloads 再返回测试；扫描横幅/清理已完成/失败旧测试与页面回归通过，选择模式下清理按钮隐藏、扫描横幅仍显示（未额外构造真实扫描任务做选择态组合测试）。
- 失败明细自动弹窗覆盖部分与全部失败、null/空白 error fallback；不提供逐项重试按钮/自动重试，重试沿用工具栏再次操作；SnackBar/明细文本支持中英本地化但新增测试以中文为主。未启动模拟器/Android 构建、未 commit、未改 backend/rust/docs/plan/pubspec，自产 app 日志清理。

## 自动备份 / 分享同步接入共享 Core 事件静默刷新（最新）

### 改动文件与边界
- 新增 `lib/data/core_event_refresh.dart`：通用 `CoreEventRefreshBatcher`（固定窗口合并/立即刷新/在途单飞补刷/重置/释放/手动刷新去重）。
- 修改 `lib/features/backup/backup_controller.dart`：`BackupManagerStatusController` / `BackupEncryptionStatusController` / `BackupConfigsController` / `BackupTasksController` 新增 `silentRefresh()` 与序号/操作深度/排队/保留页逻辑；原手动 `refresh()` 与用户变更入口保留原错误语义并协调事件刷新。
- 修改 `lib/features/backup/backup_page.dart`：可见上传/备份页接入共享 feed、目标筛选、静默回调、离屏释放、账号同步清理、陈旧展开清理、手动刷新吸收排队事件。
- 修改 `lib/features/share_sync/share_sync_controller.dart`：`ShareSyncSubscriptionsController` / `ShareSyncRunsController` / `ShareSyncRunDetailController` / `ShareSyncSubtasksController` 新增 `silentRefresh()`；run history / run detail 保留已加载页与总数；详情/运行/子任务 build 对仓库改为 `ref.read`（见账号切换说明）。
- 修改 `lib/features/share_sync/share_sync_page.dart`：共享 feed 订阅、目标订阅/run 过滤、仅在可见展开/打开的已加载 provider 上刷新、删除清理、用户操作期间事件延迟与冲刷、静默刷新失败保留旧态、离屏释放、账号同步清理；`_refreshAll` 现在也刷新已打开 run 详情并在成功时吸收排队事件；`_refreshExpandedQuietly`（trigger/resume/cancel 后）也会刷新该订阅已打开的 run 详情。
- 修改 `lib/features/auth/auth_controller.dart`：账号缓存刷新仍 invalidate `shareSyncRepositoryProvider` 与 `shareSyncSubscriptionsProvider`，但**不再 invalidate 按 id 的 runs/detail/subtasks 三个 family**；旧账号的这些 provider 由页面同步清空展开后自动 dispose，避免切换瞬间旧 id 用新账号仓库重拉。
- 新增测试：`test/core_event_refresh_test.dart`（4）、`test/backup_live_refresh_test.dart`（12）、`test/share_sync_live_refresh_test.dart`（14）；未改旧 656 个测试；未改 `app/rust/**`、`backend/**`、`plan.md`、`docs/**`、`pubspec.yaml`；无新依赖、无 commit。

### 事件形状确认（实际源码，不靠猜）
- `app/rust/src/api/core_api.rs::subscribe_core_events`：`category = TaskEvent::category()`、`event_type = TaskEvent::event_type()`、`task_id = event.task_id_string()`、`payload_json = serde_json::to_string(&TaskEvent)`；`TaskEvent` 为 `#[serde(tag="category", content="event")]`，因此实际 `payload_json` 形状是 `{"category":"backup","event":{...}}` / `{"category":"share_sync","event":{...}}`。心跳 `core/heartbeat` 由 `FfiCoreEventsSource` 过滤；`lagged` 是 DTO `seq=0, core/lagged, payload {"skipped":n}`；重连后的 `core/resync` 由 `CoreEventsFeed` 合成广播；两者都通过共享 `coreEventsFeedProvider.events` 到达页面。
- **自动备份**走 `backend/src/server/events/types.rs::TaskEvent::Backup(BackupEvent)`（不是 autobackup 的 WebSocket `WsBackupEvent`）。DTO `category="backup"`；`task_id` 对所有 BackupEvent 变体都是**备份任务 id**（`BackupEvent::task_id`），并非配置 id；`event_type` 为 `created / scan_progress / scan_completed / file_progress / file_status_changed / progress / status_changed / completed / failed / paused / resumed / cancelled / file_encrypting / file_encrypted / file_decrypting / file_decrypted / file_encrypt_progress / file_decrypt_progress`；`event` 内嵌 `event_type` 标签。仅 `created` 带有 `config_id`（及 `config_name/direction/trigger_type`）；其它事件带 `task_id`（及 file_task_id/bytes/counts/status 等），没有 `config_id`。页面解析 `event.config_id` 存在时精确指向该配置；否则用 `event.taskId` 匹配当前已展开、已加载任务列表的 `task.id` 找到所属配置；未知/新任务 id、`core/lagged/resync`、畸形或未知分类事件回退刷新**所有已展开且已加载**的任务 provider；未展开配置绝不创建/请求 `backupTasksProvider`。
- **分享同步**走 `backend/src/share_sync/events.rs::ShareSyncEvent`，DTO `category="share_sync"`；`task_id` 为 `ShareSyncEvent::subscription_id()`，所有变体都带订阅 id；`event_type` 为 `subscription_created / subscription_updated / subscription_deleted / status_changed / run_started / scan_progress / diff_detected / item_scheduled / item_status_changed / item_progress / run_completed / run_failed / run_cancelled`；`payload_json` 内层事件由 `type` 标签序列化（不是 `event_type`），包含 `subscription_id`、`owner_uid`；run 级事件（RunStarted/ScanProgress/DiffDetected/ItemScheduled/ItemStatusChanged/ItemProgress/RunCompleted/RunFailed/RunCancelled）还带 `run_id`；订阅级事件（Created/Updated/Deleted/StatusChanged）没有 `run_id`。页面以 `CoreEvent.taskId` 作为订阅 id（空时回退解析 payload `subscription_id`），并从 payload 提取 `run_id` 做详情过滤；解析失败/未知/lagged/resync 回退全部已加载数据。`owner_uid` 未用于前端过滤（事件流/GET 由 Core 账号隔离约束；账号切换由下述清理处理）。

### 通用合并器 `CoreEventRefreshBatcher`
- 默认固定窗口 `kCoreEventLiveRefreshWindow = 450ms`（`Timer` 可由 Flutter 测试假时钟驱动；可传构造参数注入不同窗口）。只接受 `categories` 内的事件（backup 页 `{'backup'}`，share-sync 页 `{'share_sync'}`）；忽略心跳和其它分类。
- 首个相关事件打开一个**固定**窗口（后续事件只合并、不延长窗口）；窗口内全部事件一次性交给 `onRefresh`。`core/lagged` / `core/resync` 绕过窗口立即刷新（保留合并的 pending 事件同批传入），并取消 pending 普通窗口，避免随后重复刷新。
- **单飞 + 最后事件不丢**：刷新在途时到达的相关事件进入队列，不并发第二个请求；当前回调结束后若队列非空，立即用整批事件启动**一次** follow-up；follow-up 期间再到的事件进入下一轮，最多每次在途补一次。`onRefresh` 抛出的异常被吞掉，不暴露成页面错误。
- `reset()`：账户切换/重置时取消窗口 timer、清空窗口与在途排队、递增 generation，使旧在途回调结束后不能触发 follow-up；之后仍可处理新事件。`dispose()`：页面隐藏/销毁时取消 timer/队列并永久忽略后续事件。`acknowledgeManualRefresh()`：成功完成手动全量刷新后清除窗口内待刷新事件与在途排队（不取消当前网络回调；控制器序号会让其旧结果失效），新到事件照常开始新周期。

### 自动备份静默刷新
- **刷新范围**：每个 backup 事件批次（合并后的多个事件）静默刷新已加载的 `backupManagerStatusProvider`、`backupEncryptionStatusProvider`、`backupConfigsProvider`（仅当对应 `AsyncValue.value != null`；初始 loading/无数据错误不触发）；任务只刷新上述目标筛选命中的、已展开且 `value != null` 的 `backupTasksProvider(configId)`。未展开配置不请求，管理概览/配置变化仍会反映在已加载的 configs/manager/encryption 数据中。
- **任务分页保留**：捕获当前 `BackupTaskListState` 的 `page`（已加载页数 N，至少 1）与 `pageSize`；顺序重拉 `listTasks(configId, page: 1..N, pageSize: 同 pageSize)`，逐页按 `task.id` 去重合并（保序），`total` 取各页最大且不小于合并后长度，最终 `page = N`、`pageSize` 不变、`loadingMore=false`、`loadMoreError=null`。只要任一页失败就放弃整份新快照，保留原任务/页数/总数/旧错误；成功是单个 `AsyncData` 替换，不进入 loading/skeleton/AsyncError，展开态/输入/滚动/对话框不被清空。新增任务出现在首页并计入总数；已加载 2 页时重拉 1、2 页后继续加载更多从第 N+1 页取，去重不重复不跳页。若数据减少导致前页不足一页，合并总数以实际/返回最大值为准，`hasMore = tasks.length < total`。最新任务+新 pageSize 以返回页为准（默认 10）。
- **状态/配置/控制器协调**：
  - `BackupTasksController` 用 `_seq` + `_mutationDepth`（手动 refresh/loadMore/`_mutate` 计入）+ `_silentInFlight/_silentQueued`。静默刷新在用户操作或加载更多在途时只排一次队列（不启动并发）；loadMore/手动刷新/用户操作递增 `_seq` 使旧静默结果丢弃；旧静默在途完成后也不能覆盖新操作结果。`_mutate`（pause/resume/cancel/deleteTask）在操作返回后重新获取权威第 1 页（保留旧行为：操作后重置为第 1 页），操作期间事件去重/排队但不回滚；旧快照（操作前已捕获）因序号失效。loadMore 在途遇事件时先追加旧页，结束 `_mutationDepth--` 后自动冲刷排队的静默刷新，重拉已加载页（含新追加页）并更新；事件窗口由 batcher 负责，旧 loadMore 结果的页/loading 状态不会覆盖新快照。手动 `refresh()` 保留原错误传播与旧快照保留行为，同样递增序号并清事件队列；loadMore 失败保留旧任务并在 `loadMoreError` 显示原样错误（旧行为不变）。任务 controller 每次成功事件静默刷新保持保留页策略；随后仍可手动刷新/loadMore/操作。
  - `BackupManagerStatusController` / `BackupEncryptionStatusController`：新增 `_seq`，手动 `refresh()` 与新 `silentRefresh()` 都按序号防旧覆盖；silent 失败吞掉保留旧 `AsyncData`；手动错误仍传播（旧行为）。`BackupConfigsController` 同样加 `_listSeq/_mutationDepth/_silentInFlight/_silentQueued`；事件 silent 在配置操作或手动刷新期间排队，失败保留旧列表；`setEnabled/deleteConfig/trigger/createConfig` 保留原乐观更新/成功后 `_silentReload`（序号防旧）和错误传播；乐观配置结果不会被更早事件快照覆盖。`trigger` 不刷新 configs（原语义），任务由事件/显式触发后刷新。
  - 页面 `_refreshAll`（按钮/下拉）成功（无错误）后调用 `acknowledgeManualRefresh()` 并保留既有错误 SnackBar/旧数据行为；失败时不清排队事件（下次事件仍可恢复）。`BackupPage` 监听 configs 列表更新，自动移除已删除/不存在的展开配置与 busy；任务 provider 由 widget 自动 dispose。
- **生命周期/账号**：页面 `build` 读取 `TickerMode.valuesOf(context).enabled`，仅在当前可见 shell 分支 watch `coreEventsFeedProvider` 并监听 `feed.events`；切到其它 shell 分支（`StatefulShellRoute.indexedStack` 保留 mounted 页面）时 `_detachLiveFeed()` 取消广播订阅、销毁 batcher/timer、递增 epoch；返回时重新 attach 到同一个共享 feed（若共享 provider 因无人监听而自动 dispose，按既有 provider 生命周期重建共享 feed，页面自身不创建额外 FFI 订阅）。`dispose()` 同样 detach。页面 `build` 同步 `ref.watch(authUserProvider)`，uid 变化即清空 `_expandedConfigs/_busy/_taskBusy/_refreshing/_openingCreate`、递增 live epoch 并 reset batcher（不等待 `ref.listen` 回调/帧），因此账号切换帧不会用旧账号 provider 配新仓库；手动退出登录/切换后无迟到 timer/回调。真实 FFI 未在本轮新增写操作/事件冒烟。

### 分享同步静默刷新
- **刷新范围**：每个 share_sync 事件批次始终静默刷新已加载的 `shareSyncSubscriptionsProvider`（仅 `value != null`）。根据解析的订阅 id 决定目标已展开订阅（`lagged/resync`、未知/畸形/缺订阅 id 时回退所有当前已展开且已加载的订阅；未展开/未加载的订阅不主动创建 provider）。对每个目标且已展开的订阅：
  - 已加载 `shareSyncRunsProvider(subId)`：重拉已加载页（1..N，同 pageSize）。`ShareSyncRunsState` 无 Core total：按 run id 去重合并；逐页拉取直到短页/空页（`length < pageSize`，视为最后一页，`effectivePages=该页`），否则保存 N 页且 `hasMore = 最后一页 length >= pageSize`。失败保留原 runs/page/hasMore/loadMoreError；成功清除 loadingMore/loadMoreError。`loadMore` 旧行为不变（追加 dedup/loadMoreError）。
  - 已加载 `shareSyncSubtasksProvider(subId)`：静默重拉整表替换（空数组→活动子任务变空；`activeRunCount/subtaskCount` 概览随 build 重算）；无分页；失败保留旧表。
  - **已打开且已加载**的 `shareSyncRunDetailProvider(runId)`：仅限当前展开且已加载 runs 列表/目标 run_id 中 `_expandedRuns` 包含的 run；未打开/折叠/其它订阅的 detail 不预取、不刷新。订阅级无 `run_id` 事件对目标订阅刷新其所有已打开详情；run 级事件只刷新 payload `run_id` 对应且已打开的详情；`refreshAll` 刷新全部已打开详情。重拉 `getRun(runId, page:1, pageSize=当前 pageSize)` 得最新 run/第 1 页/总数/facets；再对 `page 2..loadedPages` 调 `listRunItems`（同 pageSize），直到已合并条数达到 total 或到达已加载页；按 item id 去重合并、total 取 `max(getRun.itemTotalCount, 各页 total, 合并长度)`、facets 取最新非空页、最终 `page=effectivePages`、loadingMore=false、loadMoreError 清空；任一请求失败保留整份旧详情（含旧 run/items/page/facets）。新 run/新 item 出现在前面并计入总数/已加载计数；已加载多页详情继续加载更多从下一页取，不重复不跳页。
- **更新/删除清理**：成功刷新 subscriptions 列表后页面 `ref.listen` 触发 `_pruneLiveExpansions()`：清除不再存在的订阅展开、`_expandedRuns` 中不再属于当前已加载 runs 的 run、以及对应 `_busy`；build 同时按当前订阅列表/已加载 runs 再过滤 `visibleExpandedRunIds` 后才传/ watch 详情，确保删除订阅或移除 run 后不会保留/重建旧详情或旧 runs/subtasks provider（autoDispose）。`SubscriptionDeleted` 后旧详情/运行/子任务即使旧请求失败也不显示；后续针对已删除订阅的事件只刷新订阅列表，不会重建旧 runs/detail 请求。`SubscriptionCreated`（未展开）只刷新列表并显示新卡片，不拉 runs/subtasks/详情；`SubscriptionUpdated`（无 run_id）为已展开目标刷新 runs/subtasks/已打开详情。折叠 run 详情后 provider 随 `visibleExpandedRunIds` 移除而 dispose，后续事件不会刷新它；打开另一 run 时非匹配 run_id 事件不会刷新该 run 详情。
- **用户操作协调**：
  - 控制器层：`ShareSyncSubscriptionsController` 保留原乐观变更/错误传播/操作后 `_silentReload`，新增 `_listSeq/_mutationDepth/_silentInFlight/_silentQueued`，事件静默在操作/手动刷新期间排队不覆盖乐观态，旧 `_silentReload` 与旧 silent 按序号丢弃。`ShareSyncRunsController`、`ShareSyncRunDetailController` 加 `_seq/_mutationDepth/_silentInFlight/_silentQueued`：手动 `refresh()` 与 `loadMore()` 递增序号/深度，静默在途时 loadMore 完成后再补刷（保留已加载页）；旧静默结果不能覆盖新操作、旧 loadMore 快照不能覆盖静默新快照（序号守卫）；两者原有错误传播/loadMoreError 行为不变。`ShareSyncSubtasksController` 加 `_seq`，手动 refresh 与 silent 按序号防旧覆盖，silent 失败保留旧值。
  - 页面层：`_locked`（手动刷新/打开新建对话框/任何订阅操作 busy）期间的 live 批次事件存入 `_liveDeferredEvents` 并延迟；各操作 `finally` 清除 busy 后调用 `_flushDeferredLiveRefresh()`（没有事件时不发请求）。`_performLiveRefresh` 把延迟事件与新事件合并成一批，避免操作中旧事件快照回滚触发/启停/恢复/取消/删除/新建/输入对话框。`_refreshExpandedQuietly` 在 trigger/resume/cancel 后刷新 runs、subtasks，并刷新该订阅已打开的 run 详情，确保取消扫描等操作后的权威状态覆盖任何操作前已发出的旧详情静默响应；旧详情静默结果由 detail 的 `_seq` 丢弃，取消后运行/子任务/详情不会回到运行中。`_refreshAll` 也刷新已打开详情；成功（无错误）后 `acknowledgeManualRefresh()` 并清空页面延迟事件，避免已手动刷新后又因排队事件多做一次静默请求；失败保留既有 SnackBar 提示/旧行为，延迟事件仍可冲刷。取消/删除/订阅操作自身失败仍按旧逻辑 SnackBar+保留旧态。
  - **账号切换与 family 设计**：`AuthController._refreshDataCaches` 仍 invalidate `shareSyncRepositoryProvider` 与 `shareSyncSubscriptionsProvider`（旧仓库 dispose、新订阅列表重建），不再 invalidate `shareSyncRunsProvider` / `shareSyncRunDetailProvider` / `shareSyncSubtasksProvider`，且这三个 controller 的 `build` 对仓库使用 `ref.read` 而不是 `ref.watch`。原因是切换瞬间旧页面 widget 仍短暂监听旧 id 的 autoDispose family；若 `ref.watch` 仓库或 Auth 再 invalidate family，Riverpod 会在页面清空展开前用**新账号仓库**重新执行旧 run/订阅 id 的 `getRun/listRuns/listSubtasks`（实测会产生跨账号 `getRun(oldRun)` 请求）。现在 `ShareSyncPage.build` 同步 `ref.watch(authUserProvider)` 检测 uid 变化并立刻清空 `_expandedSubscriptions/_expandedRuns/_busy/_refreshing/_openingCreate/延迟事件`、递增 live epoch/reset batcher，然后构建时不再 watch 旧 family → 旧实例 autoDispose；新展开/data 再以新仓库创建。`ShareSyncSubtasksController`/Runs/Detail 的手动重试 `ref.invalidate` 仍可用（重建时用当前仓库）。已在真实 `AuthController.switchAccount/logout` 的 widget 测试中断言新仓库未收到旧 run/subscription 的请求、旧仓库不再收到新账号调用/迟到调用。
- **生命周期/隐式离开**：与 backup 相同用 `TickerMode.valuesOf(context).enabled` 判定可见 shell 分支；`ShareSyncPage` 隐藏时 `_detachLiveFeed()` 取消共享 `feed.events` 广播订阅、销毁 batcher/timer、递增 epoch、清空延迟事件；返回重挂同一共享 feed。`dispose()` 同样释放。账号切换 uid 变化同步重置（见上）。测试覆盖待刷新窗口、在途 gated `getRun` 离屏后释放、重新进入重新挂载、登出后无迟到调用。

### 新测试与验证结果
- `test/core_event_refresh_test.dart`（**4 passed**）：忽略心跳/其它分类；固定 450ms 窗口合并且后续事件不延窗；lagged/resync 立即合并 pending 并取消普通 timer；在途刷新时事件仅单飞排队、完成后续只补一次且 follow-up 期间事件再排下一轮；失败吞掉仍可继续；reset 丢弃窗口/排队且旧回调不能 follow-up；`acknowledgeManualRefresh` 清除待刷新窗口；dispose 忽略后续事件且无挂起 timer。
- `test/backup_live_refresh_test.dart`（**12 passed**）：多次 backup progress/file_progress 合并一次静默刷新（configs/manager/encryption + 仅已展开 cfg-a tasks，未展开 cfg-b 零任务请求；其它分类/心跳忽略）；UI 状态/阶段/计数/字节/百分比/配置名/启用开关/manager active/watcher/加密无 key 提示静默更新且无 skeleton/错误/展开丢失；`Created` payload `config_id` 只刷新该已展开配置并显示新任务，未展开 `config_id` 不拉任务；lagged/resync 立即刷新所有已展开已加载配置、取消 pending、不碰 collapsed；第一次静默 getRun/list 类 gated 在途时到达 4 个事件不并发，释放后恰好一次补刷读取最新 v3 数据；四个读取错误时旧 config/task/manager/encryption 全保留、无 error/loading/SnackBar/AsyncError，清错后下一事件恢复；23 条任务加载 2 页后事件静默重拉 [1,2]/pageSize10、新任务置顶、共 24 条、已加载 20、继续 loadMore page3 得 24 无重复；page2 loadMore gated 在途事件排队不并发，释放后旧追加+静默重拉 [1,2] 最新数据 20 条无重复；用户暂停期间旧 transferring gated 快照释放后丢弃，状态/按钮保持已暂停且无 follow-up 回滚；事件先开窗、随后手动刷新成功，ack 后过窗无多余静默调用；切换 shell 分支/dispose 取消 pending 与在途 follow-up、返回不迟到网络调用；真实 `AuthController` 切换账号同步清展开/旧账号迟到无调用/新账号事件刷新新数据、登出后无调用；手机 400×900 静默更新无溢出/无 skeleton/详情保持。
- `test/share_sync_live_refresh_test.dart`（**14 passed**）：5 个 scan/item progress 合并一次刷新（subscriptions + 仅目标展开 sub-a runs/subtasks；未展开 sub-b 零请求；未打开详情零 getRun/listRunItems；其它分类/心跳忽略）；卡片名/overview enabled/running/subtasks/run 状态/加载条数/子任务百分比字节速度更新且无 skeleton/错误/展开丢失；`subscription_created` 仅列新卡不拉新订阅 runs/detail；`subscription_updated` 刷目标已展开 runs/subtasks/打开 detail；`subscription_deleted` 列表更新且页面清掉订阅卡/runs/subtasks/detail，后续针对删除订阅的事件只刷列表零幽灵请求；lagged/resync 立即刷新所有已加载展开订阅与已打开详情、不碰未展开/未打开详情、取消 pending；gated `getRun` 在途事件排队不并发，释后每个 provider 恰好一次补刷最新 failed run/清空 subtasks/失败 item error 与新增 item、无 skeleton；四类读取错误保留旧订阅/run/subtask/item 且无错误/加载/AsyncError，清错后恢复；23 条 runs 载入 2 页、23 条 items 载入 2 页详情后事件静默重拉 runs[1,2]、getRun page1 + listRunItems page2，新 run/item 置顶、已加载各 20、总数 24、再 loadMore page3 全量 24 无重复；runs loadMore gated 遇事件排队，释放后页序 [2,1,2] 最新 20 条无重复且 loading 清；detail items loadMore gated 遇事件不并发 getRun，释放后 getRun 一次、items 页序 [2,2]、最新 20/24 无重复；cancelScan gated 期间旧详情静默 gated 在途，取消权威刷新覆盖并丢弃旧运行快照，取消后 run/subtasks/detail 保持 cancelled/空且过窗不rollback；详情懒加载（开订阅不 getRun）/折叠不刷新/另一 run 事件不刷当前详情/匹配 r2 事件刷新且刷新错误显示；手动刷新同时刷订阅/runs/subtasks/已打开 detail 各一次并 ack 吸收原事件窗口，过窗无多余请求；切 shell 分支/离屏取消 pending 与 gated 在途 follow-up、返回重新挂载后再刷；真实 AuthController 切换账号无旧 run 请求新仓库/旧仓库无新账号迟到调用，新账号事件刷新新数据，登出后无调用；手机 400×900 静默更新 run/subtask/detail item 无溢出/无 skeleton/详情保持。
- 全量 `flutter test --no-pub`：**686 passed**（上轮 **656** 个旧测试全部原样通过 + 新增 **30** = batcher 4 + backup 12 + share_sync 14）；`flutter analyze --no-pub`：**No issues found**；`flutter build windows --debug --no-pub`：成功 `√ Built build\windows\x64\runner\Debug\baidupcs_app.exe`；`flutter test integration_test/ffi_data_smoke_test.dart -d windows --no-pub`：**All tests passed**（未改 FFI smoke，本轮无后端/FFI/真实事件写操作；上一轮上传批量空 ids 本地守卫与旧 files/search/settings 检查继续通过）。

### 边界/未做
- **未跑真实 Core 事件端到端**：未启动真实账号/网络/FFI 订阅来验证实际 backup/share_sync 进度事件到达 UI；事件形状来自 Rust 源码实读，自动刷新/竞态用 `FakeCoreEventsSource` + 假时钟 + gated fake repositories 验证。`ffi_events_smoke_test` 未改未跑（按任务无需新增真实写操作）；真实账号下的低频/高频实际到达时序、Core 事件总线 owner 过滤与真实 account switch 事件流未实测。
- 事件 payload 解析是防御式 map 解码：backup 仅 Created 提供 `config_id`，其它事件通过 `taskId` 匹配已加载任务；若某个新任务事件未先有 Created/config_id 且任务尚未出现在已加载页，会回退刷全部已展开任务列表（仍不发未展开配置）。备份任务 `taskId` 不是 config id；不依赖 payload 顺序。分享同步依赖 `taskId`=subscription_id 与 payload `run_id`；无 `run_id` 的订阅级事件对目标订阅刷新所有已打开详情（可能比严格必要多一次，但仅已加载展开/打开 provider）；畸形/未知事件回退刷新所有已加载 share-sync 数据。
- 真实 Core 中 `owner_uid`/账号隔离在服务端；前端未按 `owner_uid` 二次过滤事件。账号切换同步清空/重置/取消旧定时器与 provider，旧 pending 事件被 batcher reset 丢弃；若切换后共享总线仍单独送来旧账号事件，前端没有 owner 信息可丢弃，会按当前已加载数据做静默刷新（不会写入旧账号数据；服务端事件流/会话应按账号隔离）。README 此处记录该边界。
- 备份任务静默刷新是顺序重拉 1..N 页（请求数随已加载页数增长，仍只针对已展开配置命中的目标；未展开绝不发），不是服务端增量；总页数/总数以各页返回最大值为准；若刷新过程中数据大幅变化可能使个别页边界任务位移，下一次事件会重新对齐已加载页，loadMore 仍按 `page+1` 继续并由 id 去重。用户手动 refresh/暂停/删除等操作仍按现有行为重置到第 1 页（不保留旧已加载页）；静默才保留。备份静默失败完全无 UI 指示/SnackBar（保留旧数据、无 AsyncError），可选轻量提示未实现；手动错误展示保持不变。
- 分享同步 runs 的 Core API 不返回总数，`page/hasMore` 依据短页启发式；若刷新时已加载 N 页都返回满页则保留 N 页并 `hasMore=true`，下一页继续；若某页变短则截断到该页并 false。run detail 的总数来自 getRun/listRunItems，静默只在已加载页范围内重拉；多页中 facets 取最新非空页；手工刷新 runs/detail 重置到 page1（原有行为；本轮手动刷新额外包含当前已打开 detail）。折叠/移除运行记录后展开集合清理，自动 dispose，不保留旧详情。
- 页面隐藏判定基于 `TickerMode.valuesOf(context).enabled`；在 GoRouter `StatefulShellRoute.indexedStack` 下切走分支会隐藏并释放 live 订阅/timer，返回重新挂到共享 feed。若共享 `coreEventsFeedProvider` 因离开时无其它 watcher 而 autoDispose，返回时会按 provider 既有生命周期重新建立共享连接（不是页面自行多开订阅）；转场/嵌套新路由若仍保持 TickerMode enabled 则不会停（当前 app 用法为 shell 分支与弹层对话框）。创建对话框/输入框/展开/滚动由更新数据不替换页面骨架而保留；share-sync `_locked` 期间事件延迟并在操作 finally 冲刷，backup 依赖各 controller 操作深度+序号协调（对话框不阻止后台静默更新）。
- 未改后端/rust/plan/docs/pubspec、未 commit、未启动模拟器/Android 构建、未 `flutter clean`；自产 app 日志清理。

## 转存增强：分享目录浏览、网盘目标目录选择与自动下载（最新）

### 改动文件与写入范围
- 修改 `lib/data/models.dart`：`FileEntry` 新增可选 `fsId`（默认 `0`，旧构造调用兼容）；来自 Core 的列表/搜索/目录选择器可携带真实数值 `fs_id`。
- 修改 `lib/data/ffi/ffi_mappers.dart`：`mapFileItemToEntry` 用 `bigIntToSafeInt(item.fsId)` 映射 `FileEntry.fsId`（列表/分页/搜索的 FFI 路径统一走它）。
- 修改 `lib/data/fake_backend.dart`：`_entryFor` 为目录返回与 `DirectoryListing.fsId` 一致的稳定 `1000 + 节点下标`，普通文件返回 `100000 + 下标`（非零）；旧文件列表结构和演示种子数量未改。
- 修改 `lib/data/fake_transfer_repository.dart`：新增 `previewDirResultsByDir` / `previewDirErrorsByDir` / `previewDirRequests`（完整记录 `shortKey/shareid/uk/bdstoken/dir/page/num/kind/token`；保留旧 `previewDirHistory` 兼容字段）；根预览重置已知文件表，根/子目录预览累积 `fsId -> 条目`，`createTransfer` 按 `selectedFsIds` 顺序从已知条目生成 `files/totalCount/fileName`（支持跨目录转存记录），继续记录 `autoDownload/localDownloadPath`。
- 新增 `lib/features/files/transfer_target_picker.dart`：`showTransferTargetPicker` / `TransferTargetPickerDialog` / `TransferTargetSelection{path,fsId}`。
- 修改 `lib/features/files/transfer_dialog.dart`：内嵌分享目录导航、跨目录选择、目标目录状态与「更改目标…」入口、自动下载开关/本地目录输入/绝对路径校验、请求序号和共享写入竞态保护；`showTransferDialog` 仍保持原调用兼容，可注入 `FilesRepository?`。
- 修改 `lib/core/l10n/app_strings.dart`：新增中英双语的目录导航、目标选择器、包含提示、全局计数、自动下载/路径校验/提示与任务卡标签。
- 修改 `lib/features/transfers/transfer_jobs_view.dart`：转存任务卡显示自动下载徽标与路径/默认目录信息。
- 修改测试：`test/files_transfer_test.dart` 仅将默认关闭时的 `call.autoDownload` 旧断言由 `isNull` 改为 `isFalse`（UI 现在显式发送 `false`）；`test/ffi_files_repository_test.dart` 增加 `folder.fsId == 200` / `pdf.fsId == 1001` 断言。新增 4 个测试文件（见下）。未改 `app/rust/**`、`backend/**`、`plan.md`、`docs/**`、`pubspec.yaml`；无 commit、无模拟器/Android 构建、未 `flutter clean`。

### 分享目录浏览（转存对话框内联）
- 根预览仍调用 `previewShareFiles(shareUrl,password,num:100)`；结果全部自动勾选并建立根目录节点。点击**文件夹行**进入子目录（点击文件夹 Checkbox 只切换选择，不导航）；文件行点击切换选择。当前目录替换显示该目录的条目名称/路径/大小/文件夹图标，目录顶部显示可横向滚动的面包屑、刷新、返回上级、返回根目录按钮。
- `previewShareDir` 参数语义已按旧版 `frontend/src/components/ShareFileSelector.vue` 与 Core/百度接口对照确认：
  - 企业版 `kind == 'apaas'`：`dir` 原样使用条目的服务端 `path`（不带/不补 `/sharelink` 前缀，Core `apaas::normalize_dir` 也不认前缀）。
  - 个人版（默认）：条目 `path` 已以 `/sharelink` 开头时原样传；否则传 `/sharelink{uk}-{shareid}/{文件夹名}`（个人版根目录物理路径需要拼接虚拟分享前缀）。个人版 Core `list_share_files_in_dir_personal` 将 `dir` URL 编码后直接作为 `/share/list?dir=...`，子目录响应中的 `path` 通常已是 `/sharelink...` 格式，直接原样复用；不会重复拼接。
  - 请求携带当前 `ShareInfo` 的 `shortKey/shareid/uk/bdstoken/kind/token`，`page:1, num:100`。`ShareInfo` 不落盘、不记录日志；重新解析/改链接/改提取码会清空缓存与选择。
- 成功响应替换当前目录条目；若响应带 `shareInfo` 则更新缓存（例如新 token），缺省（Core 真实 `previewShareDir` 返回 `share_info: None`）保留旧 `ShareInfo`/token。目录内返回无条目时显示「此文件夹为空」（根空仍显示原分享空文案）。请求期间显示行内 spinner：保留旧列表/旧选择，禁用勾选、全选、创建、目标编辑；允许点击其它目录/面包屑/返回/刷新以取消或覆盖在途请求（`_requestSeq` 校验丢弃旧响应），也允许修改链接或重新解析（清空预览/目录/选择并使旧目录响应失效）。失败保留旧目录列表和已选集合，内联显示 Core 原始 message 与「重试」，可再次点击该目录或其他导航；重试复用同一 `_DirRequest`。
- 导航缓存仅保存当前路径栈（根 + 已进入节点）各层条目及精确 `requestDir`：返回上级/点击祖先面包屑/返回根不出网、不丢选择；刷新请求当前目录（根刷新重新调用 `previewShareFiles`，子目录用当前节点 `requestDir` 与最新 `ShareInfo`），刷新成功保留选择，不自动重选新条目。从根重新进入已被截断的旧目录会重新请求（没有全盘节点缓存）。
- 选择状态：`Map<int, SharePreviewItem>` 按 `fsId` 去重并跨目录保留，创建时 `selectedFsIds = keys.toList()`（首次出现顺序，无重复）。自动根预览全选根条目。若某文件夹被选中，会移除其已选后代；进入该文件夹时其子项显示为已勾选且禁用（「已包含在已选文件夹中」），避免父/子重复；取消父目录只移除父目录自身，不清除其它已选条目，也不会自动恢复先前被规范化清除的后代，子项恢复为可选。全选/取消全选只作用于当前可见目录的可选条目；全局计数显示 `_selectedItems.length`（根目录全部选择仍在当前列表时沿用旧 `已选 N/M 项` 以保持旧测试，跨目录/有当前目录外选择时显示 `已选 N 项`）。全局为空时创建按钮禁用且 `_create` 二次守卫。切换链接/提取码、重新解析或预览失败均清空选择、祖先登记、目录栈、面包屑与 `ShareInfo`。
- 请求序号：单 `_requestSeq` 统一管理根预览与目录请求；预览/创建期间禁用相关操作并忽略重复调用；目录加载期间快速连点新目录或返回/刷新会递增序号，旧目录成功或失败回调因序号不匹配直接丢弃，不写 loading/error/files。重新解析会先递增序号并清空旧导航，旧目录响应无法回填。创建失败不改预览、选择、目标与自动下载设置。

### 网盘目标目录选择器
- 对话框初始目标仍由 `FilesPage` 计算并传入（`savePath`/`saveFsId`，当前所在目录；根 `/` 与 `fsId=0`），显示「目标目录：…」与 `更改目标…`（`OutlinedButton`，key `transfer-target-change`）。默认标题保持「保存到当前网盘目录」；确认过新目标后标题变为「保存到所选网盘目录」。目标路径/`fsId` 独立于预览选择，切换链接/重新解析不会重置目标，取消选择器保持不变。
- 选择器使用 `filesRepositoryProvider`（可通过 `TransferDialog.filesRepository` 注入），仅调用 `FilesRepository` / 可选 `PagedFilesRepository`，不访问 Files 页面控制器、搜索或 Upyun。根 `folderId = FilesRepository.rootFolderId`，根 `fsId=0`；子目录以条目 `id` 继续 `listDirectoryPage(page:1,pageSize:50)` 或旧仓库 `listDirectory`。非根目录 `fsId` 优先取 `DirectoryListing.fsId`，为 `0` 时回退进入时条目的 `FileEntry.fsId`；真实 FFI 的列表 DTO 已填充 `FileEntry.fsId`，FakeBackend 种子目录也已填充。若最终非根目录 `fsId<=0`，选择器显示「目录标识（fs_id）不可用」并禁用确认。
- 选择器从网盘根开始浏览（不回写文件页导航）：顶部显示原保存目标路径与原 `fsId`，以及高亮的当前候选目录卡片（`transfer-target-picker-selection`）显示 `当前选择：/…` 与 `目录标识（fs_id）：N`；列表只显示文件夹（过滤非文件夹），支持点击进入、面包屑、返回上级、根目录、刷新当前目录；`PagedFilesRepository` 且 `hasMore` 时显示「加载更多文件夹」，按下一页追加并按条目 id 去重，旧仓库不显示加载更多。加载/失败重试/空目录均有对应提示：初次根加载失败只显示错误+重试（确认禁用）；子目录失败保留上一目录列表/路径与错误+重试（确认禁用），重试成功后恢复；加载时禁用确认/导航/加载更多并显示 spinner，取消仍可用；分页加载失败显示内联错误+重试。确认返回当前候选目录的 `path`/`fsId` 回填对话框（路径由已访问目录名称拼接，根为 `/`），创建任务发送该 `savePath/saveFsId`。取消/关闭不改目标、预览、选择或 Files 页面导航状态；选择结果不持久化，下次打开对话框仍默认当前 Files 页面目录。

### 自动下载选项与显式请求
- 自动下载开关位于目标目录区下方（key `transfer-auto-download-switch`，默认关闭）；关闭时隐藏本地目录输入，提交 `autoDownload: false, localDownloadPath: null`。开启后显示可选输入框（key `transfer-local-download-path-field`，不强制提供本地目录选择器，手动输入）：
  - 留空允许提交：`autoDownload: true, localDownloadPath: null`。
  - 非空先去首尾空白再校验绝对路径：Windows 盘符 `^[A-Za-z]:[\\/]`、UNC 双反斜杠 `\\…`、Unix `/…`（及 `//…`）；`relative/path`、`C:relative`、单个 `\root`、`~/…` 等被拒，输入框内联 `errorText` 且创建按钮禁用，`_create` 再次校验不发请求。合法路径提交去空白后的值。
  - `isShareDirectDownload` 保持 `false`。创建中禁用开关、输入、目标修改与重复点击；Core 失败保留开关/本地文本/校验状态/预览/选择/目标并显示消息，可修改后重试；成功关闭对话框交回原有 SnackBar/刷新/跳转流程。
- Core 真实语义（`backend/src/transfer/manager.rs::start_auto_download` 与 `core/transfer.rs::CreateTransferRequest`）：`auto_download: Option<bool>`、`local_download_path: Option<String>` 原样进入任务；有本地路径时使用该路径；无本地路径时若下载配置 `ask_each_time == true`（Core 配置默认 `true`），任务被标记为已转存并写错误「需要选择本地保存位置」，等待前端重新调用 API 提供 `local_download_path`，不会自动使用默认目录；仅当 `ask_each_time == false` 时使用 `app_config.download.download_dir`。因此输入框提示/辅助说明准确写明「留空由 Core 下载设置决定；Core 默认开启每次询问，留空会提示需要选择本地保存位置并需重新创建填写目录；关闭询问才使用 Core 默认下载目录」，不承诺留空总能后台下载到默认目录。
- 任务卡（`TransferJobCard`）：仅 `job.autoDownload == true` 时显示自动下载行（key `transfer-job-auto-download-<id>`、徽标 `transfer-job-auto-download-badge-<id>` 文案「自动下载」）；`localDownloadPath` trim 后非空显示原路径文本（key `transfer-job-download-path-<id>`，单行省略 + `Tooltip` 完整路径），为空/纯空白显示「默认下载目录」（key `transfer-job-download-default-<id>`）。关闭自动下载的任务即使模型带本地路径也不显示该行；桌面与手机 400×860 均不溢出。

### 测试与验证结果（本轮实际执行）
- 新增 `test/transfer_enhance_repository_test.dart`（**4 passed**）：FakeBackend/FakeFilesRepository 根 `fsId=0`、种子/额外目录/文件非零 `fsId` 且分页 `DirectoryListing.fsId` 与条目一致；FakeTransferRepository 按目录返回/抛错并完整记录参数、保留旧 `previewDirHistory`；跨目录已知条目映射、`autoDownload/localDownloadPath` 记录与任务字段。
- 新增 `test/transfer_directory_drilldown_test.dart`（**8 passed**）：个人版 sharelink 路径/凭据与 token 更新/缺省保留、刷新当前目录、面包屑/上级/根缓存不重复请求、根刷新保留选择；apaas 原样路径与个人 `/sharelink` 原路径不重复拼接；目录失败保留列表/选择+重试、空目录、加载中禁用与保留；跨目录选择/取消父目录/父选中清后代并包含禁用/全选仅当前/取消全选仅当前/跨目录去重创建；跨目录浏览后全局空选择阻断；gated 快速切换目录旧响应丢弃；目录加载中返回取消旧响应；目录加载中改参/重新解析使旧响应失效。
- 新增 `test/transfer_target_picker_test.dart`（**6 passed**）：默认目标来自 Files 子目录、选择器取消保持目标/预览/选择/Files 导航；导航根→子目录并确认后更新 `savePath/saveFsId`、创建使用新目标且 Files 导航不变、下次对话框不持久化选择；根失败重试、gated 加载态、子目录失败保留旧位置+重试、刷新/上级/根/面包屑/空目录/仅文件夹；分页加载更多；手机 400×860 适配；仅旧 `FilesRepository`（无分页能力）回退路径及选择器取消后重新打开。
- 新增 `test/transfer_auto_download_test.dart`（**6 passed**）：默认关隐藏输入且显式发 `false/null`；关闭时忽略旧非法文本；开启留空发 `true/null`；多种非法/合法 Windows/UNC/Unix 路径内联校验、trim 后提交、Core 失败保留选项/文本/预览/选择/目标并重试；手机适配；任务卡桌面/手机显示自动下载徽标、路径省略+Tooltip、默认目录、空白路径、关闭隐藏及关闭时带路径不显示。
- 全量 `flutter test --no-pub`：**710 passed**（上轮 **686** 全部保留 + 新增 **24** = 仓库 4 + 目录 8 + 目标选择器 6 + 自动下载 6；旧 `files_transfer_test.dart` 仅改 1 处默认 `autoDownload` 断言为 `false`，旧 `ffi_files_repository_test.dart` 仅加 2 处 `fsId` 断言）；`flutter analyze --no-pub`：**No issues found**；`flutter build windows --debug --no-pub`：成功 `√ Built build\windows\x64\runner\Debug\baidupcs_app.exe`；`flutter test integration_test/ffi_data_smoke_test.dart -d windows --no-pub`：**All tests passed**（未改 smoke，本轮未新增真实预览/转存/自动下载写操作）。

### 边界/未做
- 未在真实登录账号/网络下调用真实 `previewShareFiles`、`previewShareDir` 或 `createTransfer`：FFI smoke 只做未登录/只读与本地校验；真实分享目录浏览、真实 `ShareInfo` token 刷新、真实转存任务和自动下载落盘未做端到端验证。Core `previewShareDir` 源码当前返回 `share_info: None`，因此真实子目录导航始终保留根预览缓存的 `ShareInfo`；若未来 Core 返回新 token，代码已在 Fake 测试中验证替换逻辑。未验证真实百度企业版/个人版不同路径边界（如仅返回物理嵌套 path 而非 sharelink 的异常响应）；当前严格对齐旧前端 `buildShareDir` 与 Core `normalize_dir`。
- 分享目录仅请求首页 `num:100`，未做分享内「加载更多」分页；超过 100 个条目的分享目录只显示第一页（本任务仅要求根预览与子目录基础浏览/刷新）。目录导航缓存只保留当前路径栈，返回根后再进入已被截断的旧目录会重新请求。
- 目标目录选择器从网盘根开始，而不是自动定位到当前目标（`FilesPage` 仅提供路径和数值 `fsId`，没有通用路径反查文件夹 id 的接口）；顶部显示原目标和原 `fsId` 供对照。选择器未做搜索、多选、文件选择、新建文件夹；只显示文件夹，不显示/选择文件。分页仅实现「加载更多」（按后端 `hasMore`），旧 `FilesRepository` 只显示其 `listDirectory` 首页。非根目录缺少有效 `fsId`（0）时禁止选择并提示，不猜数字 id；`FileEntry.fsId` 依赖真实 FFI 映射与 FakeBackend 种子，已由仓库单测/Fake 覆盖。
- 自动下载的本地目录只提供手动输入与绝对路径校验，没有复用系统/设置目录选择器按钮（按任务允许的最低要求）；路径校验为格式级，不检查目录存在性、可写性或 Windows 保留名/盘符有效性。Core `ask_each_time` 默认 true 时留空会停在「需要选择本地保存位置」，当前 UI 不会自动监听/编辑既有任务并二次提交；用户需重新创建转存并填写本地目录，任务卡会显示默认下载目录标签但 Core 任务错误/状态仍按实际返回展示。真实 `local_download_path` 写入/下载目录创建与权限错误未在真实磁盘/下载器验证。
- 未改 Rust/FFI 生成代码、后端、docs/plan/pubspec；未 commit、未启动模拟器/Android 构建、未 `flutter clean`。自产测试日志已清理。

## 自动备份配置编辑与分享同步订阅编辑（最新）

### 改动文件与写入范围
- 修改 `lib/data/models.dart`：新增 `BackupConfigPatch`（`name/localPath/remotePath/watchConfig/pollConfig/filterConfig/uploadConflictStrategy/downloadConflictStrategy/syncConflictStrategy/syncInitMode/enabled` 均可选，`isEmpty`；无 direction/encrypt）；`ShareSyncPollConfig` 增加 `rawMap`（解析时保存原始 poll JSON，用于 interval 更新保留未知字段）；`ShareSyncSubscriptionPatch` 增加 `isEmpty`。
- 修改 `lib/data/repositories.dart`：`BackupRepository` 新增 `Future<BackupConfig> updateConfig(String id, BackupConfigPatch patch)`。
- 修改 `lib/data/ffi/ffi_backup_repository.dart`：`FfiBackupApi` 新增第 14 个可选注入 `updateConfig`（默认 `rust.updateBackupConfigJson`，旧 13 参数构造/测试兼容）；`FfiBackupRepository.updateConfig` 校验 id/非空字段/空 patch，构造部分 JSON，经 `guardFfi` 调用并 `parseBackupConfigJson` 解析返回配置（错误码/消息/可重试与未知枚举/日期容错沿用现有逻辑）。
- 修改 `lib/data/fake_backup_repository.dart`：`updateConfig` 记录 `updateConfigCalls/updateHistory`（`FakeUpdateBackupCall = ({id, patch})`），支持 `updateError` 与 `Completer<void>? updateGate`；应用 patch 并保留未修改字段、原始 `rawMap` 额外字段、direction/encrypt/owner/createdAt/任务；更新 `updatedAt`；空 patch/无效字段/不存在 id 抛 `CoreException`。
- 修改 `lib/features/backup/backup_controller.dart`：`BackupConfigsController.updateConfig` 按 id busy 守卫、`_beginAction` 风格递增 list 序号、成功 `_replaceConfig(updated)` + invalidate manager overview + `_silentReload()`，失败透传并保留旧列表；事件 silent refresh 在 mutation 期间排队。
- 新增 `lib/features/backup/backup_edit_dialog.dart`：`showBackupEditDialog` / `BackupEditDialog`；名称/本地路径/云端路径预填可编辑（仅发送实际变化字段），方向/加密只读展示与锁定说明，加密开启但无密钥时显示无密钥提示；实时校验仅针对被修改的字段，未改动禁用保存。
- 修改 `lib/features/backup/backup_page.dart`：`_ConfigBusy.edit`，卡片新增编辑按钮 `backup-edit-<id>`；`_openEditDialog` 设置 busy（与启停/立即备份/删除/任务操作互斥，刷新/新建禁用），成功 SnackBar + controller 原地替换配置；保留展开任务区与 history。
- 修改 `lib/data/ffi/ffi_share_sync_repository.dart`：`_parsePollConfig` 写入 `rawMap`；`_targetToMap`/`_pollToMap` 合并原 `rawMap` 中未知字段并按类型字段重建已知字段（local target 也序列化已有的 `conflict_strategy`）；现有 updateSubscription 的省略密码/替换/清除、targets 完整替换、poll_config 发送逻辑保持。
- 修改 `lib/data/fake_share_sync_repository.dart`：新增 `Completer<void>? updateGate`（在 latency 后、应用 patch/抛 `updateError` 前等待），原 updateSubscription 行为/历史记录不变。
- 修改 `lib/features/share_sync/share_sync_controller.dart`：`ShareSyncSubscriptionsController.updateSubscription` 按 id busy 守卫、`_beginAction`/`_endAction`、成功 `_replaceSubscription(updated)` + authoritative `_silentReload()`；事件/操作竞态沿用排队规则。
- 新增 `lib/features/share_sync/share_sync_edit_dialog.dart`：`showShareSyncEditDialog` / `ShareSyncEditDialog`，预填名称、只读链接、密码状态/替换/清除、单目标类型+路径、冲突策略、删除缺失、轮询；多目标/未知目标只读保留；仅提交改动 patch。
- 修改 `lib/features/share_sync/share_sync_page.dart`：`_SubBusy.edit`，卡片新增编辑按钮 `share-sync-edit-<id>`；`_openEditDialog` 设置 busy、成功 SnackBar、finally 解除 busy 并冲刷期间延迟的 Core 事件刷新；编辑期间事件 `_performLiveRefresh` 被 `_locked` 延迟，控制器 mutation 期间静默刷新排队。
- 修改 `lib/core/l10n/app_strings.dart`：新增中英双语的备份/订阅编辑标题、只读锁定说明、无密钥提示、密码状态/清除说明、目标只读/额外字段说明、轮询只读/校验说明、提交/加载/成功/toast 文案。
- 未改 `app/rust/**`、`backend/**`、`plan.md`、`docs/**`、`pubspec.yaml`；未改旧测试文件（旧 710 测试全部原样保留并通过）；无 commit、无模拟器/Android 构建、未 `flutter clean`。

### 自动备份编辑：Core 校验确认与实际语义
- `backend/src/autobackup/config.rs::UpdateBackupConfigRequest` 仅接受 `name/local_path/remote_path/watch_config/poll_config/filter_config/upload_conflict_strategy/download_conflict_strategy/sync_conflict_strategy/sync_init_mode/enabled`（全部 `Option`，缺省保留原值）；**没有** `direction`/`encrypt_enabled`/`owner_uid`/缺失删除等字段。Ffi/UI 从不发送 direction/encrypt/owner/未编辑字段；Fake 返回配置也保留这些不可变字段。
- Core 实际约束（`backend/src/autobackup/manager.rs::update_config`）：
  - `name` 若非空则 trim；空名报 `配置名称不能为空`。
  - **目录创建后实际不可更换**：传入 `local_path`/`remote_path` 时会先做路径规范化比较；只要与当前目录不同（仅等价写法放行）即返回 `备份配置创建后不可修改本地目录，如需更换目录请新建备份配置` 或 `备份配置创建后不可修改网盘目录，如需更换目录请新建备份配置`。本任务按需求仍把本地/云端路径做成预填可编辑字段并发送实际变化值（Fake 可成功应用于测试），但真实 Core 下修改为不同目录会被拒绝；对话框在路径说明区明确提示此 Core 行为，并把返回消息内联展示、保留输入。需要真实更换目录的用户应新建配置。
  - 下载备份方向 `watch_config.enabled=true` 报 `下载备份不支持文件监听`；监听/轮询/过滤/冲突策略/同步初始模式变化时若该配置有备份正在执行或已暂停，报 `该配置有备份正在执行（或已暂停），请等待完成或先取消后再修改`（纯改名/启停不受此条限制；由禁用改启用还会做目录冲突校验）。本编辑 UI 只编辑名称/路径，不发送其它策略字段，因此不会触发未编辑策略的覆盖；Core 返回的运行中/只读/路径冲突/空间等消息统一内联。
  - 更新保留配置 ID、created_at 与全部历史任务/去重/快照，不重建 ID；返回 `BackupConfig` JSON。
- 姓名/路径本地校验与创建一致：名称 trim 非空；本地路径非空且绝对（`/`、`X:\`/`X:/`、`\\`）；云端路径以 `/` 开头。仅对“已改动”的字段报错/发送；未改动字段即使旧数据形态特殊也不会阻塞其它字段编辑。未改动时保存禁用，提交时 `_submitting` 防重复、取消禁用；`updateConfig` 空 patch 在 Ffi/Fake 均本地拒绝不发 FFI。
- 编辑入口与 busy：卡片 `backup-edit-<id>` 仅在非刷新/非新建/非配置操作/非任务操作 busy 时可用；打开后该 id 标记 `edit`（卡片显示“编辑中…”），启停开关、立即备份、删除、刷新/新建和任务操作均禁用；成功后 SnackBar「备份配置已更新」，controller 用返回值原地替换（列表不闪骨架、不重置展开任务）；另一次 `listConfigs` 作为权威校验但失败不覆盖已返回结果。失败保留对话框/字段/只读信息与旧列表。
- 竞态：`BackupConfigsController.updateConfig` 在 await 期间 `mutationDepth>0`，期间 Core 事件 silentRefresh 只排队不覆盖；`_listSeq` 丢弃旧列表响应；成功后 `_silentReload` 读权威结果。测试用 gated fake 在保存期间注入 backup 事件，证实卡片直到 gate 完成前保持旧值、完成后显示新值且展开任务仍在。

### 分享同步编辑：补丁/密码/目标/轮询语义
- `FfiShareSyncRepository.updateSubscription` 既有 patch 字段：`name/shareUrl/password/clearPassword/targets/conflictStrategy/deleteMissing/pollConfig/enabled`；边界/空 patch 本地拒绝；`guardFfi` 保留 Core 错误。`ShareSyncSubscriptionPatch.password` 在 JSON 中省略=保留原密码；非空字符串（trim 后）替换；`clearPassword:true` 显式发送 `password:null` 清空（现有仓库单测/新增测试均确认）。
- 编辑对话框密码：
  - 原订阅无密码：显示「未设置提取码」，输入非空值发送 `password` 替换，留空不发密码字段；不显示清除开关。
  - 原订阅已有密码：输入框初始为空（不回显/不预填明文），状态提示「已设置提取码；留空保留当前提取码，输入新值将替换」；留空不改。输入新值 trim 后发送替换；若与当前已知原值相同视为未改动不发送。提供 `share-sync-edit-clear-password-switch`：打开时清空并禁用新密码输入，保存只发送 `clearPassword:true`（同时不发送 password 字符串）；关闭开关恢复可输入且留空则视为无改动。已有密码时取消/失败不改密码，成功清除后卡片密码徽标消失。
- 分享链接：只读 TextField（可选中复制，`readOnly:true`），显示「创建后不可修改」提示；id 稳定保留；不发送 `share_url`。`link_invalid` 订阅仍可编辑（显示失效原因警告），可修改名称/密码/单目标等；Core 的链接失效/恢复逻辑由原恢复按钮处理，本编辑不会改 `share_url`。
- 目标：
  - 恰有 1 个可识别目标（`netdisk` 或 `local`）：预填类型选择与路径并可改类型/路径；未改动目标不发 `targets`。仅同类型改路径时保留该目标已有选项并重建：网盘目标保留 `account_uid`/`conflict_strategy` 与未知额外字段，清空旧 `save_fs_id`（路径已变，旧目录标识不再可信）；本地目标保留 `mode`（含转存并下载）/`raw_mode`、`download_uid`、`use_default_download_account`、`conflict_strategy` 与未知额外字段。改变类型时重建全新对应类型目标（网盘仅 kind/path；本地 share_direct），旧类型的账号/模式/下载 uid/旧目录标识等高级字段不再带入。
  - 多目标（如演示的网盘+本地、或多账号网盘）或单个未知类型目标：编辑对话框只读列出原目标摘要并显示说明，不提供目标类型/路径编辑，不发送 `targets`（原样保留全部目标与所有高级/未知字段）；仍可修改名称、密码、冲突策略、删除缺失及可编辑轮询。
  - 仓库序列化改进：`ShareSyncTarget.rawMap` 中未知字段经 `_targetToMap` 合并保留；已知字段由 typed target 重建，避免带出旧路径/旧 save_fs_id 等；本地目标的 `conflict_strategy` 也会序列化（此前 local 遗漏）。完整 `targets` 列表为整体替换语义，UI 只发送单目标完整重建对象且仅在改动时发送。
- 冲突策略：按现有 `sub.conflictStrategy` 预选（overwrite/versioned/skip）；未知策略不误选任何 chip，未操作不发送，手动选择才发送已知 wire 值。删除缺失按现有值预填，切换才发送 `delete_missing`。`shareUrl`、`enabled`、包含/排除规则、并发限制、owner 等其它字段完全不发送。
- 轮询：
  - 仅当原 `poll_config.enabled == true && mode == interval` 时可编辑间隔秒：预填原 `interval_secs`，校验正整数且 `>= 600`（与 Core `MIN_POLL_INTERVAL_SECS` 一致；非数字/≤0 显示非法，<600 显示不能小于 600 秒）。保持原数值（含等价前后空白）不算改动、不发送 poll_config；修改后发送完整 `ShareSyncPollConfig`，保留原 `enabled`/`mode`/`rawMode`/schedule/cron 字段，并入原 `rawMap` 未知字段，仅替换 `interval_secs`；不发 enabled/其它字段。
  - 原轮询为 `scheduled`、`cron`、`disabled`，或 `enabled == false`（即使 mode 仍是 interval）：只读摘要展示（沿用页面轮询摘要格式）与「保留原配置，不会发送 poll_config」说明，不显示可编辑字段，任何其它字段保存均不发送 poll_config，原配置原样保留。
  - Core `config.rs` 校验：interval < 600 报 `轮询间隔不能小于 600 秒（10 分钟）`；cron 必填且须可解析；schedule 小时 0-23/分钟 0-59；更新时对合并后的完整订阅调用 `validate()`（名称、分享 URL 格式、包含/排除规则、至少一个目标、每账号最多一个网盘目标/最多一个本地目标、本地路径可写探测、转存并下载需网盘目标等），并只对新引入的显式目标账号做在线校验；失败消息原样进入对话框内联错误。
- 编辑对话框实时校验仅针对改动字段：名称非空；网盘目标非空且 `/` 开头；本地目标非空且绝对（`/`、盘符、UNC）；轮询仅改动时递增数字/≥600。错误即时显示且保存禁用；无改动时保存禁用；提交 loading 防重复/取消禁用/字段禁用；Core 失败保留全部输入/选择/只读状态与旧列表，成功后关闭+SnackBar「分享同步订阅已更新」。
- 成功更新后 controller 原位替换列表条目，展开的 runs/subtasks 与已加载分页 provider 以订阅 id 为 key 保持不变；`_silentReload` 读权威列表（失败保留已返回 updated），不会切回第一页或显示整页骨架。编辑期间页面 `_busy[id]=edit` 使 `_locked` 为真，Core 事件刷新进入 `_liveDeferredEvents` 延迟至对话框关闭/成功/取消后的 finally 冲刷；控制器 mutation 期间 silent refresh 排队并由 list 序号防旧响应，测试在 gated update 期间发 run_updated 事件证实未发生覆盖/回滚。
- 编辑入口 `share-sync-edit-<id>` 在卡片操作区（Wrap，桌面/手机布局不溢出），刷新/新建/该卡其它操作 busy 或编辑中禁用；其它卡片的动作方法也受 `_locked` 守卫互斥。`link_invalid` 卡仍显示编辑入口且可编辑。卡片编辑中显示“编辑中…”，对话框保存中显示“正在保存…”。

### 测试与验证结果（本轮实际执行）
- 新增 `test/backup_edit_repository_test.dart`（**6 passed**）：FFI update 只发送变化字段且不出现 direction/encrypt/owner/未编辑策略；高级 patch 字段序列化仍不含不可变字段；空 id/空字段/空 patch 本地拒绝零 FFI；BridgeError `invalid_argument`（目录不可修改消息）与 JSON 解析错误的 code/message/retryable 保留；Fake 应用 patch 保留方向/加密/已启用/监听/轮询/过滤/策略/创建时间/owner/原始未知字段并更新时间；Fake 空/非法/不存在错误、脚本错误不改状态、gate 挂起期间不变更，释放后生效。
- 新增 `test/share_sync_edit_repository_test.dart`（**4 passed**）：解析 poll/target rawMap；重建单网盘目标改路径保留 account_uid/conflict/未知字段并移除旧 save_fs_id；单本地目标保留 mode/download_uid/use_default/conflict/未知字段；类型改变构造干净目标；不发送 top-level 未改字段/password/share_url/enabled；空 patch 本地拒绝；密码省略/替换/清除 payload；Fake update 的 targets/poll/password-preserve 与 updateGate。
- 新增 `test/backup_edit_page_test.dart`（**5 passed**）：卡片编辑入口/prefill/方向与加密只读/无密钥提示/无创建控件/校验/未改动禁用/取消零请求/方向与加密不同值；gated 成功只发送 name/local 变化（远端未发）、防重复、保存期间 live event 不覆盖、完成后 SnackBar/卡片更新/展开任务保留/不可变字段与 raw 未知字段保留；Core 目录不可修改消息内联并保留路径、恢复原路径后只提交名称重试成功；运行中限制消息内联/保留输入/取消无额外请求；手机 400×860 布局、校验与成功修改。
- 新增 `test/share_sync_edit_page_test.dart`（**6 passed**）：三张 demo 卡编辑入口/prefill/链接只读/密码状态与清除开关/目标与冲突预选/轮询预填/非法校验/未改动禁用/取消零请求/`link_invalid` 可编辑警告；gated 成功 patch 仅含实际改动（name/password/single target/poll/conflict/deleteMissing）、loading 禁用防重复、事件延迟无覆盖、卡片/SnackBar/展开 runs+subtasks 保留且后续重开预填新值；省略密码保留与清除密码显式 patch+徽标消失；多目标只读说明/scheduled 只读/仅改名保留两目标与原轮询/runs 展开；Core 冲突错误内联保留输入/取消无额外请求；`link_invalid` 本地单目标改路径+设密码成功保留失效标记；自定义 interval 600 校验、900 更新保留 enabled/mode/rawMap 未知字段与 target 高级/未知字段；cron 与 disabled poll 只读且不发 poll_config；手机 400×860 单目标/多目标对话框、保存/取消无溢出。
- 全量 `flutter test --no-pub`：**731 passed**（上轮 **710** 全部原样保留 + 本轮新增 **21** = backup repo 6 + share-sync repo 4 + backup page 5 + share-sync page 6；未修改任何旧测试断言）；`flutter analyze --no-pub`：**No issues found**；`flutter build windows --debug --no-pub`：成功 `√ Built build\windows\x64\runner\Debug\baidupcs_app.exe`；`flutter test integration_test/ffi_data_smoke_test.dart -d windows --no-pub`：**All tests passed**（smoke 未改、未调用真实 updateBackupConfigJson/updateSubscription，仅原有只读/本地检查）。

### 边界/未做
- 未在真实登录账号下调用真实 `updateBackupConfigJson` 或 `updateSubscription` 写操作：Core 校验/消息来自当前后端源码确认，Fake 覆盖成功/失败/gate/事件竞态；真实 Core 的目录不可修改、运行任务限制、只读/空间/账号在线等错误未做端到端集成（smoke 仅未登录只读）。
- 备份路径编辑按需求提供输入与本地校验，但真实 Core 目前拒绝更换不同目录（仅等价写法放行）；FakeBackupRepository 为可测试编辑流程应用路径更新，因此 Fake 成功不代表真实 Core 可改路径；对话框已提示并透传 Core 拒绝消息，真正更换目录应新建配置。备份编辑不编辑监听/轮询/过滤/冲突策略/启用状态/sync_init_mode（虽然 patch/FFI/Fake 支持这些字段，UI 未暴露，避免范围外变更）；无实时校验远端路径是否存在/可写、本地目录是否存在/可写（由 Core 返回）。
- 分享同步编辑不编辑 `share_url`、enabled（卡片启停已有）、包含/排除规则、并发限制、owner、`linkInvalid` 恢复状态；恢复链接失效仍走原「恢复」按钮。不提供新增/删除单个目标或多目标逐项编辑；多目标/未知目标整组只读保留。目标类型切换会重置旧目标高级选项（账号/目录标识/本地模式等），README/对话框已说明；同类型改路径会清空网盘旧 `save_fs_id`（不重新解析目录 ID）。未做目标目录下拉选择器。
- 轮询仅可编辑 enabled+interval 模式的间隔秒；scheduled/cron/disabled 只读。不编辑 cron 表达式/定时时刻/启用开关。保留未知 poll/target 字段依赖原始 `rawMap` 存在于解析模型；若调用方手工构造无 rawMap 的目标/poll，则仅写已知字段。Fake 的目标/poll 模型不模拟 Core 全部校验（如任务运行中不可改、目录可写探测、账号在线）；失败由脚本 `updateError` 或真实 Core 返回。
- 自动备份/分享同步的账号切换、离线、事件重连等既有逻辑不变且旧测试通过；编辑成功后仍走现有静默/刷新路径，不新增后台任务或新 FFI 方法（仅接入现有生成函数）。未改 Rust/FFI 生成代码、后端、docs/plan/pubspec；未 commit、未启动模拟器/Android 构建、未 `flutter clean`；自产临时测试日志已清理。

## 下载任务批量操作：下载 Tab 选择模式 / 批量暂停·继续·删除（最新）

### 改动文件与设计
- 修改 `lib/data/models.dart`：新增 `DownloadBatchAction`（与 `UploadBatchAction` 共用别名）、`DownloadBatchItem`/`DownloadBatchResult`（与上传批量的逐项/聚合模型共用别名，保留原有 `UploadBatch*` API/测试兼容；UI 文案独立）、`normalizeDownloadBatchTaskIds`（复用上传 ids 的 trim/去重/保序规则）。模型按 `taskId` 匹配，不按返回位置匹配。
- 修改 `lib/data/repositories.dart`：新增可选能力接口 `BatchDownloadsRepository`：`batchPauseDownloads(List<String> taskIds)`、`batchResumeDownloads(List<String>)`、`batchDeleteDownloads(List<String> taskIds, {bool? deleteFiles})`。旧仅实现 `TransfersRepository` 的测试替身无需实现新接口，不破坏。
- 修改 `lib/data/ffi/ffi_transfers_repository.dart` + `lib/data/ffi/ffi_mappers.dart`：`FfiTransfersApi` 追加三个带默认生成绑定的可选注入 `batchPauseDownloads/batchResumeDownloads/batchDeleteDownloads`；`FfiTransfersRepository` 实现 `BatchDownloadsRepository`。显式规范化 ids 后调用，始终不传 `all`/`uid`（只操作当前活跃账号的显式 ids）；`deleteFiles` 在删除时总是发送显式 bool（`null`/省略→`false`，`true`→`true`），暂停/继续不涉及该字段。空/纯空白 ids 在 FFI 前以 `invalid_argument`（“请选择要操作的下载任务”）拒绝、零 FFI 调用；`guardFfi` 保留 BridgeError 的 code/message/retryable；`mapDownloadBatchResult` 原样保留 Core 的计数、顺序、逐项 success/error（含失败项 null error）。
- 修改 `lib/data/fake_backend.dart`：`FakeBackend` 实现 `BatchDownloadsRepository`，新增脚本字段 `downloadBatchCalls`（记录归一化 ids、action、实际生效的 `deleteFiles`）、`downloadBatchFailureReasons`、`downloadBatchResultOverride`、`downloadBatchError`、`downloadBatchGate`；新增模拟本地输出字段 `localDownloadFiles`（构造时为状态 completed 的普通文件下载任务建立，默认仅 `dl-4`）与 `deletedLocalFiles`（`deleteFiles=true` 实际删除的 completed 本地输出的任务 id）。仅接受 `kind=download && !isFolder` 的文件任务；folder 记录不会被查找/修改（与真实文件下载管理器不认识 folder id 一致，请求带 folder id 作为失败项 `任务不存在`）；上传任务不受影响。暂停仅接受 running/queued 文件任务（转 paused、速度 0 并记住速度）；继续仅接受 paused/failed 文件任务（清错误、按记住速度/默认速度转 running；这是 Fake 的确定性简化，真实 Core 先转 Pending）；删除接受任意状态文件任务；脚本逐项失败保持该任务状态、其他项照常成功；整体错误/ canned override 不改任务状态；空 ids 在等待 gate/记录前本地拒绝。删除 completed 记录时：`deleteFiles=true` 从 `localDownloadFiles` 移除并记入 `deletedLocalFiles`；`false`/`null` 保留本地输出；非 completed 任务不计 completed 本地输出。
- 修改 `lib/data/fake_repositories.dart`：`FakeTransfersRepository` 实现 `BatchDownloadsRepository` 并转发到 FakeBackend。
- 新增 `lib/features/transfers/download_batch_selection.dart`：下载专用独立 provider `downloadBatchSelectionProvider`（autoDispose）与 `downloadBatchBusyProvider`（token-owning，app-wide）；复用上传的 state/controller 实现（独立实例）并新增 eligibility：
  - `isDownloadBatchPauseEligible`：download、非 folder、running 或 queued。
  - `isDownloadBatchResumeEligible`：download、非 folder、paused 或 failed。
  - `isDownloadBatchDeleteEligible`：download、非 folder（任意状态）。
  - `selectableDownloadBatchTaskIds`：全选辅助只返回普通文件任务；`canBatchPauseDownloads/canBatchResumeDownloads/canBatchDeleteDownloads` 要求选择非空、每个 id 都存在于当前列表且全部满足对应 eligibility（混合状态/包含 folder/包含不存在 id 均禁用该操作；delete 对任意合法非空文件选择可用）。
- 修改 `lib/features/transfers/transfers_controller.dart`：`TransferListController.batchPauseDownloads/batchResumeDownloads/batchDeleteDownloads`（仅 downloads controller 支持；旧上传方法仍保持 upload-only，不会因类型别名改变原上传语义）。完整对齐上传批量的守卫/协调：repo capability、空 ids、列表未就绪/已销毁/重复 `batch_busy` 本地 CoreException；下载独立 `downloadBatchBusyProvider` token；`_beginMutation/_endMutation`、`_requestSeq`、`_batchGeneration`；成功后先按成功项乐观更新（仅普通文件下载；pause→paused/速度0，resume→running/清错，delete→移除），再在 mutation guard 内拉取权威 `repository.list(download)`，最后应用结果选择（成功移除、失败保留、选空自动退出）并 prune 不存在/文件夹 id。整体 CoreException 原样抛出，列表/选择不动；权威列表刷新失败时保留乐观结果而非将成功批量变成失败。`_pruneBatchSelection` 现在 upload/download 两个 Tab 分别只操作自己的选择 provider；下载只保留当前存在的文件下载 id（folder 不在选择集）。单任务暂停/继续/重试/移除与批量使用同一 mutation/seq 协调，单任务移除同样 prune 选择；展开外部刷新/加载更多不存在于 Downloads（当前列表非分页）。
- 修改 `lib/features/auth/auth_controller.dart`：`_refreshDataCaches`（登录/切换账号/删除活跃账号/登出共用）新增 invalidate `downloadBatchSelectionProvider` 与 `downloadBatchBusyProvider`；token-owning busy notifier 被失效后旧 token 不能清空新实例。仓库替换时 selection provider `ref.watch(transfersRepositoryProvider)` 重建；离开下载 Tab/页面后 autoDispose 清空。
- 新增 `lib/features/transfers/widgets/download_batch_controls.dart`：`DownloadBatchEntryButton`（`download-batch-toggle`）与 `DownloadBatchActionBar`（`download-batch-toolbar`、`download-batch-selected-count`、`download-batch-select-all`、`download-batch-clear-selection`、`download-batch-pause`、`download-batch-resume`、`download-batch-delete`、`download-batch-exit`）。按钮 eligibility、危险色删除、busy 全禁用/当前动作 spinner 与“正在暂停/继续/删除…”文案、pause/resume 禁用 Tooltip 对齐上传批量但使用下载文案与独立 providers。
- 修改 `lib/features/transfers/widgets/transfer_card.dart`：selection mode 下上传行为完全保持（key `upload-task-checkbox-<id>`、所有上传卡可选、隐藏单卡动作、整卡切换）。下载普通文件卡显示 `download-task-checkbox-<id>`、可整卡切换、隐藏单卡操作；下载 folder 卡显示禁用复选框（同 key、null onChanged）与卡片内说明 `download-folder-batch-hint-<id>`（“文件夹下载请单独操作，不支持批量选择”），**不参与整卡选择且保留原单卡 folder 操作按钮**（非批量时仍可暂停/继续/重试/取消移除；批量 busy 时单卡按钮随 `batchBusy` 禁用）。下载 folder 选中色/勾选值始终 false。
- 修改 `lib/features/transfers/transfers_page.dart`：Desktop 页头仅在 Downloads 且仓库实现 `BatchDownloadsRepository` 时显示下载“选择任务”入口；手机在 Tab 下方显示；Uploads 仍只有其自己的入口/清理动作，Uploads 与 Downloads 的入口/工具栏/选择状态互不串。下载选择模式仅在 Downloads 显示下载工具栏；all 只选普通文件任务；无普通文件（仅文件夹）时入口隐藏，文件夹单卡操作仍正常。下载操作 handlers 与删除确认 stateful dialog/new keys；失败明细 dialog/new keys。
- 修改 `lib/core/l10n/app_strings.dart`：新增中英双语下载批量入口/工具条/按钮/进度/禁用提示/文件夹提示/删除确认 body/本地文件复选框标签与 off/on 精确说明/成功 toast/部分失败摘要/失败明细标题与 fallback/关闭。未新增下载“清理已完成/失败”按钮（按任务未要求）。
- 扩展 `integration_test/ffi_data_smoke_test.dart`：断言 `FfiTransfersRepository is BatchDownloadsRepository`；三个下载批量方法 + 带 `deleteFiles:true` 删除的空/空白 ids 均本地 `invalid_argument` 零 FFI。未修改任何旧 `test/**` 文件（旧 809 全部原样通过）。

### Core 真实语义确认（backend 源码）
- `backend/src/core/downloads.rs::batch_pause_downloads/batch_resume_downloads/batch_delete_downloads`（约 630–743）：
  - 三者先 `resolve_owner_uid(state, req.uid)`（传 uid 缺省→当前活跃账号）并取 `download_manager_for(uid)`（仅**文件下载** manager；folder 下载由 `FolderDownloadManager` 拥有，混合列表中的 `isFolder` 条目不在其中）。`req.all=true` 未使用：我们只传显式 ids，`all`/`uid` 保持 null。
  - 显式 ids 先经过 `DownloadManager::validate_task_ids_for_uid`（`backend/src/downloader/manager.rs` 约 7013–7049）：仅当前 uid 拥有且存在、且 `!is_backup` 的 ids 进入 allowed；**不属于当前账号 / 不存在 / `is_backup`（备份任务）** 拒绝原因分别为“任务不属于当前账号…”、“任务不存在”、“备份任务不允许通过下载管理批量接口操作”，作为 `success:false` 项**追加到 raw 结果之后**。因此返回顺序=allowed 的逐项结果（按请求顺序）+ denied（按请求顺序）；不是请求顺序。UI/控制器全程按 `taskId` 匹配。
  - 暂停：`batch_pause` 对非备份、`TaskStatus::Downloading | Pending` 文件任务成功（Pending 先 mark_paused/从等待队列移除；Downloading 走 pause_task；非备份排除自动备份）。映射到 app：running（Downloading）与 queued（Pending）可暂停；paused/failed/completed 等经 `pause_task` 返回“任务未在下载中”之类 per-item 失败，记录不变。备份任务被 validate 拒绝，且 DownloadManager 注释/`get_pausable_task_ids_for_uid` 明确排除 is_backup。pause 还会尝试把关联 group 的 folder 状态同步 Paused（只对 manager 中已有文件子任务生效）；我们不会发送 folder 记录本身，不对 folder 条目调用批量接口。
  - 继续：`batch_resume` 对非备份、`TaskStatus::Paused | Failed` 成功：清 error、重置 auto_requeue 额度，状态置 `Pending`（不是直接 running；可能被调度器马上启动，也可能在 UI 仍显示排队中/queued，直到事件/权威刷新）。running/queued/completed 等返回“任务当前状态不支持恢复: …” per-item 失败。UI 可继续选择 paused/failed；乐观更新暂为 running，随后权威列表校正（Fake 简化为立即 running+速度，测试确定性要求）。Continue 对备份/不存在同样由 validate 拒绝并追加。
  - 删除：`batch_delete` 对 allowed 的**任意状态**文件任务都调用 `delete_task(id, delete_files)`：取消/停止活跃任务、移出队列、移除内存任务记录并清理 WAL/元数据（重启不会复活）；`delete_files=false`/缺省只删除任务记录与临时文件，保留最终本地文件；`delete_files=true` 的精确行为见下。备份/不存在/跨账号同样 denied 追加，不改 folder manager 记录/任务。
- `delete_task` 与 `cleanup_deleted_task_files`（`backend/src/downloader/manager.rs` 约 90–147、5471–5650）中 `delete_files` 真实行为：
  - `status_completed` = `task_output_completed`：`TaskStatus::Completed` 或 `decrypt_committed` 为真（解密产物已原子提交到正式路径）。只有 `completed && delete_file && local_path.exists()` 才 `remove_file(local_path)` 删除该任务的**本地最终文件**；删除最终文件失败会返回错误（`删除本地文件失败: <path>`），但此时任务记录/持久化已经移出/清理，事件仍发出——所以批量结果该项可能 `success:false` 但该任务已消失；控制器先按结果移除成功项、保留失败项，再用权威列表 prune，最终会把已不存在的失败 id 清掉（不会复活）。UI 部分失败明细仍以调用前捕获的任务名展示该错误。
  - 对**未完成**任务（Pending/Downloading/Decrypting/Paused/Failed 等）：即使 `deleteFiles=true` 也不会把正式路径的未完成最终文件当作用户成品删除；**始终**清理该任务的下载临时文件（`build_download_temp_path(local_path, task_id)`）；若未完成且存在断点进度，还清理 legacy 临时路径 `build_legacy_download_temp_path(local_path)`。若任务拥有正式路径上的加密中间文件（任务为加密、状态 Decrypting 或 output_finalized、且文件名为加密文件名），无论 `deleteFiles` 是否勾选都会删除该任务拥有的加密中间文件。临时文件清理失败只记日志不返回整体失败；最终文件删除失败才进入返回值。
  - `delete_files=false`：删除记录、清理临时/拥有的加密中间文件；已完成任务的最终本地文件保留。`delete_files=true`：已完成（含解密已提交）任务最终本地文件也删除；未完成任务最终路径不删；任何情况都不删除网盘远端文件，不删除其他任务/其他任务的本地输出。folder 下载记录与其取消语义不归该批量接口管理，仍由现有 folder 单卡 FFI（`cancelFolderDownload(deleteFiles:false)` 等）负责。
- 部分失败/整体异常：结果 DTO 的 `total/successCount/failedCount` 与 items 原样使用；单任务错误在 item.error（成功时为 null；失败项也可能 null）；整个调用异常/管理器不可用/未登录等为 CoreException（BridgeError→CoreException 保留 code/message/retryable），本地/整体失败不改变列表/选择。

### UI 行为与竞态/生命周期
- 入口：下载 Tab 桌面在页头右侧、手机在 Tab 下方右侧显示“选择任务”；仅当前仓库实现 `BatchDownloadsRepository` 且存在可选择的普通文件下载时显示（仅 folder 列表不显示无意义入口，folder 单卡仍可用）。Uploads Tab 仍显示自己的“选择任务”与清理按钮，绝不显示下载入口/工具栏/复选框。下载选择模式只在 Downloads；离开 Downloads Tab/页面、切换路由会 disposed/清空下载选择。
- 选择模式：所有普通文件卡显示可勾选 `download-task-checkbox-<id>`，整卡点击也切换（一次只切换一次）；隐藏文件卡暂停/继续/重试/删除单卡按钮，避免误触。folder 卡显示禁用复选框、卡片内“文件夹下载请单独操作，不支持批量选择”说明，整卡不可切换，保留原 folder 单卡操作（无批量时可用；批量 busy 时禁用）。全选仅普通文件任务（keys：文件 + 非 folder）；folder 永不进入选择集；若 controller 被直接塞入 folder id，eligibility 全部为 false。已选数量“已选 N 项”；清空只清 ids 保留模式；退出清空并退出；无选中时暂停/继续/删除/清空禁用，退出可用。
- 按钮启用：暂停所选仅当选择非空且每个所选都是 running/queued 文件任务；继续所选仅当每个都是 paused/failed 文件任务；删除所选仅当选择非空且全部是合法文件下载（任意状态）；混合状态/包含 folder/已消失 id 均禁用并显示对应 Tooltip（暂停/继续 hint 提到 folder 需单独操作）。按钮 busy 时全部禁用、当前动作显示 spinner + “正在暂停/继续/删除…”。
- 删除确认：点击删除先弹出危险色 `download-batch-delete-dialog`，默认不发请求；正文明确“将删除所选的 N 个下载任务记录。进行中的任务会停止并被取消/移除，等待队列中的任务会移出队列。不会删除网盘中的远端文件。”；复选框 `download-batch-delete-files-checkbox` **默认关闭**，每次重开重置；未勾选提示“默认保留本地已完成下载的最终文件；未完成任务仍会清理其临时文件或本任务拥有的加密中间文件。”；勾选变危险提示“不可恢复：勾选后，Core 仅删除任务输出‘已完成’（含解密已提交）所对应的本地最终文件；下载中、排队、已暂停或失败的任务不会删除未完成的最终路径文件（临时文件及本任务拥有的加密中间文件仍会清理）。网盘远端文件始终不受影响。”。取消无请求、列表/选择不变；确认时 dialog 内 `_submitting` 防双击（立即 pop 选择结果）后由 controller/action bar busy 继续防重，显示删除 loading；按钮/选择/退出/单卡在批量 busy 时禁用。确认返回 `deleteFiles=false/true` 一路透传到 Fake/FFI；只有勾选 true 才传 true。
- 结果反馈：全部成功 SnackBar“已暂停 N 个下载任务”/“已继续 N 个下载任务”/“已删除 N 个下载任务”；任何失败/部分失败 SnackBar“成功 X 个，失败 Y 个”（全失败 isError）+ 自动失败明细对话框 `download-batch-failure-dialog`（标题“下载操作失败明细”、summary `download-batch-failure-summary`、每项 `download-batch-failure-item-<taskId>` 显示调用前任务名 + `download-batch-failure-error-<taskId>` 显示 Core error；error null/空白 fallback“未返回失败原因”；关闭 `download-batch-failure-close`）。成功项从选择移除，失败项保留选中；选择清空自动退出；dialog 为可滚动且窄屏适配。整体 CoreException 仅 SnackBar 显示 Core message（fallback generic；DEMO_UNAVAILABLE 映射），不弹失败明细，列表/选择保留，busy 复位可重试。overall/canned 等场景仍按结果应用选择与乐观更新，与上传一致。
- 事件/列表对账：沿用 400ms 合并窗口。批量开始时 `_beginMutation` 使 mutationCount>0 并递增请求序号，期间事件 timer 触发的 silentRefresh 只置 queued 不调用列表；已有在飞旧列表响应因 seq 不匹配被丢弃。批量成功后乐观更新 → 在 mutation guard 内权威 `list(download)` → 应用结果选择/prune → finally 清 busy/结束 mutation，随后才执行排队 refresh。gated 测试覆盖：批前旧快照延迟返回无法复活已删除 dl-1；批量暂停中触发事件不会回滚 paused；权威刷新失败保留乐观状态。
- 生命周期：download selection autoDispose 仅在 Downloads 且有能力时观察，切到 Uploads/离开页面清空；`AuthController._refreshDataCaches` 在登录/切换账号/删除账号/登出 invalidate 下载 selection/busy；busy token 旧实例不可清空新实例。单任务 upload 移除/刷新只 prune 上传选择，下载只 prune 下载选择；下载单任务移除、外部删除+事件刷新、初始/静默加载均 prune 不存在 id，选择清空自动退出模式。folder 单卡暂停/继续不被选择模式或 batch prune 影响。
- 未新增下载清理按钮、未改 page 的 folder 单卡动作、未改上传批量方法/控件/文案/provider；TransferCard 上传 selection 分支和 upload tests 全部保持通过。

### 测试与验证结果（实际执行）
- 新增 `test/download_batch_repository_test.dart`（**9 passed**）：FFI 暂停/继续/删除显式归一化 ids、不传 all/uid、删除默认/null→false、true→true、完整/部分/总失败/空结果计数与顺序/error(null) 映射；空/空白 ids 三方法均 invalid_argument 零 FFI；BridgeError 三动作透传；Fake 能力接口断言；Fake pause 仅 running/queued 文件任务、folder 收到 `任务不存在` 且不变；resume 仅 paused/failed、速度/错误清理、folder 不变；delete 任意状态、默认/null/false 保留模拟本地输出、true 仅删除 completed 本地输出并记录 deletedLocalFiles、folder/上传不变；逐项脚本失败保留该任务并可重试；整体错误/canned override/gate/空输入零记录状态保护。
- 新增 `test/download_batch_controller_test.dart`（**10 passed**）：下载 eligibility 全部状态/folder/不存在 id/空集；选择模式 toggle/clear/selectAll/exit、结果乱序按 id 保留失败删空退出；下载与上传 selection/busy 独立、busy token 新覆盖旧/失效重置；上传 controller 拒绝下载方法（unsupported）、空/空白 ids（invalid_argument）、旧无能力仓库（unsupported 特定消息）零调用零 busy；gated pause busy/重复 batch_busy/归一化 ids/不提前变更/上传批量可并行/权威刷新/选择清空退出/folder 原则；resume paused+failed 成功清错/选择退出；delete true/default false 透传、任意状态文件记录、本地输出仅 true 删除、folder/上传不动、选择退出；partial pause/delete 失败保留与重试；整体 CoreException 保留列表/选择可重试；权威列表失败保留乐观状态；单任务 upload/download 移除和重载 prune 独立、folder 单卡操作与选择互不影响。
- 新增 `test/download_batch_widget_test.dart`（**13 passed**）：桌面下载入口仅 Downloads 有能力时显示/Uploads 不显示下载入口；选择模式文件复选框/整卡切换只切换一次/隐藏文件单卡操作/folder 禁用复选框+卡片内提示+保留单卡动作；全选仅 6 个文件不含 folder；mixed/paused/completed 等 eligibility/pause-resume hint；legacy 无能力仓库隐藏入口且文件/folder 单卡仍工作；选择模式内 folder 单卡 pause/resume 正常且不改变文件选择/不触发批量；gated pause busy 禁用全部按钮/复选框/folder 单卡/spinner/“正在暂停…”/重复点击忽略/成功 SnackBar+两卡 paused+退出/ folder 不动；resume 成功更新卡与清错；partial pause 失败 SnackBar+明细（名称+reason）+失败保留重试；null error fallback/canned override 状态不变/整体 CoreException 消息与重试；删除确认正文/默认关闭/重开重置/勾选不可恢复精确提示/取消零请求；确认 busy/disables/spinner/防重复/默认 false 删除记录保留本地输出；勾选 true 传参删除模拟 completed 本地输出/folder 保留；partial delete 失败明细/失败记录保留/local 保留/重试；切 tab 清空下载选择/Uploads 不串/登出失效 selection+busy；400ms 事件旧快照不复活已删、批中事件排队不回滚暂停、外部删除事件 prune 自动退出；手机 400×860 入口/工具条/复选框/folder hint/failure dialog/pause 成功/delete dialog checkbox 与取消无溢出。
- 扩展 `integration_test/ffi_data_smoke_test.dart`：真实 Windows FFI smoke 断言 `FfiTransfersRepository is BatchDownloadsRepository`，pause/resume/delete（含 deleteFiles:true）空/空白 ids 本地 invalid_argument 零 FFI；未调用真实非空/不存在 id 批量写操作。全流程 smoke 输出 `FFI-DATA step 3a: download batch empty ids validate locally` 并通过。
- 全量 `flutter test --no-pub`：**841 passed**（上轮旧 **809** 全部原样通过 + 本轮新增 **32** = repository 9 + controller 10 + widget 13）；`flutter analyze --no-pub`：**No issues found**；`flutter build windows --debug --no-pub`：成功 `√ Built build\windows\x64\runner\Debug\baidupcs_app.exe`（新 FFI bridge 编译通过）；`flutter test integration_test/ffi_data_smoke_test.dart -d windows --no-pub`：**All tests passed**（含新增下载批量本地守卫；旧上传批量检查保留）。

### 边界/未做
- 未登录真实账号调用真实下载批量写接口（非空 ids/不存在 id/真实 complete 任务）或实际删除本地磁盘文件：smoke 仅验证能力接口类型与三个方法的空 ids 本地校验零 FFI；真实批量成功/部分失败/本地文件删除/删除失败错误由 backend 源码确认 + Fake 模拟 + 单元/Widget gated 测试覆盖，不是端到端真网络/真磁盘验证。
- 文件下载批量只作用于 `DownloadManager` 中的文件任务；folder 下载条目不可选、不发送、不被修改，仍走原有 folder 单卡 FFI。混合列表中的 folder 子任务/孤立 group 的复杂边界未额外建模；Fake 不模拟 folder manager 联动、备份任务/跨账号 denied 真实路径、加密中间文件、本地权限/磁盘删除失败；真实 Core 的 resume 先到 Pending/queued，Fake 简化为立即 running；Fake 的本地输出用任务 id 集合模拟，不对应真实文件路径/文件名，`deletedLocalFiles` 仅记录 completed 任务模拟输出被删，不模拟未完成临时文件。
- 删除确认的本地文件说明严格按 `cleanup_deleted_task_files`：仅 completed（含 decrypt_committed）最终文件在 `deleteFiles=true` 时删除；未完成任务不删最终路径但清理临时/拥有的加密中间文件；若最终文件删除失败 Core 已先移除任务记录并返回 per-item error，UI 失败明细仍显示调用前名称，随后刷新会 prune 已消失任务。Fake 不模拟该“记录已删但文件删除报错”情形（逐项脚本失败保留记录），控制器的应用/保留/prune 逻辑与上传一致。
- Downloads 当前无分页/加载更多，故无额外 load-more 竞态测试；未新增下载清理已完成/失败按钮；未改 folder 的取消确认/原 FFI，未改上传批量 UI/方法/provider/文案或旧测试断言；未改 backend、`app/rust/**`、`app/lib/src/rust/**`、`plan.md`、`docs/**`、`pubspec.yaml`；未 commit、未启动模拟器/Android 构建、未 `flutter clean`。自产测试日志已清理。

## 自动备份加密密钥管理 UI（最新）：生成 / 导入 / 导出 / 废弃 / 强制清除

### 改动文件与数据层
- 修改 `lib/data/models.dart`：
  - 算法常量/归一化：`kBackupKeyAlgorithmAes = 'AES-256-GCM'`、`kBackupKeyAlgorithmChaCha = 'ChaCha20-Poly1305'`；`normalizeBackupKeyAlgorithm` 把 null/空白及 AES 常见拼写规范为 `null`（Core 缺省 AES-256-GCM），把 ChaCha 常见拼写规范为精确 `'ChaCha20-Poly1305'`，未知值仅 trim 后原样交给 Core（Core 按精确 ChaCha 匹配，其余回退 AES）。
  - `BackupKeyMaterial { String key }`：生成/导出返回的明文材料只在内存短暂传递；`toString()` 永久脱敏为 `BackupKeyMaterial([REDACTED])`，不含明文（对应 Rust `BackupKeyMaterialDto` 的 `Debug` `[REDACTED]`）。
- 修改 `lib/data/repositories.dart`：`BackupRepository` 新增
  - `generateEncryptionKey({String? algorithm}) → Future<BackupKeyMaterial>`
  - `importEncryptionKey({required String key, String? algorithm}) → Future<void>`
  - `exportEncryptionKey() → Future<BackupKeyMaterial>`
  - `deleteEncryptionKey() → Future<void>`（废弃当前密钥，保留历史）
  - `forceDeleteEncryptionKey() → Future<void>`（强制删除当前+全部历史）
- 修改 `lib/data/ffi/ffi_backup_repository.dart`：
  - `FfiBackupApi` 新增 5 个带默认生成绑定的可选注入：`generateEncryptionKey = rust.generateBackupEncryptionKey`、`importEncryptionKey = rust.importBackupEncryptionKey`、`exportEncryptionKey = rust.exportBackupEncryptionKey`、`deleteEncryptionKey = rust.deleteBackupEncryptionKey`、`forceDeleteEncryptionKey = rust.forceDeleteBackupEncryptionKey`（旧构造/测试兼容）。类型定义见文件顶部 typedefs。
  - 所有调用经 `guardFfi`，保留 CoreException 的 code/message/retryable。generate/export 直接交付 Core 返回的 key（不改写明文），仅当 key 为空/纯空白时本地防御性抛 `invalid_argument`（`生成的加密密钥为空` / `导出的加密密钥为空`，消息不含明文）。
  - import：`key.trim()` 为空/纯空白时在 FFI 前抛 `invalid_argument`「请输入要导入的加密密钥」，**零 FFI**；非空传 trim 后的 key 和规范化 algorithm。异常/快照/日志均不含输入 key。
  - algorithm 规范：AES 选项传 `null`（Core 默认回退 AES-256-GCM），ChaCha 选项传精确 `'ChaCha20-Poly1305'`。
- 修改 `lib/data/fake_backup_repository.dart`：
  - 状态字段：可空 `currentKey`（构造时若 `encryptionHasKey=true` 种入 demo base64 假密钥 `ZmFrZS1iYWNrdXAta2V5LWRlbW8=`）、`deprecatedKeys`/`historyKeyCount` 模拟历史；现有 `encryptionEnabled/encryptionHasKey/encryptionAlgorithm/encryptionKeyCreatedAt/encryptionStatusOverride` 保持并随之更新。Fake 的明文仅作为测试内存状态机，不写日志/文件。
  - 调用记录：`generateCalls`（`List<String?>`：实际传入的 algorithm）、`importCalls`（`List<({String key, String? algorithm})>`：trim 后的 key）、`exportCalls/deleteCalls/forceDeleteCalls`（计数）。
  - 脚本：`generateError/importError/exportError/deleteError/forceDeleteError`（任意 Object，原样抛出且不改状态）、`generateKeyOverride/exportKeyOverride`（确定性明文覆盖；export override 即使无 hasKey 也可显式返回指定材料，清掉后恢复默认未配置错误）、`keyOperationGate`（共享）及各 `generateGate/importGate/exportGate/deleteGate/forceDeleteGate`（优先于共享 gate）。gate 在记录调用、latency 后、状态变更/抛错前等待；空/空白 import 在记录/gate 前本地拒绝。
  - 行为：generate（默认/任意非精确 ChaCha→`Aes256Gcm`；精确 ChaCha→`ChaCha20Poly1305`）与 import（非空必收，格式校验由 Core 错误脚本模拟）都会在已有当前密钥时把旧 current 追加进 `deprecatedKeys`，更新 current、hasKey=true、enabled=true、algorithm、`keyCreatedAt`（确保较旧值递增）；假生成 key 为 base64(`fake-backup-key-<n>-32-bytes-minimum`) 明显伪造值。export 返回 current（或 override）；无 hasKey/current 时默认抛 `invalid_argument`「加密密钥未配置」。delete（废弃）把存在的 current 归档历史、清空 current、hasKey=false、enabled=false、keyCreatedAt=null；无当前密钥时幂等成功且不改历史；之后 export 默认报未配置。force 清空 current+全部 `deprecatedKeys`、hasKey=false、enabled=false、keyCreatedAt=null，重复调用安全。`encryptionStatus()` 总是返回更新的 enabled/hasKey/algorithm/createdAt，除非测试显式设置 override。

### Core 密钥语义确认（backend / 生成 FFI 源码）
- 生成 FFI（`app/lib/src/rust/api/core_api.dart`）：`generateBackupEncryptionKey({String? algorithm})`、`importBackupEncryptionKey({required String key,String? algorithm})`、`exportBackupEncryptionKey()`、`deleteBackupEncryptionKey()`、`forceDeleteBackupEncryptionKey()`；`BackupKeyMaterialDto{key}` 的 Rust Debug 已脱敏 `[REDACTED]`。
- 桥接层（`app/rust/src/api/core_api.rs`）：import 在 `key.trim().is_empty()` 时直接返回 `invalid_argument`「请输入要导入的加密密钥」（不 require Core/不触达 FFI）；非空 `key.trim()` 后传 Core。generate/import 的 algorithm 原样传入（可空）；map DTO 仅包装生成/导出的 key。
- Core 算法（`backend/src/core/autobackup.rs::parse_encryption_algorithm`）：只有 `Some("ChaCha20-Poly1305")` 精确匹配为 `ChaCha20Poly1305`，其余（含 null/空/任意其它字符串）回退 `Aes256Gcm`。状态 DTO 的 algorithm 为枚举 Debug 字符串（`Aes256Gcm` / `ChaCha20Poly1305`），UI 映射为友好名称 `AES-256-GCM` / `ChaCha20-Poly1305`，未知原样显示；`backupKeyCreatedAt` 为 RFC3339 转本地格式化。
- 权限/错误（`core/autobackup.rs` 约 1005–1069）：generate/import/delete/force 先 `ensure_writable(state)`（只读模式拒绝写密钥），随后 `get_manager(state)`（无活跃账号/管理器未注册时返回 `internal: 自动备份管理器未初始化` 类错误）；export 不调用 `ensure_writable`，但需要管理器/当前密钥。错误映射：generate/delete/force 的 manager 失败为 `internal`；import/export 为 `invalid_argument`（未配置时「加密密钥未配置」）；只读/管理器/密钥格式错误的 Core message 经 `guardFfi` 保留给 UI。错误消息不包含 key 明文，UI 另外对 import 失败信息做去敏。
- 生成（`manager.rs::generate_encryption_key` → `encryption/config_store.rs::create_new_key_safe`）：新建随机 32 字节主密钥并返回 Base64 明文一次；若已有有效当前密钥，走 `rotate_key`——旧 current 的 `deprecated_at` 记录、追加到 `history`，`key_version` 递增，新密钥成为 current；若当前为空（已废弃）则新版本取历史最大版本+1并保留历史；没有配置则新建。默认算法 AES-256-GCM（`EncryptionAlgorithm::default()`），可指定 ChaCha20-Poly1305。
- 导入（`configure_encryption` → `create_new_key_safe`）：验证输入主密钥（Base64/算法/长度等，失败 `invalid_argument`）后作为新 current 安装并启用加密；已有当前密钥同样被移入历史保留用于解密旧文件；导入不返回明文。
- 导出（`manager.rs::export_encryption_key`）：返回当前主密钥 Base64 明文（高敏）；未配置（无 current/禁用）返回 `invalid_argument`「加密密钥未配置」。导出本身不改变状态/历史。
- 废弃（`delete_encryption_key` → `deprecate_current_key`）：停用加密；把当前密钥标记 `deprecated_at` 并追加到 `history`，current `master_key` 置空、`key_version=0`、`created_at=0`、算法恢复默认；**历史不删除**，仅用于解密旧加密文件；状态变为 `enabled=false, has_key=false, key_created_at=null`。若当前本就不存在，`deprecate_current_key` 返回 Ok(false)，接口仍成功且不改历史。废弃后需要重新生成或导入才能再做加密备份；导出报未配置。
- 强制清除（`force_delete_encryption_key` → `force_delete` → `ConfigStore::delete`）：删除密钥配置/当前密钥及**全部历史密钥**；永久不可逆，所有已加密备份文件永远无法解密；Core 同样检查 writable/manager，错误原样返回。UI 必须强确认。
- 明文生命周期：Core 生成/导出只在 FFI 返回值中交付给 Dart；不写应用日志/偏好/状态快照。UI 只在 reveal 对话框 State 中短暂保存，关闭或 dispose 即置空并从 widget 树移除；管理对话框不保存生成/导出的 key；import 输入只在 TextField controller 中，成功后清空、关闭 dispose 清空；不自动复制、不写 README 真实密钥；复制需用户点「复制密钥」，通过可注入 `AppClipboard` 写入系统剪贴板（OS 剪贴板行为由系统管理）。

### 控制器/状态协调
- 修改 `lib/features/backup/backup_controller.dart`：`BackupEncryptionStatusController` 新增 `generateKey({String? algorithm})`、`importKey({required String key,String? algorithm})`、`exportKey()`、`deleteKey()`、`forceDeleteKey()`，全部走控制器层 busy 守卫 `_keyOperationInFlight`（重叠调用抛 `CoreException(code:'busy', message:'密钥管理操作正在进行中，请稍候', retryable:false)`，不触达仓库/FFI）。import 空/空白在控制器也直接 `invalid_argument`「请输入要导入的加密密钥」。
  - 不做乐观状态：generate/import/delete/force 成功后重新读取 `repository.encryptionStatus()` 并写入 `AsyncData`（不进入 AsyncLoading/骨架），同时刷新 `backupManagerStatusProvider.refresh()`（保持旧值直到新值到达，更新 `encryptionEnabled`，不显示骨架）；export 不改变状态也不额外刷新。若操作成功但状态重读失败：保留旧权威快照、仍返回生成/导出的 key 或成功完成，不把已提交的密钥变更伪装成失败；manager 刷新失败也只保留旧概览。失败不写状态、不乐观应用、恢复 busy。`_operationEpoch` 在 build/invalidate 时递增：旧代 operation 完成后不得回写新 provider 状态、不得清掉新代 busy（Dart 侧也无法取消已发出的 Core 写，但新会话状态以新仓库/重读为准）。
  - 事件/刷新竞态：加密状态与 manager 状态控制器已有 `_seq` 序号；操作提交后的重读/管理器刷新递增对应序号，使先前的旧 silent 快照无法覆盖新状态。独立测试用 gated fake 让事件 silentRefresh 先捕获旧加密/旧 manager 快照，期间完成 generate，再释放旧快照，最终加密/manager 状态均保持新值且无 loading transition。
- 复用现有 `backupEncryptionStatusProvider`/`backupManagerStatusProvider`，`AuthController._refreshDataCaches` 已 invalidate 它们；会话/账号变化时密钥操作代际失效并清空 busy。管理对话框在 build 中监听 `authControllerProvider`，捕获初始账号 uid；uid 变化或登出（含空账号）时 `popUntil` 撤销所有已命名的密钥相关对话框（管理/确认/reveal/强确认），使旧状态、输入与明文引用不跨会话保留。

### UI：入口、管理对话框、reveal 与强确认
- 修改 `lib/features/backup/backup_page.dart`：加密状态面板（加载/正常/错误均保留面板底部入口）新增 `backup-manage-keys` 按钮「管理加密密钥」；页面 `_openingKeys` 纳入 `_locked`，与刷新/新建/编辑/启停/触发/删除/任务操作互斥；对话框打开期间模态阻挡底层操作，关闭后解锁。现有无密钥提示文案更新为点击「管理加密密钥」生成或导入（面板/创建对话框/编辑对话框三处均更新，旧 backup_page_test 中对应一条文案断言同步改为仍验证创建提示内包含「管理加密密钥」，未删除断言）。
- 新增 `lib/features/backup/backup_key_dialog.dart`：
  - `showBackupKeyDialog` → `BackupKeyDialog`（key `backup-key-dialog`，AlertDialog 可滚动、最大宽 560、桌面居中/手机全宽内边距、按钮 Wrap；标题「管理加密密钥」，关闭 `backup-key-close`）。顶部状态区 keys：`backup-key-status-enabled`（已启用/未启用）、`backup-key-status-key`（已有当前密钥/无当前密钥）、`backup-key-status-algorithm`（友好名称/未知原样/—）、`backup-key-status-created`（格式化时间/—）；加载 `backup-key-status-loading`、错误 `backup-key-status-error` + `backup-key-status-retry`；无密钥提示 `backup-key-no-key-hint`。操作错误统一内联 `backup-key-error` / `backup-key-error-text`，不泄露密钥。
  - 算法选择 ChoiceChip：`backup-key-algorithm-aes`（`AES-256-GCM`，默认）、`backup-key-algorithm-chacha`（`ChaCha20-Poly1305`）；每次新开对话框重置为 AES。选择用于生成与导入；错误/确认取消后保留当前选择。
  - 生成：按钮 `backup-key-generate`；无论有无当前密钥均先弹确认 `backup-key-generate-confirm-dialog`（`backup-key-generate-cancel`/`backup-key-generate-confirm`）。已有密钥确认文案包含「将生成新的当前主密钥；旧当前密钥会转入历史仅用于解密旧文件；新密钥关闭后只能再次导出查看，请立即安全备份。」；无密钥提示生成后仅结果中显示/关闭后只能导出查看/立即备份。取消零请求。提交后管理区显示 busy：生成/导入/导出/废弃/强制清除/关闭/算法 chips/导入输入全部禁用，当前按钮 spinner+「正在生成…」，防重复；失败留在管理对话框，保留算法选择，内联显示 Core message（只读/管理器未初始化/内部错误等），不打开空 reveal。
  - 导入：多行可粘贴 TextField `backup-key-import-input`（清空错误提示 onChanged、不自动填充/不日志）；按钮 `backup-key-import`；空/空白点击直接内联「请输入要导入的加密密钥」并锁定 `backup-key-import` 零仓库/FFI 调用，不弹确认；非空 trim 后提交（传 trim 后 key，算法按选择）。若当前已有密钥先弹 `backup-key-import-confirm-dialog`（说明旧当前密钥转入历史仅解密旧文件；取消零请求/保留输入）。busy 禁用全部按钮/chips/输入/关闭，显示 spinner+「正在导入…」，防重复；成功清空输入、刷新状态、SnackBar「加密密钥已导入并设为当前密钥」；失败保留管理对话框与原始输入，内联显示 Core message，且把原始/trim 后的输入 key 在错误文案中的出现替换为 `[REDACTED]`（不回显到错误/SnackBar，不写日志）。
  - 导出：按钮 `backup-key-export` 仅 `hasKey && !busy` 可用，否则禁用并提示；点击先弹 `backup-key-export-confirm-dialog`（警示将显示明文主密钥、请防窥屏、仅内存短暂显示、不写盘、关闭后不再显示；取消零请求）。确认后管理区 busy（「正在导出…」+禁用全部，防重复），成功打开 reveal；失败（未配置/读取错误）留在管理对话框内联显示 Core message，不出空白结果；导出本身不改状态。
  - Reveal 明文对话框（`_BackupKeyRevealDialog`，key `backup-key-reveal-dialog`，不可点外部关闭、PopScope 在复制中防返回）：只有该 State 持有 `_key`；由单次 `_RevealSecret` 在 initState 取出并立刻置空 holder；`dispose`/关闭 `_key=null`。标题 `backup-key-reveal-title`：生成为「请立即保存新的加密主密钥」，导出为「当前加密主密钥」；警示 `backup-key-reveal-warning` 明确「请立即复制并妥善保存主密钥；任何人获得该密钥都能解密你的加密备份；此密钥不会再次自动显示。」；内存说明；明文用横向可滚动的 `SelectableText`（key `backup-key-reveal-value`，等宽字体）避免长 key 溢出。按钮 `backup-key-copy`（通过 `appClipboardProvider` 的 `AppClipboard.setText`，不自动复制；每次点击写入内容、可多次复制，显示「正在复制…」防重；成功 SnackBar「密钥已复制到剪贴板」，失败固定提示手动复制，不包含密钥）与 `backup-key-reveal-close`「我已保存，关闭」。关闭后 reveal 路由与明文文本从树中消失；底层管理对话框已通过 controller 展示新状态；再次打开管理对话框不会恢复上次明文/输入。管理器/业务 SnackBar/错误信息均不含明文 key。
  - 废弃：按钮 `backup-key-deprecate` 仅 hasKey&&!busy 可用（危险色；无密钥禁用并提示）；确认 `backup-key-deprecate-dialog`（`backup-key-deprecate-cancel`/`backup-key-deprecate-confirm`）文案「将停用自动备份加密并把当前密钥移入历史；历史密钥保留用于解密旧加密文件；之后加密备份需重新生成或导入密钥。」取消零请求；确认后管理区 busy（「正在废弃…」+全部禁用/防重）；成功 SnackBar「已废弃当前加密密钥，历史密钥已保留用于解密旧文件」，对话框保持打开并刷新为未启用/无当前密钥/—/no-key hint，导出/废弃禁用，生成/导入可用；失败留在管理对话框内联 Core message，状态/按钮恢复。
  - 强制清除：独立危险区始终可见（即使无密钥），按钮 `backup-key-force-delete`；打开 `backup-force-delete-dialog`（`backup-force-delete-warning` 详细警告永久删除当前及所有历史密钥/所有已加密备份文件永远无法解密/不可恢复）；Checkbox `backup-force-delete-ack` 默认未勾，必须勾选后 `backup-force-delete-confirm` 才启用；未勾/取消/关闭不发请求（取消 key `backup-force-delete-cancel`）。确认后该对话框自身显示 loading：`backup-force-delete-confirm` 禁用并显示 spinner+「正在永久清除…」，ack/cancel 禁用、PopScope 禁止返回、防重复；操作在强确认对话框内执行——成功 pop 并由管理页 SnackBar「已永久清除全部加密密钥」，状态刷新为无密钥/未启用；失败保留对话框、勾选状态与 Core 错误 `backup-force-delete-error` / `backup-force-delete-error-text`，busy 复位可重试。管理对话框仍保留，由用户关闭。
  - 所有打开的密钥相关路由使用 RouteSettings 名称并在账号 uid 变化/登出时统一撤销；`BackupKeyDialog` state dispose 清空 import controller 内容/错误/引用，算法选择随新 State 重置。
- 修改 `lib/core/l10n/app_strings.dart`：新增全部中英双语密钥管理标题/状态/算法说明/生成/导入/导出/废弃/危险强确认/警告/复制/成功 toast/错误提示；更新三处 no-key hints。
- 扩展 `integration_test/ffi_data_smoke_test.dart`：真实 FFI smoke 在备份只读检查后新增 `backup is BackupRepository` 与 `importEncryptionKey(key: '', '   ', '\n\t ')` 本地 `invalid_argument`「请输入要导入的加密密钥」零 FFI/不写盘检查（step 4e-a）；**未调用**真实 generate/非空 import/export/delete/force，其他 smoke 保留。
- 修改旧 `test/backup_page_test.dart` 一处无密钥创建提示文案断言：仍断言提示存在且包含「当前尚无备份加密密钥」「管理加密密钥」，仅移除已过时的「本页暂不支持生成」字面；不弱化/删除其它旧断言，旧 841 计数不变。未修改其它旧测试。

### 测试与验证结果（实际执行）
- 新增 `test/backup_keys_repository_test.dart`（**9 passed**）：`BackupKeyMaterial.toString` 永久脱敏/不含明文；algorithm 归一化；FFI generate 默认/别名 AES→null、ChaCha 精确、未知原样、返回明文与空密钥防御/脱敏；FFI import trim、算法、空/空白本地拒绝零 FFI、BridgeError；FFI export 明文/空结果防御/错误；delete/force 独立调用与 BridgeError；Fake 默认 demo key 导出、generate AES/ChaCha 状态/历史/时间/记录、import trim/替换/历史/算法、空 input 无效无记录、delete 废弃保留历史/export 未配置、generate 后保留历史/force 清空、export override、各操作脚本错误状态不变、specific/shared gate 记录后阻断且不提前乐观变更。
- 新增 `test/backup_keys_controller_test.dart`（**7 passed**）：generate 无密钥 AES/第二次 ChaCha 更新状态+manager `encryptionEnabled`、无 loading transition、明文不进入 provider 状态/debug；import trim/算法/历史/状态/manager、空白本地拒绝无仓库调用、错误不变、失败 busy 复位；export 不改状态/不额外刷新、export 错误/未配置错误、delete 成功/失败、force 成功/失败、manager 标志/历史正确；控制器 busy 拒绝 5 个重叠操作、gate 阻断前不乐观/无状态变更、失败后重试；操作成功但状态重读失败不乐观且仍返回 key、之后手动 refresh 权威；stale 事件 silent refresh（加密/manager 双 gate 旧快照）不能回滚新密钥状态且无 loading；provider invalidate 后旧代 completion 不回写/不清新 busy、新 provider 初始重读、手动 refresh 最终一致且无明文泄漏。
- 新增 `test/backup_keys_widget_test.dart`（**12 passed**）：入口/对话框状态（已有密钥 AES/时间/无明文树；无密钥/未知算法原样/—/hint/禁用导出废弃/force 可用）；生成无密钥默认 AES 确认文案/取消零请求/import 与生成确认体区分、gated loading 全禁用/spinner/防重、reveal 标题/警告/明文/多次复制通过 FakeAppClipboard/SnackBar 不含明文、关闭后明文从树消失且状态/面板更新、重开无明文/输入不复原；已有密钥生成确认轮换警示、ChaCha 精确调用、失败保留管理对话框+算法选择+内联 Core 消息且无 reveal、重试成功轮换；导入空/纯空白内联错误零调用不弹确认、已有密钥确认取消保留输入、gated ChaCha 提交 trim/全禁用/防重/成功清空输入+toast+状态/manager 刷新、无密钥直接导入；导入失败保留输入+管理对话框、错误含 key 时被 `[REDACTED]` 去敏、编辑清错、重试成功；导出确认/取消、gated loading/防重、reveal 当前密钥/复制/关闭清空、export 失败内联且不关管理；废弃确认/取消、gated loading、成功无密钥/禁用导出保留历史/toast、失败保留状态与管理；强清除默认未勾/未勾与取消零请求、勾选后 gate loading/禁用/防重、成功清空当前+历史/无密钥状态/面板更新；强清除失败保留对话框+勾选+错误且状态不变、清除错误重试成功；事件 silent refresh 更新打开中的管理对话框且不关闭/无骨架，登出时 reveal+管理/确认路由全部撤销、明文和输入 key 从树消失；手机 400×860 长管理对话框/长生成 key 横向滚动 reveal/复制关闭/废弃确认/强确认不溢出且可用。
- 全量 `flutter test --no-pub`：**869 passed**（上轮旧 **841** 全部通过 + 本轮新增 **28** = repository 9 + controller 7 + widget 12；旧测试仅 1 条无密钥提示文案断言按新文案更新）；`flutter analyze --no-pub`：**No issues found**；`flutter build windows --debug --no-pub`：成功 `√ Built build\windows\x64\runner\Debug\baidupcs_app.exe`（新 FFI bridge 编译通过）；`flutter test integration_test/ffi_data_smoke_test.dart -d windows --no-pub`：**All tests passed**（含 `FFI-DATA step 4e-a: backup key import blank guard (local)`）。

### 边界/未做
- 未在真实登录账号/可写 Core 上调用真实 `generateBackupEncryptionKey`、非空 `importBackupEncryptionKey`、`exportBackupEncryptionKey`、`deleteBackupEncryptionKey`、`forceDeleteBackupEncryptionKey`：smoke 仅验证仓库类型与 import 空/空白本地守卫（零 FFI、不写盘不导出）；真实主密钥生成/落盘/历史轮换/强制删配置/只读拒绝/管理器未初始化后的密钥接口成功路径由 backend 源码确认 + Fake 状态机 + gated Widget/Controller 测试覆盖，不是真实磁盘/账号端到端验证。
- Fake 在内存 `currentKey`/`deprecatedKeys` 保存测试明文并支持 override/gate/error；Fake 不对导入密钥做真实 Base64/长度/算法验证（非空必收，格式错误通过 `importError` 脚本模拟，`importCalls` 仅测试内存记录、绝不写日志/文件）；Fake 的 key 为明显伪造 base64，不代表真实密码学随机性；真实 Core 加密/解密行为未在本任务重新实现或测试。
- UI 明文按设计显示在 import 输入框与 reveal `SelectableText` 中（屏幕截图/无障碍读取由系统/环境管理，UI 不防截屏）；复制写入系统剪贴板后由 OS 管理、不自动清空剪贴板；未做剪贴板自动清除、密码学强度检测或密钥二维码；不自动复制生成/导出密钥。管理对话框/强确认中错误信息不回显 key，import Core 错误中的输入 key 会被替换 `[REDACTED]`；reveal 关闭/dispose、管理 dispose、账号 uid 变化/登出撤销路由清理明文与输入；未测试真实跨账号 window 级切换时 reveal+管理同时打开的竞态（仅 logout 同时打开 tested，账号变化使用同一 uid guard + 既有 Auth invalidation）。
- 若密钥操作已成功但随后状态重读/manager 刷新失败，UI 保留旧权威快照（无乐观伪造），操作结果/key 仍返回；后续依赖 Core 事件或手动刷新。真实 Core 写成功但响应连接断开等网络层歧义未模拟（FFI Core 本地调用）；未知未来算法字符串原样展示/传递，Core 按缺省 AES 处理。
- 未新增依赖（复制沿用 `app/appClipboardProvider`/`FakeAppClipboard`）；未改 backend、`app/rust/**`、`app/lib/src/rust/**`、`app/README` 以外文档、`plan.md`、`docs/**`、`pubspec.yaml`；未 commit、未启动模拟器/Android 构建、未 `flutter clean`；自产临时测试日志已清理。

## Windows 桌面系统通知（最新）

> 状态：**已实现并验证**。任务完成/失败时发送原生 Windows Toast；设置页新增持久化
> 开关（默认开、中英双语）。上一节「二阶段」中的「D. 系统通知（当时跳过）」已被本节取代。
> 旧 731 个测试全部保留通过；新增 78 个测试 → **809 passed**。

### 依赖与平台

- `pubspec.yaml` 新增 `local_notifier: 0.1.6`（pub.dev 最新稳定版；SDK `>=3.0.0 <4.0.0`、
  Flutter `>=3.3.0`，兼容本机 Flutter 3.44.6 / Dart 3.12.2；自动带入 `uuid` 传递依赖）。
  `flutter pub get` 自动更新 `pubspec.lock`、`windows/flutter/generated_plugins.cmake`
  与 `windows/flutter/generated_plugin_registrant.cc`（新增 `local_notifier` /
  `local_notifier_plugin.dll`）。Debug 构建产物确认包含 `local_notifier_plugin.dll`
  （2,260,992 字节）。该插件仅声明 Windows/Linux/macOS 平台，本项目只在 Windows 调用。
- `local_notifier` 的实际 Dart API 是全局实例 `localNotifier.setup(appName: ...)` 与
  `LocalNotification(title: ..., body: ...).show()`（`LocalNotifier.setup` 是实例方法）。

### 模块与挂载（`lib/core/desktop/`）

- **`desktop_notifications.dart`**（纯 Dart，无 Flutter 平台通道）：
  - `DesktopNotificationBuilder.build(CoreEvent, {resolvedName})`：把终态事件映射为
    `DesktopNotification(title, body, category, eventType, taskId)`；非终态/未知/合成
    事件返回 `null`，解析 payload 永不抛异常。
  - `resolveDesktopNotificationName(event, {downloads, uploads, jobs})`：从已加载的任务
    快照按 `id` 取显示名，纯函数可单测。
  - `DesktopNotificationDeduplicator`：正 `seq` 集合 + `category|taskId|eventType`
    两分钟短窗去重（上限各 512）。
  - `DesktopNotificationPlatform` 注入接口（`Future<void> show({title, body})`）、
    `DesktopNotificationController`：订阅事件流、解析、去重、串行 `show`、错误容错。
  - `DesktopNotificationController` 构造参数：`notificationPlatform`、`events`、
    `startEnabled`（默认 true）、`resolvedNameResolver`、`deduplicator`、`onLog`；
    另提供 `setEnabled(bool)`、`isEnabled`、`isDisposed`、`dispose()`（同步置位、取消
    订阅、丢弃排队项）。`dispose` 之后到达的事件永远不再发送。
- **`windows_local_notifications.dart`**：`WindowsLocalNotificationPlatform` 生产实现。
  懒初始化：构造只保存回调，不触平台通道；第一次 `show()` 时才调用
  `localNotifier.setup(appName: 'BaiduPCS')`（`ShortcutPolicy.requireCreate`），成功后
  `_initialized=true` 不再重复 setup；并发首调共享同一个 setup future；setup 失败会向
  调用方抛出（由 controller 吞掉并记录），下一次 show 重试；show 失败同样只向上抛给
  controller。非 Windows（`isWindows` 默认 `!kIsWeb && Platform.isWindows`）直接拒绝、
  不调用 setup/show。`setup`/`show`/`isWindows` 可注入，因此单测不触平台通道。
- **`desktop_notifications_bridge.dart`**：
  - `desktopNotificationPlatformProvider`：默认 `null`；`main()` 仅在
    `desktop != null && core.available`（真实 Windows 桌面壳初始化成功且真实 Core 可用）
    时 override 为 `WindowsLocalNotificationPlatform()`。构造本身不调用 setup；**启动时
    没有任何通知相关的原生调用或阻塞**。
  - `desktopNotificationControllerProvider`（`Provider.autoDispose`）：平台为 null →
    null；`demoDataEnabledProvider == true` → null（即使测试误注入平台，demo/离线回退也
    不启动监听）；否则 watch `coreEventsFeedProvider`、`desktopNotificationsEnabledProvider`
    与可选 `desktopNotificationNameResolverProvider`，创建 controller。
  - 名字解析默认从已加载快照读取：downloads/folder → `transferListProvider(download)` 的
    `TransferTask.name`；upload → `transferListProvider(upload)`；transfer →
    `transferJobsProvider` 的 `TransferJob.displayName`；其它类别返回 null。尚未加载/
    找不到/名字为空 → builder 回退；resolver 抛异常被静默忽略仍通知。
  - 生命周期：`DesktopNotificationsBridge`（零尺寸 Widget）挂在
    `AppShell` 的 `Column` 中（位于 `TaskbarProgressBridge` 之后、`CoreStatusBanner`
    之前），仅 `ref.watch(desktopNotificationControllerProvider)` 保持监听存活。
    - 仅在登录后的 AppShell 活跃时监听；**登出/门禁卸载** → bridge 卸载 →
      autoDispose + `ref.onDispose(controller.dispose)` 取消订阅并丢弃排队通知。
    - **隐藏到托盘**：AppShell 仍挂载，监听继续，通知照常发送。
    - **真正退出**：provider 创建 controller 后把它注册到
      `DesktopShellController.attachDesktopNotifications`；
      `DesktopShellController.exitApplication()` 在销毁窗口前调用
      `notifications.dispose()` 并清空引用，关闭阶段迟到的事件不会再弹；切换设置重建
      controller 时旧 controller 通过 `detachDesktopNotifications` 只解绑自己。
    - **设置开关**：provider watch 持久化偏好；切换 false/true 时重建 controller（旧
      controller dispose 取消旧订阅，新 controller 以新 enabled 状态重新订阅）；已经
      排队但未发送的通知在 `_deliver` 检查 `enabled` 后跳过，重新打开后后续事件立即生效。
- **`main.dart`**：Core 启动之后创建 `DesktopNotificationPlatform? desktopNotifications`
  = `WindowsLocalNotificationPlatform()`（仅 `desktop != null && core.available`），并在
  `ProviderScope.overrides` 中 override `desktopNotificationPlatformProvider`；其它
  平台/demo/失败为 null。未在 `main` 调用任何 setup；没有新增 FFI。
- **`app/lib/app/shell/app_shell.dart`**：新增 `const DesktopNotificationsBridge()`。

### 事件映射（按真实 Rust 事件类型与 payload）

真实 `payload_json` 为 `serde_json::to_string(TaskEvent)`：外层
`{"category":"<类别>","event":{...}}`，内层为各事件枚举字段；`download/folder/upload/
transfer/backup` 的内层带 `"event_type":"<事件名>"`，`share_sync` 的内层带
`"type":"<事件名>"`（见 `backend/src/server/events/types.rs`、
`backend/src/share_sync/events.rs`、`app/rust/src/api/core_api.rs::subscribe_core_events`）。
实际 `CoreEventDto.event_type` 来自 `TaskEvent::event_type()` / `ShareSyncEvent::event_type_name()`。

| 类别（`category`） | `event_type` | 通知标题 | 正文 / 规则 |
| --- | --- | --- | --- |
| `download` | `completed` | 下载完成 | 名称；**仅当 `group_id` 为空/缺省且 `is_backup != true`**（文件夹子任务、备份子下载由各自汇总事件负责） |
| `download` | `failed` | 下载失败 | 名称 + `错误：<error>`；同上过滤 `group_id` / `is_backup` |
| `folder` | `completed` | 文件夹下载完成 | 名称（来自 downloads 快照的文件夹任务名） |
| `folder` | `failed` | 文件夹下载失败 | 名称 + `错误：<error>` |
| `upload` | `completed` | 上传完成 | 名称；`is_backup == true` 时忽略（备份任务由 `backup` 事件汇总）；`is_rapid_upload` 不改变标题（仍由 `completed` 覆盖） |
| `upload` | `failed` | 上传失败 | 名称 + `错误：<error>`；`is_backup == true` 忽略 |
| `backup` | `completed` | 自动备份完成 | 名称 +（若 payload 提供计数）`成功 S 个，失败 F 个，跳过 K 个`；**显式 `success_count == 0 && failed_count == 0` 的空轮不通知**（与后端通知分类器一致，避免监听/轮询空转刷屏；计数缺失时仍通知） |
| `backup` | `failed` | 自动备份失败 | 名称 + `错误：<error>` |
| `transfer` | `completed` | 转存完成 | 名称（来自 `transferJobsProvider` 的 `displayName`） |
| `transfer` | `failed` | 转存失败 | 名称 + `错误：<error>` |
| `share_sync` | `run_completed` | 分享同步完成 | 名称 +（若提供计数）`新增 A 个，修改 M 个，删除 R 个`，`failed > 0` 时追加 `，失败 F 个` |
| `share_sync` | `run_failed` | 分享同步失败 | 名称 + `错误：<error>`（`reason` 仅作错误分类码，不替代 error 文案） |
| `share_sync` | `run_cancelled` | 分享同步已取消 | 名称 + `本次同步已取消` |

**绝不通知**（builder 返回 `null`，测试逐项覆盖）：所有 `progress` / `status_changed`
（即使 `new_status` 为 `completed/failed`）/ `paused` / `resumed` / `deleted` /
`created` / `skipped` / `decrypt_progress` / `decrypt_completed` / `encrypt_progress` /
`encrypt_completed`；`folder/scan_completed`；`backup/cancelled`、`backup/file_*`、
`backup/scan_*`；`share_sync/item_status_changed`、`item_progress`、`item_scheduled`、
`run_started`、`scan_progress`、`diff_detected`、订阅级事件；`cloud_dl`、`scan`、`account`、
`core` 等其它类别；`core/heartbeat`、`core/lagged`、`core/resync`（合成/心跳/落后通知
永不触发，重连后只等真实终态事件）。普通传输取消（下载/上传无 `cancelled` 事件；备份
`cancelled` 被忽略）**不发通知**；仅分享同步 `run_cancelled` 按需求作为独立“已取消”
提醒。自动备份与普通下载/上传的备份子任务不重复提醒。

**正文提取与截断**：

- 名称优先级：`resolvedName`（快照查询）→ payload 名称字段 → 任务 ID 回退。识别的
  payload 名称键（按序）：`fileName`、`file_name`、`name`、`config_name`、
  `subscription_name`、`subscriptionName`、`original_filename`、`remote_path`、
  `remotePath`、`local_path`、`localPath`、`path`。实际终态事件的 payload 通常仅含
  `task_id/folder_id`、计数、时间与 `error`；因此下载/上传/文件夹下载/转存通常由快照
  提供文件/文件夹/任务名。任务 ID 回退：`任务 <taskId 前 8 个字符>`（不足 8 位则完整；
  外层 `taskId` 为空时尝试内层 `task_id/folder_id/subscription_id/run_id`；仍为空则
  `任务`）。备份与分享同步终态 payload 不含名称，通常显示 `任务 <id前8位>`（若未来
  payload 带名称字段会自动使用）。快照名缺失不会阻止通知。
- 错误优先级：`error` → `error_message` → `message`；空白折叠为单个空格并 trim；
  缺失/非字符串/空 → `未知错误`。失败正文形如 `名称\n错误：错误消息`。
- 截断：名称最多 **80** 码元、错误消息最多 **160** 码元、整条正文最多 **200** 码元，
  超出以单个 `…`（U+2026）结尾；短文本（含中文/emoji）原样保留。换行仅为正文内部的
  `\n` 分隔。
- 去重：`DesktopNotificationDeduplicator` 对 `seq > 0` 记住最近 512 个序号（相同 seq
  无论任务/类别只通知一次）；并对 `category|taskId|eventType`（taskId trim）记 2 分钟
  短窗（最多 512 条），同一完成/失败事件在重连/resync 后以新序号重放也不会重复弹；
  不同任务、不同事件类型（如先失败后重试完成）彼此独立；2 分钟窗口到期后允许同一任务
  再次完成/失败（如重试后的新终态）通知一次；`seq <= 0` 的终态事件仅按键去重。
- 错误容错：`show()`（包括首次 setup）同步/异步抛错均被 controller 捕获吞掉；同一失败
  连续期间只记录一条日志（`debugPrint('[notifications] ...')`），后续成功会复位该
  latch，再失败会重新记录一次；不向 UI/任务/事件流抛异常。事件流 `onError` 同样记录且
  不中断后续；resolver 异常静默回退。

### 设置与持久化

- `AppPreferences` 新增 `desktopNotificationsEnabled`（默认 `true`）；JSON 键
  `desktopNotificationsEnabled`；旧 JSON 缺字段或字段非 `bool` 都回退 `true`；参与
  `copyWith`/`==`/`hashCode`。与主题/语言/`closeToTray`/`launchAtStartup` 一起保存在
  `FileSettingsStore` 的 `%APPDATA%\com.baidupcs\BaiduPCS\ui_preferences.json`（不是
  `window_state.json`）。旧偏好文件无需迁移。
- `PreferencesController.setDesktopNotificationsEnabled(bool)`：
  `_persist` 先立即更新内存 state（`desktopNotificationsEnabledProvider` 同步变化），
  再 `await store.save(next)`；相同值 no-op。写入失败时 state 保留用户选择（内存中生效），
  异常向调用方传播供 UI 提示。`FileSettingsStore.save` 继续吞掉文件错误（沿用现有模式）；
  `load` 对缺失/损坏/非 Map JSON/字段类型错误回退默认（通知开）。
- 设置页 `桌面` 分区新增第三行（`_SettingsDesktopSection`，仅注入
  `DesktopShellController` 时渲染，与现有桌面项同风格/同卡片）：
  - `Switch` key：`settings-desktop-notifications`；图标 `Icons.notifications_active_outlined`。
  - 文案（`app_strings.dart`）：标题中文「任务完成或失败时显示系统通知」/ 英文
    `Show system notifications when tasks finish or fail`；并有中英说明与保存失败提示。
  - 切换即时持久化；`desktopNotificationControllerProvider` watch 该偏好，所以关闭后
    立即不再发送、重新开启后后续终态事件立即恢复，无需重启/重挂页面；重启后保留。
  - 若注入的 store 抛错：开关保持新值（已在内存生效），设置页显示 SnackBar
    `系统通知设置已在本次运行中生效，但无法保存，重启后可能需要重新设置。`
    （生产 `FileSettingsStore` 吞错不会触发此提示；这是显式失败 store 的降级路径）。
  - 无桌面 controller（旧测试默认、Android/Web、桌面初始化失败、demo）→ 整个桌面分区
    不渲染，通知开关不出现；`desktopNotificationPlatformProvider`/controller 为 null，
    不触平台通道。

### 真实平台行为、原生冒烟与边界

- **真实原生冒烟**：新增 `integration_test/desktop_notifications_smoke_test.dart`，使用生产
  `WindowsLocalNotificationPlatform()`（默认 `appName: 'BaiduPCS'`）在真实 Windows 上：
  1. 构造后 `isInitialized == false`（未 setup）；
  2. `await platform.show(title: '下载完成', body: '桌面通知冒烟测试 · 冒烟测试文件.bin')`
     完成且 `isInitialized == true`；随后断言
     `%APPDATA%\Microsoft\Windows\Start Menu\Programs\BaiduPCS.lnk` 存在（WinToast 在
     native `setup` 中创建并指向当前测试 exe，证明真实插件/native setup 已执行）；
  3. 第二次 `show(title: '上传失败', body: '...\n错误：模拟网络超时')` 完成（不重复
     setup）；等待 3s 让系统处理。
- **实测**：`flutter test integration_test/desktop_notifications_smoke_test.dart -d windows --no-pub`
  → **1 passed**（3s；退出码 0）。测试运行期间 Windows 为 AUMID `BaiduPCS` 写入/更新了
  `HKCU\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\BaiduPCS`
  （观察到 `LastNotificationAddedTime` 对应当次冒烟时刻 `2026-12-19 02:08:14`，
  `PeriodicNotificationCount = 6`），进一步表明原生 Toast 已提交给 Windows 通知平台。
- **验证程度与边界（如实说明）**：
  - 自动化证明了：真实插件加载/注册、`localNotifier.setup` 成功执行并创建 WinToast
    AUMID 快捷方式、`LocalNotification.show()` 两次真实平台调用无异常、Windows 通知
    平台记录了该 AUMID 的通知；以及 controller/偏好/桥接在假平台与假事件源下的全部行为。
  - 本机自动截屏（18 帧/约 4 秒）未捕获到屏幕右上角弹出横幅（可能受专注助手/通知横幅
    策略/前台应用抑制影响），因此**不宣称已自动验证肉眼可见的 Toast 横幅**；需按下方
    手工步骤在有桌面会话且允许通知的环境确认视觉呈现。
  - 未在真实登录账号下触发真实 Core 终态任务事件到 Toast 的端到端（无登录凭据/避免
    产生真实下载/上传）；该链路通过真实 `CoreEventsFeed` + `FakeCoreEventsSource` 在
    Widget 测试中覆盖事件→controller→假平台，并以真实平台冒烟覆盖平台侧。 
  - `local_notifier` 的插件在 `show` 后不暴露 WinToast 的真实展示失败（即使
    `showToast` 返回失败，原生层仍 `Success(true)`）；所以平台调用成功 ≠ 系统权限一定
    允许展示。Windows 通知权限关闭、专注助手/勿扰开启、组策略禁用通知、或缺少交互式
    桌面会话时，Windows 可能不显示或只静默写入操作中心，这是系统行为，不是应用异常。
  - `local_notifier` 的 WinToast 默认 `ShortcutPolicy.requireCreate` 会在首次成功 setup
    时创建/校验当前用户开始菜单的 `BaiduPCS.lnk`（指向运行中的 exe）作为 Toast 的
    AUMID 身份。打包安装后，该快捷方式独立于 Inno 的 `BaiduPCS` 程序组；安装器
    `[UninstallDelete]` 已在卸载时清理 `{userprograms}\BaiduPCS.lnk`。运行 Debug/测试
    构建时可能在开始菜单生成指向开发构建的该快捷方式（本轮冒烟后已清理）。
  - 未实现：自定义声音/静音（`LocalNotification.silent` 默认 false，走系统默认提示音）、
    Toast 操作按钮、点击 Toast 跳转/激活窗口、通知设置页跳转、通知历史中心、分组/
    摘要/勿扰时段、通知失败重试队列/持久化；不通知离线下载、扫描、分享创建等非映射
    事件；不做系统级免打扰控制。分享同步仅 run 级提醒，不提醒单个子项。

### Release 与安装包（本轮重编并验证）

- `flutter build windows --release --no-pub` → 成功（增量 47.1s）。Release 产物包含
  `local_notifier_plugin.dll`（**165,376 字节**，release 体积；Debug 版为 2,260,992 字节）
  与更新后的插件注册。
- `powershell -ExecutionPolicy Bypass -File installer\build_installer.ps1 -SkipReleaseBuild`
  → ISCC 成功（11.6s），新安装包：
  `app/build/installer/BaiduPCS-Setup-1.0.0.exe`，**20,654,054 字节（19.7 MB）**，
  FileVersionRaw/ProductVersionRaw `1.0.0.0`，SHA256
  `5D6E31F75FE99AFBA61BEE15D76AA11411377E2C787F51C9DCE96F6AAA3EEFEE`
  （取代此前不含通知功能的旧构建，旧构建的大小/哈希记录见上文「二阶段」；新包包含
  `local_notifier_plugin.dll`，卸载器额外清理 WinToast 运行时生成的
  `{userprograms}\BaiduPCS.lnk`）。
- **真实静默安装/启动/卸载复验（2026-12-19，临时目录 `D:\TempReal\BaiduPCSTest`）**：
  - 静默安装（`/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /DIR=...`）退出码 0；安装目录含
    `local_notifier_plugin.dll`（165,376 字节）、其余插件 DLL/License/数据文件。
  - 启动安装后的 Release exe：主窗口可见，标题 `BaiduPCS`，窗口类
    `FLUTTER_RUNNER_WIN32_WINDOW`，物理 rect `214,46,1280×820`（150% DPI 逻辑 1280×820）；
    启动后**未创建** `%APPDATA%\Microsoft\Windows\Start Menu\Programs\BaiduPCS.lnk`
    （证明通知平台构造/应用启动不调用 setup，懒初始化成立）；托盘退出菜单命令
    （`WM_COMMAND 1026`）后退出码 0，无残留进程。
  - 卸载器复验：预置一个模拟 WinToast 运行时快捷方式的 `Programs\BaiduPCS.lnk` 标记，
    静默卸载退出码 0 后：安装目录移除，开始菜单 `BaiduPCS` 项 0、该 AUMID 快捷方式标记
    已被删除、无残留应用进程；清理了本次冒烟生成的 `window_state.json`
    （`%APPDATA%\com.baidupcs\BaiduPCS` 仅保留既有 `core`）。
  - 边界：仍未在干净虚拟机/其他 Windows 版本验证安装或升级覆盖；安装包未做代码签名。

### 手工验证步骤（桌面系统通知）

1. 启动真实桌面应用（`cd app && flutter run -d windows` 或已安装 Release），登录并
   确认 Windows「设置 → 系统 → 通知」允许 BaiduPCS/当前桌面横幅且关闭专注助手。
2. 开始一个普通文件下载并等待完成 → 出现标题「下载完成」、正文含文件名（来自下载
   列表）的 Windows Toast；开始一个上传并等待完成/失败 → 「上传完成/上传失败」；
   文件夹下载完成/失败 → 「文件夹下载完成/文件夹下载失败」；转存/自动备份/分享同步
   按上表验证；进行中/暂停/删除不应产生 Toast。
3. 保持任务运行，点击窗口关闭按钮隐藏到托盘；任务在后台完成 → 仍应出现 Toast。
4. 设置 → 桌面：关闭「任务完成或失败时显示系统通知」→ 该开关切换且
   `%APPDATA%\com.baidupcs\BaiduPCS\ui_preferences.json` 的
   `desktopNotificationsEnabled` 变为 `false`；再完成一个任务 → 无 Toast（其他任务
   照常运行）；重新打开 → 新完成的任务立即恢复 Toast。
5. 关闭后重启应用：设置仍为关闭；在文件中改回开启并重启：仍为开启。损坏偏好文件
   会回退为默认开启。托盘菜单「退出应用」后不再有通知；重新打开应用并登录新会话后
   正常恢复。
6. 如需原生冒烟复跑（会创建指向 Debug 测试 exe 的开始菜单 `BaiduPCS.lnk`，结束后
   手动清理该快捷方式及测试生成的 `HKCU\...\Notifications\Settings\BaiduPCS`）：
   ```powershell
   cd app
   flutter test integration_test/desktop_notifications_smoke_test.dart -d windows --no-pub
   ```
   Windows 原生 Toast 无法在纯 headless 单元测试里断言视觉横幅；以手工步骤 2 为准。

### 本轮改动文件与测试证据

- 新增：`lib/core/desktop/desktop_notifications.dart`、
  `lib/core/desktop/windows_local_notifications.dart`、
  `lib/core/desktop/desktop_notifications_bridge.dart`、
  `test/desktop_notifications_test.dart`（48）、
  `test/desktop_notification_preferences_test.dart`（15）、
  `test/desktop_notification_settings_test.dart`（6）、
  `test/desktop_notifications_bridge_test.dart`（9）、
  `integration_test/desktop_notifications_smoke_test.dart`（1）。
- 修改：`pubspec.yaml`/`pubspec.lock`（`local_notifier 0.1.6` + `uuid`）、
  `windows/flutter/generated_plugins.cmake`、
  `windows/flutter/generated_plugin_registrant.cc`（pub 生成）、
  `lib/core/settings/app_preferences.dart`、`lib/core/settings/preferences_controller.dart`、
  `lib/core/desktop/desktop_shell_controller.dart`（exit 清理通知 listener）、
  `lib/main.dart`、`lib/app/shell/app_shell.dart`、`lib/core/l10n/app_strings.dart`、
  `lib/features/settings/settings_page.dart`、`installer/baidupcs.iss`
  （卸载删除 WinToast AUMID 快捷方式）、`installer/build_installer.ps1`（必需 DLL 增加
  `local_notifier_plugin.dll`）、`README.md`。
- 测试结果（本轮实测）：
  - `flutter analyze --no-pub` → **No issues found!**
  - `flutter test --no-pub` → **809 passed**（原 731 全部保留，未改旧断言；新增 78 =
    通知纯逻辑/controller/平台 48 + 偏好存储 15 + 设置 UI 6 + 整应用 bridge 9）；
  - `flutter build windows --debug --no-pub` → 成功，Debug 产物含 `local_notifier_plugin.dll`；
    `flutter build windows --release --no-pub` → 成功（47.1s），重编的 Inno 安装包含
    `local_notifier_plugin.dll` 并已通过静默安装/启动/卸载复验（见上一小节）；
  - 六项 Windows 集成冒烟全部通过（各 1 passed，退出码 0）：`core_smoke_test.dart`、
    `ffi_auth_smoke_test.dart`、`ffi_data_smoke_test.dart`（要求保持不变通过）、
    `ffi_events_smoke_test.dart`、`taskbar_progress_smoke_test.dart`、
    `desktop_notifications_smoke_test.dart`；后两项为原生任务栏进度与真实 Toast 平台。
  - 冒烟后清理：开始菜单 `BaiduPCS.lnk`、`HKCU\...\Notifications\Settings\BaiduPCS`
    测试键、`ToastNotificationManager.History.Clear('BaiduPCS')` 清空测试通知历史；
    `%APPDATA%\com.baidupcs\BaiduPCS` 仅保留既有 `core`；无残留应用/测试进程。
  - 未 commit、未 `flutter clean`、未启 Android 模拟器、未改 `app/rust/**`、`backend/**`、
    `app/lib/src/rust/**`、`plan.md`、`docs/**`。

## 分享同步高级轮询与过滤规则（最新）：四模式 poll_config + 六类过滤规则 + Cron 预览

### 实际改动文件
- `lib/data/models.dart`：`ShareSyncSubscriptionPatch` 新增可选 `includePaths`、`excludePatterns`、`excludeRegexPatterns`、`includePatterns`、`includeRegexPatterns`、`excludePaths`（`List<String>?`；`null` = 未改动不发送，显式 `[]` = 发送空数组清空）；`isEmpty` 计入这六个字段。`ShareSyncSubscription` 已有六列表及 `includeRuleCount`/`excludeRuleCount`；`ShareSyncPollConfig` 已有 `enabled/mode/rawMode/intervalSecs/scheduleHour/scheduleMinute/cronExpr/rawMap`。无新模型/依赖。
- `lib/data/repositories.dart`：`ShareSyncRepository.createSubscription` 新增可选 `pollConfig`、六个 `List<String>?` 过滤参数；保留旧 `pollIntervalSecs` 兼容参数。`updateSubscription(id, ShareSyncSubscriptionPatch)` 合约不变。
- `lib/data/ffi/ffi_share_sync_repository.dart`：
  - 新增 `_putCreateFilter`：非空过滤列表原样发送对应 wire 字段；`null`/空列表在创建时省略（Core 默认空）。
  - 新增 `_putPatchFilter`：`null` 不写 key（Core 保留原值）；显式 `[]` 写 `[]`（清空）；非空列表原样发送（不 trim/不重排，保留正则/路径语义）。
  - `_pollToMap` 输出完整四模式结构，保留 `rawMap` 中未知额外字段并覆盖同名已知字段；本地 `invalid_argument` 防御：interval 模式 `interval_secs < 600`、scheduled `schedule_hour` 不在 0–23、`schedule_minute` 不在 0–59、cron 模式表达式 trim 后为空；cron_expr trim 后发送。所有字段/错误仍经 `guardFfi` 透传。
  - `createSubscription` 优先使用 `pollConfig`（完整 `_pollToMap`）；未给 `pollConfig` 时旧 `pollIntervalSecs` 继续发送 `{enabled:true, mode:'interval', interval_secs:N}`；`updateSubscription` 将六列表与 `poll_config` 等字段按显式非 null 写入 request。
- `lib/data/fake_share_sync_repository.dart`：
  - `FakeCreateShareSyncCall` 增加 `pollConfig` 与六个列表记录；`createSubscription` 支持新参数并写入创建模型的字段/`rawMap`；新增 `createGate`（在 latency 之后、错误检查/状态修改之前等待，确定性测试 loading 且零 Timer）；仍保留旧 `pollIntervalSecs` 行为。Fake 本地验证 poll 字段（interval<600、scheduled 时分越界、cron 空表达式）抛 `invalid_argument`。
  - `updateSubscription` 按 patch 应用/清空六个列表与完整 `pollConfig`；未提供字段保持原值；`ShareSyncSubscription.copyWith` 保留未知顶层 `rawMap` 字段；`pollConfig.rawMap` 未知额外字段随传入 poll 保留。
  - 新增 `previewCronGate`、FIFO `cronPreviewResults`（优先于 `cronPreviewOverride`/内置启发式）；`previewCron` 记录 `previewCronCalls` 与 `previewCronHistory(expr,count)`，保留 `previewCronError` 透传；内置 `* * * * *` 过频错误改为包含「至少需要 10 分钟（600 秒）」且 `nextRuns` 为空；内置合法 `*/10 * * * *` 返回 3/请求条数下次运行（测试可注入 override/队列）。Fake `_wait()` 在 `latency == Duration.zero` 时不创建 Timer。
- `lib/features/share_sync/share_sync_controller.dart`：`createSubscription` 透传 `pollConfig` 与六列表参数（旧 `pollIntervalSecs` 保留）。
- `lib/features/share_sync/share_sync_advanced_fields.dart`（新）：
  - 通用 `ShareSyncAdvancedDraft`（ChangeNotifier，管理控制器与预览状态）+ `ShareSyncAdvancedFields`（创建/编辑共用 UI）。
  - `ShareSyncFilterField` 六字段及 wire/keyslug 映射；`parseShareSyncRuleLines`：按 `\n` 分行，每行 trim，忽略空白行，按首次出现去重保序；不做路径/通配符/正则重写。
  - `shareSyncFormatPollSummary`（页面卡片、编辑摘要、编辑预填共用；scheduled 缺省时分按 Core 默认 `03:00`，interval 分钟/秒，cron 显示表达式，disabled/未启用显示关闭，未知 raw 原样）与 `shareSyncFormatUtcOffset`（`UTC+HH:MM` / `UTC-HH:MM`）。
  - 编辑预填：四模式基于 `pollConfig.enabled/mode`（enabled=false 或 mode=disabled → Disabled；未知 mode 按 Disabled 安全默认并显示说明）；interval/hour/minute/cron 值合法则预填，异常回退安全默认（interval<600→1800、非法 hour→3、非法 minute→0、空/缺失 cron→示例 `*/10 * * * *`）；原六列表按行预填（保留已有文本内容）。
  - 本地校验与构建：interval 正整数且 ≥600；scheduled hour 0–23 整数、minute 0–59 整数；cron 空表达式本地阻止（不调用预览）；预览/Core 语法及最小间隔错误内联显示并可重试。`buildPollConfig()` 按当前模式构建只含相关可选字段的完整 PollConfig，并携带原 poll 的 `rawMap`（供 `_pollToMap` 保留未知额外字段）。`pollChanged` 仅当模式/interval/hour/minute/cron 文本相较于预填安全快照有变化；`filterChanged` 比较输入文本与原始预填文本，任何编辑（含去重/trim/清空）才发送该列表；清空为显式 `[]`。
  - Cron 预览状态：`ensureCronPreview(force, errorMessage)` 调用仓库 `previewCron(trim(expr), count:3)`；按表达式缓存结果（valid/invalid），并发同表达式复用 in-flight future，表达式文本变化立即失效缓存/忽略迟到响应；`force` 供显式按钮重新请求；预览异常转为内联文案并允许重试；`cronPreviewErrorText` 取 `result.error`（valid=false）或异常文案；`dispose` 递增序号并禁止迟到通知/响应写状态。
  - `ShareSyncAdvancedFields` UI：四模式 ChoiceChip、按模式显示 interval/hours/minutes/cron 输入（均 `enabled: !submitting`）；Cron 预览按钮+loading 行+结果卡片（description、服务器本地时区 offset、nextRuns 逐条等宽文本）或内联错误；Disabled 说明；高级过滤折叠区（默认收起、标题+「已配置 N 条规则」摘要、展开/收起、六多行输入、语法说明、行计数 helper、busy 时 toggle/输入禁用）；编辑态显示当前摘要与「仅改动才发送完整 poll_config」说明。无 debounce Timer、无客户端 cron/regex 引擎。
- `lib/features/share_sync/share_sync_create_dialog.dart`：接入共享 Draft；提交前校验基础字段+轮询本地校验；选择 Cron 时提交先自动 `ensureCronPreview`（loading/busy 防重、invalid/异常阻止提交并内联错误、不创建空结果）；通过后发送 `pollConfig` 与六个过滤参数（空列表传 null → 省略）；失败保留全部输入/模式/过滤展开与预览错误，可重试；旧名称/链接/密码/目标/冲突策略/删除缺失 keys 保持。
- `lib/features/share_sync/share_sync_edit_dialog.dart`：接入共享 Draft；四模式（含原 scheduled/cron/disabled/程序异常的 poll）均可编辑；保存前仅本地校验发生改动的轮询字段（未改轮询时即使原 cron 未预览/异常也可改其它字段保存）；Cron 改动时提交先自动预览，invalid/异常不改状态且保留草稿/展开/输入；`_hasChanges` 计入 `pollChanged || filterChanged`，只有改动列表/轮询才进入 patch（六列表 null 不发/清空 `[]`/改动发送；轮询未改 `pollConfig=null`）；保留既有名称、提取码保留/替换/清除、单目标编辑/多目标只读、冲突策略/删除缺失仅改动、分享链接只读、loading 防重、事件延迟/失败内联等行为。
- `lib/features/share_sync/share_sync_page.dart`：卡片轮询摘要改用 `shareSyncFormatPollSummary`（修复 scheduled 缺省时分为 Core 默认 03:00；覆盖 interval 分钟/秒、scheduled、cron、disabled、unknown raw）；过滤统计继续显示 `包含规则 N 条 · 排除规则 M 条`，随保存后的新模型重算（六列表合计）。
- `lib/core/l10n/app_strings.dart`：新增中英双语高级轮询/过滤字符串（轮询模式、各模式 helper/错误、Cron 校验按钮/loading/描述/下次运行/时区、Disabled/异常说明、过滤标题/摘要/说明/六字段 label+hint/语法注）；更新 create 副标题/成功提示/默认说明与 poll 标签提示。
- 测试：新增 `test/share_sync_advanced_repository_test.dart`、`test/share_sync_advanced_page_test.dart`；最小更新旧 `test/share_sync_page_test.dart`、`test/share_sync_edit_page_test.dart`（详见下）；`integration_test/ffi_data_smoke_test.dart` 未改（用真实 Core `previewCron` 只读输出验证）。

### Core / FFI 语义确认（只读 backend / 生成绑定）
- `backend/src/share_sync/types.rs::PollMode`：`#[serde(rename_all="snake_case")]` + 各 variant alias，wire 值为 `interval`、`scheduled`、`cron`、`disabled`；UI 发送这些精确 wire 值。
- `backend/src/share_sync/config.rs::PollConfig`：字段 `enabled`（default true）、`mode`（default Interval）、`interval_secs`（default 1800）、`schedule_hour`/`schedule_minute`/`cron_expr`（`Option`，default None）；`MIN_POLL_INTERVAL_SECS=600`。
- `ShareSubscription::validate`：interval 模式下 `interval_secs < 600` 报错 `轮询间隔不能小于 600 秒（10 分钟）`（按 mode 判断，即使 enabled=false）；`schedule_hour` 若存在必须 ≤23、`schedule_minute` 若存在必须 ≤59（对所有模式，若残留可选字段）；cron 模式去空白后的 `cron_expr` 必须非空并通过 `parse_poll_cron`（`CronSchedule::parse` + `check_min_gap(600)`）；错误由 create/update 包装为 `invalid_argument`。
- `CreateShareSubscriptionRequest`：六过滤字段为 `Vec<String>`（缺省空）；`poll_config: Option<PollConfig>`；`UpdateShareSubscriptionRequest`：六过滤字段 `Option<Vec<String>>`，`#[serde(default)]` 缺失=保留原值，显式 `[]`=清空；`poll_config: Option<PollConfig>` 缺失=保留原配置，提供则整体替换 `PollConfig`。Core `update_subscription` 对 `Option` 逐字段应用，未提供 key 不改变原值，因此 UI 只发送实际改动字段符合语义。
- `core/share_sync.rs::preview_cron` / 真实 smoke：纯本地按 `chrono::Local::now()`（服务器/本机本地时区）解析；返回 `valid`、`description`、`error`、`next_runs`（`%Y-%m-%d %H:%M` 字符串）、`utc_offset_minutes`。语法或最小间隔错误通过 `valid=false + error` 响应（非 CoreException）；即使过频仍计算 `next_runs`（Core 响应保留；UI 在 valid=false 时只显示错误并阻止提交，valid=true 才展示 description/nextRuns）。本轮 smoke 实测 `*/10 * * * *` valid=true（offset=480，nextRuns 三条）、`* * * * *` valid=false error「触发过于频繁：00:00 与 00:01 仅相隔 1 分钟，两次检查之间至少需要 10 分钟」且 nextRuns 仍三条。
- `backend/src/share_sync/exclusion.rs`：glob 规则整条路径匹配、默认区分大小写；`*` 任意字符可跨 `/`、`?` 单字符、其余字面量；正则为 Rust `regex` 语法且由 Core `^(?:pattern)$` 整条路径锚定，无 lookaround/反向引用；正则限 64 条/单条 1024 字节/总 32768 字节，按列表校验编译。精确路径（`exclude_paths`/`include_paths`）为相对分享根字面路径，不做通配符展开或额外规范化；排除目录命中时整棵子树（含祖先路径匹配）由 Core 执行。`validate()` 对 include/exclude 的 glob+regex 校验，错误（如前缀「包含规则：…」「排除规则：…」）经仓库/UI 内联显示；UI 无正则编译依赖，不擅自判语法。
- 未改 `app/lib/src/rust/**` 生成绑定/后端；`FfiShareSyncRepository.previewCron` 沿用 `guardFfi` + `parseShareSyncCronPreviewJson`，`previewShareSyncCronJson` 已存在。

### `poll_config` 实际 JSON 形状与预填/发送规则
- Interval：`{"enabled":true,"mode":"interval","interval_secs":<整数≥600>}`（UI 默认 1800；无 schedule/cron 字段）。
- Scheduled：`{"enabled":true,"mode":"scheduled","interval_secs":<保留合法值否则1800>,"schedule_hour":<0–23>,"schedule_minute":<0–59>}`（无 cron_expr；创建默认 03:30，既有缺失时分按 Core 默认 03:00 显示、编辑未动不发）。
- Cron：`{"enabled":true,"mode":"cron","interval_secs":<保留合法值否则1800>,"cron_expr":"<trim 后表达式>"}`（无 schedule 字段；创建默认示例 `*/10 * * * *`）。
- Disabled：`{"enabled":false,"mode":"disabled","interval_secs":<保留合法值否则1800>}`（无 schedule/cron 可选字段；即使原 interval 输入曾无效也不阻止禁用模式提交，按 1800 兜底；不自动轮询，仍可手动触发同步）。
- 未知额外字段：`ShareSyncPollConfig.rawMap` 中不属于已知 key 的字段在 `_pollToMap` 中保留原值/类型；同名已知字段（enabled/mode/interval_secs/schedule_hour/schedule_minute/cron_expr）始终由当前表单值覆盖，避免 raw 旧值劫持新配置。编辑切模式/改时间/Cron/禁用均发送完整新配置并保留未知额外字段。PATCH 中未改动轮询时 `poll_config` 完全省略，Core 保留原 `enabled/mode/raw`（包括旧 `enabled=false,mode=interval` 或未知 mode）。
- 异常/缺失轮询：未知 mode 或 `enabled=false`（含旧 disabled interval）显示为 Disabled 并给出异常说明；原 `mode=enabled` 但 interval<600、scheduleHour 越界、cron_expr 空等按安全默认显示并提示；仅保存其它字段不重写原 poll_config；用户改动任何轮询字段/选项后以完整有效新配置替换（raw 额外字段继续保留）。缺失 scheduled 时分显示 03:00（Core 缺省），卡片摘要同样显示「轮询：每天 03:00」；创建 Scheduled 默认 03:30。
- 过滤创建/更新：
  - 创建：六个解析后非空列表发送精确 wire key 与规范数组（trim/去空白/去重保序后的文本）；空/全空白列表不发送对应 key（由 Core 默认空）。
  - 更新：未修改输入文本 → 对应 patch 字段 `null` → request 不含该 key；修改后非空 → 发送规范化数组；清空/全空白 → 显式发送 `[]` 清空 Core 原规则；仅修改的列表进入 patch。六个 wire key：`include_paths`、`include_patterns`、`include_regex_patterns`、`exclude_patterns`、`exclude_regex_patterns`、`exclude_paths`。创建/编辑任何 Core 校验/保存失败都保留输入、展开状态和未保存草稿；取消零请求。
  - 顶层未知 raw：`ShareSyncSubscription.rawMap` 的未知顶层字段在 Fake update 中保留；FFI 部分更新请求不发送未知顶层字段（Core 保留原文档），`poll_config` 内未知字段如上述显式 round-trip。旧测试仍断言未知顶层字段不进入 request。

### Cron 预览流程与错误策略
- UI 不引入 debounce/定时器：用户可点「校验下次运行」（显式 `force:true`）随时预览；直接提交时若当前 cron 表达式尚无有效缓存（未预览/已编辑/上次失败）自动先调用一次 `previewCron(expr, count:3)`；`valid=false` 的缓存结果阻止再次请求并继续内联显示 Core `error`；编辑表达式立即清除缓存/结果/错误并忽略旧请求迟到响应；异常（CoreException/网络桥接失败）内联显示其 message（`DEMO_UNAVAILABLE` 映射本地化 demo 错误，空 message 用通用错误），允许重试或再次提交时重新请求。
- 预览 loading：按钮显示 spinner+「正在校验…」并禁用，下方显示 loading 行，防止重复点击；手动预览不自动提交；提交自动预览期间对话框进入 submitting（字段/模式/过滤/关闭不可用，显示创建/保存中）；valid=false/异常后 busy 复位，错误保留内联，不写仓库。空表达式/空白本地校验 `请输入 Cron 表达式`，不调用 `previewCron` 也不创建/保存；cron 语法/最小 10 分钟间隔完全由 `previewCron`/Core 验证。非 Cron 模式不触发预览（隐藏预览按钮/结果/错误）。
- valid=true 显示：描述（「规则说明：…」）、服务器本地时区 `UTC±HH:MM`（由 `utc_offset_minutes` 格式化）、「下次运行（服务器本地时间）」及每条 nextRuns 原文等宽文本；不重新解析成本地时区。Cron 五字段（分 时 日 月 星期）与最小间隔限制按 Core 文档/源码，README 与 l10n 明示服务器本地时区语义。

### UI keys（稳定命名）
- 前缀：创建 `share-sync-create`，编辑 `share-sync-edit`。
- 轮询：`<prefix>-poll-mode-interval` / `-scheduled` / `-cron` / `-disabled`（ChoiceChip）；`<prefix>-poll-section-title`、`<prefix>-poll-interval-field`、`<prefix>-poll-hour-field`、`<prefix>-poll-minute-field`、`<prefix>-poll-cron-field`、`<prefix>-poll-scheduled-note`、`<prefix>-poll-disabled-note`、`<prefix>-poll-unsupported-note`、`<prefix>-poll-edit-note`（编辑「仅改动才发送」说明）、`share-sync-edit-poll-summary`（编辑当前摘要）。
- Cron 预览：`<prefix>-poll-preview-button`（校验下次运行/正在校验…）、`<prefix>-poll-preview-loading`、`<prefix>-poll-preview-result`、`<prefix>-poll-preview-description`、`<prefix>-poll-preview-timezone`、`<prefix>-poll-preview-run-<i>`、`<prefix>-poll-preview-error`（外层）及 `<prefix>-poll-cron-error`（错误容器）、`<prefix>-poll-cron-error-text`。
- 高级过滤：`<prefix>-filters-toggle`（InkWell 折叠/展开标题+摘要）、`<prefix>-filters-summary`（「已配置 N 条规则」）、`<prefix>-filters-panel`、`<prefix>-filters-intro`、`<prefix>-filters-syntax-note`；六输入：`<prefix>-filter-include-patterns`、`-exclude-patterns`、`-exclude-paths`、`-include-regex-patterns`、`-exclude-regex-patterns`、`-include-paths`。
- 旧 keys 保持：`share-sync-create-poll-interval-field`、`share-sync-edit-poll-interval-field` 仍为区间（interval）输入；create/edit 其它名称/路径/冲突/删除缺失/提交/取消/错误 keys 不变。旧的 `share-sync-edit-poll-readonly` 与 `-poll-readonly-note` 移除（scheduled/cron/disabled 均改为可编辑；旧测试相应断言已更新，没有弱化覆盖）。
- 卡片/摘要 keys：`share-sync-poll-summary-<id>`、`share-sync-rules-summary-<id>`（保持不变）。

### 测试实数与结果
- 新增 `test/share_sync_advanced_repository_test.dart`（**5 passed**）：
  1. Patch 六新字段各自使 `isEmpty=false`；FFI update 精确发送六个 wire key/顺序、null 省略、显式 `[]` 单独/全部清空；不夹带 poll/name/password/targets。
  2. FFI create 四模式完整 JSON 形状（Interval/Scheduled/Cron/Disabled）、已知 raw 恶意/旧 key 被覆盖、未知 poll extra 保留、Cron 表达式 trim、空过滤创建省略、非空六过滤 wire；legacy `pollIntervalSecs` 不在新路径；FFI update Cron/Scheduled extra 保留及本地 validate 拒绝 interval<600、hour 24、minute 60、空 cron 且零请求。
  3. Fake create 记录/应用完整 poll+六过滤+rawMap；legacy 兼容；update 仅改列表保留其它；清空全部六列表；poll 切到 disabled 应用完整字段并保留 raw poll extra/顶层未知；非法 interval 失败不变；Fake previewCron 记录 trim 表达式/count=3（显式传）、FIFO `cronPreviewResults`、`previewCronGate` 阻塞、内置合法/过频（含 10 分钟/600 秒）+空/`bad`/override/error 透传。
- 新增 `test/share_sync_advanced_page_test.dart`（**13 passed**，expanded+30s 约 9 秒，无真实延迟 Timer）：
  1. 创建默认 Interval 1800、四模式 ChoiceChip、折叠摘要 0 条；interval `abc`/`599`/`0` 本地错误阻止零请求；`600`/`601` 边界；601 成功发送完整 poll_config、空过滤省略、卡片摘要「每 601 秒」；重开重置默认。
  2. 创建 Scheduled 显示小时/分钟默认 3/30，非法（24/-1/aa/3.5/空 与 60/-5/xx/1.2/空）逐项内联并阻止零请求；04:05 成功发送完整 scheduled JSON 与卡片摘要。
  3. 创建 Disabled 隐藏时间/Cron 字段、忽略旧 interval 错误（不阻止提交）、说明包含 enabled=false/mode=disabled、发送 complete disabled、卡片「已关闭」。
  4. 创建 Cron 手点预览：gate loading 行/按钮禁用/标签「正在校验…」、防重；valid 显示 description、`UTC+08:00`/`UTC-05:00` 时区、三条 nextRuns 文本且不自动创建；CoreException 内联并可重试；编辑清除旧结果/错误；空 cron 本地阻止且零预览；提交自动预览 invalid 显示 Core error、阻止创建、重复点不增预览、编辑失效缓存、valid 自动通过并提交 trim 的 cron_expr 与卡片摘要。
  5. 创建高级过滤：默认收起、展开六字段/说明/语法；逐行 trim/空白行忽略/重复去重保序/汇总 9 条；Core 非法规则失败保留所有原文本、模式与展开并内联错误；重试成功六字段规范列表进入 create 与模型；卡片摘要「包含规则 5 条 · 排除规则 4 条」与 scheduled 摘要；重开重置折叠/空；仅空白行规范为空 → 六列表均 null 省略，卡片无规则摘要。
  6. 编辑预填 Cron + 六列表（折叠摘要 7 条，展开显示全部原值）；未改保存禁用、取消零请求；仅改 excludePatterns 与清空 includePaths → patch 只含两字段（includePaths `[]`、excludePatterns 规范化、其余/poll/name/target null）；Core 失败保留 raw 输入/展开/模式/状态并内联；重试成功后卡片摘要与 poll/raw extra/顶层未知字段保留；重开新值预填 6 条、未改禁用。
  7. 编辑四模式：name-only 保持 poll null/cron/raw；Cron→Interval 自动预填 1200，599/abc 禁用保存，1500 成功只发完整 interval JSON+raw extra；Interval→Scheduled 小时/分钟可编辑校验并发送完整 scheduled JSON；Scheduled→Disabled 隐藏字段发送完整 disabled JSON；每步卡片摘要更新（每 25 分钟/每天 04:45/已关闭），raw poll extra/顶层未知保留。
  8. 编辑 Cron 自动预览：修改 name/filter/cron 后保存先预览 invalid=false 阻止 update、保留草稿与过滤展开、不出现保存错误条；重复保存沿用缓存错误不增预览；编辑 cron 清除错误；valid 自动预览并同时发送 name、filter、完整 cron poll_config（trim 表达式、保留 interval/raw extra）；刷新卡片 poll/rules 摘要。
  9. 异常轮询：未知 mode → 安全 Disabled+说明，name-only 保存不发 poll_config 保留原 unknown/raw extra；选真实 interval 替换为完整 config 且保留 raw extra；scheduled hour=99 归一显示 03:30+说明、name-only 不重写；缺失 scheduled 时分卡片摘要「每天 03:00」且 name-only 不发 poll；所有失败/成功均无溢出异常。
  10. 打开编辑对话框时 Core 实时事件不关闭/不覆盖未保存 poll/filter/name 草稿；取消零 update、原订阅不变。
  11. loading 门控（Fake `createGate`/`updateGate`）：创建/保存中所有新模式/Cron/disabled、interval 输入、过滤 toggle/输入、取消禁用防重；取消不关闭；放行后成功关闭、保存摘要与 runs 展开 provider 保持。
  12. 手机 400×860：创建切 Scheduled/Cron、展开六过滤、Cron 预览结果、编辑 Cron 预填/展开/切四模式/滚动均无 overflow 异常；取消零 create/update、原订阅不变。桌面 1440 全流程同验无异常。
- 旧测试更新（最小且更强/等价）：`test/share_sync_page_test.dart`：默认 interval 断言 `''→'1800'`；成功/失败/默认 poll 历史断言从 legacy `pollIntervalSecs` 改为检查 `pollConfig` 完整字段（原默认 omitted 语义已由新 UI 明确默认 interval1800 替代）；旧手机 create 测试中 `_tapKey` 的滚动对齐从顶部改为居中（消除新增高级区后 target 被 Dialog 顶部裁切的 tap miss 警告，未改断言强度）；`test/share_sync_edit_page_test.dart`：原 readonly scheduled/cron/disabled 测试改为新可编辑 chips/字段/摘要断言，name-only 仍断言 `patch.pollConfig==null` 原值保留；原 interval 自定义 raw/poll/target 发送测试保持不变通过。旧 repository tests 未改。
- 实际验证：
  - `flutter analyze --no-pub` → **No issues found**。
  - ShareSync 定向 `flutter test --no-pub --reporter expanded --timeout 30s ...(7 files)` → **97 passed**（旧 79 + 新 18）。
  - 全量 `flutter test --no-pub` → **887 passed**（上一轮基线 **869** 全部通过 + 新 18）；无挂起；`share_sync_page_test.dart` 27 passed（对齐修正后复跑无警告无失败）。
  - `flutter build windows --debug --no-pub` → 成功 `√ Built build\windows\x64\runner\Debug\baidupcs_app.exe`（12.7s）。
  - `flutter test integration_test/ffi_data_smoke_test.dart -d windows --no-pub` → **All tests passed**（真实 smoke 含既有 backup key 空白守卫、ShareSync 只读 listSubscriptions、真实 `previewCron` 合法/过频响应，输出见上；未调用真实 create/update/delete 订阅写操作）。

### 边界/未做
- 未执行真实登录/可写 Core 下的 create/update 订阅/写配置/过滤器持久化端到端；`poll_config`/过滤校验、Core 应用和 Cron 预览依据只读 backend 源码、既有真实 smoke preview 及 Fake/gated UI 测试验证。Core 的正则/通配符校验、最小间隔/时区最终以 Core 错误/预览响应为准；UI 无本地正则/cron 解析引擎，只本地拦截空 cron、区间/时间整数范围与 cron 预览 `valid=false`/异常。
- 未实现输入自动 debounce 预览（按任务允许的显式「校验下次运行」+ 提交自动预览）；没有客户端调度、定时提交或后台轮询；不保存预览历史/缓存到磁盘，仅对话框 State 生命周期内按表达式缓存。
- `include_paths` 作为可选第六列表同样支持预填/编辑/发送/摘要；Core `validate()` 对所有模式（含 disabled）保留校验，因此本地在 Disabled 模式不校验隐藏的 interval/time 文本、发送安全兜底；其他模式隐藏字段不会阻止保存。未知/异常 poll 的安全默认与说明见上，不保证恢复原 Core 未识别模式的运行语义；编辑替后按新合法模式执行。
- 编辑预填保留原列表文本（含重复/首尾空白）；任何编辑均标记该列表并在保存时发送规范化（trim/去重/空行忽略）后的列表；若仅移除重复项但仍剩相同规范化集合，仍视为改动并发送规范化数组以覆盖 Core 旧值。创建/保存失败保留所有输入与展开状态，但关闭/取消后重开按 Core 当前数据重新预填，不保留未保存草稿。
- 顶层未知 raw 字段不在 FFI PATCH 发送（用缺省保留）；只有 `poll_config` 内未知额外字段随完整 poll_config 编辑显式 round-trip。Core 可能添加的新顶层字段由 Core 保留，但本条未新增其传输。Fake 的列表规范化/验证不等同真实 Core 正则/规则上限（64 条等由 Core 判定并内联透传）。
- 未新增依赖/未改 `app/rust/**`、`app/lib/src/rust/**`、`backend/**`、`plan.md`、`docs/**`、`pubspec.yaml`；未 commit、未 `flutter clean`、未启动模拟器/Android 构建；仅改上述 `app/lib/**`、`app/test/**`、`app/README.md`；自产临时测试日志已清理。

## Windows 全局快捷键（最新）：Ctrl+Alt+Shift+B 显示/隐藏主窗口 + 桌面设置开关 + 原生 RegisterHotKey 冒烟

本轮为真实 Windows 桌面壳新增**进程级全局快捷键**：`Ctrl+Alt+Shift+B` 显示/隐藏主窗口（隐藏到托盘或最小化时也能唤回）。组合固定，不提供自定义；默认**关闭（opt-in）**，设置页「桌面」分区新增开关、实时状态、注册失败内联错误与重试；原生由 runner 自有通道 `baidupcs/global_hotkey` 调用 Win32 `RegisterHotKey`/`UnregisterHotKey`，**未新增 Pub/系统依赖**（自带 `MethodChannel` 封装）。

### 1. 固定组合与原生 runner（`app/windows/runner/global_hotkey.{h,cpp}`, `flutter_window.{h,cpp}`, `CMakeLists.txt`）

- 固定组合：**`Ctrl+Alt+Shift+B`**；`vk = 'B' (0x42)`；修饰键 `MOD_CONTROL | MOD_ALT | MOD_SHIFT | MOD_NOREPEAT`；应用内固定 hotkey id = `0xB0B1`（处于 `0x0000..0xBFFF` 合法区间）。
- `FlutterWindow::OnCreate`（在创建 `taskbar_progress_` 之后、首帧显示之前）创建 `GlobalHotkey` 并调用 `Register(engine->messenger(), GetHandle())`：只安装通道和方法处理器，**不注册 OS 热键**；是否注册由 Dart 偏好决定。
- `FlutterWindow::MessageHandler` 中，先处理原有 `TaskbarButtonCreated`，再把消息交给 `GlobalHotkey::HandleMessage(message, wparam)`：
  - 仅当 `message == WM_HOTKEY && wparam == 0xB0B1` 时消费（返回 `0`），不会传给其它路径；
  - 若当前 `registered_` 为真且通道存在，则非阻塞调用 `channel_->InvokeMethod("onHotkey", {"hotkey":"Ctrl+Alt+Shift+B"})`（同一顶层窗口线程内 post，不等待 Dart 返回）；
  - 未注册/已被禁用的旧 id 消息静默消费；其它 `WM_HOTKEY` 交回 Flutter/默认流程。
- 绑定到主窗口顶层 HWND：窗口隐藏到托盘或最小化时 HWND 仍存在，`WM_HOTKEY` 仍会投递，因此隐藏/最小化时热键可唤回；不会依赖鼠标/键盘钩子或轮询，也不抢其它程序的全局键。
- 通道方法（参数为空，响应为 `EncodableMap`）：
  - `register`：
    - 首次成功：`{ok:true, registered:true, hotkey:"Ctrl+Alt+Shift+B"}`（`alreadyRegistered` 省略）；
    - 已由本 runner 注册时幂等成功：`{ok:true, registered:true, hotkey:"Ctrl+Alt+Shift+B", alreadyRegistered:true}`，不会重复调用 `RegisterHotKey`；
    - 失败（被其它进程占用等）：`{ok:false, registered:false, hotkey:"Ctrl+Alt+Shift+B", errorCode:<Win32 DWORD>, error:"<系统文本>"}`；`errorCode` 为 `GetLastError()` 原值（例如 `1409 = ERROR_HOTKEY_ALREADY_REGISTERED`）；`error` 由 `FormatMessageW`（`FROM_SYSTEM | IGNORE_INSERTS`）取得，UTF-8 转换并 trim 首尾空白/CRLF；系统无文本或为空时回退英文 `RegisterHotKey failed for Ctrl+Alt+Shift+B (Windows error N).`；`GetLastError()==0` 时使用 `ERROR_GEN_FAILURE (31)`；窗口无效返回 `ERROR_INVALID_WINDOW_HANDLE (1400)`；不会崩溃/抛 C++ 异常。
  - `unregister`：
    - 首次成功：`{ok:true, registered:false, hotkey:"Ctrl+Alt+Shift+B", wasRegistered:true}`；
    - 未注册时幂等成功：`{ok:true, registered:false, hotkey:"Ctrl+Alt+Shift+B"}`（`wasRegistered` 省略）；
    - 失败：`{ok:false, registered:true, hotkey:"Ctrl+Alt+Shift+B", errorCode:<Win32 DWORD>, error:"UnregisterHotKey …"}`，原生状态保留 `registered_=true`，便于关闭/退出时重试；
  - 其它方法：`result->NotImplemented()`。
- 释放路径：
  - `GlobalHotkey::Reset()`：清空方法通道处理器、释放通道；若 `registered_` 仍为真则调用 `UnregisterHotKey(window_, 0xB0B1)`（窗口仍有效时）并清零；`GlobalHotkey::~GlobalHotkey` 也调用 `Reset()`，`Impl::Reset` 幂等。
  - `FlutterWindow::OnDestroy` 在释放 `taskbar_progress_`/`flutter_controller_` 之前先 `global_hotkey_->Reset(); global_hotkey_.reset();`；`taskbar_button_created_message_` 仍归零。
  - `CMakeLists.txt` 仅将 `global_hotkey.cpp` 加入 runner 源文件；未改 `Runner.rc`/安装器脚本/打包列表（静态编译进 exe）。
- 本轮**没有**修改 `app/installer/**`；安装包/Release 重编留给 Lead 统一执行，之前记录在 README 中的安装包字节数与 SHA-256 保持原样。

### 2. Dart 平台封装与控制器（`app/lib/core/desktop/global_hotkey.dart`, `global_hotkey_bridge.dart`, `desktop_shell_controller.dart`, `desktop_platform.dart`, `windows_desktop_platform.dart`, `main.dart`, `app/app.dart`）

- `MethodChannelGlobalHotkeyPlatform implements GlobalHotkeyPlatform`：
  - 默认通道 `baidupcs/global_hotkey`；构造时可注入 `nativeChannel` 与 `isWindows` 供测试；构造只安装 `setMethodCallHandler`（本地监听），不调用原生。
  - `onHotkey`：广播 `Stream<void>`；收到原生 `onHotkey` 时 `add(null)`；未知方法抛 `MissingPluginException`；`dispose()` 移除方法处理器、关闭流，幂等；`register()` 在已 `dispose` 时抛 `GlobalHotkeyException(code:'disposed')`。
  - `register()`/`unregister()` 先把平台/通道异常转为 `GlobalHotkeyException {code, message, windowsErrorCode}`：
    - 真实返回 `ok:true` → 正常完成；
    - `ok:false` → `code = 'windows_error_<errorCode>'`、`windowsErrorCode` 为整型、`message = error`（空则通用文案）；`errorCode` 接受 int/num/String；响应缺失/null → 注册 `register_failed`、注销安全返回；非 map 等其它异常 → `platform_error`；
    - `MissingPluginException`：`register()` → `code:'missing_plugin'`（"原生通道不可用"）；`unregister()` → 无操作成功（本来没有可用注册）；`dispose` 后 `unregister()` 无操作；
    - `PlatformException` → `code = error.code`、`message = error.message`；无 `windowsErrorCode`；
    - 非 Windows（`!isWindows`，默认 `!kIsWeb && Platform.isWindows`）：`register()` 抛 `code:'unsupported'`，`unregister()` 无操作；**不调用通道**。
  - 硬杀进程（不经过 Dart 清理）时 OS 随窗口销毁自动释放绑定到该 HWND 的热键；runner `OnDestroy` 是同一进程内兜底。
- `GlobalHotkeyController`（纯 Dart `ChangeNotifier` 替代：`ValueNotifier<GlobalHotkeyStatus>` / `statusListenable`，无 Flutter 窗口依赖；`windowToggler`、`preferencePersister` 可注入便于单测）：
  - 状态 `GlobalHotkeyStatus {bool registered, bool busy, GlobalHotkeyFailure? failure}`；失败 `GlobalHotkeyFailure {code, message, windowsErrorCode?}`（由 `GlobalHotkeyException` 转换）供 UI 展示与比较。
  - 构造即订阅 `platform.onHotkey`；仅当 `_registered == true` 且未销毁时，收到事件后 `unawaited` 调用注入的窗口切换器 `shell.toggleMainWindowFromHotkey`；切换器抛错只记日志（`onLog`，默认 `debugPrint`），后续热键仍继续工作。
  - `initialize()`（启动幂等入口）：偏好 `desktopGlobalShortcutEnabled == false` → **零原生调用**；`true` → 尝试 `register()`：
    - 成功：`registered=true`，偏好保持 true，**不重写/不保存偏好**；
    - 失败/异常：`registered=false`，偏好仍保持 true（不自动改为 false、不写盘），状态 `failure` 保存错误并通知 UI；开关保持开可重试，不崩溃。
  - `setEnabled(true)`（用户从关到开）：先 `busy=true`（Switch 禁用，显示 spinner/更新提示）；`register()` **成功后才**设置内存偏好 true 并调用 `persistPreference(true)`；若 `persistPreference` 抛错则本次操作 `saveFailed=true`，但 register 已成功、内存偏好 true、状态 `registered=true`、无 `failure`，UI 显示保存失败 SnackBar；失败时（含任意异常）`registered=false`、偏好保持 false（不写盘）、状态 `failure`，返回 `failure` 供 SnackBar/内联错误，可重试或再切换。
  - `retry()`：已注册则无操作；否则执行同一启用流程：启动时偏好为 true 的失败 → 成功后偏好已 true，不写盘；用户开启失败时偏好为 false → 成功后才持久化 true。
  - `setEnabled(false)`（开/失败态到关）：若已注册或原生可能仍持有（上次注销失败）则先 `unregister()`；注销抛错只记日志、仍把逻辑状态设未注册/偏好 false（回调被忽略），并保留 `_cleanupNativeHotkey=true` 供退出/`dispose` 重试；偏好原为 true 则调用 `persistPreference(false)`；持久化抛错 → `saveFailed=true`，但内存/原生均已是关闭且一致；最终状态清空 `failure`、`registered=false`、`busy=false`。
  - `busy` 防重：注册/注销/重试期间，重复 `setEnabled`/`retry` 直接返回 `ignored:true`，不产生第二次原生调用或写盘；连续 UI 点击不会重复注册。`initialize` 与用户操作同样受保护。
  - `GlobalHotkeyOperationResult {registered, preferenceEnabled, failure?, saveFailed, ignored}` 作为 `initialize`/`setEnabled`/`retry` 的返回，便于 UI 决定 SnackBar；`succeeded == !ignored && failure==null && !saveFailed`。
  - `dispose()` 幂等且可等待：标记销毁 → 取消 `onHotkey` 订阅（旧实例回调不再触发）→ 等待在途的 `register`/`unregister` 完成（若期间注册成功则随后注销）→ 若原生可能仍持有则 `unregister()`（失败仅日志）→ `platform.dispose()` 移除方法通道处理器并关闭流 → 状态归零并销毁 notifier。同步调用安全（返回 Future）；不会在销毁后通知 UI。
- `DesktopPlatform` 新接口 `Future<bool> isWindowVisible()`、`Future<bool> isWindowMinimized()`；`WindowsDesktopPlatform` 转调 `windowManager.isVisible()` / `windowManager.isMinimized()`（隐藏到托盘时 `isVisible=false`；最小化窗口 `isVisible` 仍为 true，故必须结合 `isMinimized` 判断）。测试用 `FakeDesktopPlatform` 实现两方法并同步维护 `windowVisible`/`windowMinimized`（`initializeWindow`/`showAndFocus` → 可见且非最小化；`hideToTray`/`destroyWindow` → 不可见；可注入 `visibilityError`/`minimizedError`）。
- `DesktopShellController`：
  - 新增 `attachGlobalHotkeyCleanup` / `detachGlobalHotkeyCleanup`；`exitApplication` 在原有状态 flush、taskbar 清理、通知清理之后、取消事件订阅/销毁托盘/窗口之前 **await** 热键清理（`controller.dispose`，错误仅日志）；`_quitting` 置位后热键切换不再动作。
  - 新增 `toggleMainWindowFromHotkey()`：
    - 自身串行链（`_hotkeyToggleChain`）排队，防止快速连按交错；
    - 未初始化 → 仅登记 `_pendingActivate`（沿用启动待激活逻辑）；已退出/已销毁 → 无操作；
    - 查询 `isWindowVisible()`，仅当可见时再查 `isWindowMinimized()`；查询异常记录日志并返回，不隐藏/不崩溃；
    - 可见且未最小化 → 取消待执行的 placement 保存 Timer → `await flushWindowState()`（保留原窗口位置/大小）→ 再次检查退出/销毁 → `hideToTray()`；**不调用 `exitApplication`、不销毁窗口、不取决于 `closeToTray` 偏好**；隐藏失败仅日志；
    - 隐藏到托盘（不可见）或最小化（可见但 minimized）→ `showMainWindow()`（`showAndFocus()`，会恢复最小化、显示并聚焦；错误日志）；第二次按下时可见未最小化 → 再隐藏；
    - `handleCloseRequested()` 复用同一隐藏 helper（关闭到托盘仍只在 `closeToTray && trayAvailable` 时隐藏，否则退出，行为不变）。
- 生命周期与装配：
  - `main.dart`：仅当 `desktop != null && core.available`（真实 Windows 桌面壳 + 真实 Core 可用）构造 `MethodChannelGlobalHotkeyPlatform()` 并 `globalHotkeyPlatformProvider.overrideWithValue(...)`；其余（Android/web、桌面不可用、Core 启动失败、demo 回退）注入 `null`。
  - `global_hotkey_bridge.dart`：`globalHotkeyPlatformProvider` 默认 `null`；`globalHotkeyControllerProvider` 仅在 `platform != null && desktopShellController != null && !demoDataEnabled` 时创建控制器（`demoDataEnabledProvider` 为 true 时即使误注入 fake 平台也返回 `null`，零注册）；读取 `desktopGlobalShortcutEnabledProvider` 作为 `initialPreferenceEnabled`；把 `controller.dispose` 注册给 shell 的 cleanup；`ref.onDispose` 解除并 `unawaited(controller.dispose())`；创建后 `unawaited(controller.initialize())`（异步，不阻塞首帧；仅偏好 true 时才 register）。
  - `app/app.dart` 的 `BaiduPcsApp.build` 根级 `ref.watch(globalHotkeyControllerProvider)`：使控制器位于应用根 ProviderScope（非 `AppShell` autoDispose 子树），登录前/登录页/登出后/切账号都存活；`logout()` 只卸载 AppShell，**不注销热键、不清偏好、不改变注册状态**；登录页按热键仍只显示/隐藏主窗口，**不会自动登录**。
  - 退出：托盘「退出应用」/退出事件最终调用 `DesktopShellController.exitApplication()` → await 热键 `dispose()`（注销 OS 热键 + 移除通道回调 + 关闭流）→ 销毁托盘/窗口；正常退出后 OS 组合键空闲。`ProviderScope`/容器销毁时 `ref.onDispose` 也执行同一幂等清理（测试结束/热重载替换）。
  - Provider 重建/旧实例：旧控制器 `dispose` 后其 `onHotkey` 订阅已取消且流/platform 已释放，迟到回调不会触发旧窗口切换；新控制器重新订阅并依当前偏好注册。

### 3. 偏好与设置页「桌面」分区

- `AppPreferences` 新字段 `bool desktopGlobalShortcutEnabled`（默认 **false**，JSON 同名键）；`copyWith`/`toJson`/`fromJson`/`==`/`hashCode` 全部包含；JSON 缺失或非 bool（字符串/数字/null/容器）→ false。其它字段（`themeMode`、`locale`、`closeToTray`、`launchAtStartup`、`desktopNotificationsEnabled`）语义/默认不变，文档注释更新。
- `preferences_controller.dart`：新增 `desktopGlobalShortcutEnabledProvider = Provider<bool>`（select 偏好字段）；`PreferencesController.setDesktopGlobalShortcutEnabled(bool)` 走原有 `_persist`：先更新内存 state/Provider，再 `await store.save`；写盘失败向上抛且保留内存新值。`FileSettingsStore` 仍吞写错误、读损坏/缺失回退默认（`%APPDATA%\com.baidupcs\BaiduPCS\ui_preferences.json`）。
- 设置页 `_SettingsDesktopSection`（在「桌面」卡片通知行之后新增第 4 行；仅注入桌面 controller 时整区显示，与通知/开机自启/关闭到托盘互不影响）：
  - 标题：`全局快捷键（Ctrl+Alt+Shift+B）显示/隐藏主窗口` / `Global shortcut (Ctrl+Alt+Shift+B) to show or hide the main window`；说明写明在托盘隐藏/最小化时仍可切换窗口、仅 Windows 桌面版、默认关闭、组合被占用会无法开启并显示系统错误。
  - 控制：`Switch`（key `settings-global-shortcut`），值来自持久化 Provider，busy 时禁用并在左侧显示 spinner（key `settings-global-shortcut-spinner`）+ 更新中状态行（key `settings-global-shortcut-busy`，`正在更新全局快捷键…`）。
  - 有平台且已注册：绿色状态行（key `settings-global-shortcut-status`）：`已启用：Ctrl+Alt+Shift+B`。
  - 注册失败：内联错误行（key `settings-global-shortcut-error`）+ 重试按钮（key `settings-global-shortcut-retry`，`重试`/`Retry`）；同时操作调用方弹出 SnackBar（floating）。错误格式：
    - 原生/Win32 错误：`全局快捷键注册失败（系统错误 <errorCode>）：<message> 请关闭占用 Ctrl+Alt+Shift+B 的其他程序后重试。`（英文对应含 `system error <code>` 与相同 message；message 来自 runner `FormatMessageW` 文本/测试注入错误文本）；
    - 无 Win32 code（例如 `PlatformException`/通用异常）：`全局快捷键注册失败：<message> …`；
    - `unsupported` → 「当前环境不支持全局快捷键，仅真实 Windows 桌面可用。」；`missing_plugin` → 「全局快捷键原生通道不可用，请重新构建或重新安装 Windows 应用。」。
  - 已注入桌面 controller 但未注入真实热键平台（例如非 Windows 桌面的桌面壳/普通旧测试）：行仍显示，但开关固定关闭且禁用（`onChanged=null`），信息行 key `settings-global-shortcut-unavailable` 显示「当前环境未提供全局快捷键服务（仅真实 Windows 桌面可用）。」，不会调用任何平台。
  - 写盘失败：注册/注销本身已成功且内存状态已生效；操作返回 `saveFailed=true`，UI 仅弹 SnackBar（不设注册失败 `failure`、不清开关）：`全局快捷键设置已在本次运行中生效，但无法保存，重启后可能需要重新设置。`（英文对应）；内存 Provider/开关/实际注册保持一致；后续重启可能回到旧的持久化值（默认 false）。
  - 与现有桌面三开关的独立性：切换通知/开机自启/关闭到托盘不会改变热键偏好或触发注册；切换热键不会改其它偏好字段。
- `app_strings.dart` 新增对应中英 getters/方法（标题、说明、active、busy、unavailable、unsupported、missing channel、带/不带错误码的失败格式、saveFailed、retry）。

### 4. 测试实数（本轮实测）

- 新增：
  - `test/global_hotkey_test.dart` — **27 passed**：`MethodChannelGlobalHotkeyPlatform`（Mock messenger：成功 Map、原生 `ok:false`+Win32 code/message、`PlatformException`/null 响应、缺失通道 `missing_plugin` 且 unregister no-op、非 Windows 零通道调用、原生 incoming `onHotkey` 回调→广播流、dispose 移除 handler/幂等/后置 register 失败）；`GlobalHotkeyController`（默认关零注册、启动 true 注册不写盘、开启先 register 后持久化 true、重复开启幂等、失败保留 pref false/暴露 code+message/重试、未知异常、关闭注销+持久化 false+再开启、启动失败后关闭清错并持久化 false、启动失败保留 true+重试不写盘、unregister 失败仍禁用+dispose 重试、busy 防重与忽略回调、写盘失败一致性与 saveFailed、dispose 只注销/释放一次/幂等/取消回调、在途 register 的 dispose 竞态、切换器抛错记录后继续）；`DesktopShellController.toggleMainWindowFromHotkey`（可见→flush+hide 不退出；隐藏→show；最小化→showAndFocus；`closeToTray=false` 仍切换；快速连续串行；退出/销毁后不动作；可见性/最小化/隐藏/显示平台异常被捕获记录；未初始化登记 pending 后初始化显示）。
  - `test/desktop_global_shortcut_preferences_test.dart` — **14 passed**：默认 false 与 JSON；round-trip 与通知等字段互不干扰；legacy/非 bool/非法值回退 false；copyWith/相等/hashCode；Provider/Controller 默认与持久化 true/false 且保留其它字段；恢复持久化 true；写失败保留内存并抛错；`FileSettingsStore` 缺失/写入读取/重开/损坏 JSON/非 map/字段错型→false/不可写目录吞错；中英字符串。
  - `test/global_hotkey_settings_test.dart` — **7 passed**：无桌面 controller 时行隐藏；有桌面但无平台时行可见/禁用/不可用说明；用户开启失败开关保持关、零写盘、内联+SnackBar（含 1409 码/系统文本）+重试后成功且仅此时写 true；gate 阻塞时 busy/禁用/spinner/更新行/重复点击与直调被忽略；通知与热键开关互不干扰且各自持久化；英文文案错误；窄屏 420×820 可滚动操作无溢出。
  - `test/global_hotkey_bridge_test.dart` — **9 passed**：默认测试环境无平台/控制器；demo 回退即使偏好 true 且注入平台也零注册；真实桌面默认关创建控制器但不注册、注入回调被忽略；设置开关开启→注册+持久化+激活状态+双击回调真实切换 Fake 桌面（隐藏/显示）→关闭注销+持久化 false；启动偏好 true 自动注册成功且不重写偏好；启动 true 注册失败开关保持开+内联错误+重试成功+不重写偏好+随后关闭持久化 false；登出后控制器存活、不注销/不清偏好、登录页按热键仍切换窗口且不自动登录；托盘退出事件 await 注销/释放通道后再销毁窗口且 teardown 不重复清理；写盘失败后开启/关闭的内存与注册一致并显示保存警告。
  - `integration_test/global_hotkey_smoke_test.dart` — 真实 Windows 原生冒烟（见下）。
- 辅助：`test/helpers/fake_global_hotkey_platform.dart`（可 gate/注入错误/触发 native `press`/记录 trace），`test/helpers/fake_desktop_platform.dart` 新增 `isWindowVisible`/`isWindowMinimized` 与状态字段/错误注入。
- 汇总：**新增 57 个 Dart 测试；基线 887 → 全量 `flutter test --no-pub` 为 944 passed**（`-r compact`，约 70 秒，无挂起）；`flutter analyze --no-pub` → **No issues found**。

### 5. 构建与真实原生冒烟结果

- `flutter build windows --debug --no-pub` 成功（最终 Debug 构建约 15–18 秒；`√ Built build\windows\x64\runner\Debug\baidupcs_app.exe`）。
- **真实原生通道冒烟** `flutter test integration_test/global_hotkey_smoke_test.dart -d windows --no-pub` → **All tests passed!**
  - 直调真实 `baidupcs/global_hotkey` runner 通道并验证返回结构：首次 `register` 实际成功（`ok=true, registered=true, hotkey=Ctrl+Alt+Shift+B`，无 `alreadyRegistered`）；重复 `register` 成功且 `alreadyRegistered=true`；首次 `unregister` 成功且 `registered=false, wasRegistered=true`；重复 `unregister` 成功且无 `wasRegistered`；随后生产 `MethodChannelGlobalHotkeyPlatform.register()`/`unregister()`/`dispose()` 也通过同一真实通道成功。`finally` 务必再次 `unregister` 并在结束后由 PowerShell 独立探测 **`RegisterHotKey` 组合已空闲**，确认无残留注册。
  - 原有 6 项 Windows 集成冒烟在本轮一并重跑均 **All tests passed**：`core_smoke_test.dart`、`ffi_auth_smoke_test.dart`、`ffi_data_smoke_test.dart`、`ffi_events_smoke_test.dart`、`taskbar_progress_smoke_test.dart`、`desktop_notifications_smoke_test.dart`；通知冒烟后再次清理 `Programs\BaiduPCS.lnk`、`HKCU\...\Notifications\Settings\BaiduPCS` 并清空 Toast 历史，最终 Start Menu 无 BaiduPCS 项、通知注册表键不存在、无 app 进程。
  - 普通 Debug 应用启动抽查：最终 Debug exe 以默认偏好（无 `ui_preferences.json`，热键关闭）启动显示 `BaiduPCS` 窗口；外部 PowerShell 线程 `RegisterHotKey` 探测组合可用 → 证实默认关闭时**不占用/不注册**系统热键；随后结束进程并确认无应用进程、`%APPDATA%\com.baidupcs\BaiduPCS` 仍只含 `core`（未留下偏好/窗口状态文件）。
- **未做/边界**：
  - 未在自动化中真实按下物理 `Ctrl+Alt+Shift+B`，未使用 CUA/系统键鼠输入，未向其它窗口 post 全局按键；因此真实按键 → OS `WM_HOTKEY` → runner `InvokeMethod("onHotkey")` → Dart 切换窗口这一整条物理按键端到端路径未实机操作验证。已验证：真实 `RegisterHotKey`/`UnregisterHotKey` 幂等与释放（原生冒烟）；runner 中 `WM_HOTKEY` 处理代码编译并接入消息链；Dart incoming `onHotkey` 方法调用→广播流→控制器→真实 `DesktopShellController` 切换 Fake 桌面及 provider/UI 流程（单测/widget 测试）；default-off 真启动不注册。手工验证步骤见下。
  - 原生失败分支（如组合被占用时 runner 的 `ok:false + errorCode + FormatMessageW 文本`）在真实冒烟中未触发（本机该组合空闲，注册成功）；其数据结构/错误透传/UI 处理由 Dart Mock 与控制器/Widget 测试覆盖，并已编译进 runner；真实错误码文本（可能随系统语言本地化）需手工冲突场景确认。
  - 未改动安装器/未重编 Release/安装包（由 Lead 后续统一）；安装包不包含本轮 Debug 验证之外的新二进制，直至 Lead 重编。未新增第三方依赖（`pubspec.yaml` 未改）；未改 `app/rust/**`、`app/lib/src/rust/**`、`backend/**`、`plan.md`、`docs/**`；未 commit、未 `flutter clean`、未启动模拟器。

### 6. 手工验证建议（真实按键/冲突/持久化）

1. 构建并启动 Windows Debug exe（或 Lead 重编后的 Release/安装包），登录后进入 设置 → 桌面；确认第 4 行「全局快捷键（Ctrl+Alt+Shift+B）显示/隐藏主窗口」默认关闭、开关可操作；未启用时下方不显示 active 或错误状态行（仅未注入真实平台时才显示不可用说明）。
2. 打开开关：应短暂显示 spinner/更新提示，成功后开关保持开、出现绿色「已启用：Ctrl+Alt+Shift+B」，`%APPDATA%\com.baidupcs\BaiduPCS\ui_preferences.json` 写入 `"desktopGlobalShortcutEnabled": true`。
3. 关闭主窗口到托盘（或最小化），在其它应用前台时按物理 `Ctrl+Alt+Shift+B`：主窗口应恢复/显示并聚焦；再按一次：主窗口隐藏到托盘且进程继续运行（任务栏图标/托盘仍可退出）。在登录页/退出账号后按同一组合仍只切换窗口，不自动登录；重新登录/切账号注册状态和偏好保持，不重复注册。
4. 托盘右键「退出应用」：进程退出。可重启应用或在本机用另一程序尝试注册 `Ctrl+Alt+Shift+B`；应可用（runner OnDestroy 也兜底）。
5. 冲突失败：用其它程序占用 `Ctrl+Alt+Shift+B` 后，在设置页关→开：开关应保持关闭、偏好文件不写入 true，内联错误显示 `系统错误 1409`（或实际 Win32 code）和系统文本，并弹 SnackBar；释放占用后点「重试」应成功并写盘。若偏好文件中预先写 true 后启动且组合被占用：开关保持开、显示错误与重试按钮（不会自动清偏好/不崩溃）；释放占用后重试或关闭开关均可恢复。
6. 持久化/损坏：重启后偏好 true 应自动注册并显示 active；删除或损坏 `ui_preferences.json` 时回退默认关闭且不注册；把偏好目录设为不可写后在 UI 切换应仍能注册/注销且弹出「无法保存」警告。

## 备份高级配置（最新）：监听/轮询/过滤/冲突与初始化策略的创建、编辑、摘要与完整 wire 模型

本轮把自动备份此前只读展示/按 Core 默认创建的 **Watch / Poll / Filter / 冲突策略 / Sync 初始化模式** 接入真实创建与编辑流程：

- 创建对话框新增**默认折叠**的「高级选项」面板（`backup-create-advanced-*`），默认值全部显式对齐 Core 并随完整创建请求发送；下载方向强制关闭监听并发送 `watch_config.enabled=false`；只发送当前方向相关策略。
- 编辑对话框新增**默认展开、可折叠**的同一套高级字段（`backup-edit-advanced-*`）；编辑时按**分组/策略字段级 dirty** 只发送实际改动项，改动分组发送完整合法 map，未改动项保持 `null`（不发送），保留原配置/未知 raw。
- 配置卡新增高级摘要（监听开/关+防抖、轮询模式/间隔/时刻/关闭、过滤规则数与大小范围、当前方向策略/同步初始化标签），保存后随 Provider 数据刷新更新。
- 只改 `app/lib/**`、`app/test/**`、`app/README.md`；未改 `app/rust/**`、`app/lib/src/rust/**`、`backend/**`、`plan.md`、`docs/**`、`pubspec.yaml`；未加依赖、未 commit、未 Android/模拟器、未 `flutter clean`。真实 Core 仍为只读冒烟，不执行真实可写 create/update。

### 1. Wire JSON、Core 默认值与创建/更新语义（只读对照 `backend/src/autobackup/config.rs`, `uploader/conflict.rs`, `autobackup/manager.rs`, `autobackup/validation.rs`）

- 创建请求 `CreateBackupConfigRequest`（snake_case）：
  - 必填：`name`、`local_path`、`remote_path`、`direction`（`upload`/`download`/`sync`）、`encrypt_enabled`。
  - 可选高级：
    - `watch_config`: `{enabled: bool, debounce_ms: u64}`，Core 缺省 `enabled=true`、`debounce_ms=3000`。
    - `poll_config`: `{enabled: bool, mode: "interval"|"scheduled"|"disabled", interval_minutes: u32, schedule_hour: u32?, schedule_minute: u32?}`，缺省 `enabled=true`、`mode="interval"`、`interval_minutes=30`，`schedule_hour`/`schedule_minute` 为可空 Option（默认 `null`）。**备份轮询只有这三模式，没有 cron**（cron 属于共享同步）。
    - `filter_config`: `{include_extensions: string[], exclude_extensions: string[], exclude_directories: string[], max_file_size: u64, min_file_size: u64}`，缺省空数组、0。
    - `upload_conflict_strategy`: `smart_dedup`（默认）/`auto_rename`/`overwrite`。
    - `download_conflict_strategy`: `overwrite`（默认）/`skip`/`auto_rename`。
    - `sync_conflict_strategy`: `newer_wins`（默认）/`local_wins`/`remote_wins`/`skip`。
    - `sync_init_mode`: `auto_detect`（默认）/`adopt_both_sides`。
  - Core 的 `poll_config.mode` 为枚举 serde 反序列化（未知值/越界 u32 类型会失败）；`watch_config`/`poll_config`/`filter_config` 其它字段在 Core 层目前没有额外范围校验或“最小防抖/间隔”运行校验（只读检查未见范围约束；越界 `u64/u32` 由 serde 类型层处理）。过滤与策略在任务执行侧消费；当前后端只读检查所见：`watch_config.enabled` 用于为 Upload/Sync 启动文件监听，`debounce_ms`、每配置 `poll_config` 的定时调度并非全部由当前后端直接消费/已接入（UI 仍完整持久化并提交，未来/现有后端消费以 Core 为准）。
  - 创建时 Core 校验：名称 trim 非空、目录/方向冲突（路径重叠/双向闭环等）、加密开启需要密钥服务启用、`download + watch_config.enabled=true` 返回 `下载备份不支持文件监听`、`sync + encrypt_enabled=true` 返回 `同步模式暂不支持加密`。其它高级字段无方向互斥校验；UI 只发送相关策略。
  - 更新请求 `UpdateBackupConfigRequest` 所有字段可选：`name/local_path/remote_path/watch_config/poll_config/filter_config/upload_conflict_strategy/download_conflict_strategy/sync_conflict_strategy/sync_init_mode/enabled`；**无 direction/encrypt/owner**。Core 更新行为（只读）：
    - 名称 trim 非空；本地/云端目录与配置现值的规范化比较不等时拒绝：`备份配置创建后不可修改本地目录，如需更换目录请新建备份配置` / `备份配置创建后不可修改网盘目录，如需更换目录请新建备份配置`（等价路径写法允许）。
    - Download + 请求 `watch_config.enabled=true` 拒绝 `下载备份不支持文件监听`。
    - `watch/poll/filter` 实际值与当前不同，或任一策略/初始化模式不同，且该配置有运行中/排队/暂停任务 → 拒绝 `该配置有备份正在执行（或已暂停），请等待完成或先取消后再修改`。仅改名称（或值实际未变的字段）不受限。
    - 仅 `enabled: false→true` 才重新做路径/方向冲突校验（禁用/改名/改策略不因历史冲突阻止）；更新不会改变加密/方向。
- FFI/Repository/Controller 接口（向后兼容旧调用）：
  - `BackupRepository.createConfig` / `FfiBackupRepository.createConfig` / `BackupConfigsController.createConfig` 新增可选参数：`watchConfig`、`pollConfig`、`filterConfig`（`Map<String,dynamic>?`）及 `uploadConflictStrategy`、`downloadConflictStrategy`、`syncConflictStrategy`、`syncInitMode`（`String?`）。
  - `FfiBackupRepository.createConfig` 只在非 null 时加入对应 snake_case key；旧的最小调用仍只发送 `name/local_path/remote_path/direction/encrypt_enabled` 五键（旧最小请求测试保持）。旧 `updateConfig(BackupConfigPatch)` 原样透传非 null 字段，无新增限制。FFI 层**不**替调用方校验高级范围/方向策略；调用方（UI）保证；直接 legacy 调用 `direction=download` 且不传 `watchConfig` 会由 Core 以默认 `enabled=true` 拒绝，因此 UI 创建下载始终显式发 `{enabled:false, debounce_ms:...}`。
  - `BackupConfigPatch`/models 已含高级字段，本轮不改其 wire 名称；更新仍支持传任意高级字段（老 repository/edit 测试）。
  - `FakeBackupRepository`：
    - `FakeCreateBackupCall` 记录扩展为完整 args：基础五项 + `watchConfig/pollConfig/filterConfig`（调用时复制 Map，null 保持 null）+ 四个策略 string；`createHistory`/`createConfigCalls` 沿用。
    - `createConfig` 默认：watch `true/3000`；poll `true/interval/30/null/null`；filter 空列表/0/0；按方向填默认 `smart_dedup` / `overwrite` / `newer_wins`+`auto_detect`；传了高级 map 时解析并规范化已知字段（bool/int/string list trim 非空），把未知 nested raw key 连同已知键写入 `rawMap`；传了策略则记录/保存（无论方向，与原 Fake 松散行为一致）。
    - `updateConfig` 既有高级支持保持，并新增 nested raw 合并：仅当本次 patch 发送某分组 map 时，以原 `rawMap` 该分组未知键为底合并 incoming map（incoming 优先），保留顶层未知键；空 patch 仍拒绝。Fake 不复制 Core 的路径/方向/加密/任务运行校验；失败用 `createError/updateError` 脚本注入，`createGate/updateGate` 控制 loading 时序。
    - `_wait()` 在 `latency == Duration.zero` 时不再创建 Timer（避免 widget 测试挂起）；非零 latency 行为不变。
  - `BackupConfig` 解析已有 advanced 字段；未知枚举字符串（策略/轮询 mode 等）保留在模型/raw，不崩溃、不以不相关保存改写；卡片/表单负责安全回退显示。

### 2. 校验/默认/回退规则（客户端保守规则 vs Core）

- 监听（Watch）：
  - 创建默认 `enabled=true`、`debounce_ms=3000`；`direction=download` 时开关固定关闭/禁用并显示说明，提交 `{"enabled":false,"debounce_ms":<值>}`；切回非 Download 恢复此前用户值。
  - 防抖本地校验：整数 `100..60000` 毫秒，空/非整数/越界显示 `防抖时间必须是 100–60000 之间的整数（毫秒）`；说明中明确这是**客户端建议范围**，Core 字段为 `u64` 且当前未见该范围校验。
  - 关闭监听可提交 `enabled=false` 保留防抖。编辑时原 raw 防抖若为 0/超范围/非法（如 0）按原样预填且**未改动不显示错误、不阻止改名字**；一旦改动 Watch，需满足客户端范围；Download 旧配置若原 `enabled=true`，显示强制关闭，仅改名/策略不改 Watch 时 `watch_config` 不发送、原值保留；改动防抖时会显式写回 `enabled=false` 修正。
- 轮询（Poll）：
  - 创建默认 `enabled=true`、`mode=interval`、`interval_minutes=30`、定时默认 `03:30`（切换 Scheduled 时显示）。
  - 选项：`interval` 显示间隔输入（1..4294967295 的整数，分钟；空/非整数/≤0 → `轮询间隔必须为 1 及以上的整数（分钟）`，超过 u32 上限 → `轮询间隔过大（最大 4294967295 分钟）`；BigInt 解析避免巨数静默回退）；`scheduled` 显示小时 `0..23` 与分钟 `0..59` 整数输入（分别内联 `小时必须为 0–23 的整数` / `分钟必须为 0–59 的整数`）；`disabled` 隐藏数字字段、显示禁用说明、提交 `enabled=false, mode=disabled`、`schedule_hour/schedule_minute=null`。Scheduled 时仍随完整配置发送当前有效/兜底的 `interval_minutes`（Core 结构保留该字段）。
  - 交互：选 `disabled` 同时把 `enabled` 置 false；在 `disabled` 下点启用开关或选择真实模式会自动转回 `interval` 并 `enabled=true`；在 interval/scheduled 下关开关保留模式/输入并提交 `enabled=false`；`scheduled`/`interval` 的原定时数值/间隔文本保留在控制器中便于切回。切模式为 `disabled` 后隐藏字段不作为 payload。
  - 编辑回退/异常：未知 mode、interval≤0/超 u32、缺失或越界 scheduled 时/分 → 表单按安全默认显示（未知 mode→interval，异常 interval→30，缺失/越界时→小时3/分钟30）并在面板显示 `backup-edit-poll-abnormal-note` 说明；未改动该组时不会发 `poll_config`，原异常 raw 保留。Scheduled 缺失时/分在卡片摘要同样按默认 `03:30` 显示，但原配置仍保持 `null`，只有用户改动 Poll 后才写回 3/30；仅改名/改策略保留原 null。编辑选择 `disabled` 发送完整 poll map（含安全 interval、null 时/分）替换旧值。
- 过滤（Filter）：
  - 三个列表文本域支持换行或逗号分隔：按 `[\n,]` 切分 → 每项 trim → 丢弃空项 → 去重保序；**不改写**其它内容（不自动加/去前导点、不改大小写；例如 `jpg, .JPG` 保留 `.JPG`）。说明中写明 Core 扩展名比较不带前导点且忽略大小写、排除目录是相对路径**区分大小写的子串**匹配、最大/最小值按字节；实际匹配语义由 Core 执行，本轮未改后端。
  - 大小：`max_file_size`/`min_file_size` 本地验证非负整数，空/非整数/负 → `文件大小必须为非负整数（字节，0 表示不限）`；超过 Dart/JSON 桥可精确表示的有符号 64 位上限 `9223372036854775807` → `文件大小超过可表示上限（最大 9223372036854775807 字节）`（Core 字段是 `u64`，客户端受 Dart int/JSON 限制，文档明确此边界）。0 对 max=不限、min=无下限（发送 0）。
  - `max>0 且 max<min` 仅显示**不阻止保存**的警告 `最大大小小于最小大小（且最大值非 0）：没有任何文件能通过过滤；Core 不会拒绝此配置，仍可保存。`（Core 会接受，运行结果为空）。
  - 编辑预填列表按一项一行 `join('\n')`；任何文本变化即使只增删空白/重复，都视为该组 dirty，保存发送规范化后的完整 filter map（可显式清空列表/置 0）；未改 Filter 完全不发 `filter_config`。
- 冲突/初始化策略：
  - 创建按方向显示/发送：Upload 仅 `upload_conflict_strategy`（默认 `smart_dedup`）；Download 仅 `download_conflict_strategy`（默认 `overwrite`）；Sync 仅 `sync_conflict_strategy`（默认 `newer_wins`）+`sync_init_mode`（默认 `auto_detect`）；隐藏方向不发送。创建切换方向时隐藏无关策略、把**离开方向**的选择重置为该方向默认；不相干字段不渲染、不进入请求。
  - 危险选项显示显眼警示 `backup-*-strategy-risk-warning`：Upload `overwrite` → 覆盖远端风险；Download `overwrite` → 覆盖本地风险；Sync `local_wins` → 覆盖远端修改；Sync `remote_wins` → 覆盖本地修改；Sync init `adopt_both_sides` → 首次保留两侧状态不合并内容、需确认两侧都需保留。安全/中性选项显示说明 `strategy-safe-note`；两项 sync 风险会合并显示。可同时选的 sync 冲突+init 各自独立。
  - 编辑只显示当前不可变方向对应字段；缺失策略按 Core 默认 chip 选中并显示 `strategy-missing-note`，未知 raw 不选中任何 chip、显示含原始 wire 值的 `strategy-unknown-note`，仅改名字/无关项不发送、保留原值；用户选新 chip 后 note 消失，发送对应策略字段。仅改 Sync 冲突不发 init，反之亦然；只发送非 null dirty 字段。未知备份方向（理论 legacy）不显示策略区并显示未知方向说明，不发送策略。
- 加载/失败/取消：
  - 创建提交成功前 `_submitting=true` 时，高级面板折叠按钮（`InkWell.onTap`）、所有 Switch/ChoiceChip/TextField、取消/提交均禁用防重；成功后关闭并刷新。
  - 创建/编辑失败（Fake 脚本/真实 Core 错误）在原有 `backup-create-error-text`/`backup-edit-error-text` 内联显示 Core 原文（`CoreException` 有非空 message，demo 用原逻辑）；对话框不关闭，高级面板展开/折叠状态、方向/输入、策略选择全部保留，可重试。创建提交按钮的 `_validate` 前会先展开高级面板确保内联错误可见；编辑保存按钮 `canSave` 含高级 dirty 校验。
  - 创建取消/编辑取消零请求；编辑无改动保存禁用；已保存后重开按当前模型/raw 重新预填，不保留未保存草稿。

### 3. 编辑预填/增量 patch/raw 保真

- `BackupAdvancedDraft`（`lib/features/backup/backup_advanced_fields.dart`）统一创建/编辑状态机与 `BackupAdvancedFields` 共享面板；拥有所有高级 TextEditingController，dispose 移除监听并释放。
- 创建：`BackupAdvancedDraft.create()` 默认折叠；`createConfig` 调用始终显式传完整 `watchConfig/pollConfig/filterConfig` 和仅当前方向策略参数。折叠不提交只提交默认（不是省略）。
- 编辑：`BackupAdvancedDraft.edit(config)` 默认展开；dirty 计算按组，策略按字段：
  - `watchDirty`（有效 enabled 或防抖文本变化）→ `watchPatch` 完整 map；Download 有效 enabled 固定 false。
  - `pollDirty`（mode/enabled/interval/时/分文本任一变化）→ `pollPatch` 完整 map；包括清空 schedule、切 disabled、缺失定时填充安全默认。
  - `filterDirty`（三列表文本或两个大小文本变化）→ `filterPatch` 完整 map。
  - 方向相关策略字段各自 dirty 才发该顶层 snake_case key（`uploadConflictStrategyPatch` 等）；不相关方向/未改字段永远 null。`BackupConfigPatch.isEmpty` 判定不变。
  - 未改动时仅 name/local/remote（旧逻辑）可提交，所有高级字段 null。
- raw 扩展保真：
  - 编辑初始化时从 `config.rawMap[watch_config|poll_config|filter_config]` 提取**非已知键**作为 extras；分组 dirty 构建完整 map 时以 `{...extras, 已知键: 规范化值}` 合并，保留未知 nested 字段而不是整块丢弃；未 dirty 分组不发送、raw 原样保留。Fake update 同样以旧 nested 未知键为底合并 incoming map（因此即使直接 patch 只给部分 map，Fake 也保留旧 nested extras）；顶层未知键在 Fake 更新时 `Map.of` 保留，UI 通过不发送顶层只发送变化字段保留。
  - **真实 Core 边界**：FFI 会把 extras 一并 JSON 发出，但当前 Rust Core 的强类型 `WatchConfig/PollConfig/FilterConfig` 反序列化会忽略其未定义字段，Core 回写/回读时未知 nested 字段能否保留取决于未来 Core 是否认识它；前端/Fake 已做到“合并发送而非丢弃”，不能保证当前 Core 持久化它不认识的 nested 键。顶栏未知顶层字段同样由 Core 类型决定是否回显。
- 缺失/未知/异常原值：见 §2；编辑中未动异常字段不阻止/不内联错误（防止旧数据被锁死），一旦编辑对应组才按规则校验并写回完整合法配置。

### 4. 卡片摘要与 UI keys

- 创建/编辑共享前缀 `backup-create` / `backup-edit`（以下 `{p}` 代表之一）：
  - 面板/折叠：`{p}-advanced-toggle`、`{p}-advanced-summary`（`已自定义 N 项`，按与 Core 默认差异计数，用于提示，不是 wire 字段）、`{p}-advanced-panel`、`{p}-advanced-intro`。
  - 分区容器 key：`{p}-advanced-watch-section`、`{p}-advanced-poll-section`、`{p}-advanced-filter-section`、`{p}-advanced-strategy-section`。
  - Watch：`{p}-watch-enabled-switch`、`{p}-watch-download-note`、`{p}-watch-disabled-note`、`{p}-watch-debounce-field`。
  - Poll：`{p}-poll-enabled-switch`、`{p}-poll-mode-interval`、`{p}-poll-mode-scheduled`、`{p}-poll-mode-disabled`、`{p}-poll-interval-field`、`{p}-poll-hour-field`、`{p}-poll-minute-field`、`{p}-poll-scheduled-note`、`{p}-poll-disabled-note`、`{p}-poll-enabled-off-note`、`{p}-poll-abnormal-note`。
  - Filter：`{p}-filter-intro`、`{p}-filter-include-extensions-field`、`{p}-filter-exclude-extensions-field`、`{p}-filter-exclude-directories-field`、`{p}-filter-max-size-field`、`{p}-filter-min-size-field`、`{p}-filter-size-helper`、`{p}-filter-size-warning`。
  - 策略：`{p}-strategy-intro`、`{p}-upload-strategy-smart_dedup|auto_rename|overwrite`、`{p}-download-strategy-overwrite|skip|auto_rename`、`{p}-sync-strategy-newer_wins|local_wins|remote_wins|skip`、`{p}-sync-init-auto_detect|adopt_both_sides`、`{p}-strategy-missing-note`、`{p}-strategy-unknown-note`、`{p}-strategy-unknown-direction-note`、`{p}-strategy-risk-warning`、`{p}-strategy-safe-note`。
- 原有 keys 全部保留（`backup-create-dialog`、基础字段、方向 keys、`backup-create-*-no-key-hint`、`backup-create-error-text`、`backup-edit-dialog`、`backup-edit-direction-readonly`、`backup-edit-error-text` 等）。
- 卡片（`BackupPage._buildConfigCard`，所有 id 均带配置 id）：
  - `backup-config-advanced-summary-{id}`（摘要容器，Wrap 自动换行）；
  - `backup-config-watch-summary-{id}`：Download `监听：不支持（下载）`；否则 `监听：开/关 · 防抖 Nms`。
  - `backup-config-poll-summary-{id}`：`轮询：每 N 分钟` / `轮询：每天 HH:MM`（缺失时/分 03:30）/ `轮询：已禁用` / `轮询：已关闭（mode）` / `轮询：未知模式（raw）`。
  - `backup-config-filter-summary-{id}`：`过滤：N 条规则 · 大小 ...`，大小 `不限` / `≥ min 字节` / `≤ max 字节` / `min–max 字节`（0/0 不限；max<min 时原样显示 min–max）。
  - `backup-config-strategy-summary-{id}`：`上传冲突：标签` / `下载冲突：标签` / `同步冲突：标签 · 初始化：标签`；缺失策略显示有效 Core 默认标签（例如下载 `覆盖本地`）；未知 raw 显示 `策略：未知（raw）`。
- 双语 strings 加在 `lib/core/l10n/app_strings.dart`（含所有标签/说明/风险/错误/摘要）；更新了创建副标题、同步提示（提示 Sync 策略可调且暂不支持加密）、默认值说明、编辑副标题。旧 `backup_page_test.dart` 默认提示断言同步改为 `高级选项默认使用 Core 默认值`，并加强默认折叠/摘要 0 断言。

### 5. 测试实数（本轮实测）

- 新增 `test/backup_advanced_repository_test.dart` — **4 passed**：
  1. FFI create 高级完整请求（watch/poll/filter 含未知 extras、upload/download/sync 方向只带相关策略、下载 watch=false、poll 三模式/disabled、旧最小五键请求未变）。
  2. Fake create 记录完整 args/规范化字段/raw extras/策略；legacy 无高级默认与 raw；`createGate` 门控不提前追加；`createError` 透传 CoreException 且不改列表。
  3. Fake update nested raw extras 合并、顶层未知保留、完整 poll/filter/upload strategy patch 应用、空 patch 拒绝。
  4. `BackupConfig` 解析未知策略/mode/异常定时/raw extras；Fake 仅改名不重写未知枚举/raw。
- 新增 `test/backup_advanced_page_test.dart` — **14 passed**：
  - 创建：默认折叠/summary 0/展开默认值；loading 门控禁用所有高级控件并完整上传默认请求、卡片摘要；Download Watch 强制关闭+说明+风险+只发下载策略；Sync 冲突+初始化风险+只发 sync 字段、Upload overwrite 风险/字段；切换方向隐藏并重置离开方向/不发送无关策略；watch/poll(interval/hour/minute/disabled/scheduled)/filter 大小全部客户端校验与 u32/64 位边界、max<min 非阻塞并成功；disabled poll full map/null schedule、filter trim/dedupe 换行/逗号/去点不变、创建 Core 错误内联保留高级输入与展开状态并重试成功、卡片摘要。
  - 编辑：富配置卡片+预填+方向只读+未改动保存禁用+取消零请求；仅改 Watch/Poll/Filter/Upload 策略分别只发对应 map/字段并保留 nested extras/顶层 raw、卡片逐次更新；非法输入内联禁用保存、Core 运行中拒绝内联且不改配置、恢复有效后成功且仅发 poll/filter/strategy（Watch 回归原值不再 dirty）；未知策略/未知轮询 mode/异常防抖安全回退+note、仅改名不发高级且未知值保留；修正 Watch/Poll 完整替换并保留 extras/未知策略；Download 只读 Watch/下载策略/缺失策略默认 note 仅改名不发、选 skip 只发策略；Sync 缺失 schedule/未知 init 安全默认+说明、仅改名保留 null/unknown；选策略+init 只发两字段且 poll 未动保留 null；legacy Download watch=true 显示强制关闭、仅改名保留原 raw、改防抖写 enabled=false+extras。
  - 手机 400×860：富卡片摘要换行、展开创建跨模式/方向/长输入、富编辑对话框滚动无 overflow，取消零写入。
- 旧测试最小必要更新：`test/backup_page_test.dart` 旧默认提示文案断言；`test/backup_repository_test.dart` `FakeCreateBackupCall` 全字段 record 期望（新增字段均 null）。其余旧备份测试未改。
- 定向旧备份测试（8 文件）→ **93 passed**；定向新测试（2 文件）→ **18 passed**；全量 `flutter test --no-pub` → **962 passed**（基线 944 + 新 18，无失败/无挂起，约 1 分 10 秒）。
- `flutter analyze --no-pub` → **No issues found**。
- `flutter build windows --debug --no-pub` → 成功 `√ Built build\windows\x64\runner\Debug\baidupcs_app.exe`（21.1s；再次构建冒烟含 runner 24.8s 成功）。
- `flutter test integration_test/ffi_data_smoke_test.dart -d windows --no-pub` → **All tests passed!**（真实 FFI 数据仓库只读 smoke：未登录错误、空下载列表、上传/下载边界、shares/settings/jobs、备份 manager/encryption/listConfigs 未初始化只读错误、备份密钥空白导入本地守卫、share-sync 只读订阅/previewCron；未调用真实备份 create/update/delete 写操作；step 5 汇总通过）。

### 6. 边界/未做

- 未执行真实登录/可写 Core 下备份高级配置的 create/update 持久化端到端；真实 Core 只读 smoke 不覆盖写入。恢复/保存行为依据只读 backend 源码、Fake/gated 仓库状态与 widget tests 验证；真实 Core 可能新增的校验/运行时语义（包括范围、策略执行细节、定时/时区、过滤大小/扩展名/目录匹配）仍以 Core 最终响应为准；UI 与 Fake 的校验不是 Core 的替代。
- Core 当前只读观察：备份 poll 仅 3 种 mode（无 cron），watch/poll/filter 大小/防抖/间隔的严格范围并无后端强制；客户端额外拦截 100–60000ms、u32 分钟 1..4294967295、时 0–23/分 0–59、非负 signed64 字节；`max<min` 故意仅警告不阻止以贴合 Core。真实后端对 `debounce_ms`/每配置 poll 调度/部分 filter 的执行消费有限，本轮不改后端；若产品需强制服务端范围/调度，应由 Core 增加验证/执行。
- 真实 Core 类型对未知 nested raw extras 会忽略，前端/Fake 已尽力合并发送与保留；跨真实 Core 的未知字段不保证回显。未新增真实 Core 的 extra 字段。
- 未改变基础路径/方向冲突校验、Core 加密密钥管理、真实账密/Token、自动上传/下载功能；Sync+encrypt 的 Core 拒绝仍由现有对话框加密开关/提示及 Core 错误处理；本次仅更新创建同步提示与默认高级字段，不新增加密禁用逻辑。
- 创建高级默认折叠；编辑默认展开（旧备份编辑手机测试已验证无 overflow）。Direction 创建切换重置已离开方向策略；编辑方向只读。未做真实物理键盘/系统输入；所有交互用 Flutter widget tests。
- 未改 `app/rust/**`、`app/lib/src/rust/**`、`backend/**`、`plan.md`、`docs/**`、`pubspec.yaml`；未新增依赖、未 commit、未 `flutter clean`、未启动 Android/模拟器/Android 构建。自产根目录临时测试日志（`backup_adv_*.log`）已清理。

## 备份记录统计与过期记录清理（最新）：`/backup` 记录数 + 强确认清理对话框

本轮接入自动备份**记录数据库统计**（上传记录/下载记录/加密快照）与**按天数清理过期记录**，新增强警告 + 明确勾选确认的清理对话框；只操作自动备份记录数据库，不删除文件、配置或任务。只改 `app/lib/**`、`app/test/**`、`app/integration_test/**`、`app/README.md`；未改 `app/rust/**`、`app/lib/src/rust/**`、`backend/**`、`plan.md`、`docs/**`、`pubspec.yaml`；未加依赖、未 commit、未 Android/模拟器/`flutter clean`。

### 1. Core / 生成 FFI 语义（只读对照 Lead 新增绑定与 backend；本轮未改 Rust）

- 生成 Dart（`app/lib/src/rust/api/core_api.dart`）新增：
  - `Future<BackupRecordStatsDto> getBackupRecordStats()`；DTO 字段为 `final int uploadCount/downloadCount/snapshotCount`（Rust u32 → Dart int）。
  - `Future<BackupCleanupResultDto> cleanupBackupRecords({int? days})`；DTO 字段为 `final int uploadDeleted/downloadDeleted/snapshotDeleted`。均不是 BigInt。
- Core 语义确认：
  - `getBackupRecordStats` 返回自动备份记录数据库的上传记录、下载记录、加密快照（**含已完成与未完成/目录映射**）总量（`COUNT(*)` 三张表）。只读；需要 active manager；未登录/未初始化 smoke 实测返回 `CoreException(code:'internal', message:'自动备份管理器未初始化', retryable:false)`，不返回零/空。
  - `cleanupBackupRecords({days})`：`days` 缺省（null/None）由 Core 默认 **30 天**；桥接层拒绝显式 `Some(0)`（`invalid_argument`「清理天数必须至少为 1 天」）；非 0 显式正数传 Core。
  - `cleanup_old_records(days)`：`cutoff = now - days`；删除 `updated_at < cutoff` 的 `upload_records`、`download_records`，以及 `updated_at < cutoff AND status='completed'` 的 `encryption_snapshots`。**未完成的加密快照不删除**（保留以支持未完成恢复/映射，不在清理范围）。只删除记录数据库行，**不删除本地文件、云盘文件、备份配置或任务**。需要 writable（只读拒绝）与 active manager；错误保留 Core 原始 code/message/retryable。
  - 清理**已完成**的加密快照映射可能使旧加密备份失去原始名称/映射/去重信息（不可恢复），因此 UI 强警告并强制勾选确认；未完成快照、任务、配置、本地与云端文件不受影响。
- FFI / Repository：
  - `BackupRecordStats`、`BackupCleanupResult`（`lib/data/models.dart`）：const 不可变模型；构造时防御性把负值归零；`total` / `deletedTotal` / `isEmpty` getter。
  - `BackupRepository`（`lib/data/repositories.dart`）新增 `Future<BackupRecordStats> getRecordStats()` 与 `Future<BackupCleanupResult> cleanupRecords({int? days})`。
  - `FfiBackupApi` 新增可选注入 `getRecordStats = rust.getBackupRecordStats`、`cleanupRecords = rust.cleanupBackupRecords`（旧构造调用不变）；`FfiBackupRepository`：
    - `getRecordStats` 经 `guardFfi` 调 FFI、映射 DTO、负值归零，BridgeError code/message/retryable 原样保留。
    - `cleanupRecords` 若 `days != null && days < 1`（0、负数）**本地**抛 `CoreException(code:'invalid_argument', message:'清理天数必须至少为 1 天', retryable:false)`，零 FFI；`days == null` 原样传 null 给生成 API（Core 默认 30）；正数显式传入；映射结果并保留 BridgeError code/message/retryable。
  - `auth_controller.dart` 的 `_refreshDataCaches()` 在账号切换/登出/重新登录时新增 `ref.invalidate(backupRecordStatsProvider)`，与既有 backup repository/管理/加密/配置/任务失效同批发生。
- Fake（`lib/data/fake_backup_repository.dart`）：
  - 默认统计 **upload 12 / download 5 / snapshot 3（total 20）**；`statsCalls`、`cleanupCalls`、`cleanupDays`（记录每次合法调用的原始 `days`，null 保留；`cleanupDaysHistory` 只读副本）计数。
  - `recordStatsOverride`/`cleanupResultOverride`/`cleanupDefaultResult`、`recordStatsError`/`cleanupError`、`statsGate`/`cleanupGate`；`recordStats` getter、`statsGate` 在 `_wait` 后 gate 再 error 再返回；`cleanupGate` 在 `_wait` 后 gate 再 error 再应用。
  - 非法 `days`（非 null 且 <1）本地抛同一 `invalid_argument`「清理天数必须至少为 1 天」，**不增加 cleanupCalls、不记录 cleanupDays、不等待 gate、不应用/抛出 cleanupError**。
  - `days == null` 的有效清理用 30；默认假记录年龄表（天）：upload `[1,5,10,20,40,60,90,120,200,365,500,1000]`、download `[10,40,100,400,1000]`、已完成快照 `[120,500]`、未完成快照 `[20]`（默认清理不删该未完成项）。清理删除 `age > days`（与 Core `updated_at < cutoff` 的“严格早于 N 天”一致），返回各表删除数并同步减少统计，不低于 0；例如 days=30 → 删除 upload 8 / download 4 / snapshot 2，余 4/1/1；days=7 → 10/5/2，余 2/0/1；days=1 → 11/5/2，余 1/0/1；days=90 → 5/3/2；second cleanup days=30 → 0/0/0（无剩余超过 30 天的记录）。不会修改 configs/tasks/tasks history/密钥状态。
  - `cleanupResultOverride` 优先于 `cleanupDefaultResult`：返回指定结果并从当前统计减去（clamp 0，同时修剪对应年龄表）；`recordStatsOverride` 非空时 get 返回 override，默认清理按 1000 天窗口的确定性比例策略（`days>=1000` 不删；`1<=days<1000` 时 upload/download 可删量为 `ceil(count*(1000-days)/1000)`，snapshot 保留 1 条未完成后对剩余数同公式；随后更新 override 与 backing stats）。`recordStatsOverride` 为 null 时回到内部 backing stats。零延迟 `_wait` 不创建 Timer。
  - Fake 不模拟真实 Core 的路径/加密/只读/manager 校验（错误通过脚本注入）；持久化文件/云盘等不涉及。

### 2. Provider/Controller 与并发保护

- `backupRecordStatsProvider = AsyncNotifierProvider.autoDispose<BackupRecordStatsController, BackupRecordStats>`（无 family/id；`retry` 禁用自动重试，错误由 UI 明确重试）。
- `BackupRecordStatsController`（`lib/features/backup/backup_controller.dart`）：
  - `build` 绑定 `backupRepositoryProvider` 并调用 `getRecordStats`；初始失败进入 `AsyncError`，显示 Core message。
  - `refresh()`：手动读取；失败向调用方抛出并保留旧值（旧值仍可见，不切换 loading）；`silentRefresh()`：事件/自动刷新，无值或清理中不请求；失败静默保留旧快照；成功后更新 AsyncData。
  - `cleanupRecords({int? days})`：同一时刻只允许一个清理（并发调用本地抛 `CoreException(code:'busy', message:'清理操作正在进行中，请稍候')`；`cleanupInProgress` 暴露状态）；清理失败原样抛 Core 错误且不修改统计、不强制刷新；清理成功后递增 `_statsEpoch` 使所有清理前启动的 stats 请求（含旧 `refresh/silentRefresh`）失效，再强制读取新权威统计；若该强制刷新失败，仍把成功清理结果返回给对话框并保留旧 stats 快照（不把成功清理误报成失败）。`finally` 只在同一 generation 清除 busy。
  - 旧响应防护：`build/refresh/silentRefresh/cleanup reload` 均带 generation/request seq/epoch 检查；初始 build 若在清理成功后返回也能识别并改用/返回最新 `_latestStats`，不让旧初始响应覆盖新值（专门 controller 测试覆盖）。
  - 清理进行中（含强刷 stats 期间）`refresh()/silentRefresh()` 直接返回，不发起/应用重取；完成后解除此保护。页面/账号销毁或 provider invalidate 后迟到结果不写 UI/state；清理在途 dispose 后不发起 post-cleanup stats 读取。
- 页面：
  - `/backup` 状态面板附近新增紧凑 `_BackupRecordsPanel`（`backup-records-panel`）；与 manager/encryption/configs 各自独立 AsyncValue，不加入页面初始 loading 门槛，不在 `_locked` 中：记录卡按钮不会被配置密钥/启停操作长期锁住，也不会阻塞既有操作。清理按钮仅在自身已打开请求时禁用（`_openingCleanup`）。
  - `_refreshAll`（按钮/下拉）加入 stats 刷新；`_performLiveRefresh`（backup 事件合并刷新）在已有值时调用 stats `silentRefresh`（清理中 controller 自动跳过）。
  - 页面加载骨架 key `backup-records-loading`；错误 key `backup-records-error`/文本 `backup-records-error-text`（显示 Core 原文）+ 重试 `backup-records-retry`（`invalidate(backupRecordStatsProvider)`）；统计错误仍保留清理按钮可打开独立加载的对话框。
  - 数据值 key：`backup-records-upload-count`、`backup-records-download-count`、`backup-records-snapshot-count`、`backup-records-total-count`（数值文本）；按钮 key `backup-records-cleanup`。
- 账号切换/登出/重登：stats provider 随 AuthController 失效；页面 `_resetLocalStateForAccountChange` 重置 `_openingCleanup`；清理对话框自身通过 `authControllerProvider` 监听账号变化（见下）自动关闭，旧清理完成不乱写新账号 stats。测试覆盖在途清理期间切账号和打开对话框时 logout。

### 3. 清理对话框 `lib/features/backup/backup_records_cleanup_dialog.dart`

- `showBackupRecordsCleanupDialog(context)`：`barrierDismissible:false`、route name `backup-records-cleanup-dialog`、`AlertDialog(key:'backup-records-cleanup-dialog', scrollable:true, maxWidth:560, phone 12px inset)`；返回 `Future<void>`。
- 顶部独立统计块（key `backup-records-cleanup-stats`）自行通过 repository 读取（不依赖页面卡片 AsyncValue）：
  - 加载 key `backup-records-cleanup-stats-loading`，静态骨架 + 文本 `正在加载记录统计…`（无无限动画/Timer）。
  - 错误 key 文本 `backup-records-cleanup-stats-error-text`（Core 原文）+ 重试按钮 `backup-records-cleanup-stats-retry`；busy 时禁用。
  - 数据值 key：`backup-records-cleanup-upload-count`、`backup-records-cleanup-download-count`、`backup-records-cleanup-snapshot-count`、`backup-records-cleanup-total-count`；用 Wrap 在窄屏换行，不溢出。
  - 清理成功后本对话框 bump stats seq、清空错误并重新拉取顶部统计（旧请求按 seq 丢弃）；页面卡片由 controller 同步刷新。
- 天数输入 `backup-records-cleanup-days`（默认 `30`、非 busy 可编辑）：`TextField` number keyboard，无 digits-only formatter（以让非法文本显示内联错误）；客户端要求整数 `1..36500`，空/非数字/小数/0/负数/超 36500 统一内联错误「清理天数必须为 1–36500 之间的整数（天）」并禁用确认；helper 动态「只清理早于 N 天的记录（1–36500 天，默认 30 天）」。`days` 以显式 int 传给 `cleanupRecords`。
- 强警告文本 key `backup-records-cleanup-warning`（随有效输入 N 更新）：将永久删除早于 N 天的上传记录、下载记录及已完成的加密快照映射；未完成的加密快照、任务、备份配置、本地文件与云盘文件不受影响；清理已完成快照映射可能使旧加密备份原始名称、映射与去重信息不可恢复，需谨慎确认。
- 确认复选框 `backup-records-cleanup-ack`（原生 `Checkbox`，默认未勾选；标签点击也可切换）文案：「我已知晓：过期记录/已完成快照将被永久删除且不可恢复」。确认按钮 `backup-records-cleanup-confirm` 仅当 `!_submitting && _ack && 天数合法` 时可用；取消 `backup-records-cleanup-cancel`、关闭 `backup-records-cleanup-close`（标题栏 IconButton）非 busy 可用，均零请求。
- 提交：busy 时 `_submitting=true`：天数输入、确认复选框（含标签点击）、确认、取消、关闭、统计重试全部禁用；`PopScope(canPop:false)` + 非 barrier 关闭防重；确认按钮显示静态 hourglass 图标 + `正在清理…`（无无限动画）。调用 `backupRecordStatsProvider.notifier.cleanupRecords(days: valid)`。
- 失败：`backup-records-cleanup-error` 容器 + `backup-records-cleanup-error-text` 显示 Core 原文；对话框保持打开，保留输入天数、勾选状态、无成功结果；不刷新统计（controller 未在失败时重取）；可修正后重试。
- 成功：在对话框内显示结果块 `backup-records-cleanup-result`（Text key 直接可读）：
  - 有删除：`已清理上传记录 X 条、下载记录 Y 条、加密快照 Z 条`。
  - 三项全 0：`已清理上传记录 0 条、下载记录 0 条、加密快照 0 条；没有可清理的过期记录`。
  - 成功后清空 `_ack`（再次清理需重新确认）、保留/允许编辑天数（更改天数会清除旧结果）、保留对话框打开可再次清理；同时触发页面/对话框 stats 刷新。关闭/取消后重新打开恢复默认 30 天/未勾选/无结果/全新 header 拉取。
- 账号/会话：`_CleanupDialogAccountGuard` 监听 `authControllerProvider`；账号 uid 变化或登出时 post-frame 用 `Navigator.removeRoute(ModalRoute.of(context))` 强制关闭本对话框（即使清理 busy/PopScope 拦截也关）；dispose 时 bump 本地 stats seq，迟到响应不 setState。旧在途清理由 controller generation/mounted 保护。

### 4. 测试实数（本轮实测）

- 新增 `test/backup_records_repository_test.dart` — **10 passed**：
  - 模型 const/total/负值 clamp；FFI getRecordStats mapping/负值 clamp/BridgeError；cleanup explicit/null/max 传参、结果映射/负值 clamp、days 0/-1/-36500 本地 invalid_argument 零 FFI、BridgeError readonly/retryable；Fake statsGate/override/error/retry/statsCalls；Fake 默认年龄表 days=30/null→30、二次清零、days 90/1、不修改 configs/tasks；cleanupResult/Default override 优先级、stats clamp 0、cleanupDays 记录、recordStatsOverride 减少；非正数拒绝不增 cleanupCalls/不记录/不等待 gate/不应用 error；cleanupGate/cleanupError 后统计不变、重试成功。
- 新增 `test/backup_records_controller_test.dart` — **7 passed**：
  - 加载/refresh 更新/失败保留旧值/silentRefresh 吞错保留/初始错误经 refresh 恢复；repository 切换/invalidation 重建（新 repo 数据，旧 repo 不再调用）；清理成功 epoch 失效旧 refresh、清理中手动与静默刷新均跳过、旧 pending refresh 迟到不覆盖新 stats；初始 build pending 与 cleanup 竞态最终保持 cleanup 后新 stats；cleanup 错误原样抛出状态不变；cleanup 成功但强刷失败仍返回结果并保留旧 stats；并发 cleanup busy；非法 days 走仓库 invalid_argument 且不泄 busy；dispose 在途清理安全返回结果且不再发 stats 读取。
- 新增 `test/backup_records_cleanup_page_test.dart` — **9 passed**：
  - 页面 stats loading gate 不阻塞 manager/encryption/configs/新建/密钥/清理按钮，完成后显示 12/5/3/20，刷新按钮更新计数；
  - 页面 Core 错误「自动备份管理器未初始化」内联+重试且其他面板可用；错误下打开对话框 header 错误可独立重试成功而页面卡片保持错误，页面重试成功后恢复；
  - 对话框默认 30 天/未勾选/确认禁用、独立 header 计数、强警告全部关键内容、ack 标签、1..36500 边界与 0/负数/空/小数/非数字/36501/巨数内联错误、未勾选/取消/关闭零请求、重新打开重置；
  - 确认发送 days=30、cleanupGate busy 全部控件禁用（含 checkbox/close）、成功结果 8/4/2 文案、清理后页面与对话框计数均变 4/1/1/6、ack 清零需重新勾选、第二次清理 0 删除零文案、改天数清结果、取消/重开；
  - cleanupResultOverride 20/1/5 显示与统计 clamp 0/4/0；对话框 header stats loading→error→retry 独立于成功页面卡片；清理失败 Core readonly 原文内联、保留 days=7 与已勾选 ack、不刷新；清除错误重试成功不同结果 3/2/1 且刷新两处统计；
  - 在途清理期间切账号自动关对话框、旧 repo dispose、旧清理完成不覆盖新账号计数；logout 在对话框打开时自动关并进登录页；手机 400×860 记录卡/对话框/警告/错误/ack/确认可达无溢出且取消零请求。
- 真实冒烟 `integration_test/ffi_data_smoke_test.dart` 扩展（未运行真实 cleanup 写）：未登录真实 `backup.getRecordStats()` 断言 `CoreException(internal, '自动备份管理器未初始化', retryable:false)`（实测通过）；本地 `backup.cleanupRecords(days: 0 / -1 / -365)` 断言 `CoreException(invalid_argument, '清理天数必须至少为 1 天', retryable:false)` 零 FFI（实测通过）；从不以 null/正数调用真实 cleanup，不写记录库；既有 manager/encryption/listConfigs、key import blank guard 与其余只读 smoke 保持通过。
- 旧测试仅必要页面滚动兼容更新（只加滚动，不删除/不弱化任何断言）：
  - `test/backup_live_refresh_test.dart` `_expand` 先 `scrollUntilVisible` 到 config toggle；
  - `test/backup_page_test.dart` 手机布局测试滚动到第一张 config 卡后再断言；
  - `test/backup_advanced_page_test.dart` 手机响应式测试滚动到 config 摘要后 `_expectCardSummary`；
  - `test/navigation_test.dart` compact shell 点进 backup 后滚动 backup-list 到首张 config 卡。
  原因：新增记录卡使手机初始 viewport 下方的懒加载 ListView 尚未 onstage 卡片；页面仍可滚动、无 overflow，原有功能断言全部保留。其余旧 962 测试未改。
- 实数与命令结果：
  - `flutter analyze --no-pub` → **No issues found**。
  - 新定向 `flutter test --no-pub test/backup_records_repository_test.dart test/backup_records_controller_test.dart test/backup_records_cleanup_page_test.dart` → **26 passed**（10 + 7 + 9）。
  - 全量 `flutter test --no-pub` → **988 passed**（基线 962 + 新 26；无失败/无挂起，约 49 秒）。
  - `flutter build windows --debug --no-pub` → 成功 `√ Built build\windows\x64\runner\Debug\baidupcs_app.exe`（23.0s；FFI bridge 正常编译）。
  - `flutter test integration_test/ffi_data_smoke_test.dart -d windows --no-pub` → **All tests passed!**（集成构建 15.0s；真实 Core 未登录 getRecordStats manager 未初始化错误与本地非法清理天数守卫均通过，真实 cleanup 未被调用）。

### 5. 边界/未做

- 未执行真实登录/可写 Core 的清理与统计端到端（尤其真实记录库中已完成/未完成快照、按 updated_at cutoff 删除数、只读拒绝）：真实冒烟只验证未登录 getRecordStats 错误与本地零 FFI 非法天数守卫；未调用真实 cleanup(null/正数)，未联网、未写入用户记录库。写入/清理后果（加密快照映射丢失不可恢复等）依据只读 backend/Core 语义、Fake/gated controller 与 widget 测试验证，真实结果仍以 Core 响应为准。
- 天数限制分层：Core 缺省 30、桥接拒绝 `Some(0)`；FFI repository/Fake 本地拒绝所有非 null `days < 1`（比桥接 Some(0) 更严格，含负数）；UI 额外限制 1..36500 并要求强警告+勾选确认；Core 对大天数/范围行为不在此客户端保证，UI 的 36500 上限是防误触的客户端策略。
- Fake 的 12/5/3 计数、年龄表、比例公式及“1 条未完成快照保留”只用于可预测测试，不声称等于真实 Core 数据库内容/时间分布；真实快照完成状态过滤、映射影响由 Core 执行。Fake 不模拟只读/manager 校验。
- 清理对话框在手机/桌面无 overflow、busy 静态 loading；未做真实物理键盘/系统输入，全部交互由 Flutter widget tests 验证。没有新增依赖、没有设计新模型字段写入 Core 或在后端实现新统计/清理逻辑（使用 Lead 新生成 FFI）。
- 旧页面新增记录卡后手机首张配置卡初始在 viewport 下方，旧测试以真实滚动到目标保持原断言；导航/备份页面仍可滚动且无 overflow。

### 6. 普通文件下载任务「打开所在文件夹」（最新）

#### 目标与显示条件

- 为普通文件下载任务卡新增次要操作「打开所在文件夹」：仅当
  `task.kind == download && !task.isFolder && task.location.trim().isNotEmpty`
  且任务处于终态 `completed` / `failed`，宿主能力 `supported == true` 时显示。
  running / paused / queued、文件夹下载（`isFolder == true`）、上传、location
  为空/纯空白、能力查询中/false/查询失败均隐藏。
- 按钮在卡片底部独立一行：`OutlinedButton.icon` + `Icons.folder_open_rounded`
  + 可见文字「打开所在文件夹」+ `Tooltip`（「在系统文件管理器中打开所在文件夹并选中文件」），
  key 为 `transfer-open-folder-<task.id>`；不改变既有顶部操作行的顺序/key
  （`task-action-<id>` / `task-remove-<id>`），旧测试默认仓库 unsupported 时完全不渲染
  该行，历史布局/高度不变。
- 下载批量选择模式下单卡操作隐藏时该按钮一并隐藏（`_TransferList` 普通文件卡
  `selecting == true`）；文件夹卡在选择模式仍保留文件夹操作，但因 `isFolder`
  永远不会出现「打开所在文件夹」。上传批量选择模式本来无上传文件按钮，上传任务
  永不显示。批量/当前打开操作 busy 时按钮禁用（`onPressed == null`）；其它任务的
  卡片互不影响，也不锁住暂停/继续/重试/移除或整页。
- 字符串（`lib/core/l10n/app_strings.dart`）：动作「打开所在文件夹 / Open containing
  folder」、打开中「正在打开… / Opening…」、成功「已在文件管理器中打开 / Opened in
  file manager」、工具提示「在系统文件管理器中打开所在文件夹并选中文件 / Open the
  containing folder in the system file manager and select the file」。

#### 数据层与能力缓存

- `lib/data/models.dart`：
  - 新增 `OpenFolderCapability { bool supported; String? reason; }`（映射 Core
    `OpenFolderCapabilityDto`，reason 保留 Core 诊断原文，不在页面作为错误展示）。
  - `CoreException` 增加可选 `String? details`（默认 null，旧构造调用不变）；
    `mapBridgeError`（`lib/data/ffi/ffi_errors.dart`）现保留原始
    `code/message/retryable/details`，其余 FFI 仓库自动受益。
- `lib/data/system_repository.dart`：`SystemRepository` 接口
  `Future<OpenFolderCapability> getOpenFolderCapability()` 与
  `Future<void> openLocalFolder(String path)`；同文件提供 `FakeSystemRepository`，
  `lib/data/fake_system_repository.dart` 是兼容导出（同时导出契约/模型）。
- `lib/data/ffi/ffi_system_repository.dart`：`FfiSystemRepository` 包装生成绑定，
  `FfiSystemApi` 可整体注入，也可用两个可选回调注入（默认
  `rust.getOpenFolderCapability` / `rust.openLocalFolder`）。capability 映射
  `supported`、`reason` 原值；open **原样转发 path**（不 trim/不本地校验/不本地
  规范化，使真实 Core 的错误 code/文案保持原样），经 `guardFfi` 将
  `BridgeError` 转成 `CoreException`，保留 code/message/retryable/details。
- `FakeSystemRepository` 默认 `supported=false`、构造默认零延迟、不触碰真实 FFI/Explorer；
  可设 `supported/reason/capabilityError/openError/capabilityGate/openGate/existingPaths/latency`，
  记录 `capabilityCalls/openCalls/openedPaths/lastOpenedPath`。`existingPaths`
  可模拟 Core 形状错误：空白 `invalid_argument`「路径不能为空」、不在集合中的路径
  `not_found`「路径不存在: <path>」；为 null 时除显式脚本错误外 open 成功。
  打开报错在调用/路径记录后生效，便于断言尝试次数和原件路径。
- `lib/data/providers.dart`：`systemRepositoryProvider` 默认返回
  `FakeSystemRepository(latency: fakeLatencyProvider)`（未支持；demo 默认 420ms，
  `pumpTestApp` 测试 harness 覆写为零延迟）；demo/Core 不可用/所有旧 widget tests 不弹真实
  文件管理器。`lib/main.dart` 在真实 Core 可用时 override 为
  `FfiSystemRepository()`（所有宿主均注入；Android/无桌面宿主由 Core capability
  返回 false 后隐藏按钮，Windows/macOS 支持、Linux 由 Core 检查 DISPLAY/WAYLAND）。
- `lib/features/transfers/open_local_folder_controller.dart`：
  `openFolderCapabilityProvider = FutureProvider<OpenFolderCapability>` 全应用共享/
  缓存，非 autoDispose、不按账号失效（能力是宿主常量）。多张卡/切换 tab 只读取
  同一结果，最多一次 capability 查询；查询抛错（CoreException 或任意异常）被吞并
  视为 `OpenFolderCapability(supported: false)`，provider 不进入 AsyncError，页面
  不展示横幅/阻塞任务列表；仅当 `systemRepositoryProvider` 被替换时重建一次。
  页面用 `.value?.supported ?? false`：加载中 null、false、失败都隐藏。

#### 点击、防重入与生命周期

- 点击调用
  `ref.read(systemRepositoryProvider).openLocalFolder(task.location.trim())`，
  每次真实调用只传一次已 trim 的本地路径；不调用 `TransferListController`、
  不刷新列表/不触发事件、不改任务状态/不改进度/错误/选择集合，也不发起任何网络
  请求。Fake 测试断言原任务 location 仍保留其前后空格，而传给仓库的是 trim 后值。
- 状态位于 `_TransferCardState`（每卡独立）：`_openingFolder`、generation token、
  `setState`；回调期间按钮禁用，图标换为 14px `CircularProgressIndicator`、文字
  「正在打开…」。`_handleOpenFolder` 同步 guard 使快速连点/禁用期间重复点击只调用
  一次；回调的 `finally` 在 `mounted` 且 generation 匹配时清除 busy。其它卡片各自
  独立可并行打开；同卡暂停/重试/移除按钮保持原有可用性（仅 batchBusy 原逻辑）。
  输入/卡片 key 变更或新请求会推进 generation，旧完成不覆盖新状态。
- 成功：`AppSnackBar.show(context, '已在文件管理器中打开')`；失败：CoreException
  且 message 非空时显示 Core 原文（`DEMO_UNAVAILABLE` 与原页面一致映射 demoCoreError），
  非 Core/空消息显示通用「发生了一点问题，请稍后重试。」；均 `isError: true`。
  SnackBar 不由页面持有，而由卡片在可见且仍 mounted 时展示。
- 安全：任务被移除（无论先点移除/列表事件移除）时卡片 State dispose，晚到结果
  不 `setState`、不弹成功/失败 SnackBar；真正页面 dispose（logout/路由销毁）同样
  `mounted == false`。离开 transfer tab 到其它 shell 分支时页面可能仍 mounted 但被
  `TickerMode` 停用，卡片检查 `TickerMode.valuesOf(context).enabled`，晚到结果不弹
  SnackBar，但 `finally` 仍清除本地 busy，返回后按钮恢复可用，不停留在「正在打开…」。
  账号切换/登出不依赖 capability 结果，也不需要重新查询能力；卡内无任务/账号数据
  写回。测试覆盖任务移除、跨 tab 导航与 logout。

#### 改动文件与新增测试

- 新文件：
  - `lib/data/system_repository.dart`（接口/模型导出/Fake）
  - `lib/data/fake_system_repository.dart`（兼容导出）
  - `lib/data/ffi/ffi_system_repository.dart`
  - `lib/features/transfers/open_local_folder_controller.dart`
  - `test/system_repository_test.dart`（6 tests）
  - `test/open_local_folder_controller_test.dart`（4 tests）
  - `test/open_local_folder_widget_test.dart`（12 tests）
- 修改：
  - `lib/data/models.dart`（OpenFolderCapability、CoreException.details）
  - `lib/data/ffi/ffi_errors.dart`（details 透传）
  - `lib/data/providers.dart`、`lib/main.dart`（provider 默认/真实注入）
  - `lib/core/l10n/app_strings.dart`（中英文案）
  - `lib/features/transfers/transfers_page.dart`（能力读取/卡片接线）
  - `lib/features/transfers/widgets/transfer_card.dart`（条件渲染/按钮/busy/SnackBar）
  - `integration_test/ffi_data_smoke_test.dart`（真实只读 capability + 安全错误路径）
  - `README.md`（本节）
- 新测试内容：
  - 仓库测试：FFI 两类注入映射、DTO reason、原样转发含空白/空串路径；BridgeError
    的 `invalid_argument/not_found/forbidden/internal` code/message/retryable/details
    全部保留；Fake 默认/calls/路径/gates/脚本错误/existingPaths 错误形状。
  - controller/provider：默认注入 Fake 不触发 native；共享缓存只查一次；能力失败
    返回 unsupported 且无 AsyncError；替换仓库依赖后按新宿主重建。
  - Widget：完整显示矩阵（completed/failed 普通文件显示；running/paused/queued、
    空白 location、文件夹下载、上传隐藏；capability 只查一次）；capability 加载门控
    与 false；查询异常无按钮/无错误横幅/SnackBar且既有暂停仍可用；下载批量选择模式
    隐藏并退出恢复；成功 busy（disabled + 小进度 + 文案、重复点击仅一次、其他操作
    可用）后成功 SnackBar 且任务/列表不变；多卡同时独立点击；失败显示 Core 原文并
    恢复按钮/不改失败任务；通用非 Core 错误；打开中被移除既不阻塞移除也不误弹成功/
    不崩溃；离开 transfers 分支再返回不误弹且无 stale busy；logout 销毁页面后晚到
    完成不写状态/不弹 SnackBar；1440 桌面与 400×860 手机长文件名/长路径无 overflow。

#### 实数与命令结果

- `flutter analyze --no-pub` → **No issues found!**
- 新增定向测试 `flutter test --no-pub test/system_repository_test.dart
  test/open_local_folder_controller_test.dart test/open_local_folder_widget_test.dart`
  → 6 + 4 + 12 = **22 passed**（分文件定向及合并运行均通过）。
- 旧 transfer 相关定向（10 个 `test/*transfer*test.dart`，首次改动后回归）→
  **88 passed**；既有下载/上传批量 widget 测试无修改仍通过。
- 全量 `flutter test --no-pub` → **1010 passed**（基线 988 + 新 22；最终含 logout
  安全新增测试，约 48 秒；无失败/跳过）。
- `flutter build windows --debug --no-pub` → 成功
  `√ Built build\windows\x64\runner\Debug\baidupcs_app.exe`（19.5s）。
- `flutter test integration_test/ffi_data_smoke_test.dart -d windows --no-pub` →
  集成构建 15.6s，**All tests passed!**（最终一次通过；含此前全部只读 smoke 步骤）。
  本次实际观测：
  - 真实 Windows 宿主 `getOpenFolderCapability()`：`supported=true reason=null`
    （断言 true 通过）。
  - `openLocalFolder('')`：`code=invalid_argument message=路径不能为空
    retryable=false details=status_code=400`，断言 code/message/retryable/details
    通过；无 spawn。
  - 不存在的绝对路径
    `D:\TempReal\__pcs_no_such_open_folder_1797697737283416`（动态选一个
    `FileSystemEntity.typeSync == notFound` 的路径，不创建目录）：
    `code=not_found message=路径不存在: D:\TempReal\__pcs_no_such_open_folder_1797697737283416
    retryable=false details=status_code=404`，断言 code、message 含「路径不存在」及
    该路径、retryable、details 通过；Core 在元数据检查处拒绝，无 Explorer 启动。
  - 备注：真实 BridgeError.details 实测是数值业务/HTTP 状态（空路径
    `status_code=400`、不存在 `status_code=404`），不是符号 `invalid_argument`/
    `not_found`；最初按符号断言失败后已改为断言 `status_code=` 前缀并记录真实值。
    `FfiSystemRepository` 本身原样保留 details，未在客户端改写为符号码。
- 清理：自建根目录临时日志已删除；smoke 后按命令行检查无残留 open-folder
  Explorer 子进程（该检查只命中检查命令自身/DSH 进程，无 explorer.exe 命令行）。

#### 边界与未做

- **没有对任何存在的本地路径调用真实 `openLocalFolder`**，没有实际弹出/目视验证
  Explorer `/select,` 选中文件或打开目录，也没有调用真实可写/已登录 Core 或 HTTP
  `/api/system/open_folder`（未验证 HTTP Origin 校验；这里直接走桥接）。UI 成功
  SnackBar 仅表示桥接调用成功返回，不证明系统文件管理器窗口在前台。真实系统调用
  的路径选择/选中/失败行为依据 Core 源码及只读错误 smoke；错误路径 smoke 覆盖
  invalid_argument/not_found，forbidden（Android/无桌面）与 internal spawn 失败
  仅由仓库 BridgeError 映射与 Fake/UI 测试覆盖，未在对应宿主实测。
- 实际 Core 约束（源码确认）：输入先 trim；空/纯空白为 `invalid_argument`
  「路径不能为空」；相对路径按后端工作目录解析、目录/文件均须真实存在，否则
  `not_found`「路径不存在: <trim 后原始输入>」；Windows 对含 `"` 的路径在
  Explorer 参数助手处以「路径包含非法字符」拒绝（spawn 包装为 internal
  「打开文件夹失败: …」）；启动失败同样是 internal 前缀。仅 UI 传入
  `task.location.trim()`，FFI 不重复 trim/规范化；Windows 文件用 `/select,`，
  目录直接打开。真实 smoke 未对含引号路径发 open（Core 自身会拒绝，但无必要冒险）。
- 该按钮仅服务普通文件下载；文件夹下载、上传、分享转存任务没有此按钮，也没有
  实现目录专用的「已打开文件夹」SnackBar 分支（文件夹卡被显式排除）。不改变
  Rust/backend/`docs/`/`plan.md`/pubspec/依赖，不提交、不运行 Android/模拟器、
  不 clean。
- 能力缓存是进程级 FutureProvider 缓存；若宿主图形环境在进程存活期间动态变化
  （非典型），按钮不会自动轮询发现，需替换依赖/重启应用。查询失败缓存为不支持且
  不提供 UI 重试，符合「仅影响按钮显示、不阻塞任务列表」。账号切换不触发重查；
  晚到调用安全依赖卡片本地状态卸载/TickerMode 防护，不写回任何账号/任务仓库。

### 7. Android 公共 Download/BaiduPCS 默认下载目录与系统文件夹选择器（最新）

#### 背景与结果

- 旧 Android Core home 在 `getApplicationSupportDirectory()/core`（APP 私有），
  Core 默认 `download_dir = cwd/downloads`，普通文件管理器看不到下载文件。本次在
  Android 上把旧内部默认迁移到公共存储
  `Environment.getExternalStoragePublicDirectory(DIRECTORY_DOWNLOADS)/BaiduPCS`
  （实测 `/storage/emulated/0/Download/BaiduPCS`，即手机文件管理器的
  `Download/BaiduPCS`）；Core home/配置仍留在应用私有目录，只是
  `download.download_dir` 指向公共目录。用户自定义的外部路径不被覆盖。
- 仅改 Android 存储/选择器相关 Dart、Kotlin、Manifest、测试和本 README。
  **未改** Lead 的动画文件（`app_tokens.dart`、`app_theme.dart`、`app_shell.dart`、
  `files_page.dart`、`core_status_banner.dart`、`account_manager_sheet.dart`、
  `test/motion_test.dart`），未改 Rust/backend/docs/plan/pubspec，未加第三方依赖，
  未 commit/clean。

#### 改动文件

- 新增 Dart：
  - `lib/core/storage/android_storage.dart`：`AndroidStoragePlatform` 接口、
    `MethodChannelAndroidStoragePlatform`（channel `baidupcs/android_storage`）、
    `FakeAndroidStoragePlatform`、`AndroidStorageException`、picker 流程 helper
    `pickAndroidDownloadDirectory`。
  - `lib/core/storage/android_storage_controller.dart`：`AndroidStorageConfigApi` /
    `FfiAndroidStorageConfigApi`、`AndroidDownloadDirectoryMigrator`、状态模型、
    `AndroidStorageController`、`androidStorageEnabledProvider` /
    `androidStoragePlatformProvider` / `androidStorageConfigApiProvider` /
    `androidStorageControllerProvider`、`settingsRefreshVersionProvider`。
  - `lib/core/storage/android_storage_widgets.dart`：
    `AndroidStoragePermissionHost`（根级首次授权/错误/重试弹层）与
    `AndroidStorageSettingsNotice`（设置页提示/去授权/重试）。
- 新增 Kotlin：
  - `android/app/src/main/kotlin/com/baidupcs/baidupcs_app/AndroidStorageBridge.kt`
- 修改：
  - `android/app/src/main/kotlin/com/baidupcs/baidupcs_app/MainActivity.kt`：
    `FlutterActivity` 扩展，注册 MethodChannel、转发 Activity/权限结果、销毁清理。
  - `android/app/src/main/AndroidManifest.xml`：权限与 legacy 开关（见下）。
  - `lib/app/app.dart`：仅把根 `MaterialApp.builder` 的 child 包在
    `AndroidStoragePermissionHost` 中；非 Android/禁用时原样返回 child，不触碰
    shell/动画文件。
  - `lib/data/providers.dart`：新增 `coreHomeDirectoryProvider`（默认 null）。
  - `lib/main.dart`：`_bootstrapCore()` 返回记录附带 `homeDirectory`；ProviderScope
    override `coreHomeDirectoryProvider`；真实 Core 可用时注入
    `FfiAndroidStorageConfigApi`；仅 `core.available && Platform.isAndroid` 注入
    Android picker 与 `androidStorageEnabledProvider=true`。
  - `lib/features/settings/transfer_storage_section.dart`：现有 picker 错误 SnackBar
    优先显示 `AndroidStorageException`/`CoreException` 的可读消息（StateError 等仍是
    旧通用文案）；表单 key 带 settings 刷新版本（迁移后重载配置）；Android 启用时
    在表单上方显示 `AndroidStorageSettingsNotice`。既有保存/校验/Windows picker 语义
    未改。
  - `lib/core/l10n/app_strings.dart`：Android 权限标题/说明、去授权/重试/稍后、
    正在检查/请求/准备、公共目录提示等中英文案（模拟器系统英文时显示英文）。
- 新增测试（未修改旧断言）：
  - `test/android_storage_platform_test.dart`（12 tests）
  - `test/android_storage_migration_controller_test.dart`（13 tests）
  - `test/android_storage_widget_test.dart`（10 tests）
  - `app/README.md`（本节）

#### Manifest / 权限

- `MANAGE_EXTERNAL_STORAGE`（Android 11+ / API 30+ 所有文件访问权限）；
  `WRITE_EXTERNAL_STORAGE` 设置 `android:maxSdkVersion="29"`（Android 10 及以下
  运行时权限）；`<application android:requestLegacyExternalStorage="true">`
  （帮助 API 29 使用直接路径写入）。`INTERNET` 保留。这是直发侧载工具所需的
  公共存储写入权限，首次升级需用户授权；不引入 permission_handler 等插件。
- API 30+：`Environment.isExternalStorageManager()`；请求时先启动
  `Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION` +
  `Uri.parse("package:$packageName")`，`ActivityNotFoundException` 时回退
  `ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION`；返回后在回调重新查询
  `isExternalStorageManager()`，用户仅返回未开开关则返回 `false`。
- API <=29：`checkSelfPermission(WRITE_EXTERNAL_STORAGE)`，未授予时通过
  Activity Result `RequestPermission` 请求运行时权限，回调返回
  `granted && hasStoragePermission()`。API<23 按安装时权限处理（当前 Flutter
  minSdk 高于此，仅防御）。

#### 原生 Android 桥（`baidupcs/android_storage`）

- `FlutterActivity` 在此 Flutter 版本继承 `android.app.Activity`（不是
  `ComponentActivity`），没有内置 `registerForActivityResult`。桥内自建
  `androidx.activity.result.ActivityResultRegistry` 子类：用
  `ActivityResultLauncher` + `ActivityResultContracts.StartActivityForResult` /
  `RequestPermission`（androidx Activity Result APIs）；`onLaunch` 对
  StartActivity 调 `activity.startActivityForResult`，对 RequestPermission 调
  `activity.requestPermissions`；`MainActivity.onActivityResult` /
  `onRequestPermissionsResult` 优先转发给桥的 `dispatchResult`，未处理才调
  `super`。构造桥时（`onCreate` 在 `super` 前、Activity 到 STARTED 前）一次性
  注册全部 launcher。
- 方法（`MethodChannelAndroidStoragePlatform` 对应）：
  - `getPublicDownloadDir` → `String`：`File(Environment.getExternalStoragePublicDirectory(
    Environment.DIRECTORY_DOWNLOADS), "BaiduPCS").absolutePath`。
  - `hasStoragePermission` → `bool`。
  - `requestStoragePermission` → `bool`：已授权直接 true；否则启动系统页/请求，
    等 launcher 回调后只回复一次。并发 permission/pick 请求返回
    `PlatformException(code:"storage_busy", message:"上一个系统授权或文件夹选择操作尚未完成，请稍候重试")`；
    Activity 销毁时 pending Result 只回复一次 `activity_destroyed`
    「页面已关闭，请重新尝试」，后续回调/IO 变 no-op，不重复回复。
  - `ensureDirectory({"path": path})` → `bool`：**主线程不阻塞**，单线程
    `Executors.newSingleThreadExecutor()` 执行，`Handler(Looper.getMainLooper()).post`
    回主线程回复；跟踪 pending IO Result，dispose 时逐个一次性回复/清理。校验：
    非空、绝对路径、无 `..` 段、`File.canonicalFile` 规范化后必须等于或在
    `Environment.getExternalStorageDirectory().canonicalPath` 下（前缀边界检查）；
    否则 `PlatformException(code:"invalid_path", message:"所选路径不在手机公共存储中，
    请选择手机内部存储中的文件夹")`。通过后 `mkdirs()`（若需）、确认
    `isDirectory`，实际在目录内创建 `.baidupcs_write_probe_<nanoTime>_<pid>`、写入
    bytes、flush、`fd.sync()`，再删除探针；目录创建/写入/删除探针失败返回 false
    （不猜测可写）。smoke 后公共目录内无探针残留。
  - `pickDirectory` → `String?`：先检查已授权（未授权返回
    `permission_denied`「需要授予“所有文件访问权限”才能选择公共文件夹…」）；启动
    `Intent(ACTION_OPEN_DOCUMENT_TREE)`，flags
    `GRANT_READ|WRITE|PERSISTABLE|PREFIX_URI_PERMISSION`，API>=26 附
    `DocumentsContract.EXTRA_INITIAL_URI = buildDocumentUri(
    "com.android.externalstorage.documents","primary:Download")`。取消/无 URI →
    null；成功先 best-effort `takePersistableUriPermission(uri, READ|WRITE)`
    （忽略 SecurityException/IllegalArgumentException），再映射：
    - 仅接受 authority `com.android.externalstorage.documents`；其他（cloud/Drive/
      Downloads provider 等）→ `PlatformException(code:"unsupported_provider",
      message:"请选择手机内部存储中的文件夹")`。
    - `DocumentsContract.getTreeDocumentId(uri)` 按首个 `:` 拆为 volumeId/relative：
      * `primary:<relative>` → `File(Environment.getExternalStorageDirectory(),
        relative)`（相对空为共享根；拒绝绝对相对段/`..`，canonical 必须仍在共享根内）；
      * `raw:/storage/emulated/0/...` → 该绝对路径 `canonicalFile`，同样校验在共享
        根内；
      * 其他卷 `<volumeId>:<relative>`（如 `1234-ABCD:dir`）→
        `/storage/<volumeId>/<relative>`；volumeId 仅 `[A-Za-z0-9_-]+`，volumeroot
        `/storage/<volumeId>` 必须实际存在且为目录，canonical 必须在卷根内；
        不存在/不安全 → `unsupported_provider`/`invalid_path`。
    - 映射后校验目录存在（tree 选的已有目录；若物理路径缺失尝试 `mkdirs()`），必须
      是目录，返回 `canonicalFile.path`；失败给中文可读错误。
  - 注意：按任务安全要求 `ensureDirectory` 的写入白名单只允许主共享存储
    `Environment.getExternalStorageDirectory().canonicalPath`；因此副卷/SD 卡即使
    映射出 `/storage/<volumeId>/...`，后续 Dart `ensureDirectory` 仍会因不在主共享
    根内返回可读拒绝，不会写入。主存储 Download/BaiduPCS 正常工作。

#### Dart 平台/service 与 picker

- `MethodChannelAndroidStoragePlatform` 将 `MissingPluginException` →
  `AndroidStorageException('channel_unavailable', '当前设备不支持系统文件夹选择，请检查安装包是否完整或直接输入路径')`；
  `PlatformException` 用 code 对应中文提示（`storage_busy`、`permission_denied`、
  `unsupported_provider`、`invalid_path`、`directory_unwritable`、
  `activity_unavailable`、`activity_destroyed`、`io_error` 等），未知 code 仅接受
  ≤240 字且含中文的受控原生消息，英文/堆栈/过长消息退回通用中文提示，不把原始
  堆栈当用户文案；null/类型错误 → `invalid_response`。正常 `pickDirectory` 的
  null 仍表示取消；空白返回 `invalid_response`。
- `FakeAndroidStoragePlatform`：默认 `publicDir=/storage/emulated/0/Download/BaiduPCS`、
  `permitted=false`、`writable=true`、`requestResult=true`、零延迟、不触真实
  channel/文件系统；可变 `permitted/writable/requestResult`、`pickedPaths` 队列
  （null=取消）、`latency`、各方法 error/gate、`callLog`、`getPublicDirCalls`、
  `hasPermissionCalls`、`requestPermissionCalls`、`ensureDirectoryCalls`、
  `pickDirectoryCalls`、`ensuredPaths`、`returnedPickedPaths`。gates 在记录调用后
  等待；脚本错误原样抛出；成功请求会同步把 fake `permitted=requestResult`。
- `pickAndroidDownloadDirectory(platform)`：`hasStoragePermission` → 未授权则
  `requestStoragePermission`，返回 false 抛 `AndroidStorageException(
  'permission_denied','需要授予“所有文件访问权限”才能选择公共文件夹，请在系统设置中
  开启后重试')`，不启动 picker/ensure；已授权则 `pickDirectory`；null 或 trim 后
  空 → null（UI 不改输入/dirty）；否则 `ensureDirectory(trimmedPath)`，false 抛
  `directory_unwritable`「所选文件夹不可写，请选择手机内部存储中的其他文件夹，并确认
  已授予“所有文件访问权限”」；成功返回 trimmed 真实路径。**只看路径，不自动保存**；
  picker/ensure 异常均转为可读 `AndroidStorageException`（不泄漏原始异常文本）；
  `debugPrint` 只记 code。
- 设置页：`main()` 在真实 Core + Android 注入
  `downloadDirectoryPickerProvider = () => pickAndroidDownloadDirectory(platform)`，
  Android 手机宽度沿用既有 `settings-pick-download-dir` 按钮（手机纵向布局/桌面
  行内布局不变），加载/取消/错误沿用现有 `_picking` 禁用/spinner/状态保持；成功只
  回填输入框、清旧错误/旧路径 warning、标 dirty，不刷新 baseline、不调用
  `SettingsRepository.save`；用户点保存仍走 Core 校验与完整 raw JSON 回写（保持
  Windows 语义）。`_pickErrorMessage` 对 `AndroidStorageException`/`CoreException`
  有消息时显示具体中文（如权限拒绝/不可写/`unsupported_provider`），非这两类的旧
  StateError 等仍显示「无法打开目录选择器，请检查系统权限或直接输入路径」，旧测试
  不改仍通过。手动输入路径继续可用。

#### Bootstrap / 权限提示 / 迁移

- 启用条件：`androidStorageEnabledProvider`（真实 Android=true，其它平台 false；
  可在 widget 测试 override）+ `settingsRepositoryProvider != null`（真实 Core，
  demo/fallback 为 null）+ `androidStorageConfigApiProvider != null`（仅 main 在
  `core.available` 时注入 `FfiAndroidStorageConfigApi`）。任一不满足时
  `AndroidStorageController` 状态 `disabled`、不触 channel、不弹提示、不迁移；
  非 Android/无 Core/demo 零 Android 行为。`main._bootstrapCore()` 返回
  `homeDirectory`（成功时 `<support>/core`，失败 null），经
  `coreHomeDirectoryProvider` 传给 bootstrap 用于识别旧 `<home>/downloads`。
- 状态机（`AndroidStorageState.status`）：`disabled` → `checking` → 未授权
  `needsPermission`（带 `publicDirectory`，`permissionDenied` 区分刚拒绝；不调用
  ensure/config，旧内部默认保持，可浏览应用）；授权后 `requestingPermission`
  → `preparing` → `ready`，失败 `error`（`failureStage`：
  `permissionCheck`/`permissionRequest`/`directory`/`config`、`errorCode`、
  `errorMessage`）。`ready` 带 `migrated` / `preservedCustomDirectory` /
  `alreadyPublicDirectory`。
- 启动流程：取 `getPublicDownloadDir`（空/异常 → directory error）→
  `hasStoragePermission`（异常 → permissionCheck error）→ 未授权 →
  `needsPermission`；已授权 → `ensureDirectory(publicDir)`（异常/返回 false →
  directory error，不读不写配置）→ 原始 JSON 迁移 → 成功 `ready`。
  `requestStoragePermission` 返回 false 只进入 `needsPermission(permissionDenied:
  true)`，不视为异常/不迁移；抛异常进入 `permissionRequest` error。重试入口：
  needsPermission / 授权请求失败用 `requestPermission()` 重新授权；directory/config
  等错误用 `retry()` 从权限检查完整重跑。控制器内 `_run` 单飞：同一次初始化、
  重复 `requestPermission()`、并发 `retry()` 共享同一 future/不重复发平台调用；
  init 进行中调用 requestPermission 会先等 init 完成，再按需发一次授权请求；
  `initialize()` 等初始检查结束后返回当前 state（非旧缓存快照）。generation +
  `ref.mounted` 保证依赖重建后旧异步结果不写状态；`requestPermission` 与
  `requestPermission` 的 UI 双点由 controller 单飞兜底。
- 迁移器 `AndroidDownloadDirectoryMigrator`（纯逻辑，可单测）+ 控制器编排：
  1. `getConfigJson()` 取完整 raw AppConfig JSON（`FfiAndroidStorageConfigApi`
     通过 `FfiSettingsApi`/`rust.getConfigJson` + `guardFfi`）；
  2. `jsonDecode` 后**深拷贝** root map（递归复制 map/list），之后**只**修改
     `download.download_dir = publicDir`（缺失/`null` 的 `download` 对象创建后写入，
     保留其它键）；顶层/嵌套未知字段、值、`download` 中其它设置全部原样编码回传；
  3. 仅当旧值为空/缺失、位于 `<homeDirectory>/` 下（含 `<home>/downloads` 与 home
     本身）、或以 `/data/user/`、`/data/data/` 开头时迁移；已等于 publicDir
     （含尾 `/`）→ `alreadyPublic` 不写；其它外部/自定义路径（如
     `/storage/emulated/0/MyDownloads`、`/storage/emulated/0/Download/Chosen Folder`）
     → `preservedCustom` 不写；非字符串 `download`/`download_dir`、无效 JSON/root →
     可读 `config_read_failed` error，不覆盖；
  4. 通过 `FfiSettingsApi.updateConfigJson` 回写完整 JSON（`guardFfi` 保留
     code/message/retryable/details）；`ConfigUpdateResultDto.valid == false` 或
     抛错/异常 → `config` error（保留 Core code 与原文前缀如
     「写入下载目录配置失败：配置为只读，无法保存」），**不假装 migrated/ready**，
     不猜测成功；旧配置在 Core 真正抛错时不变；重试重新读取，若已生效则
     `alreadyPublic` ready（仍刷新设置）。
  5. 全流程幂等：目标已 publicDir 再跑不会二次 update；控制器的单飞/持久状态避免
     并发写。迁移成功或任何到达 ready 的路径都会 `bump()` `settingsRefreshVersionProvider`，
     `SettingsTransferStorageSection` 用 `ValueKey((repository, revision))` 重建表单
     并重新 `repository.load()`，所以迁移前已加载的 Settings 也会从旧私有路径刷新为
     publicDir。
- 生命周期/账号：`AndroidStorageController` 为根级非 autoDispose Provider；只对
  `settingsRepositoryProvider.select((r) => r != null)` 这个 bool 建依赖，账号切换/
  登出仅把非空仓库换另一个非空实例不会触发 controller 重建/重复迁移；capability
  不按账号失效。`AndroidStoragePermissionHost` 挂在根 `MaterialApp.builder`，由
  顶层 Stack + `ModalBarrier` + 自己的 `AlertDialog` 实现（不依赖 Navigator 路由），
  Android 启用时在所有路由上方显示；初始检查出 `needsPermission` 或 `error` 时
  自动打开（一次会话内），中文/英文文案按系统 locale：
  - 标题「允许访问下载文件夹 / Allow access to Downloads」、说明为何需要所有文件
    访问权限并明确 `Download/BaiduPCS`；主按钮「去授权 / Grant access」（拒绝后
    「重试授权 / Try granting again」、错误后按阶段「重试」/「重试授权」）、次按钮
    「稍后 / Later」；key：`android-storage-permission-dialog`（AlertDialog）、
    `android-storage-primary-button`、`android-storage-later-button`、
    `android-storage-dialog-error`、`android-storage-permission-denied`、
    `android-storage-busy-label`。
  - 请求/准备期间 dialog 保留，primary/later 禁用，显示小进度与「正在打开系统授权
    页面…」/「正在准备公共下载目录…」；成功后自动关闭并（有 ScaffoldMessenger 时）
    显示成功 SnackBar「已授予存储权限，下载目录已设为 Download/BaiduPCS」；授权被拒
    保持打开并显示未授权说明（可重试）；请求/目录/配置异常显示可读错误与原阶段重试
    按钮；「稍后」只关闭提示、不授予/不迁移、不阻止登录/浏览/下载其它可用流程；之后
    可从设置页通知再次发起。启动时若已授权并成功/已迁移，不自动弹提示。
  - 设置页 `AndroidStorageSettingsNotice`（仅 Android 启用且表单可见时渲染；key
    `android-storage-settings-notice`）显示「公共下载目录」标题与状态：检查/请求/
    准备时 spinner+文案；未授权显示说明、被拒说明及「去授权/重试授权」
    （key `android-storage-settings-authorize`）；错误显示 Core/可读错误与「重试」
    （key `android-storage-settings-retry`）；ready 显示已获权限/Download/BaiduPCS
    提示与实际公共路径（key `android-storage-public-path`）。错误/拒绝不阻塞页面，
    可重复触发直到成功。所有提示/按钮在 400×860 手机与 1440 桌面无 overflow。

#### 新增测试覆盖（35 个）

- `android_storage_platform_test.dart` 12：channel 五方法与参数、null/cancel/类型
  错误、PlatformException 各 code 中文映射且不泄漏原始堆栈、MissingPlugin→
  channel_unavailable；Fake 默认/记录/calls/queue/gate/error；picker 未授权拒绝
  （不 pick/ensure）、已授权 pick→ensure、未授权先 request→pick→ensure、取消/
  空白保持、ensure false/异常/unsupported；Ffi config API get/update、DTO invalid、
  BridgeError details。
- `android_storage_migration_controller_test.dart` 13：legacy home/downloads 深层
  保留未知字段；空/缺失 download_dir/download、home 内其它路径、/data/user、
  /data/data 迁移；已 public/外部自定义不写；无效 JSON/shape、Core 读取/更新失败
  原文/code/details、旧 raw 不变；controller disabled 三条件、未授权仅 fetch/check、
  拒绝后 permissionDenied/并发 request 单飞/重试授权→ensure→migrate→ready→刷新、
  已授权迁移/retry 幂等二次不 update/自定义保留、启动单飞且 gated init 中 request
  等 init、ensure false/throw 目录错误重试、Core config 读写错误重试且刷新、请求
  异常重试、账号设置仓库替换不重建不重复迁移。
- `android_storage_widget_test.dart` 10：首次未授权弹层（标题/说明/Download/
  BaiduPCS/去授权/稍后/无 ensure/config 调用/底层路由仍在）；gated 授权 busy
  spinner/按钮禁用/重复点击不重复请求→ready/migrate/成功 SnackBar/设置刷新；
  拒绝→重试授权→稍后关闭→可浏览→设置通知去授权→自动迁移→表单从旧路径刷新为
  publicDir；请求异常错误弹层→重试；配置 readonly 错误弹层/旧配置保留/重试成功，
  ensure false 错误→重试；手机 400×860 全流程（弹层/稍后/设置通知/picker 按钮/
  授权刷新/选取 PhoneDocs/无 overflow）；Android picker 按钮显示与权限拒绝具体
  SnackBar/保持旧值不 dirty；picker 授权先 request→pick→ensure→填充 trim 路径
  dirty 不自动保存→手动保存才走 Core；取消/不可写/unsupported provider 具体错误
  且保留其它字段 dirty/不保存；手动输入与保存仍可用。

#### 验证命令与实数

- `flutter analyze --no-pub` → **No issues found!**
- `flutter test --no-pub` → **1049 passed**（Lead 动画/右键菜单后基线 1014 + 本次
  新增 35；无失败/跳过，约 52 秒；旧测试零改动）。
- `flutter build apk --debug --no-pub` → 成功
  `√ Built build\app\outputs\flutter-apk\app-debug.apk`（最终一次约 10s；Kotlin
  桥经 `assembleDebug` 编译通过）。
- `flutter build apk --release`（**不带 `--no-pub`**，执行 pub get 解析但未改
  pubspec）→ **55.2s 成功**，`build\app\outputs\flutter-apk\app-release.apk`，
  Flutter 输出 `144.0MB`（实际 150,965,425 bytes），mtime `2026-12-20 18:20:57`，
  SHA-256 `0AD16C6EA0AFCC52DA9C0024383099FF695C286482A0E36ADD9F5175623DF7D5`。
- `flutter build appbundle --release`（不带 `--no-pub`）→ **26.7s 成功**，
  `build\app\outputs\bundle\release\app-release.aab`，Flutter 输出 `132.0MB`
  （实际 138,424,328 bytes），mtime `2026-12-20 18:21:26`，SHA-256
  `4D52C243170C10D55E6D3D3130091CC1538B3474226C8C7AE6584165E8A16470`。
- 签名/注册：`android/key.properties` 未改动未打印；`apksigner verify --verbose
  --print-certs app-release.apk` → `Verifies`、v2 scheme true、1 signer，
  DN `CN=BaiduPCS Upload, O=BaiduPCS-Rust, C=CN`（upload key）。检查
  `android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java`
  （release 构建后的生成内容）不含 `IntegrationTestPlugin`，build 下也没有该插件
  源码引用；release 注册的是 filepicker/desktop_drop/jni/jni_flutter/url_launcher。
- debug APK 记录：359,572,590 bytes，mtime `2026-12-20 18:18:50`，SHA-256
  `78857B007D8E61CDA8D47B3985C3D45D36191B35653D77AC5970C6C1F44236A6`。
- `aapt dump permissions app-release.apk`：`INTERNET`、`MANAGE_EXTERNAL_STORAGE`、
  `WRITE_EXTERNAL_STORAGE maxSdkVersion='29'` 均在最终 APK 中。

#### 真实 Android 模拟器冒烟（`pcs_test`，API 35 x86_64，headless）

- 环境：`D:\android-sdk\platform-tools\adb.exe` + AVD `pcs_test`，按约定参数
  `-no-window -no-audio -no-boot-anim -no-snapshot -gpu swiftshader_indirect -memory
  2048 -cores 2` 启动，等 `sys.boot_completed=1`；全程只用 adb/uiautomator dump，
  未用 CUA。测试后 `adb emu kill`、`adb kill-server`，确认无 emulator/
  qemu-system-x86_64 残留；临时日志/检查目录已删。未留下授权前的共享目录。
- 全新卸载/安装最终 **release** `app-release.apk`（upload key 签名）→
  `am start -W .../.MainActivity` 冷启动成功（约 1.4s），无 FATAL。
- 未授权首次启动（appops 默认）：系统英文 locale；uiautomator dump 真实看到
  `Allow access to Downloads`、含 `Download/BaiduPCS`/allow access to all files 的
  说明、`Later`、`Grant access`（与新增英文 l10n 对应；弹层真实渲染）；此时
  `/storage/emulated/0/Download/BaiduPCS` 不存在。
- 真实点击 `Grant access` → `dumpsys activity activities` topResumedActivity =
  `com.android.settings/.spa.SpaActivity`；uiautomator 看到设置页显示 `BaiduPCS`、
  `Allow access to manage all files`、`All files access`。确认
  `ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION` 系统页真实可打开。
- 未开开关按返回键 → 回到 App，真实 dump 看到未授权说明 +
  `Later` / `Try granting again`（permissionDenied 状态、按钮重试授权）。
- 用 `adb shell appops set com.baidupcs.baidupcs_app MANAGE_EXTERNAL_STORAGE allow`
  模拟用户在设置页开启开关，再点 `Try granting again`：授权请求被原生
  `hasStoragePermission` 快速判为已授予→ensure→config 迁移；弹层关闭，显示真实
  登录页（未登录状态 expected）。
- 迁移结果真实核验（`adb root` 后只读检查私有 config，未打印/改动账号数据）：
  `/storage/emulated/0/Download/BaiduPCS` 已创建（`drwxrws--- u0_a196 media_rw`），
  目录内普通文件数 0（写入探针已删除）；`files/core/config/app.toml` 中
  `[download] download_dir = "/storage/emulated/0/Download/BaiduPCS"`，mtime
  `2026-12-20 18:24:04`。release App 本身验证了真实 FFI raw config 读取/更新 +
  原生目录 ensure 的完整链路。
- 冷启动幂等：`am force-stop` 后再次冷启动（已授权）→ 无授权弹层（直接登录页），
  `app.toml` mtime 之前/之后均为 `1797762244` 未改写，`download_dir` 仍为公共路径，
  公共目录仍存在且空。确认成功迁移后不会每次启动重复写。
- 真实冒烟边界：模拟器无真实账号登录/联网成功，未完成登录后的真实下载与设置页
  UI 点击；因此「设置页在真机 Android 显示迁移后的 publicDir/选文件夹」由
  controller/widget 测试验证（含共享 fake store 刷新），模拟器只验证了启动弹层、
  真实系统授权页、appops 授权后的真实 ensure+Core 配置迁移、目录/配置落盘、冷启动
  幂等。**未实际点开并操作系统 `ACTION_OPEN_DOCUMENT_TREE` 文件选择器**（登录不可
  达；picker 的 Kotlin URI→路径映射/真实系统 sheet 未在模拟器手选验证），由原生
  编译通过 + Dart 平台/Fake/picker helper/widget 测试覆盖；`unsupported_provider`
  为 native 代码路径与 Dart 映射测试覆盖，未在真实云端 provider 上点选。API<=29
  `RequestPermission` 路径未在旧系统镜像实测（模拟器 API35），仅源码/编译覆盖；
  `raw:`/副卷 mapping 同样未在真实 provider 选择测试，且副卷受主共享存储白名单限制。

#### 边界/未做

- 没有真实账号登录、真实网盘下载、QR 成功、真机厂商 ROM 权限页差异验证；模拟器
  系统为英文，中文文案由 widget 测试覆盖（模拟器英文 UI 正常显示英文）。
- 默认目录固定为公共 `Download/BaiduPCS` 子目录（不直接散落 Download 根）；
  用户点击「去授权」后如果只返回而未开「允许访问所有文件」，会停留在可重试的
  未授权状态，不写配置、不创建目录；只有 AppOps/真实设置已授权才 ensure/migrate。
- 迁移是启动/授权时的一次性规则（仅识别旧私有/空默认，不覆盖外部自定义路径）；
  若用户之后**手动**在私有路径输入框里填回 `/data/user/...` 或 `/data/data/...`
  并保存，应用重启时按上述规则仍会被识别为不可访问内部路径而再次迁移（选择器本身
  不会返回这类路径）。没有新增持久化 migration 标记/偏好项；已迁移到 publicDir 或
  用户外部自定义路径时重启不会重复写。未修改 `AppPreferences`/设置存储格式。
- 设置表单在迁移成功时会用新 revision 重新挂载并 `load()`；若用户恰在弹层授权/
  迁移完成的同时正在编辑尚未保存的设置，重载会重新载入 Core 配置（表单设计如此），
  未做逐字段 dirty merge。权限只影响按钮/弹层，不阻塞登录、浏览或其它任务控制。
- `ensureDirectory` 写入探针虽然实际写入/fsync/删除，但未做断电/并发外部进程删除
  的强保证；native 侧路径校验以 canonical shared 根 + 无 `..` 段为准，没有试图
  全面防御 root/恶意文件系统；直发侧载环境可接受。未实现 SD 卡副卷写入（见上）。
- 未改动 Rust/backend、pubspec/依赖、签名密钥/配置；APK/AAB 已按 upload key 重新
  生成（哈希/大小/时间见上），无 commit、无 `flutter clean`。

### 8. Windows 文件右键/整体动画优化与最终直发产物（2026-12-20 18:32 最新）

#### 用户反馈与诊断

- 用户反馈「电脑端右键文件的动画太慢」。定位：文件列表右键 `showMenu` 与 demo 场景 `PopupMenuButton` 使用 Flutter 框架默认 **300ms** 弹出菜单动画（桌面感知明显拖沓）；右键本身由 `onSecondaryTapDown` 立即触发，没有人为 `Future.delayed`/防抖；行选中重建与菜单入场并行。
- 整体审查：应用显式 `AnimatedContainer` 仅 3 处（登录页/更多页 hover、任务卡）均已用 `AppMotion.fast=140ms`；其余过长延迟来自框架默认值——弹层菜单 300ms、`showModalBottomSheet` 250ms、桌面路由 300ms（新版 Material 默认 450ms）、底部 `NavigationBar` 指示器 500ms。桌面默认 `PageTransitionsTheme` 使用 `ZoomPageTransitionsBuilder`（300ms）；Android/iOS 保留原平台/predictive-back 转场，不强行替换。

#### 改动（仅 Flutter UI/主题/测试；未改原生或 Rust 业务）

- `lib/core/theme/app_tokens.dart`：`AppMotion` 新增 `menu=110ms`、`menuOut=70ms`、`sheet=160ms`、`sheetOut=100ms`、`page=160ms`，并集中定义 `popupMenu`/`bottomSheet` 的 `AnimationStyle`（easeOutCubic 进入、easeInCubic 退出，关闭快于打开）。
- `lib/features/files/files_page.dart`：文件右键菜单 `showMenu(popUpAnimationStyle: AppMotion.popupMenu)`；上传来源 `showModalBottomSheet` 使用 `sheetAnimationStyle: AppMotion.bottomSheet`；只改动效时长/曲线，菜单项、定位、选中与业务动作不变。
- `lib/shared/widgets/core_status_banner.dart`：demo 场景 `PopupMenuButton` 使用 `popUpAnimationStyle: AppMotion.popupMenu`。
- `lib/features/auth/account_manager_sheet.dart`：账号管理 `showModalBottomSheet` 使用 `sheetAnimationStyle: AppMotion.bottomSheet`。
- `lib/core/theme/app_theme.dart`：`pageTransitionsTheme` 为 Windows/Linux/macOS 使用 `_QuickFadePageTransitionsBuilder`（160ms 进入/100ms 返回，简短淡入淡出）替代默认 zoom；Android/iOS 不在覆盖映射中保留默认。`SegmentedButton` 的 `animationDuration` 由 220ms 降至 `AppMotion.fast=140ms`。
- `lib/app/shell/app_shell.dart`：手机底部 `NavigationBar(animationDuration: AppMotion.normal)`（500ms → 220ms），保留 M3 指示器过渡但更跟手。
- 未改：对话框默认转场、输入/滚动/进度刷新、SnackBar `waitDuration`、Tooltip 等待、网络/事件节流、业务数据与窗口行为；未新增依赖/全局禁用动画。
- 新增 `test/motion_test.dart`（4 tests）：固定 `AppMotion` 时长/退出更短/曲线引用；桌面三平台 page transitions 为 160ms/100ms 且移动端不在覆盖映射、暗色主题同样；桌面真实右键后仅 `pump` 110ms+1ms（不 `pumpAndSettle`）菜单「重命名」即可点击并打开命名对话框；手机宽度底部 `NavigationBar.animationDuration == 220ms`。

#### 验证（Lead 执行/汇总）

- `flutter analyze --no-pub` → **No issues found!**
- `flutter test --no-pub` → **1049 passed**（旧 1010 + 本轮动画 4 + Android 存储/picker 35；旧断言未改；Lead 独立复跑通过）。
- Windows：`flutter build windows --release --no-pub` → 成功 45.6s（`build/windows/x64/runner/Release/data/app.so` 11,076,496 bytes，mtime 2026-12-20 18:31:35）；`installer/build_installer.ps1 -SkipReleaseBuild` → **`app/build/installer/BaiduPCS-Setup-1.0.0.exe` 20,863,932 bytes（19.9MB），mtime 2026-12-20 18:32:03，SHA256 `BA50CA4DAEEDEA69B4327FD780F2E7F3B53ACEA7221A11E0403EF8F4361B67F5`**。静默安装到 `D:\TempReal\BaiduPCSInstallCheckR39` 退出码 0：`baidupcs_app.exe`、`pcs_bridge.dll`、`local_notifier_plugin.dll`、`data/app.so`、`data/flutter_assets/assets/tray.ico` 均存在，10 个 DLL；静默卸载退出码 0，目录已移除、无残留进程。**尚未由用户在 Windows 真机鼠标确认新右键手感**；自动化只证明菜单 110ms 时已可点击与主题数值。
- Android（upload key 签名，同 `D:\Keys\pcs-upload.jks`/`CN=BaiduPCS Upload` 证书 SHA256 `82:6C:37…095B`，未动签名配置）：
  - Debug `app/build/app/outputs/flutter-apk/app-debug.apk`：**359,572,590 bytes**，2026-12-20 18:18:50，SHA256 `78857B007D8E61CDA8D47B3985C3D45D36191B35653D77AC5970C6C1F44236A6`（仅开发用，不分发）。
  - **直发 Release `app/build/app/outputs/flutter-apk/app-release.apk`：150,965,425 bytes（约 144.0 MiB），2026-12-20 18:20:57，SHA256 `0AD16C6EA0AFCC52DA9C0024383099FF695C286482A0E36ADD9F5175623DF7D5`**；Lead `apksigner verify --print-certs` 确认 `CN=BaiduPCS Upload`，`aapt2 dump permissions` 含 `MANAGE_EXTERNAL_STORAGE` 与 `WRITE_EXTERNAL_STORAGE maxSdkVersion=29`。
  - AAB `app/build/app/outputs/bundle/release/app-release.aab`：**138,424,328 bytes**，2026-12-20 18:21:26，SHA256 `4D52C243170C10D55E6D3D3130091CC1538B3474226C8C7AE6584165E8A16470`（附带产物；直发不需要 Play 上传）。
- 模拟器真实冒烟与边界详见 §7：首次授权弹层/系统设置/未授权返回、授权后真实创建 `Download/BaiduPCS` 并把 Core `app.toml` 迁移到该路径、冷启动幂等已通过；**未在模拟器实际登录并下载，也未真实点击系统 DocumentsUI 文件夹选择器完成选取**，这两项需用户在已登录真机确认（见 §7 与 `03-manual-qa`）。

#### 最新直发文件（2026-12-20 18:32 覆盖旧包）

- Windows：[`app/build/installer/BaiduPCS-Setup-1.0.0.exe`](build/installer/BaiduPCS-Setup-1.0.0.exe)，20,863,932 bytes，SHA256 `BA50CA4DAEEDEA69B4327FD780F2E7F3B53ACEA7221A11E0403EF8F4361B67F5`。
- Android：[`app/build/app/outputs/flutter-apk/app-release.apk`](build/app/outputs/flutter-apk/app-release.apk)，150,965,425 bytes，SHA256 `0AD16C6EA0AFCC52DA9C0024383099FF695C286482A0E36ADD9F5175623DF7D5`。
- 以上新包仍须用同一 `D:\Keys\pcs-upload.jks`（Android）签名；旧包哈希/大小（安装包 `20,846,436`/`A19D8CEB…`、APK `150,703,109`/`3DC071DF…`）已被覆盖，仅作历史记录。升级现有 Android 版本可覆盖安装（同证书）；用户仍需离线备份 `D:\Keys`。

### 9. 移除日常模式顶部 Core 状态条（2026-12-20 21:24 最新直发）

- 用户截图反馈：去掉文件页顶部常驻的绿色「Core 已连接 本地引擎就绪 · v2.4.2 / 实时数据 / 刷新」状态条。
- 改动：`lib/shared/widgets/core_status_banner.dart` 在**真实数据模式**（`demoDataEnabledProvider == false`）且 `CoreConnectionState.connected` 时直接返回 `SizedBox.shrink()`，不占高度/不显示实时数据/刷新条。**保留**真实模式 `initializing`（转圈/初始化中文案）与 `error`（失败标题+原因+重试 `core-reconnect`）状态，启动失败仍不会静默；demo/测试默认模式仍显示状态条与场景切换菜单（开发工具，不进入真机真实数据界面）。AppShell、Core 生命周期、事件订阅、数据加载和业务代码均未改；没有改动原生/Rust/签名/Android 存储逻辑。
- 测试：`test/demo_mode_test.dart` 更新 3 处旧断言并新增 2 个 live-mode 用例——真实模式桌面/手机 connected 时无 `Core 已连接`/`实时数据`/`live-data-chip`/`core-reconnect` 但文件列表正常；live mode 初始化时仍显示状态条，connected 后隐藏；真实 Core 失败时仍显示「Core 连接失败」+原因+重试按钮。`flutter analyze --no-pub` → **No issues found!**；`flutter test --no-pub` → **1051 passed**（旧 1010 + 动画 4 + Android 存储 35 + 新增 live-mode 2；旧 demo 菜单/导航/主题断言保持通过）。该条属于 UI 展示调整，自动化只验证 Widget 树/状态转换，未截图对比真实桌面窗口。
- 最新直发产物（覆盖 §8 的 18:xx 构建）：
  - **Windows `app/build/installer/BaiduPCS-Setup-1.0.0.exe`：20,863,988 bytes（19.9 MB），2026-12-20 21:24:45，SHA256 `E1960AFEEAAE06F195576A73980E384BBB7B8F92E7AF07FE95F7E82C15208E35`**；Windows Release 33.5s 成功（`data/app.so` 11,076,496 bytes，mtime 21:24:24）；静默安装到 `D:\TempReal\BaiduPCSInstallCheckR40` 退出码 0（`baidupcs_app.exe`、`pcs_bridge.dll`、`local_notifier_plugin.dll`、`data/app.so`、图标均存在、10 DLL、app.so 21:24:24），静默卸载退出码 0，目录移除、无残留进程。
  - **Android 直发 Release `app/build/app/outputs/flutter-apk/app-release.apk`：150,965,425 bytes，2026-12-20 21:23:00，SHA256 `8B3D878F0FFDF59F74D1A94D414678C9C5D0657FA5252B9AF893F3BC80D90094`**（`assembleRelease` 58.8s；upload key `CN=BaiduPCS Upload`，证书 SHA256 `826c3796…095b`；最终 release registrant 不含 `IntegrationTestPlugin`）。可直接覆盖安装 18:20:57 的旧直发包（同签名）。
  - AAB `app/build/app/outputs/bundle/release/app-release.aab`：138,424,018 bytes，2026-12-20 21:23:13，SHA256 `4F1B5AFC48972EBC4F738B43A1BA6C48CEB47F5385A93C084CCCF17963D34174`（附带产物，直发不用）；Debug APK 359,561,385 bytes，2026-12-20 21:23:40，SHA256 `3E589C8002A4C4DA80CC17AFA7CADCFF80013D55F1C63D0F6050D8BD28E84E28`（仅开发）。
  - 以上为移除顶部状态条后的最新直发包；§8 的 Windows `20,863,932`/`BA50CA4D…`、Android `0AD16C6E…` 已被覆盖为历史。签名密钥/凭据仍仅在 `D:\Keys`，未改动未写入文档/日志。

### 10. 网盘内复制/移动到其他目录（最新）

#### 范围与入口

- 新增「把网盘中的文件/文件夹复制或移动到网盘其他目录」；Core/FFI 已由 Lead
  完成并导出（`copyFiles` / `moveFiles` → `FileOperationResultDto`），本次**未改**
  `app/rust/**`、`app/lib/src/rust/**`、`backend/**`、pubspec、Android/Kotlin、CI、
  package 文件，未 commit；保留之前所有动画/Android 存储/状态条改动。没有跑
  release/APK/AAB 构建（按 Lead 要求由 Lead 最后统一构建；§9 的产物哈希仍是当时
  的最新直发包，不包含本节 UI 变更）。
- `FilesPage` 入口：
  - 桌面右键菜单（文件与文件夹）新增「复制到…」「移动到…」（key
    `files-context-copyTo` / `files-context-moveTo`）；右键单条始终只作用于该条
    快照，即使已有其它多选/该条也在多选中，也不依赖其它已选项目。
  - 桌面工具栏有选中时显示/启用「复制」「移动」（key `files-toolbar-copy` /
    `files-toolbar-move`），作用于 `selectedEntries` 快照和对应 ids。
  - 手机底部选择栏保留 `files-mobile-download`、`files-mobile-share`、
    `files-mobile-delete`、`files-mobile-clear` 原 keys/可用性，新增可见文字的
    「复制」「移动」按钮（key `files-mobile-copy` / `files-mobile-move`）；改为
    上行「已选择 N 项 + 清除」、下行 `Wrap` 的紧凑图标+文字按钮，400×860 与
    360×800 自动换行不 overflow，不再只在窄屏藏成不可发现图标。
  - 仅在当前 repository 实现可选 `CloudFileOperationsRepository` 时显示这些入口；
    旧 `FilesRepository` 测试替身/历史仓库不显示入口且旧测试不受影响。操作支持
    多选、搜索结果、文件与文件夹；搜索结果出操作时目标选择器从当前
    `FilesState.folderId`/路径/fsId/面包屑开始（即搜索所在当前文件夹，或根）。
- 操作期间 `_fileOperationBusy` + 确认弹窗 `_submitting` + controller
  `_cloudOperationBusy` 三层防重入：工具栏/底栏/右键复制移动入口禁用、重复确认
  无效、controller 并发调用抛 `operation_busy`；确认提交时按钮禁用并显示 spinner
  「正在复制…/正在移动…」，取消按钮与返回关闭也被禁用。取消任意一步（目标选择
  器取消/确认弹窗取消）零 FFI/零列表刷新/保留选择与输入。

#### 数据层与结果/错误语义

- `lib/data/models.dart`：`CloudFileConflictPolicy { keepBoth, skipExisting, overwrite }`
  映射 Core `ondup`：`keepBoth -> newcopy`、`skipExisting -> fail`、
  `overwrite -> overwrite`（`policy.ondup`）；`CloudFileOperationKind { copy, move }`；
  `CloudFileFailedItem { from, to, errorCode, isDir, isConflict }`（
  `isConflict == (errorCode == -8)`）；`CloudFileOperationItem { from, to }`；
  `CloudFileOperationResult { total, succeeded, failedItems, items, message, errno,
  taskErrno, stillRunning, policy, failedCount, hasFailures, hasConflict, isConflict }`
  （结果级 `isConflict` = 有失败且全部失败项都是 -8）。
- `lib/data/repositories.dart`：新增可选
  `abstract interface class CloudFileOperationsRepository`，方法
  `copyFiles(List<String> fileIds, {required String destPath, required
  CloudFileConflictPolicy policy})` / `moveFiles(...)`，不修改旧 `FilesRepository`。
- `lib/data/ffi/ffi_files_repository.dart`：
  - `FfiFilesApi` 追加可选 `copyFiles`/`moveFiles` 注入，默认 `rust.copyFiles`/
    `rust.moveFiles`；旧测试构造不变。`FfiFilesRepository` 实现新 capability。
  - 先按 fsId 缓存解析**全部** ids 再调 FFI：空 ids 本地返回空结果（total=0/
    succeeded=0/无 failedItems/无 items/policy 保留）且零 FFI；trim 后去重保序；
    任一未知/过期 id 抛 `CoreException(code:'not_found', message:'文件不存在或列表
    已过期，请刷新后重试', retryable:false)` 且零 FFI（先验证完再调用）。
  - items 按 `{path: 源缓存规范路径, dest: normalizeRemotePath(destPath),
    newname: 源路径 basename}` 构造；`ondup = policy.ondup`；`guardFfi` 透传
    BridgeError（code/message/retryable/details）。
  - 结果映射：`kind` trim 小写后仅接受 `success`/`failed`。`success` 且
    `failedItems` 为空 → 全成功，`succeeded=total`（`total=raw.total>0 ?
    raw.total : 输入去重项数`）；`failed` 且有 `failedItems`（或任何带
    failedItems 的响应）→ 部分完成，未列出项默认成功，
    `succeeded=(total - failedItems.length)` 夹到 `0..total`，保留原始
    `message/errno/taskErrno/stillRunning/policy` 与 items/failedItems；`failed`
    且无 failedItems，或 `kind` 异常 → 抛
    `CoreException(code:'copy_failed'|'move_failed', message: raw.message 非空原文
    否则「复制失败」/「移动失败」, retryable:false)`。`failedItems` 非空且
    `stillRunning=true` 时仍保留 running 状态。
  - 缓存：copy 完全不改缓存（也不为副本伪造 cache id）；move 成功后按
    `result.items` 的 from→to 更新源缓存（`_moveCachedSubtree` 包含子树前缀，
    文件/文件夹后代 id 指向新路径）；无 items 时仅对**未失败源**执行子树 evict，
    失败源保留可重试；失败/异常不虚报成功、不更新未确认项。之后用原 fsId 发操作
    会路由到新路径，不再拿旧路径/旧 id。
- `FilesController.copyEntries/moveEntries`（`files_controller.dart`）：检测
  capability；本地/并发 busy guard；调用 repository；仅 `succeeded > 0` 时
  `refresh(keepSelectionIds: failedSourceIds)`（普通 refresh 默认仍清选择）。失败源
  id 由 result.failedItems.from 路径与操作前 state.entries 映射；刷新后只保留仍
  存在的失败源选中。全冲突 skip（succeeded=0）不刷新、不闪列表、保留原选择；
  全成功刷新并清选择；异常（CoreException/其它）直接向上抛、不刷新、保留当前
  选择与 entries。`cloudOperationBusy`/`supportsCloudFileOperations` 可观测。
- `FakeBackend`/`FakeFilesRepository`（`fake_backend.dart`/`fake_repositories.dart`）
  增加真实内存语义并仍实现旧接口：
  - copy 深拷贝源子树：每个克隆节点全新 id（`folder-copy-N`/`file-copy-N`），保留
    kind/size/modifiedAt/层级名称；源与原子树不变。move 保留源与子树 id，改父与名，
    所有子树路径随 `_pathOf` 更新。目标必须 root 或存在文件夹，源必须存在；校验全部
    在修改前完成，失败不产生部分写入。
  - 同一批源若任一 `parentId == 目标文件夹`（原父目录）抛
    `invalid_argument`「不能复制/移动到原文件夹，请选择其他目标文件夹」；选源文件夹
    目标为其自身/子孙同样 `invalid_argument`（复制/移动中文文案区分）；目标/源
    不存在抛 `not_found` 中文。
  - 冲突同名大小写不敏感：`keepBoth` 自动生成不冲突名称 `x(1).ext` / `dir(1)`（继续
    `(2)`…，文件保留末尾扩展名、文件夹无扩展名）；`skipExisting` 保留目标原项并
    返回 `CloudFileFailedItem(from:源路径, to:拟目标路径, errorCode:-8, isDir:...)`，
    其余项继续；`overwrite` 先删除目标同名节点整棵子树再放入（文件替换、文件夹整个
    替换不合并）并避免删除包含源项目的祖先。结果 total=源项数、succeeded=成功
    items 数、failedItems/items 对应，全冲突 message 非空「目标目录已有同名项」、
    部分「部分项目未完成」、全成功 null。记录 `fileOperationCalls`（kind/ids/
    destPath/policy）；测试钩子 `fileOperationError`（记录后抛错且零变更）、
    `fileOperationGate`（无 Timer 待定）。demo 初始节点/旧断言未改。

#### 目标文件夹选择器

- 扩展既有 `lib/features/files/transfer_target_picker.dart`，旧
  `showTransferTargetPicker`/`TransferTargetPickerDialog` 默认配置与行为保持
  （默认从根开始、旧标题/图标/确认文案/`transfer-target-*` keys/分页/错误重试全
  不变）。新增可选：`initialFolderId`、`initialBreadcrumbs`、`startAtInitial`
  （copy/move 用 true）、`title`、`icon`、`confirmLabel`、
  `destinationValidator: String? Function(String targetPath)`。
- copy/move 使用自定义标题「选择复制/移动目标文件夹」、图标 copy/move、确认文字
  「选择此文件夹」；初始 crumbs 来自当前 `FilesState.breadcrumbs`（根 + 当前路径
  各级实际 folder id；最后一级用 `initialFolderId`/`initialFsId`）；无 breadcrumbs
  时按 `initialPath` 构造回退。搜索时保持在当前文件夹。首帧加载当前目录；仍只列
  文件夹、支持进入/上移/根/面包屑/刷新/分页加载更多/空/错重试；导航不改变 Files
  页面当前位置。
- `fileOperationDestinationError`（`lib/features/files/file_operation_dialogs.dart`）：
  归一化 target；任一源满足 `target == remoteParentPath(normalize(source.path))`
  → 复制「不能复制到原文件夹，请选择其他目标文件夹」/移动「不能移动到原文件夹，
  请选择其他目标文件夹」；任一源为文件夹且 `target == sourcePath` 或
  `target.startsWith('$sourcePath/')` → 复制「不能复制到所选文件夹自身或其子目录」/
  移动「不能移动到所选文件夹自身或其子目录」。根目录 `/` 合法，除非有源本就在根
  （同父规则）。当前目标非法时在选择区下方显示红色原因（key
  `file-op-target-invalid`）并禁用 `transfer-target-confirm`；点击无效不返回选择、
  不发任何 FFI。选择器本身不调用 repository 写方法；Core 对其它限制的报错由操作
  弹窗/CoreException 透传。

#### 确认/冲突策略与反馈

- `FileOperationConfirmDialog`（`file_operation_dialogs.dart`，key
  `file-op-confirm-dialog`）：标题「复制到 <目标路径>」/「移动到 <目标路径>」，
  源摘要（`file-op-confirm-sources`：最多列 3 个名称+图标，其余 `+N`）、目标路径
  （`file-op-confirm-target`）、冲突策略区。默认 `keepBoth`；三个可点选项 key：
  `file-op-policy-keepBoth` / `file-op-policy-skipExisting` /
  `file-op-policy-overwrite`，各自有标题与说明。选中 overwrite 时显示红色危险框
  （key `file-op-overwrite-warning`）：「覆盖后不可恢复：同名文件将被源文件替换；
  同名文件夹会被整个替换（不是合并），目标文件夹内原有内容将丢失。」确认按钮
  `file-op-confirm-submit`（默认「确认复制/确认移动」，busy 时 spinner+「正在复制…/
  正在移动…」禁用）；取消 `file-op-confirm-cancel`（busy 时禁用）；`PopScope` 在
  busy 时禁止返回关闭。确认时调用 controller；成功 pop 结果；CoreException/
  其它异常留在弹窗内（key `file-op-confirm-error` 显示原文/通用提示）并恢复按钮
  可重试，策略选择保留；同时页面 SnackBar 显示 Core 原文。
- 结果反馈 `fileOperationFeedbackMessage`（全部新增字符串均
  `_t('中文','English')`）：
  - 全成功：「已复制 N 项到 /目标」/「已移动 N 项到 /目标」；
  - 全部同名冲突 skip：「目标目录已有同名项，已跳过 N 项」（保留选择，可改策略重试）；
  - 部分成功：「已复制/移动 X 项，Y 项未完成（同名冲突）」；混合冲突+其它错误
    「同名冲突 M 项，其余错误码 …」；非冲突失败且 result.message 非空时展示 Core
    raw message，否则展示错误码；全失败「复制/移动失败，Y 项未完成（…）」；
  - `stillRunning=true` 永不声称全部完成：「已复制/移动 X 项，后台仍在处理剩余
    项目」（有失败附「Y 项未完成，后台仍在处理剩余项目」；X=0 提示任务仍在后台
    处理，请稍后刷新查看）。部分成功仍按 controller 规则刷新；无后台轮询/自动
    刷新，以结果状态与当前列表为准。
  - 全局 CoreException（例如无权限/核心 busy）由页面 `_runFileOperation` 捕获，
    用 `_messageFor` 显示 Core 原文 SnackBar（DEMO_UNAVAILABLE 仍按旧映射），不
    清选择、不刷新、不吞错；弹窗内可重试或取消。无未捕获异常/崩溃。

#### 新增测试（52 个）与验证实数

- `test/ffi_file_operations_repository_test.dart` 13：空 ids 零 FFI；未知 id 精确
  not_found 且零调用；去重保序/ dest normalize / basename newname；
  keepBoth/skipExisting/overwrite→newcopy/fail/overwrite（copy/move）；success
  映射+total 回退；failed 带 failedItems 的 succeeded 夹取/raw message/errno/
  taskErrno/stillRunning/conflict 辅助；failed 无 failedItems/异常 kind 抛错
  原文/fallback；BridgeError details；copy 不动缓存；move 文件/文件夹子树
  更新；partial 无 items evict 仅成功源、失败源保留；有 items 仅更新/保留失败源。
- `test/fake_file_operations_test.dart` 11：copy 文件/文件夹深拷贝子树；keepBoth
  大小写不敏感 file/folder `(1)`/`(2)`；skipExisting 全冲突 -8 与部分处理；
  overwrite 文件与文件夹整棵替换不合并；同父/自身/子孙/缺失目标源全部在变更前
  invalid_argument/not_found；move 文件/文件夹子树 id 保留、路径更新、keepBoth
  冲突改名、overwrite 整棵替换；空 ids/脚本错误/gate/记录。
- `test/files_controller_file_operations_test.dart` 8：copy/move 成功刷新+清选择+
  目标可见/源消失；全冲突不刷新不清选择；partial copy/move 只保留失败源；Core
  error 原样抛出/保留选择不刷新；并发 gate busy guard；无 capability 本地拒绝。
- `test/file_operation_target_picker_test.dart` 8：目标规则矩阵（同父 copy/move
  文案、自身/子孙双操作文案、根合法/根有源同父非法、多源任一非法）；copy/move
  配置下从当前 folder/面包屑启动、只列文件夹、自定义标题/图标/确认、invalid key
  显示+确认禁用+无效点击不返回；进入/返回/上移/面包屑/根、move 文案；copy
  自身/子孙文案；分页 load-more+取消 null；默认配置旧标题/确认/根启动不变。
- `test/files_copy_move_widget_test.dart` 12：桌面文件/文件夹右键菜单入口与非法
  目标零请求/取消；多选中右键单条只作用于该条+确认源/目标摘要+成功刷新清选择；
  桌面工具栏多选文件+文件夹 copy→目标目录 UI 可见深拷贝；右键 move 文件源行消失；
  keepBoth 重名 UI 生成 `项目计划书(1).pdf`；skipExisting 全冲突保留选择/不刷新+
  重试 overwrite 危险提示并替换；partial skip 提示+保留失败源选择；overwrite
  文件夹整替不合并；picker/confirm 取消零请求+gated busy 禁用防重+完成；全局
  CoreException 原文 SnackBar+inline 错误+保留选择+不刷新+重试成功；搜索选择
  （picker 从当前 /工作文档 开始、完成后搜索 query 保留刷新）；手机 400×860 与
  360×800 底栏旧 keys+copy/move 可见可用无 overflow、确认策略/危险提示/真实复制
  完成。
- `flutter analyze --no-pub` → **No issues found!**
- `flutter test --no-pub` → **1103 passed**（基线 1051 + 新增 52；约 55 秒，全绿，
  旧测试/断言零改动；之前动画、Core 状态条、Android 存储等全部测试保留通过）。
- 未运行 Windows/Android release 构建或真机/模拟器冒烟（按任务分工由 Lead 最后
  统一构建）；没有新增/修改 pubspec 依赖、Rust/FFI 生成文件、原生代码。

#### 边界/未做

- **真实百度账号联网端到端未验证**：Core/FFI 的 copy/move 已由 Lead/Rust 侧实现
  与测试；本次只通过 FfiRepository 注入 fake 响应（模拟 success/failed/partial/
  failedItems/BridgeError/stillRunning）验证 Dart 映射与缓存，通过 FakeBackend
  内存语义 + widget 验证 UI 全流程。真实网盘的同名冲突返回码（-8）、部分失败、
  远端 long-running task/errno 文案、`overwrite` 服务端行为、大文件/大量项目、
  加密/特殊文件夹限制均由真实 Core 决定，未在真实账号网络跑过。
- overwrite 不可恢复/无回收站/无撤销：UI 明确红色警告并在确认前必须选择；同名
  文件夹按 Core/Fake 语义整个替换而非合并，目标文件夹内原内容会丢失。未实现
  操作历史/撤销/回收站。`stillRunning` 仅忠实反馈后台仍在处理；未实现轮询任务
  完成、推送刷新或取消后台任务；需要用户稍后刷新查看。
- 目标选择器不允许选取「源所在原父目录」或所选文件夹自身/子孙（Core 对整批
  同父 invalid_argument 与 UI 规则）；不支持跨账号/分享到其它用户网盘；只操作
  当前账号网盘内路径。目标选择器仍列出全部可读文件夹，加密/特殊限制若 Core
  拒绝以核心错误原文透传，不在 UI 预判。Copy 副本的新 fs_id 未由结果给出，缓存
  不伪造副本 id（需要进入目标目录重新 listing 得到）；move 缓存更新依赖
  result.items（无 items 时 evict 未失败源）。如果用户在操作后未刷新而继续用旧
  列表 id，Ffi 会按缓存更新/evict 与 not_found 守卫处理。
- FakeBackend 的 `(n)` 命名、错误文案、modifiedAt 保持等只用于可预测测试，不
  声称与真实 Core 的自动重命名格式逐字一致；未模拟加密类型校验（可选未做）和
  服务器异步任务；测试通过 `FakeBackend(latency: Duration.zero)`/gate 实现零
  Timer 确定性。真实 Core/UI 的最终 release 构建与真机冒烟由 Lead 统一完成并
  记录最新产物哈希（§9 哈希不包含本节）。

### 11. 复制/移动 v1.1.0 集成与 GitHub Actions 云编译发布（2026-12-21 最新）

- **用户要求改为 GitHub Actions 编译**：本地启动的 `flutter build apk --release` 已中止并清理中间产物，最终 Windows 安装包与 Android 签名 APK 全部由 GitHub 托管 runner 编译，不再在本机重新打包。
- **版本 bump**：`pubspec.yaml` → `1.1.0+2`；`windows/runner/Runner.rc` fallback → `1.1.0` / `1,1,0,0`。§10 是功能实现时点记录，其「未改 pubspec、未构建」由本节/Lead 后续集成覆盖；功能、测试、Rust/生成绑定均未因版本 bump 改变。`app/.gitignore` 增加忽略 Gradle 新生成的 `/android/.kotlin/`；本地构建缓存/临时产物未入库。
- **新增真实 FFI 冒烟检查**（`integration_test/ffi_data_smoke_test.dart`）：直接调用生成的 `rust.copyFiles/moveFiles`，验证空 items 的 `invalid_argument`、移动到自身子目录的 `invalid_argument`、非法 `ondup` 拒绝与合法未登录请求的 `not_authenticated`（均在取客户端/本地校验处返回，不发起网络）。该 integration 测试已通过 analyze 但**未在本地/Actions 实际运行**；真实账号复制/移动成功与同名冲突码仍需真机确认。
- **GitHub Actions 云编译**（`.github/workflows/client-release.yml`，手动触发或 `v*` tag）：Windows runner 用 Flutter 3.44.6 + Rust 1.87.0 执行 `flutter build windows --release`、安装 Inno Setup 6 并调用 `installer/build_installer.ps1 -SkipReleaseBuild` 产出安装包；Ubuntu runner 用 Flutter 3.44.6、JDK 17、Rust 1.87.0 构建签名 Android Release APK。Android 签名密钥库/口令通过仓库加密 Secrets（`ANDROID_UPLOAD_KEYSTORE_BASE64`、`ANDROID_UPLOAD_STORE_PASSWORD`、`ANDROID_UPLOAD_KEY_PASSWORD`、`ANDROID_UPLOAD_KEY_ALIAS`）注入 job，仅写入临时 runner 并在结束时删除；仓库源码/日志不含 keystore/密码。工作流验证 `apksigner` 证书、`aapt2` 权限（INTERNET/MANAGE_EXTERNAL_STORAGE/WRITE maxSdk 29）并上传 `windows-installer`、`android-release` 附件（含各自 SHA256SUMS）。
- **Actions 结果**：`Client CI`（提交 `9ab7df7`，run `50832631618`）全绿：Rust lib 1790、16 Core 集成、cargo check bins、Flutter analyze、1103 tests、Windows debug build；`Build Client Release (Windows + Android)`（run `50832660202`）两个平台 job 均成功。本地 Lead 已复跑 `flutter analyze --no-pub` 无问题与 `flutter test --no-pub` **1103 passed**；本地构建日志/缓存随后清理。
- **发布工作流与正式 Release**：`.github/workflows/publish-release.yml` 只下载指定成功构建运行的附件、合并生成 `SHA256SUMS.txt`（对真实产出的 exe/apk 计算），再由仓库 token 创建/更新 Release；不重新编译。run `50840015120` 成功发布 [v1.1.0](https://github.com/UranusNo7/BaiduPCS-Rust/releases/tag/v1.1.0)（Latest，tag 指向包含发布工作流/说明的 `e0127ca`；构建源提交 `9ab7df7`）：
  - **Windows `BaiduPCS-Setup-1.1.0.exe`：20,908,802 bytes（约 19.94 MB），SHA256 `188B4DA03947C5EE16ECADCE0473780226702DB07866F90DF4D523753B397641`**，FileVersion/ProductVersion `1.1.0.0`（Actions Release 编译 + Inno 打包；未在本地静默安装/实机复验本版，Actions 仅生成/校验哈希/上传）。
  - **Android 直发 `BaiduPCS-android-1.1.0-release.apk`：151,135,789 bytes（约 144.1 MiB），SHA256 `2E53B1DC783E3B68EA6755D1AAB349CA71C51E5CB180FA96EE3E3D7606CB9330`**；Actions 日志 `apksigner` 确认为 `CN=BaiduPCS Upload, O=BaiduPCS-Rust, C=CN`、证书 SHA-256 `826c3796…095b`（与 1.0.0 相同，可直接覆盖升级）；未做 Play/AAB；本次未跑模拟器/真机冒烟，真机复制/移动与覆盖冲突需用户实测。
  - `SHA256SUMS.txt`（发布附件，192 bytes，digest `60640c6c4525d04c574f8984e5c089a849842aa894137a0ce3d2e7744067e82b`）内含上述两项哈希。旧 v1.0.0 的 1.0.0 安装包/APK 保留在其 Release 与本地 `D:\python_code\BaiduPCS-Releases\2026-12-20`，本次没有本地下载新附件。
- **构建方式说明**：后续发新版可在 Actions 运行 `Build Client Release (Windows + Android)`，再用 `Publish Client Release from Build Artifacts` 输入 `run_id`/`tag`/`title`（说明文件放 `.github/release-notes/<tag>.md`）。本机不再需要长时间 Rust/Android 编译；本机仅运行 analyze/单测与（可选）integration。 Secrets 已由本地 keystore 加密写入 GitHub，仓库中不含真实密钥/密码；若轮换/撤销上传密钥需同时更新 Secrets 与本地备份。
