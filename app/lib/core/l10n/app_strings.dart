import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Centralised, hand-written localisation for the Flutter client.
///
/// Chinese is the source language; English is kept as a complete fallback so
/// every surface can be previewed in both languages without code generation.
/// Adding a language means adding one more branch to [_t].
class AppStrings {
  const AppStrings(this.locale);

  final Locale locale;

  bool get isZh => locale.languageCode == 'zh';

  String _t(String zh, String en) => isZh ? zh : en;

  static const List<Locale> supportedLocales = <Locale>[
    Locale('zh'),
    Locale('en'),
  ];

  static const LocalizationsDelegate<AppStrings> delegate =
      _AppStringsDelegate();

  static AppStrings of(BuildContext context) =>
      Localizations.of<AppStrings>(context, AppStrings)!;

  // ---------------------------------------------------------------------------
  // Product & navigation
  // ---------------------------------------------------------------------------
  String get appName => 'BaiduPCS';
  String get appTagline => _t('Rust Core 驱动', 'Powered by Rust Core');
  String get appStageLabel => _t('阶段 3 · 应用底座', 'Stage 3 · App foundation');

  String get navFiles => _t('文件', 'Files');
  String get navTransfers => _t('传输', 'Transfers');
  String get navShares => _t('转存与分享', 'Saves & shares');
  String get navBackup => _t('自动备份', 'Auto backup');
  String get navShareSync => _t('分享同步', 'Share sync');
  String get navOffline => _t('离线下载', 'Offline download');
  String get navMore => _t('更多', 'More');
  String get navSettings => _t('设置', 'Settings');
  String get navSectionWorkspace => _t('工作区', 'Workspace');
  String get navSectionAutomation => _t('自动化', 'Automation');

  String get demoAccountName => _t('示例账号', 'Demo account');
  String get demoAccountPlan => _t('演示数据 · 阶段 3', 'Demo data · Stage 3');

  // ---------------------------------------------------------------------------
  // Core status banner
  // ---------------------------------------------------------------------------
  String get coreConnected => _t('Core 已连接', 'Core connected');
  String get coreInitializing => _t('Core 初始化中', 'Initializing Core');
  String get coreFailed => _t('Core 连接失败', 'Core connection failed');
  String get coreReadyDetail => _t('本地引擎就绪', 'Local engine ready');
  String get coreInitializingDetail =>
      _t('正在准备本地引擎…', 'Preparing the local engine…');
  String get coreFailedDetail =>
      _t('无法与本地引擎建立连接', 'Could not reach the local engine');
  String get reconnectCore => _t('重新连接 Core', 'Reconnect Core');
  String get demoChipLabel => _t('示例数据', 'Demo data');
  String get liveDataChipLabel => _t('实时数据', 'Live data');
  String get demoMenuTooltip => _t('切换演示场景', 'Switch demo scenario');
  String get demoMenuTitle => _t('演示场景', 'Demo scenario');
  String get demoNormal => _t('正常示例', 'Normal sample');
  String get demoEmpty => _t('空数据', 'Empty data');
  String get demoError => _t('加载失败', 'Load failure');
  String get demoCoreError => _t(
    '示例 Core 暂时不可用。切换演示场景或重试即可恢复。',
    'The demo Core is unavailable. Switch the demo scenario or retry.',
  );

  // ---------------------------------------------------------------------------
  // Shared actions & feedback
  // ---------------------------------------------------------------------------
  String get actionCancel => _t('取消', 'Cancel');
  String get actionSave => _t('保存', 'Save');
  String get actionCreate => _t('创建', 'Create');
  String get actionDelete => _t('删除', 'Delete');
  String get actionRetry => _t('重试', 'Retry');
  String get actionRefresh => _t('刷新', 'Refresh');
  String get actionDownload => _t('下载', 'Download');
  String get actionUpload => _t('上传', 'Upload');
  String get actionRename => _t('重命名', 'Rename');
  String get actionOpen => _t('打开', 'Open');
  String get actionMore => _t('更多操作', 'More actions');
  String get actionClear => _t('清除', 'Clear');
  String get actionNewFolder => _t('新建文件夹', 'New folder');
  String get actionBrowseFiles => _t('浏览文件', 'Browse files');
  String get actionAllFeatures => _t('查看全部功能', 'View all features');
  String get genericError =>
      _t('发生了一点问题，请稍后重试。', 'Something went wrong. Please try again.');

  // ---------------------------------------------------------------------------
  // Files
  // ---------------------------------------------------------------------------
  String get filesTitle => _t('文件', 'Files');
  String get filesSubtitle =>
      _t('浏览、搜索与管理云端文件', 'Browse, search and manage your cloud files');
  String get filesSearchHint => _t('搜索文件与文件夹', 'Search files and folders');
  String get filesNewFolderHint => _t('文件夹名称', 'Folder name');
  String get filesNewFolderCreated => _t('已创建文件夹', 'Folder created');
  String get filesRootCrumb => _t('全部文件', 'All files');
  String get filesEmptyTitle => _t('这里还没有文件', 'Nothing here yet');
  String get filesEmptyBody => _t(
    '新建一个文件夹开始整理，或切换演示场景查看不同状态。',
    'Create a folder to get organised, or switch the demo scenario to explore other states.',
  );
  String get filesSearchEmptyTitle => _t('没有找到匹配项', 'No matches found');
  String get filesSearchEmptyBody => _t(
    '换个关键词试试，或清除搜索回到当前目录。',
    'Try another keyword, or clear the search to return to the current folder.',
  );
  String get filesErrorTitle => _t('文件列表加载失败', 'Couldn’t load this folder');
  String get filesClearSearch => _t('清除搜索', 'Clear search');
  String get filesSelectHint => _t(
    '单击选择 · 双击打开 · 右键更多操作',
    'Click to select · Double-click to open · Right-click for more',
  );
  String filesSelectedCount(int count) => _t('已选择 $count 项', '$count selected');
  String get filesClearSelection => _t('取消选择', 'Clear selection');
  String filesSearchSummary(String query) =>
      _t('搜索 “$query”', 'Search “$query”');
  String filesSearchResultCount(int count) =>
      _t('$count 个结果', count == 1 ? '1 result' : '$count results');
  String filesSearchLoadedCount(int count) =>
      _t('已加载 $count 项', '$count loaded');
  String get filesLoadMore => _t('加载更多', 'Load more');
  String get filesLoadingMore => _t('正在加载更多…', 'Loading more…');
  String get filesLoadMoreFailed => _t('加载更多失败', 'Couldn’t load more');
  String get filesLoadMoreRetry => _t('重试加载更多', 'Retry load more');
  String filesLoadedCount(int shown, int total) =>
      _t('已显示 $shown / 共 $total 项', 'Showing $shown of $total items');
  String filesAllLoadedWithTotal(int count) =>
      _t('已全部加载（共 $count 项）', 'All $count items loaded');
  String get filesRenameTitle => _t('重命名', 'Rename');
  String get filesRenameHint => _t('新名称', 'New name');
  String get filesRenamed => _t('已重命名', 'Renamed');
  String filesDeleteTitle(int count) => _t(
    '删除 $count 个项目？',
    count == 1 ? 'Delete 1 item?' : 'Delete $count items?',
  );
  String get filesDeleteBody => _t(
    '所选项目会从示例数据中移除；接入 Core 后将调用真实的删除流程。',
    'The selected items will be removed from the demo data. Once Core is connected, the real delete flow will be used.',
  );
  String filesDeleted(int count) =>
      _t('已删除 $count 个项目', 'Deleted $count items');
  String filesDownloadQueued(int count) => _t(
    '已添加 $count 个下载任务，可在「传输」中查看',
    count == 1
        ? 'Added 1 download task. Open Transfers to follow its progress.'
        : 'Added $count download tasks. Open Transfers to follow their progress.',
  );
  String get filesUploading => _t('正在上传…', 'Uploading…');
  String get filesUploadSheetTitle => _t('上传到网盘', 'Upload to cloud');
  String filesUploadTargetLabel(String path) =>
      _t('目标目录：$path', 'Destination: $path');
  String get filesUploadChooseFiles => _t('选择文件', 'Choose files');
  String get filesUploadChooseFilesHint => _t(
    '可多选，将逐个创建上传任务',
    'Pick one or more files; each becomes an upload task',
  );
  String get filesUploadChooseFolder => _t('选择文件夹', 'Choose folder');
  String get filesUploadChooseFolderHint => _t(
    '递归扫描文件夹，并自动创建上传任务',
    'Scan the folder recursively and create upload tasks automatically',
  );
  String filesUploadQueued(int count) => _t(
    '已添加 $count 个上传任务',
    count == 1 ? 'Added 1 upload task' : 'Added $count upload tasks',
  );
  String filesUploadFolderStarted(String name) => _t(
    '已开始扫描文件夹「$name」，任务创建后会自动上传',
    'Scanning folder “$name”; uploads will start automatically once tasks are created',
  );
  String filesUploadPartial(int success, int failed, String details) => _t(
    '已添加 $success 个上传任务，$failed 个失败：$details',
    'Added $success upload task(s); $failed failed: $details',
  );
  String filesUploadFailed(String details) =>
      _t('上传失败：$details', 'Upload failed: $details');
  String filesDropHint(String path) =>
      _t('松开以上传到 $path', 'Drop to upload to $path');
  String get filesDropSubhint =>
      _t('支持同时拖入多个文件或文件夹', 'Multiple files and folders are supported');
  String get filesDropBusy => _t(
    '正在上传中，请等待当前上传完成后再拖入文件。',
    'An upload is already in progress. Wait for it to finish before dropping more files.',
  );
  String get filesDropUnavailable => _t(
    '当前处于演示或离线回退模式，拖入的文件不会上传。',
    'Demo or offline fallback mode is active, so dropped files cannot be uploaded.',
  );
  String get filesNameRequired => _t('请输入名称', 'Please enter a name');
  String get filesColName => _t('名称', 'Name');
  String get filesColSize => _t('大小', 'Size');
  String get filesColModified => _t('修改时间', 'Modified');
  String get filesFolder => _t('文件夹', 'Folder');
  String get filesOverviewTitle => _t('目录概览', 'Folder overview');
  String get filesInspectTitle => _t('文件详情', 'File details');
  String get filesOverviewItems => _t('项目', 'Items');
  String get filesOverviewFolders => _t('文件夹', 'Folders');
  String get filesOverviewFiles => _t('文件', 'Files');
  String get filesOverviewSize => _t('占用空间', 'Total size');
  String get filesOverviewTipTitle => _t('小提示', 'Tip');
  String get filesOverviewTip => _t(
    '双击文件夹进入，按住 Ctrl 或 Shift 可多选；右键可唤起更多操作。',
    'Double-click a folder to open it. Hold Ctrl or Shift for multi-select, or right-click for more actions.',
  );
  String get filesOverviewSearchTip => _t(
    '搜索结果会标出所在目录；清除搜索即可回到文件夹。',
    'Search results show where each item lives. Clear the search to return to the folder.',
  );
  String get filesFieldLocation => _t('位置', 'Location');
  String get filesFieldKind => _t('类型', 'Kind');
  String get filesFieldModified => _t('修改时间', 'Modified');
  String get filesFieldSize => _t('大小', 'Size');
  String get filesMoreActions => _t('更多操作', 'More actions');
  String get kindFolder => _t('文件夹', 'Folder');
  String get kindPdf => _t('PDF 文档', 'PDF document');
  String get kindDocument => _t('文档', 'Document');
  String get kindPresentation => _t('演示文稿', 'Presentation');
  String get kindSpreadsheet => _t('电子表格', 'Spreadsheet');
  String get kindImage => _t('图片', 'Image');
  String get kindVideo => _t('视频', 'Video');
  String get kindAudio => _t('音频', 'Audio');
  String get kindArchive => _t('压缩包', 'Archive');
  String get kindOther => _t('其他文件', 'Other file');
  String get filesDownloadTooltip => _t('下载', 'Download');

  // ---------------------------------------------------------------------------
  // Transfers
  // ---------------------------------------------------------------------------
  String get transfersTitle => _t('传输', 'Transfers');
  String get transfersSubtitle =>
      _t('下载与上传任务，实时掌握进度', 'Downloads and uploads at a glance');
  String get transfersTabDownloads => _t('下载', 'Downloads');
  String get transfersTabUploads => _t('上传', 'Uploads');
  String get transferStatusRunning => _t('进行中', 'In progress');
  String get transferStatusPaused => _t('已暂停', 'Paused');
  String get transferStatusQueued => _t('排队中', 'Queued');
  String get transferStatusCompleted => _t('已完成', 'Completed');
  String get transferStatusFailed => _t('失败', 'Failed');
  String get actionPause => _t('暂停', 'Pause');
  String get actionResume => _t('继续', 'Resume');
  String get actionRemoveTask => _t('移除任务', 'Remove task');
  String get transferOpenFolderAction =>
      _t('打开所在文件夹', 'Open containing folder');
  String get transferOpenFolderOpening => _t('正在打开…', 'Opening…');
  String get transferOpenFolderSuccess =>
      _t('已在文件管理器中打开', 'Opened in file manager');
  String get transferOpenFolderTooltip => _t(
    '在系统文件管理器中打开所在文件夹并选中文件',
    'Open the containing folder in the system file manager and select the file',
  );
  String get transferSaveTo => _t('保存到', 'Saving to');
  String get transferUploadTo => _t('上传至', 'Uploading to');
  String get transfersEmptyDownloadsTitle => _t('暂无下载任务', 'No downloads yet');
  String get transfersEmptyDownloadsBody => _t(
    '在文件页勾选文件并点击下载，任务会出现在这里。',
    'Select files on the Files page and choose Download; they will show up here.',
  );
  String get transfersEmptyUploadsTitle => _t('暂无上传任务', 'No uploads yet');
  String get transfersEmptyUploadsBody => _t(
    '从文件页点击「上传」，选择本地文件或文件夹，任务会出现在这里。',
    'Click Upload on the Files page to pick local files or a folder; tasks will appear here.',
  );
  String get transfersErrorTitle => _t('任务列表加载失败', 'Couldn’t load transfers');
  String get transfersOverviewTitle => _t('队列概览', 'Queue overview');
  String get transfersOverviewActive => _t('正在传输', 'Active');
  String get transfersOverviewPaused => _t('已暂停', 'Paused');
  String get transfersOverviewDone => _t('已完成', 'Completed');
  String get transfersOverviewFailed => _t('失败', 'Failed');
  String get transfersOverviewSpeed => _t('当前速度', 'Total speed');
  String get transfersOverviewIdle => _t('空闲', 'Idle');
  String get transfersOverviewQueue => _t('等待队列', 'Waiting');
  String get transfersDemoNote => _t(
    '演示数据不会产生真实流量；接入 Core 后，这里会展示真实任务与速度。',
    'Demo data transfers no real traffic. Once Core is connected, real jobs and speeds appear here.',
  );
  String transferPaused(String name) => _t('已暂停「$name」', 'Paused “$name”');
  String transferResumed(String name) => _t('已继续「$name」', 'Resumed “$name”');
  String transferRetried(String name) => _t('已重新开始「$name」', 'Retrying “$name”');
  String transferRemoved(String name) => _t('已移除「$name」', 'Removed “$name”');
  String get transferFolderBadge => _t('文件夹', 'Folder');
  String get transferFolderRemote => _t('网盘文件夹', 'Cloud folder');
  String transferFolderFilesCount(int completed, int total) =>
      _t('$completed / $total 个文件', '$completed / $total files');
  String get transferFolderScanning => _t('正在扫描…', 'Scanning…');
  String transferFolderScanningProgress(String progress) =>
      _t('正在扫描… · $progress', 'Scanning… · $progress');
  String get transferFolderFailureAccountDeleted => _t(
    '所属账号已删除，无法继续下载',
    'The owning account was deleted; the download can’t continue',
  );
  String get transferFolderReasonCancelled => _t('已取消', 'Cancelled');
  String get transferFolderCancelTitle =>
      _t('取消文件夹下载？', 'Cancel folder download?');
  String transferFolderCancelBody(String name) => _t(
    '将取消文件夹下载「$name」。已下载的文件会保留。',
    'The folder download “$name” will be cancelled. Files already downloaded will be kept.',
  );
  String get transferFolderCancelConfirm => _t('取消下载', 'Cancel download');
  String get transferFolderCancelDismiss => _t('保留', 'Keep');
  String transferFolderCancelled(String name) => _t(
    '已取消文件夹下载「$name」，已下载的文件已保留',
    'Cancelled folder download “$name”; downloaded files were kept',
  );
  String get transfersErrorCode =>
      _t('示例 Core 请求失败', 'Demo Core request failed');

  // ---------------------------------------------------------------------------
  // Shares (issued)
  // ---------------------------------------------------------------------------
  String get actionShare => _t('分享', 'Share');
  String get sharesPageTitle => _t('我的分享', 'My shares');
  String get sharesPageSubtitle => _t(
    '管理已发出的分享链接、提取码与有效期',
    'Manage the links, passcodes and expiry of shares you’ve created',
  );
  String get sharesEmptyTitle => _t('还没有分享', 'No shares yet');
  String get sharesEmptyBody => _t(
    '在文件页选择文件或文件夹并点击「分享」，生成的链接会出现在这里。',
    'Select files or folders on the Files page and choose Share; generated links will appear here.',
  );
  String get sharesShareFromFiles => _t('去文件页分享', 'Share from Files');
  String get sharesErrorTitle => _t('分享列表加载失败', 'Couldn’t load shares');
  String get sharesLoadMore => _t('加载更多', 'Load more');
  String get sharesLoadingMore => _t('正在加载…', 'Loading…');
  String get sharesStatusNormal => _t('正常', 'Active');
  String get sharesStatusAbnormal => _t('异常', 'Unavailable');
  String get sharesPublic => _t('公开', 'Public');
  String get sharesPrivate => _t('私密', 'Private');
  String get sharesExpired => _t('已过期', 'Expired');
  String get sharesPermanent => _t('永久有效', 'Permanent');
  String get sharesLimited => _t('有期限', 'Limited');
  String sharesValidUntil(String time) => _t('有效期至 $time', 'Expires $time');
  String sharesUnnamed(String id) => _t('分享 #$id', 'Share #$id');
  String shareFileCount(int count) =>
      _t('$count 个文件', '$count ${count == 1 ? 'file' : 'files'}');
  String shareStatViews(int count) => _t('浏览 $count', 'Views $count');
  String shareStatDownloads(int count) => _t('下载 $count', 'Downloads $count');
  String shareStatSaves(int count) => _t('保存 $count', 'Saves $count');
  String get shareCopyLink => _t('复制链接', 'Copy link');
  String get shareCopyLinkPwd => _t('复制链接+提取码', 'Copy link + code');
  String get shareModifyExpireAction => _t('修改有效期', 'Change expiry');
  String get shareCancelAction => _t('取消分享', 'Cancel share');
  String get shareLinkCopied => _t('已复制分享链接', 'Share link copied');
  String get shareLinkPwdCopied =>
      _t('已复制分享链接和提取码', 'Share link and passcode copied');
  String get shareCopyFailed =>
      _t('复制失败，请手动复制', 'Couldn’t copy; please copy manually');
  String get shareOperationFailed =>
      _t('操作失败，请稍后重试', 'The action failed. Please try again.');
  String get shareCancelDialogTitle => _t('取消分享？', 'Cancel this share?');
  String shareCancelDialogBody(String name) => _t(
    '取消后，分享「$name」将失效，其他人无法继续访问。',
    'The share “$name” will stop working for everyone.',
  );
  String get shareCancelConfirm => _t('取消分享', 'Cancel share');
  String get shareCancelDismiss => _t('保留', 'Keep');
  String shareCancelled(String name) =>
      _t('已取消分享「$name」', 'Cancelled share “$name”');
  String get shareModifyTitle => _t('修改有效期', 'Change expiry');
  String shareModifySubtitle(String name) =>
      _t('为分享「$name」选择新的有效期。', 'Choose a new expiry for “$name”.');
  String shareDays(int days) =>
      _t('$days 天', '$days ${days == 1 ? 'day' : 'days'}');
  String get shareExpireConfirm => _t('确认修改', 'Update expiry');
  String get shareUpdating => _t('正在更新…', 'Updating…');
  String get shareExpireUpdated => _t('分享有效期已更新', 'Share expiry updated');
  String shareExpirePartialFailed(String reason) =>
      _t('部分分享修改失败：$reason', 'Some shares couldn’t be updated: $reason');
  String shareExpireAllFailed(String reason) =>
      _t('修改有效期失败：$reason', 'Couldn’t update expiry: $reason');
  String get sharePwdLabel => _t('提取码', 'Passcode');
  String get shareNoPwd => _t('无提取码', 'No passcode');
  String get shareCreatedTitle => _t('分享已创建', 'Share created');
  String get shareCreatedSubtitle =>
      _t('可复制链接和提取码发给好友。', 'Copy the link and passcode to send to others.');
  String get shareLinkLabel => _t('分享链接', 'Share link');
  String get shareCreateTitle => _t('创建分享', 'Create share');
  String get shareCreateSubtitle =>
      _t('选择有效期并可选设置提取码。', 'Choose an expiry and optionally set a passcode.');
  String shareSelectedPathsTitle(int count) =>
      _t('待分享内容（$count 项）', 'Items to share ($count)');
  String get shareValidityLabel => _t('有效期', 'Expiry');
  String get sharePwdFieldLabel => _t('提取码（可选）', 'Passcode (optional)');
  String get sharePwdFieldHint => _t(
    '留空自动生成；填写需为 4 位字母或数字',
    'Leave blank to auto-generate, or enter 4 letters/digits',
  );
  String get sharePwdInvalid =>
      _t('提取码需为 4 位字母或数字', 'Passcode must be 4 letters or digits');
  String get shareCreateSubmit => _t('创建分享', 'Create share');
  String get shareCreating => _t('正在创建…', 'Creating…');

  // ---------------------------------------------------------------------------
  // Settings
  // ---------------------------------------------------------------------------
  String get settingsTitle => _t('设置', 'Settings');
  String get settingsSubtitle =>
      _t('按你的习惯定制客户端', 'Make the client feel like yours');
  String get settingsAppearance => _t('外观', 'Appearance');
  String get settingsTheme => _t('主题模式', 'Theme mode');
  String get themeSystem => _t('跟随系统', 'System');
  String get themeLight => _t('浅色', 'Light');
  String get themeDark => _t('深色', 'Dark');
  String get themeSystemDescription => _t(
    '跟随系统外观自动切换，白天清爽、夜间护眼。',
    'Follows your system appearance automatically.',
  );
  String get themeLightDescription => _t(
    '明亮通透的浅色界面，适合白天与光线充足的环境。',
    'A bright, airy interface for daytime use.',
  );
  String get themeDarkDescription => _t(
    '低亮度深色界面，减少眩光，夜间使用更舒适。',
    'A low-light interface that is easier on the eyes at night.',
  );
  String get settingsLanguageSection => _t('语言', 'Language');
  String get settingsLanguage => _t('界面语言', 'Display language');
  String get localeSystem => _t('跟随系统', 'System');
  String get localeChinese => '简体中文';
  String get localeEnglish => 'English';
  String get settingsLanguageDescription => _t(
    '选择应用界面语言，修改后立即生效。',
    'Choose the interface language. Changes apply immediately.',
  );
  // Desktop (Windows) integration
  String get settingsDesktop => _t('桌面', 'Desktop');
  String get desktopCloseToTray =>
      _t('关闭窗口时最小化到托盘', 'Minimize to tray on close');
  String get desktopCloseToTrayDescription => _t(
    '开启后，点击关闭按钮只会把窗口隐藏到系统托盘，下载与上传继续运行；如需完全退出，请使用托盘菜单中的「退出应用」。',
    'When on, the close button hides the window to the system tray while downloads and uploads keep running. To exit fully, use “Quit” in the tray menu.',
  );
  String get desktopLaunchAtStartup => _t('开机自启', 'Launch at startup');
  String get desktopLaunchAtStartupDescription => _t(
    '登录 Windows 后自动启动 BaiduPCS 并常驻托盘。写入当前用户的启动项，无需管理员权限。',
    'Start BaiduPCS automatically when you sign in to Windows and keep it in the tray. Uses the current-user startup entry; no administrator rights needed.',
  );
  String get desktopNotifications => _t(
    '任务完成或失败时显示系统通知',
    'Show system notifications when tasks finish or fail',
  );
  String get desktopNotificationsDescription => _t(
    '下载、上传、文件夹下载、自动备份、转存或分享同步结束时会发送 Windows 通知；关闭后立即停止提醒，重新开启立即生效，重启后保持。',
    'Send a Windows notification when a download, upload, folder download, auto-backup, share transfer or share sync run finishes or fails. Turning this off stops reminders immediately; turning it back on takes effect immediately, and the choice persists across restarts.',
  );
  String get desktopNotificationsSaveFailed => _t(
    '系统通知设置已在本次运行中生效，但无法保存，重启后可能需要重新设置。',
    'The notification setting is active for this session but couldn’t be saved. You may need to set it again after restarting.',
  );
  String get desktopGlobalShortcut => _t(
    '全局快捷键（Ctrl+Alt+Shift+B）显示/隐藏主窗口',
    'Global shortcut (Ctrl+Alt+Shift+B) to show or hide the main window',
  );
  String get desktopGlobalShortcutDescription => _t(
    '开启后，即使窗口已隐藏到托盘或最小化，按下 Ctrl+Alt+Shift+B 也能显示或隐藏主窗口。仅在 Windows 桌面版有效，默认关闭；若组合键已被其它程序占用，将无法开启并显示系统错误。',
    'When on, press Ctrl+Alt+Shift+B anywhere to show or hide the BaiduPCS main window, even while it is hidden to the tray or minimized. Windows desktop only and off by default. If another app already uses this shortcut, it cannot be enabled and the system error is shown.',
  );
  String get desktopGlobalShortcutActive =>
      _t('已启用：Ctrl+Alt+Shift+B', 'Active: Ctrl+Alt+Shift+B');
  String get desktopGlobalShortcutBusy =>
      _t('正在更新全局快捷键…', 'Updating global shortcut…');
  String get desktopGlobalShortcutUnavailable => _t(
    '当前环境未提供全局快捷键服务（仅真实 Windows 桌面可用）。',
    'Global shortcut service is unavailable in this environment (real Windows desktop only).',
  );
  String get desktopGlobalShortcutUnsupported => _t(
    '当前环境不支持全局快捷键，仅真实 Windows 桌面可用。',
    'Global shortcuts are only available on the real Windows desktop.',
  );
  String get desktopGlobalShortcutChannelUnavailable => _t(
    '全局快捷键原生通道不可用，请重新构建或重新安装 Windows 应用。',
    'The native global shortcut channel is unavailable. Rebuild or reinstall the Windows app.',
  );
  String desktopGlobalShortcutFailedWithCode(int code, String detail) => _t(
    '全局快捷键注册失败（系统错误 $code）：$detail 请关闭占用 Ctrl+Alt+Shift+B 的其他程序后重试。',
    'Couldn’t register the global shortcut (system error $code): $detail Close any app using Ctrl+Alt+Shift+B and try again.',
  );
  String desktopGlobalShortcutFailed(String detail) => _t(
    '全局快捷键注册失败：$detail 请关闭占用 Ctrl+Alt+Shift+B 的其他程序后重试。',
    'Couldn’t register the global shortcut: $detail Close any app using Ctrl+Alt+Shift+B and try again.',
  );
  String get desktopGlobalShortcutSaveFailed => _t(
    '全局快捷键设置已在本次运行中生效，但无法保存，重启后可能需要重新设置。',
    'The global shortcut setting is active for this session but couldn’t be saved. You may need to set it again after restarting.',
  );
  String get desktopGlobalShortcutRetry => _t('重试', 'Retry');
  String get desktopSectionNote => _t(
    '再次启动应用时会激活已有窗口；窗口大小、位置与最大化状态会自动记忆。',
    'Launching the app again activates the existing window; window size, position and maximized state are remembered automatically.',
  );
  String get desktopAutoStartFailed => _t(
    '无法更新开机自启设置，请检查系统权限后重试。',
    'Couldn’t update the launch-at-startup setting. Check your permissions and try again.',
  );
  String get trayShowWindow => _t('显示主窗口', 'Show main window');
  String get trayQuit => _t('退出应用', 'Quit BaiduPCS');
  String get trayTooltip =>
      _t('BaiduPCS · 点击显示主窗口', 'BaiduPCS · click to show the window');

  String get settingsAbout => _t('关于', 'About');
  String get aboutDescription => _t(
    '由 Rust Core 驱动的百度网盘桌面与移动客户端。真实数据经本地 FFI 直连，登录凭据仅保存在本机。',
    'A Baidu Netdisk client for desktop and mobile, powered by Rust Core. Real data flows directly through local FFI and your credentials stay on this device.',
  );
  String get aboutVersion => _t('应用版本', 'App version');
  String get aboutVersionValue => '0.1.0 (stage 3)';
  String get aboutCore => _t('Core 引擎', 'Core engine');
  String get aboutCoreValue => _t('2.4.2 · 示例状态', '2.4.2 · demo status');
  String get aboutTransport => _t('通信方式', 'Transport');
  String get aboutTransportValue =>
      _t('FFI 直连（flutter_rust_bridge）', 'Direct FFI (flutter_rust_bridge)');
  String get aboutStage => _t('当前阶段', 'Stage');
  String get aboutStageValue => _t('阶段 3 · 应用底座', 'Stage 3 · App foundation');
  String get aboutLicenses => _t('开源许可', 'Open-source licenses');
  String get settingsFooter => 'BaiduPCS-Rust · Flutter client · Stage 3';

  // ---------------------------------------------------------------------------
  // Feature domains (placeholders + mobile hub)
  // ---------------------------------------------------------------------------
  String get sharesTitle => _t('转存与分享', 'Saves & shares');
  String get sharesDescription => _t(
    '把分享链接转存到自己的网盘，并集中管理已发出的分享。',
    'Save shared links to your drive and manage the shares you have created.',
  );
  String get sharesBullet1 => _t('分享链接解析与转存', 'Parse and save shared links');
  String get sharesBullet2 => _t('提取码与有效期管理', 'Passcodes and expiry dates');
  String get sharesBullet3 =>
      _t('已分享文件与访问记录', 'Shared files and access history');

  String get backupTitle => _t('自动备份', 'Auto backup');
  String get backupDescription => _t(
    '按计划把本地文件夹同步到云端，重要资料不再遗漏。',
    'Sync local folders to the cloud on a schedule so nothing important is missed.',
  );
  String get backupBullet1 =>
      _t('多备份任务与目录规则', 'Multiple backup jobs and folder rules');
  String get backupBullet2 =>
      _t('增量扫描与冲突策略', 'Incremental scans and conflict policies');
  String get backupBullet3 =>
      _t('后台运行与结果通知', 'Background runs and result notifications');

  String get shareSyncTitle => _t('分享同步', 'Share sync');
  String get shareSyncDescription => _t(
    '持续追踪他人分享的更新，自动转存新增内容。',
    'Follow shared links and automatically save new content as it appears.',
  );
  String get shareSyncBullet1 => _t('订阅分享链接', 'Subscribe to shared links');
  String get shareSyncBullet2 =>
      _t('定期检查新增与变更', 'Periodic checks for new and changed files');
  String get shareSyncBullet3 => _t('同步记录与失败重试', 'Sync history and retries');

  String get offlineTitle => _t('离线下载', 'Offline download');
  String get offlineDescription => _t(
    '把磁力、种子与直链交给云端下载，完成后再取回本地。',
    'Hand magnet links, torrents and direct URLs to the cloud, then fetch them later.',
  );
  String get offlineBullet1 =>
      _t('磁力、种子与 HTTP 链接', 'Magnet, torrent and HTTP links');
  String get offlineBullet2 =>
      _t('云端进度与完成通知', 'Cloud progress and completion alerts');
  String get offlineBullet3 =>
      _t('一键转存到网盘目录', 'Save completed files to your drive');

  // Offline download page (real CloudDl UI)
  String get offlinePageSubtitle => _t(
    '管理当前账号的云端离线下载任务',
    'Manage offline-download tasks for the active account',
  );
  String get offlineAddTask => _t('添加任务', 'Add task');
  String get offlineErrorTitle =>
      _t('离线下载任务加载失败', 'Couldn’t load offline-download tasks');
  String get offlineEmptyTitle =>
      _t('还没有离线下载任务', 'No offline-download tasks yet');
  String get offlineEmptyBody => _t(
    '粘贴磁力、ed2k 或 HTTP/HTTPS 链接，云端下载完成后文件会保存在你的网盘目录中。',
    'Paste a magnet, ed2k or HTTP/HTTPS link; once the cloud finishes downloading, the file is saved to your netdisk folder.',
  );
  String offlineTaskCount(int count) =>
      _t('$count 个任务', '$count task${count == 1 ? '' : 's'}');
  String offlineUnnamedTask(int taskId) =>
      _t('离线任务 #$taskId', 'Offline task #$taskId');
  String get offlineStatusRunning => _t('进行中', 'Downloading');
  String get offlineStatusCompleted => _t('已完成', 'Completed');
  String get offlineStatusFailed => _t('失败', 'Failed');
  String get offlineStatusCancelled => _t('已取消', 'Cancelled');
  String get offlineStatusUnknown => _t('未知状态', 'Unknown status');
  String get offlineSizeUnknown => _t('大小未知', 'Size unknown');
  String offlineCreatedAt(String time) => _t('创建于 $time', 'Created $time');
  String get offlineCancelTask => _t('取消任务', 'Cancel task');
  String get offlineDeleteRecord => _t('删除记录', 'Remove record');
  String offlineCancelSuccess(String name) =>
      _t('已取消离线下载任务「$name」', 'Cancelled “$name”');
  String offlineDeleteSuccess(String name) =>
      _t('已删除离线下载任务记录「$name」', 'Removed offline task “$name”');
  String get offlineOperationFailed =>
      _t('操作失败，请稍后重试', 'Action failed. Please try again.');
  String get offlineDeleteConfirmTitle =>
      _t('删除离线下载任务？', 'Remove offline-download task?');
  String offlineDeleteConfirmBody(String name) => _t(
    '将从离线下载列表移除「$name」的任务记录，不会删除网盘中已保存的文件。',
    'This removes the record for “$name” from the offline-download list. Files already saved to your netdisk are not deleted.',
  );
  String get offlineClearRecords => _t('清空记录', 'Clear records');
  String get offlineClearing => _t('正在清空…', 'Clearing…');
  String get offlineClearConfirmTitle =>
      _t('清空离线下载记录？', 'Clear offline-download records?');
  String get offlineClearConfirmBody => _t(
    '将清空当前账号的离线下载任务记录，此操作不可撤销。',
    'This clears the offline-download task records for the active account and cannot be undone.',
  );
  String get offlineClearAction => _t('清空', 'Clear');
  String offlineCleared(int count) => _t(
    '已清空 $count 条离线下载记录',
    'Cleared $count offline-download record${count == 1 ? '' : 's'}',
  );
  String get offlineAddTitle => _t('添加离线下载任务', 'Add offline-download task');
  String get offlineAddSubtitle => _t(
    '把链接交给云端下载，完成后保存到网盘目录。',
    'Hand a link to the cloud; the finished file is saved to your netdisk folder.',
  );
  String get offlineSourceLabel => _t('源链接', 'Source link');
  String get offlineSourceHint =>
      _t('https://…、magnet:?… 或 ed2k://…', 'https://…, magnet:?… or ed2k://…');
  String get offlineSourceRequired => _t('请输入源链接', 'Enter a source link');
  String get offlineSourceInvalid => _t(
    '请输入有效的 HTTP/HTTPS、磁力（magnet）或 ed2k 链接',
    'Enter a valid HTTP/HTTPS, magnet or ed2k link',
  );
  String get offlineSavePathLabel => _t('保存到网盘目录', 'Save to netdisk folder');
  String get offlineSavePathHint => _t('/，例如 /离线下载', '/, for example /Offline');
  String get offlineSavePathInvalid =>
      _t('保存路径必须以 / 开头', 'The save path must start with /');
  String get offlineAddSubmit => _t('添加', 'Add');
  String get offlineAdding => _t('正在添加…', 'Adding…');
  String get offlineAdded => _t('已添加离线下载任务', 'Offline-download task added');
  String get offlineAutoDownloadNote => _t(
    '当前仅保存到网盘，不自动下载到本地（自动下载固定关闭）。',
    'Tasks are saved to the cloud only; auto-download to this device is off.',
  );

  String get placeholderBadge => _t('即将接入 Core', 'Core integration upcoming');
  String get placeholderNote => _t(
    '界面框架已就绪。接入 FFI 后，这里会呈现真实的数据与操作。',
    'The interface is ready. Real data and actions will appear here once FFI is connected.',
  );
  String get placeholderPlanned => _t('计划能力', 'Planned capabilities');
  String get placeholderPageSubtitle =>
      _t('功能域已就绪，等待 Core 能力接入', 'Domain ready, waiting for Core capabilities');

  String get moreTitle => _t('更多', 'More');
  String get moreSubtitle => _t('自动化与分享工具', 'Automation and sharing tools');
  String get moreFooterNote => _t(
    '这些功能域已拥有独立路由与统一占位页面，接入 Core 后可直接替换为真实页面。',
    'These domains already have their own routes and a consistent placeholder. Once Core is connected, each can be replaced with the real page.',
  );

  // ---------------------------------------------------------------------------
  // Authentication & account
  // ---------------------------------------------------------------------------
  String get settingsAccount => _t('账号', 'Account');
  String get actionLogout => _t('退出登录', 'Sign out');
  String get actionClose => _t('关闭', 'Close');
  String get logoutConfirmTitle => _t('退出当前账号？', 'Sign out of this account?');
  String get logoutConfirmBody => _t(
    '退出后需要重新登录才能访问云端文件，已下载到本地的文件不受影响。',
    'You will need to sign in again to access your cloud files. Files already downloaded locally are not affected.',
  );
  String get settingsStorageUsage => _t('存储空间', 'Storage');

  // Account management (switch / add / delete)
  String get accountManagerTooltip => _t('管理账号', 'Manage accounts');
  String get accountManagerOpen => _t('切换账号', 'Switch account');
  String get accountManagerTitle => _t('账号管理', 'Manage accounts');
  String get accountManagerSubtitle =>
      _t('在当前设备已保存的账号之间切换', 'Switch between accounts saved on this device');
  String get accountManagerLoading =>
      _t('正在读取已保存的账号…', 'Loading saved accounts…');
  String get accountManagerEmpty => _t('还没有保存的账号', 'No saved accounts yet');
  String get accountManagerLoadError =>
      _t('无法读取已保存的账号', 'Couldn’t load saved accounts');
  String get accountActiveBadge => _t('当前账号', 'Current');
  String get accountSwitch => _t('切换', 'Switch');
  String get accountSwitching => _t('切换中…', 'Switching…');
  String get accountDeleteTooltip => _t('删除账号', 'Remove account');
  String accountSwitched(String name) => _t('已切换到 $name', 'Switched to $name');
  String get accountAdd => _t('添加账号', 'Add account');
  String get accountAddHint => _t(
    '扫码或使用 Cookie 登录另一个百度网盘账号，登录后会自动切换到新账号。',
    'Sign in to another Baidu Netdisk account with QR or Cookie; it becomes active after sign-in.',
  );
  String accountAdded(String name) => _t('已添加账号 $name', 'Added account $name');
  String accountAddedAndSwitched(String name) =>
      _t('已添加账号 $name，并切换到该账号', 'Added account $name and switched to it');
  String get accountDeleteConfirmTitle => _t('删除账号？', 'Remove account?');
  String accountDeleteConfirmBody(String name) => _t(
    '将从本机移除账号「$name」的登录凭据，已下载到本地的文件不受影响。',
    'This removes the saved credentials for “$name” from this device. Files already downloaded locally are not affected.',
  );
  String get accountDeleteActiveWarning => _t(
    '这是当前登录账号：删除后会切换到其他已保存账号；若没有其他账号，将返回登录页。',
    'This is the signed-in account. Removing it activates another saved account, or returns to the login page when none remain.',
  );
  String get accountDeleteConfirmAction => _t('删除', 'Remove');
  String get accountForceDeleteTitle =>
      _t('该账号仍有运行中的任务', 'This account still has running tasks');
  String accountForceDeleteBody(String name) => _t(
    '账号「$name」仍有运行中的任务。继续将停止这些任务并删除账号，是否强制删除？',
    '“$name” still has running tasks. Continuing stops them and removes the account. Remove anyway?',
  );
  String get accountForceDeleteAction => _t('强制删除', 'Remove anyway');

  String get authCheckingSession => _t('正在确认登录状态…', 'Checking your session…');
  String get authGateErrorTitle =>
      _t('无法读取账号状态', 'Couldn’t check your account');
  String get authGateErrorHint => _t(
    '请确认本地 Core 已正常启动，然后重试。',
    'Make sure the local Core is running, then try again.',
  );

  String get loginTitle => _t('登录百度网盘', 'Sign in to Baidu Netdisk');
  String get loginSubtitle => _t(
    '登录后即可浏览、管理与传输云端文件。',
    'Sign in to browse, manage and transfer your cloud files.',
  );
  String get loginAddAccountTitle => _t('添加账号', 'Add account');
  String get loginAddAccountSubtitle => _t(
    '使用扫码或 Cookie 登录另一个百度网盘账号，登录成功后将切换到新账号。',
    'Sign in to another Baidu Netdisk account with QR or Cookie; it becomes active after sign-in.',
  );
  String get loginAddAccountBack => _t('返回', 'Back');
  String get loginHeroBadge =>
      _t('本地优先 · 安全登录', 'Local-first · Secure sign-in');
  String get loginHeroTitle =>
      _t('让云端文件，\n触手可及。', 'Your cloud files,\nwithin reach.');
  String get loginHeroSubtitle => _t(
    '由 Rust Core 驱动的百度网盘客户端，为 Windows 与 Android 带来快速、克制的桌面级体验。',
    'A Baidu Netdisk client powered by Rust Core, bringing a fast, focused desktop-class experience to Windows and Android.',
  );
  String get loginFeatureCoreTitle =>
      _t('Rust Core 驱动', 'Powered by Rust Core');
  String get loginFeatureCoreBody => _t(
    '本地直连引擎，文件与传输更稳定',
    'A direct local engine for stable files and transfers',
  );
  String get loginFeatureMethodsTitle => _t('多种登录方式', 'Flexible sign-in');
  String get loginFeatureMethodsBody =>
      _t('扫码登录与 Cookie 登录随时切换', 'Switch between QR and Cookie sign-in anytime');
  String get loginFeaturePrivacyTitle => _t('凭据留在本机', 'Credentials stay local');
  String get loginFeaturePrivacyBody =>
      _t('登录信息仅保存在你的设备上', 'Your sign-in data is stored only on your device');

  String get loginTabQr => _t('扫码登录', 'QR code');
  String get loginTabCookie => _t('Cookie 登录', 'Cookie');

  String get loginQrLoading => _t('正在生成二维码…', 'Generating QR code…');
  String get loginQrWaiting =>
      _t('请使用百度网盘 App 扫码登录', 'Scan with the Baidu Netdisk app to sign in');
  String get loginQrWaitingHint =>
      _t('打开 App → 右上角「+」→ 扫一扫', 'Open the app → “+” at the top right → Scan');
  String get loginQrScanned =>
      _t('已扫码，请在手机上确认登录', 'Scanned — confirm sign-in on your phone');
  String get loginQrExpired =>
      _t('二维码已过期，请刷新后重试', 'This QR code has expired. Refresh to try again.');
  String get loginQrFailed => _t(
    '扫码登录失败，请刷新二维码重试',
    'QR sign-in failed. Refresh the code and try again.',
  );
  String get loginQrSuccess =>
      _t('登录成功，正在进入…', 'Signed in. Opening your workspace…');
  String get loginQrRefresh => _t('刷新二维码', 'Refresh code');
  String get loginQrOpenLink => _t('打开登录链接', 'Open sign-in link');
  String get loginQrOpenLinkFailed =>
      _t('无法打开登录链接，请稍后重试', 'Couldn’t open the sign-in link. Please try again.');
  String get loginQrInvalidImage => _t(
    '二维码图片加载失败，请刷新或打开链接',
    'Couldn’t load the QR image. Refresh it or open the link.',
  );
  String get loginQrImageLabel => _t('登录二维码', 'Sign-in QR code');
  String get loginQrScannedBadge => _t('已扫码', 'Scanned');
  String get loginQrExpiredBadge => _t('已过期', 'Expired');
  String get loginQrFailedBadge => _t('登录失败', 'Failed');

  String get loginCookieFieldHint => _t(
    '从浏览器 DevTools 复制完整 Cookie，包含 BDUSS、PTOKEN、STOKEN 等字段',
    'Paste the full Cookie header from your browser DevTools, including BDUSS, PTOKEN, STOKEN and more',
  );
  String get loginCookiePrivacy => _t(
    'Cookie 仅用于登录百度网盘账号，并保存在本机 Core 中。',
    'Your cookie is only used to sign in to Baidu Netdisk and is stored in the local Core.',
  );
  String get loginCookiePaste => _t('粘贴', 'Paste');
  String get loginClipboardEmpty => _t('剪贴板为空', 'Clipboard is empty');
  String get loginClipboardFailed => _t(
    '无法读取剪贴板，请手动粘贴',
    'Couldn’t read the clipboard. Please paste manually.',
  );
  String get loginCookieSubmit => _t('登录', 'Sign in');
  String get loginCookieSubmitting => _t('正在登录…', 'Signing in…');
  String get loginCookieEmpty =>
      _t('请先粘贴或输入 Cookie', 'Paste or enter your cookie first');
  String get loginSecurityNote => _t(
    '登录信息仅保存在本机 Rust Core 中，不会上传到第三方服务器。',
    'Sign-in data is stored only in your local Rust Core and is never sent to third-party servers.',
  );

  // ---------------------------------------------------------------------------
  // Transfer & storage settings (Core config)
  // ---------------------------------------------------------------------------
  String get settingsTransferStorage => _t('传输与存储', 'Transfers & storage');
  String get settingsTransferStorageDescription => _t(
    '调整下载目录、冲突策略、并发、线程、分片与重试等传输参数，保存后由 Core 校验并立即应用。',
    'Adjust the download directory, conflict defaults, concurrency, threads, chunk sizes and retries. Core validates and applies changes on save.',
  );
  String get settingsTransferLoading =>
      _t('正在加载传输与存储配置…', 'Loading transfer & storage settings…');
  String get settingsTransferLoadFailed =>
      _t('传输与存储配置加载失败', 'Couldn’t load transfer & storage settings');
  String get settingsTransferReload => _t('重新加载', 'Reload');
  String get settingsTransferRetry => _t('重试', 'Retry');
  String get settingsTransferRevert => _t('撤销更改', 'Discard changes');
  String get settingsTransferSave => _t('保存', 'Save');
  String get settingsTransferSaving => _t('正在保存…', 'Saving…');
  String get settingsTransferSaved => _t('已保存', 'Saved');
  String get settingsTransferUnsaved => _t('有未保存的更改', 'Unsaved changes');
  String get settingsTransferDownloadDir => _t('下载目录', 'Download directory');
  String get settingsTransferDownloadDirHint =>
      _t('下载文件的默认保存位置（绝对路径）', 'Default absolute location for downloaded files');
  String get settingsTransferDownloadDirRequired =>
      _t('下载目录不能为空', 'Download directory is required');
  String get settingsTransferDownloadStrategy =>
      _t('默认下载冲突策略', 'Default download conflict strategy');
  String get settingsTransferUploadStrategy =>
      _t('默认上传冲突策略', 'Default upload conflict strategy');
  String get settingsTransferDownloadConcurrency =>
      _t('最大同时下载任务数', 'Max concurrent downloads');
  String get settingsTransferUploadConcurrency =>
      _t('最大同时上传任务数', 'Max concurrent uploads');
  String get settingsTransferConcurrencyHint =>
      _t('请输入大于 0 的整数', 'Enter an integer greater than 0');
  String get settingsTransferDownloadConcurrencyInvalid => _t(
    '最大同时下载任务数必须为大于 0 的整数',
    'Max concurrent downloads must be an integer greater than 0',
  );
  String get settingsTransferUploadConcurrencyInvalid => _t(
    '最大同时上传任务数必须为大于 0 的整数',
    'Max concurrent uploads must be an integer greater than 0',
  );
  String get settingsTransferSavedWithWarning =>
      _t('已保存，但有需要检查的警告', 'Saved with a warning to review');
  String get settingsTransferWarningTitle =>
      _t('下载目录警告', 'Download directory warning');
  String get settingsTransferPathWarningFallback => _t(
    '下载目录未通过 Core 校验，但配置已保存。',
    'Core flagged the download directory, but the configuration was saved.',
  );
  String get settingsTransferWarningDismiss => _t('知道了', 'Dismiss');
  String get settingsTransferDetails => _t('详细信息', 'Details');
  String get settingsTransferPreserveNote => _t(
    '仅更新页面列出的传输参数；代理、通知、界面等其余配置与未知字段保持原样。',
    'Only the transfer parameters shown on this page are updated; proxy, notification, UI and other/unknown config fields are preserved.',
  );
  String get settingsTransferDownloadGroupTitle =>
      _t('下载参数', 'Download settings');
  String get settingsTransferUploadGroupTitle => _t('上传参数', 'Upload settings');
  String get settingsTransferDownloadThreads =>
      _t('最大全局下载线程数', 'Max global download threads');
  String get settingsTransferUploadThreads =>
      _t('最大全局上传线程数', 'Max global upload threads');
  String get settingsTransferDownloadChunkSize =>
      _t('下载分片大小（MB）', 'Download chunk size (MB)');
  String get settingsTransferUploadChunkSize =>
      _t('上传分片大小（MB）', 'Upload chunk size (MB)');
  String get settingsTransferDownloadRetries =>
      _t('下载失败重试次数', 'Download retries');
  String get settingsTransferUploadRetries => _t('上传失败重试次数', 'Upload retries');
  String get settingsTransferRangeThreads => _t('范围 1–64', 'Range 1–64');
  String get settingsTransferRangeDownloadChunk =>
      _t('范围 1–32 MB', 'Range 1–32 MB');
  String get settingsTransferRangeUploadChunk =>
      _t('范围 4–32 MB', 'Range 4–32 MB');
  String get settingsTransferRangeRetries =>
      _t('范围 0–100（0 表示不重试）', 'Range 0–100 (0 = no retries)');
  String get settingsTransferDownloadThreadsInvalid => _t(
    '最大全局下载线程数必须为 1–64 的整数',
    'Max global download threads must be an integer from 1 to 64',
  );
  String get settingsTransferUploadThreadsInvalid => _t(
    '最大全局上传线程数必须为 1–64 的整数',
    'Max global upload threads must be an integer from 1 to 64',
  );
  String get settingsTransferDownloadChunkInvalid => _t(
    '下载分片大小必须为 1–32 的整数（MB）',
    'Download chunk size must be an integer from 1 to 32 MB',
  );
  String get settingsTransferUploadChunkInvalid => _t(
    '上传分片大小必须为 4–32 的整数（MB）',
    'Upload chunk size must be an integer from 4 to 32 MB',
  );
  String get settingsTransferDownloadRetriesInvalid => _t(
    '下载失败重试次数必须为 0–100 的整数',
    'Download retries must be an integer from 0 to 100',
  );
  String get settingsTransferUploadRetriesInvalid => _t(
    '上传失败重试次数必须为 0–100 的整数',
    'Upload retries must be an integer from 0 to 100',
  );
  String get settingsTransferSkipHiddenFiles =>
      _t('跳过隐藏文件', 'Skip hidden files');
  String get settingsTransferSkipHiddenFilesHint => _t(
    '上传文件夹时忽略以 . 开头的文件和文件夹',
    'Ignore files and folders starting with . when uploading folders',
  );
  String get settingsTransferSkipRapidUpload => _t('跳过秒传', 'Skip rapid upload');
  String get settingsTransferSkipRapidUploadHint => _t(
    '不再尝试秒传，直接分片上传；适合确定是全新的文件',
    'Do not try rapid upload; upload in chunks directly. Useful for files known to be new.',
  );
  String get settingsTransferPickDirectory => _t('选择目录…', 'Choose folder…');
  String get settingsTransferPickingDirectory => _t('正在选择…', 'Choosing…');
  String get settingsTransferPickDirFailed => _t(
    '无法打开目录选择器，请检查系统权限或直接输入路径',
    'Couldn’t open the folder picker. Check system permissions or type a path.',
  );
  String get settingsTransferResetRecommended =>
      _t('恢复推荐配置', 'Restore recommended');
  String get settingsTransferResettingRecommended =>
      _t('正在恢复推荐配置…', 'Restoring recommended…');
  String get settingsTransferResetDialogTitle =>
      _t('恢复推荐配置？', 'Restore recommended settings?');
  String get settingsTransferResetDialogBody => _t(
    '将在 Core 中重置为推荐配置并立即应用；未保存的修改会丢失。已保存的自定义设置（包括只读透传项）以 Core 返回的推荐配置为准，可能被重置为推荐值，请确认是否继续。',
    'Core will reset to the recommended configuration and apply it immediately; unsaved changes will be lost. Saved custom settings (including read-only passthrough fields) follow the recommended config returned by Core and may be reset. Continue?',
  );
  String get settingsTransferResetConfirm => _t('恢复并应用', 'Restore & apply');
  String get settingsTransferResetCancel => _t('取消', 'Cancel');
  String get settingsTransferResetSuccess =>
      _t('已恢复推荐配置并立即应用', 'Recommended settings restored and applied');
  String get settingsStrategyOverwrite => _t('覆盖', 'Overwrite');
  String get settingsStrategySkip => _t('跳过', 'Skip');
  String get settingsStrategyAutoRename => _t('自动重命名', 'Auto rename');
  String get settingsStrategySmartDedupe => _t('智能去重', 'Smart dedupe');
  String get settingsTransferCoreUpdating => _t('更新中…', 'Updating…');
  String settingsTransferSavedMessage(String message) => message;

  // ---------------------------------------------------------------------------
  // Upload options, folder scan tracking, cleanup & badges
  // ---------------------------------------------------------------------------
  String get uploadOptionsTitle => _t('上传选项', 'Upload options');
  String get uploadEncryptLabel => _t('加密上传', 'Encrypt upload');
  String get uploadEncryptHint =>
      _t('上传前加密文件内容', 'Encrypt file content before uploading');
  String get uploadConflictLabel => _t('冲突处理', 'Conflict handling');
  String get uploadSkipRapidLabel => _t('秒传', 'Rapid upload');
  String get uploadFollowGlobal => _t('跟随全局', 'Use global default');
  String get uploadConflictSmartDedupe => _t('智能去重', 'Smart dedupe');
  String get uploadConflictAutoRename => _t('自动重命名', 'Auto rename');
  String get uploadConflictOverwrite => _t('覆盖', 'Overwrite');
  String get uploadSkipRapidOn => _t('跳过秒传', 'Skip rapid upload');
  String get uploadSkipRapidOff => _t('允许秒传', 'Allow rapid upload');

  String get uploadScanFailed =>
      _t('扫描失败，未完成全部文件夹任务', 'Scan failed before all folder tasks were created');
  String get uploadScanCancelled =>
      _t('扫描已取消，已创建的任务不受影响', 'Scan cancelled; already created tasks are kept');
  String get uploadScanPollingFailed =>
      _t('无法获取扫描状态', 'Couldn’t load scan status');
  String uploadScanUnknownStatus(String raw) =>
      _t('无法识别扫描状态「$raw」', 'Unrecognized scan status “$raw”');
  String uploadScanProgress(
    int scanned,
    int created,
    int skipped,
    String size,
  ) => _t(
    '正在扫描… 已扫描 $scanned 个文件，已创建 $created 个任务，跳过 $skipped 个重复，累计大小 $size',
    'Scanning… $scanned files scanned, $created tasks created, $skipped duplicates skipped, $size total',
  );
  String uploadScanCompleted(
    int scanned,
    int created,
    int skipped,
    String size,
  ) => _t(
    '扫描完成：共 $scanned 个文件，已创建 $created 个任务，跳过 $skipped 个重复，累计大小 $size',
    'Scan complete: $scanned files, $created tasks created, $skipped duplicates skipped, $size total',
  );
  String uploadScanTarget(String path) => _t('目标：$path', 'Target: $path');
  String get uploadScanCancel => _t('取消扫描', 'Cancel scan');
  String get uploadScanCancelling => _t('正在取消…', 'Cancelling…');
  String get uploadScanCancelledToast => _t('已取消扫描', 'Scan cancelled');
  String get uploadScanRetry => _t('重试', 'Retry');
  String get uploadScanDismiss => _t('关闭', 'Dismiss');

  String get uploadClearCompleted => _t('清理已完成', 'Clear completed');
  String get uploadClearFailed => _t('清理失败', 'Clear failed');
  String get uploadClearCompletedTitle =>
      _t('清理已完成的上传任务？', 'Clear completed uploads?');
  String get uploadClearFailedTitle =>
      _t('清理失败的上传任务？', 'Clear failed uploads?');
  String uploadClearCompletedBody(int count) => _t(
    '将清除上传列表中 $count 个已完成任务记录。此操作只移除任务记录，不会删除本地文件或网盘中的文件。',
    'This removes $count completed upload record(s) from the list. Local files and files already in the cloud are not deleted.',
  );
  String uploadClearFailedBody(int count) => _t(
    '将清除上传列表中 $count 个失败任务记录。此操作只移除任务记录，不会删除本地文件或网盘中的文件。',
    'This removes $count failed upload record(s) from the list. Local files and files already in the cloud are not deleted.',
  );
  String get uploadClearConfirm => _t('清理', 'Clear');
  String get uploadClearDismiss => _t('取消', 'Cancel');
  String get uploadClearing => _t('正在清理…', 'Clearing…');
  String uploadClearCompletedDone(int count) =>
      _t('已清理 $count 个已完成的上传任务记录', 'Cleared $count completed upload record(s)');
  String uploadClearFailedDone(int count) =>
      _t('已清理 $count 个失败的上传任务记录', 'Cleared $count failed upload record(s)');
  String get uploadBatchToggle => _t('选择任务', 'Select tasks');
  String get uploadBatchExit => _t('退出选择', 'Exit selection');
  String get uploadBatchSelectAll => _t('全选', 'Select all');
  String get uploadBatchClearSelection => _t('清空所选', 'Clear selection');
  String uploadBatchSelectedCount(int count) =>
      _t('已选 $count 项', '$count selected');
  String get uploadBatchPause => _t('暂停所选', 'Pause selected');
  String get uploadBatchResume => _t('继续所选', 'Resume selected');
  String get uploadBatchDelete => _t('删除所选', 'Delete selected');
  String get uploadBatchPausing => _t('正在暂停…', 'Pausing…');
  String get uploadBatchResuming => _t('正在继续…', 'Resuming…');
  String get uploadBatchDeleting => _t('正在删除…', 'Deleting…');
  String get uploadBatchPauseHint =>
      _t('仅运行中或排队中的任务可暂停', 'Only running or queued tasks can be paused');
  String get uploadBatchResumeHint =>
      _t('仅已暂停或失败的任务可继续', 'Only paused or failed tasks can be resumed');
  String get uploadBatchDeleteTitle =>
      _t('删除所选上传任务？', 'Delete selected upload tasks?');
  String uploadBatchDeleteBody(int count) => _t(
    '将删除所选的 $count 个上传任务记录；进行中的上传会停止并取消。仅移除任务记录，不会删除本地源文件，也不会删除网盘中已上传的文件或已上传内容。',
    'This removes the $count selected upload task record(s). Active uploads are stopped and cancelled. Only task records are removed; local source files and files or content already uploaded to the cloud are not deleted.',
  );
  String get uploadBatchDeleteConfirm => _t('删除任务', 'Delete tasks');
  String uploadBatchPauseDone(int count) =>
      _t('已暂停 $count 个上传任务', 'Paused $count upload task(s)');
  String uploadBatchResumeDone(int count) =>
      _t('已继续 $count 个上传任务', 'Resumed $count upload task(s)');
  String uploadBatchDeleteDone(int count) =>
      _t('已删除 $count 个上传任务记录', 'Removed $count upload task record(s)');
  String uploadBatchPartialSummary(int success, int failed) =>
      _t('成功 $success 个，失败 $failed 个', '$success succeeded, $failed failed');
  String get uploadBatchFailureTitle => _t('操作失败明细', 'Failure details');
  String get uploadBatchUnknownItemError =>
      _t('未返回失败原因', 'No error details were provided');
  String get uploadBatchFailureClose => _t('知道了', 'Dismiss');

  // Download batch selection (file download tasks only).
  String get downloadBatchToggle => _t('选择任务', 'Select tasks');
  String get downloadBatchExit => _t('退出选择', 'Exit selection');
  String get downloadBatchSelectAll => _t('全选', 'Select all');
  String get downloadBatchClearSelection => _t('清空所选', 'Clear selection');
  String downloadBatchSelectedCount(int count) =>
      _t('已选 $count 项', '$count selected');
  String get downloadBatchPause => _t('暂停所选', 'Pause selected');
  String get downloadBatchResume => _t('继续所选', 'Resume selected');
  String get downloadBatchDelete => _t('删除所选', 'Delete selected');
  String get downloadBatchPausing => _t('正在暂停…', 'Pausing…');
  String get downloadBatchResuming => _t('正在继续…', 'Resuming…');
  String get downloadBatchDeleting => _t('正在删除…', 'Deleting…');
  String get downloadBatchPauseHint => _t(
    '仅运行中或排队中的文件下载任务可暂停（文件夹下载请单独操作）',
    'Only running or queued file downloads can be paused (operate folder downloads separately)',
  );
  String get downloadBatchResumeHint => _t(
    '仅已暂停或失败的文件下载任务可继续（文件夹下载请单独操作）',
    'Only paused or failed file downloads can be resumed (operate folder downloads separately)',
  );
  String get downloadBatchFolderHint => _t(
    '文件夹下载请单独操作，不支持批量选择',
    'Operate folder downloads separately; not batch-selectable',
  );
  String get downloadBatchDeleteTitle =>
      _t('删除所选下载任务？', 'Delete selected downloads?');
  String downloadBatchDeleteBody(int count) => _t(
    '将删除所选的 $count 个下载任务记录。进行中的任务会停止并被取消/移除，等待队列中的任务会移出队列。不会删除网盘中的远端文件。',
    'This removes the $count selected download task record(s). Active downloads are stopped, cancelled and removed, and queued tasks are removed from the queue. Files in your cloud drive are never deleted.',
  );
  String get downloadBatchDeleteFilesLabel =>
      _t('同时删除本地已下载文件', 'Also delete downloaded local files');
  String get downloadBatchDeleteFilesOffHint => _t(
    '默认保留本地已完成下载的最终文件；未完成任务仍会清理其临时文件或本任务拥有的加密中间文件。',
    'By default, completed local files are kept; unfinished downloads still have their temporary files or task-owned encrypted intermediate files cleaned up.',
  );
  String get downloadBatchDeleteFilesOnWarning => _t(
    '不可恢复：勾选后，Core 仅删除任务输出“已完成”（含解密已提交）所对应的本地最终文件；下载中、排队、已暂停或失败的任务不会删除未完成的最终路径文件（临时文件及本任务拥有的加密中间文件仍会清理）。网盘远端文件始终不受影响。',
    'This cannot be undone. Core only deletes the final local file when the task output is Completed (including a committed decrypt); running, queued, paused and failed tasks keep their unfinished final paths (temporary and task-owned encrypted intermediate files are still cleaned up). Cloud drive files are never affected.',
  );
  String get downloadBatchDeleteConfirm => _t('删除任务', 'Delete tasks');
  String downloadBatchPauseDone(int count) =>
      _t('已暂停 $count 个下载任务', 'Paused $count download task(s)');
  String downloadBatchResumeDone(int count) =>
      _t('已继续 $count 个下载任务', 'Resumed $count download task(s)');
  String downloadBatchDeleteDone(int count) =>
      _t('已删除 $count 个下载任务', 'Deleted $count download task(s)');
  String downloadBatchPartialSummary(int success, int failed) =>
      _t('成功 $success 个，失败 $failed 个', '$success succeeded, $failed failed');
  String get downloadBatchFailureTitle =>
      _t('下载操作失败明细', 'Download failure details');
  String get downloadBatchUnknownItemError =>
      _t('未返回失败原因', 'No error details were provided');
  String get downloadBatchFailureClose => _t('知道了', 'Dismiss');
  String get transferRapidBadge => _t('秒传', 'Rapid');
  String get transferEncryptBadge => _t('加密', 'Encrypted');

  // ---------------------------------------------------------------------------
  // Share-link transfer (转存) dialog & jobs tab
  // ---------------------------------------------------------------------------
  String get actionTransfer => _t('转存', 'Save share');
  String get transfersTabTransfer => _t('转存', 'Saves');
  String get transferDialogTitle => _t('转存分享链接', 'Save shared link');
  String get transferDialogSubtitle => _t(
    '粘贴百度网盘分享链接，预览并选择要保存到当前网盘目录的文件。',
    'Paste a Baidu Netdisk share link, preview it and choose what to save into the current netdisk folder.',
  );
  String get transferShareUrlLabel => _t('分享链接', 'Share link');
  String get transferShareUrlHint =>
      _t('https://pan.baidu.com/s/…', 'https://pan.baidu.com/s/…');
  String get transferPasswordLabel => _t('提取码（可选）', 'Passcode (optional)');
  String get transferPasswordHint => _t(
    '4 位提取码，公开分享可留空',
    '4-character passcode; leave empty for public shares',
  );
  String get transferPasswordRequiredHint => _t(
    '该分享需要提取码，请输入提取码',
    'This share needs a passcode. Enter it to continue.',
  );
  String get transferPasteAction => _t('粘贴', 'Paste');
  String get transferClipboardEmpty => _t('剪贴板为空', 'Clipboard is empty');
  String get transferClipboardFailed => _t(
    '无法读取剪贴板，请手动粘贴',
    'Couldn’t read the clipboard. Please paste manually.',
  );
  String get transferPreviewAction => _t('解析预览', 'Preview files');
  String get transferPreviewing => _t('正在解析…', 'Loading preview…');
  String get transferUrlRequired => _t('请输入分享链接', 'Enter a share link');
  String get transferUrlInvalid => _t(
    '请输入有效的百度网盘分享链接（http/https 或 pan.baidu.com）',
    'Enter a valid Baidu Netdisk share link (http/https or pan.baidu.com)',
  );
  String get transferPreviewEmpty =>
      _t('分享中没有可转存的文件', 'This share has no files to save');
  String get transferPreviewStaleHint => _t(
    '分享链接或提取码已更改，请重新解析预览',
    'The link or passcode changed. Preview again before saving.',
  );
  String transferFilesTitle(int count) =>
      _t('选择要转存的文件（$count）', 'Choose files to save ($count)');
  String get transferSelectAll => _t('全选', 'Select all');
  String get transferDeselectAll => _t('取消全选', 'Deselect all');
  String transferSelectedCount(int selected, int total) =>
      _t('已选 $selected/$total 项', '$selected of $total selected');
  String get transferFolderItem => _t('文件夹', 'Folder');
  String get transferSaveToCurrent =>
      _t('保存到当前网盘目录', 'Save to current netdisk folder');
  String transferTargetDirectoryLabel(String path) =>
      _t('目标目录：$path', 'Target folder: $path');
  String get transferTargetHint =>
      _t('创建后将把所选内容保存到该目录', 'Selected items will be saved into this folder.');
  String get transferCreateAction => _t('创建转存', 'Save now');
  String get transferCreating => _t('正在创建…', 'Creating…');
  String get transferCreatedToast => _t('转存任务已创建', 'Transfer job created');
  String transferCreatedToastWithTask(String taskId) =>
      _t('转存任务已创建（$taskId）', 'Transfer job created ($taskId)');
  String get transferNoSelectionError =>
      _t('请至少选择一个要转存的文件', 'Select at least one file to save');
  String get transferDialogCancel => _t('取消', 'Cancel');
  String get transferSaveToSelected =>
      _t('保存到所选网盘目录', 'Save to selected netdisk folder');
  String get transferTargetChange => _t('更改目标…', 'Change target…');
  String get transferTargetPickerTitle =>
      _t('选择网盘目标目录', 'Choose netdisk target folder');
  String transferTargetPickerInitial(String path, int fsId) => _t(
    '当前保存目标：$path（目录标识：$fsId）',
    'Current save target: $path (folder id: $fsId)',
  );
  String transferTargetPickerCurrent(String path) =>
      _t('当前选择：$path', 'Selected folder: $path');
  String transferTargetPickerFsId(int fsId) =>
      _t('目录标识（fs_id）：$fsId', 'Folder id (fs_id): $fsId');
  String get transferTargetPickerFsIdMissing => _t(
    '目录标识（fs_id）不可用，无法选择此目录',
    'This folder has no usable fs_id and cannot be selected',
  );
  String get transferTargetPickerRoot => _t('网盘根目录', 'Netdisk root');
  String get transferTargetPickerLoading => _t('正在加载文件夹…', 'Loading folders…');
  String get transferTargetPickerLoadingMore => _t('正在加载更多…', 'Loading more…');
  String get transferTargetPickerEmpty =>
      _t('此目录下没有子文件夹', 'No subfolders in this folder');
  String get transferTargetPickerLoadMore => _t('加载更多文件夹', 'Load more folders');
  String get transferTargetPickerConfirm => _t('选择此目录', 'Choose folder');
  String get transferDirRootLabel => _t('分享根目录', 'Share root');
  String get transferDirLoading => _t('正在加载文件夹…', 'Loading folder…');
  String get transferDirRefresh => _t('刷新当前目录', 'Refresh folder');
  String get transferDirUp => _t('返回上级', 'Up');
  String get transferDirRootAction => _t('返回根目录', 'Root');
  String get transferDirEmpty => _t('此文件夹为空', 'This folder is empty');
  String get transferDirUnavailable => _t(
    '缺少分享目录信息，无法浏览子目录，请重新解析',
    'Share folder context is unavailable. Preview the link again to browse folders.',
  );
  String get transferIncludedByFolder =>
      _t('已包含在已选文件夹中', 'Included with the selected folder');
  String transferSelectedGlobalCount(int selected) =>
      _t('已选 $selected 项', '$selected selected');
  String get transferAutoDownloadLabel =>
      _t('同时下载到本地', 'Also download locally');
  String get transferAutoDownloadHint => _t(
    '转存完成后自动下载所选内容到本地',
    'Download the selected items locally after saving.',
  );
  String get transferLocalDownloadPathLabel =>
      _t('本地保存目录（可选）', 'Local download folder (optional)');
  String get transferLocalDownloadPathHint => _t(
    '留空由 Core 下载设置决定；填写时须为绝对路径',
    'Leave empty for Core’s download setting; entries must be absolute.',
  );
  String get transferLocalDownloadPathHelper => _t(
    'Core 默认开启「每次询问」：留空会在转存后提示需要选择本地保存位置，需重新创建并填写目录；关闭询问时使用 Core 默认下载目录。',
    'Core asks each time by default: leaving this empty pauses the job and requires creating it again with a local folder; when asking is off, Core uses its default download folder.',
  );
  String get transferLocalPathInvalid => _t(
    '请输入绝对路径，例如 D:\\Downloads、\\\\服务器\\共享 或 /Users/name/Downloads',
    'Enter an absolute path, such as D:\\Downloads, \\\\server\\share or /Users/name/Downloads',
  );

  String get transferJobStatusQueued => _t('排队中', 'Queued');
  String get transferJobStatusChecking => _t('解析分享中', 'Checking share');
  String get transferJobStatusTransferring => _t('转存中', 'Saving');
  String get transferJobStatusTransferFailed => _t('转存失败', 'Save failed');
  String get transferJobStatusTransferred => _t('已转存', 'Saved');
  String get transferJobStatusDownloading => _t('下载中', 'Downloading');
  String get transferJobStatusDownloadFailed => _t('下载失败', 'Download failed');
  String get transferJobStatusCleaning => _t('清理中', 'Cleaning up');
  String get transferJobStatusCompleted => _t('已完成', 'Completed');
  String get transferJobStatusUnknown => _t('未知状态', 'Unknown status');
  String transferJobUnknownStatus(String raw) =>
      _t('未知状态（$raw）', 'Unknown status ($raw)');
  String get transferJobsEmptyTitle => _t('暂无转存任务', 'No transfer jobs yet');
  String get transferJobsEmptyBody => _t(
    '在文件页点击「转存」，粘贴分享链接即可保存到当前网盘目录。',
    'Open Files, choose “Save share”, and paste a share link to save it into your current netdisk folder.',
  );
  String get transferJobsBrowseFiles => _t('去文件页转存', 'Go to Files');
  String get transferJobsErrorTitle =>
      _t('转存任务加载失败', 'Couldn’t load transfer jobs');
  String transferJobsCount(int count) =>
      _t('共 $count 个转存任务', '$count transfer job(s)');
  String get transferJobsRefresh => _t('刷新', 'Refresh');
  String transferJobSavedTo(String path) =>
      _t('保存至 · $path', 'Saved to · $path');
  String get transferJobAutoDownload => _t('自动下载', 'Auto-download');
  String get transferJobAutoDownloadDefault =>
      _t('默认下载目录', 'Default download folder');
  String transferJobProgress(int transferred, int total) =>
      _t('已转存 $transferred/$total 个文件', '$transferred/$total files saved');
  String transferJobFileCount(int count) =>
      _t('共 $count 个文件', '$count file(s)');
  String transferJobDownloadHint(int count) =>
      _t('同时下载 $count 项', 'Downloading $count item(s)');
  String transferJobFailedDownloads(int count) =>
      _t('下载失败 $count 项', '$count download(s) failed');
  String transferJobCreatedAt(String time) => _t('创建于 $time', 'Created $time');
  String get transferJobCancelAction => _t('取消任务', 'Cancel task');
  String get transferJobCancelling => _t('正在取消…', 'Cancelling…');
  String get transferJobDeleteAction => _t('删除记录', 'Delete record');
  String get transferJobDeleting => _t('正在删除…', 'Deleting…');
  String get transferJobCancelTitle => _t('取消转存任务？', 'Cancel transfer job?');
  String transferJobCancelBody(String name) => _t(
    '确定取消转存任务「$name」吗？已转存的内容不会被删除，未完成的部分将停止；取消后任务会标记为失败。',
    'Cancel “$name”? Content already saved is kept; unfinished work stops and the job is marked failed.',
  );
  String get transferJobCancelConfirm => _t('确认取消', 'Cancel task');
  String get transferJobCancelDismiss => _t('保留任务', 'Keep task');
  String get transferJobDeleteTitle => _t('删除转存记录？', 'Delete transfer record?');
  String transferJobDeleteBody(String name) => _t(
    '将删除任务「$name」的转存记录。此操作不会删除已转存到网盘的文件，也不会删除本地已下载的文件。',
    'This removes the record for “$name”. Files already saved to the cloud and any downloaded local files are not deleted.',
  );
  String get transferJobDeleteConfirm => _t('删除记录', 'Delete record');
  String get transferJobDeleteDismiss => _t('保留', 'Keep');
  String get transferJobCancelledToast =>
      _t('已取消转存任务', 'Transfer job cancelled');
  String get transferJobDeletedToast =>
      _t('已删除转存记录', 'Transfer record deleted');

  // ---------------------------------------------------------------------------
  // Auto backup (自动备份) page, configs, tasks & create dialog
  // ---------------------------------------------------------------------------
  String get backupPageSubtitle => _t(
    '管理本地与云端之间的备份配置，查看任务进度并控制运行。',
    'Manage backup configs between local and cloud, follow progress and control runs.',
  );
  String get backupRefreshAction => _t('刷新', 'Refresh');
  String get backupRetryAction => _t('重试', 'Retry');
  String get backupNewAction => _t('新建配置', 'New config');
  String get backupManagerPanelTitle => _t('备份服务状态', 'Backup service status');
  String get backupEncryptionPanelTitle => _t('备份加密', 'Backup encryption');
  String get backupStatusConfigCount => _t('配置数', 'Configs');
  String get backupStatusActiveTasks => _t('活跃任务', 'Active tasks');
  String get backupStatusWatcher => _t('文件监听', 'File watcher');
  String get backupStatusWatcherRunning => _t('运行中', 'Running');
  String get backupStatusWatcherStopped => _t('已停止', 'Stopped');
  String get backupStatusWatchedPaths => _t('监听路径', 'Watched paths');
  String get backupStatusPollSchedules => _t('轮询计划', 'Poll schedules');
  String get backupStatusEncryptionEnabled => _t('加密状态', 'Encryption');
  String get backupStatusEncryptionOn => _t('已启用', 'Enabled');
  String get backupStatusEncryptionOff => _t('未启用', 'Disabled');
  String get backupStatusEncryptionKey => _t('加密密钥', 'Encryption key');
  String get backupStatusKeyPresent => _t('已有密钥', 'Key configured');
  String get backupStatusKeyMissing => _t('无密钥', 'No key');
  String get backupStatusEncryptionAlgorithm => _t('加密算法', 'Algorithm');
  String get backupStatusKeyCreatedAt => _t('密钥创建时间', 'Key created');
  String get backupStatusNotAvailable => '—';
  String get backupManagerLoadErrorTitle =>
      _t('服务状态加载失败', 'Couldn’t load service status');
  String get backupEncryptionLoadErrorTitle =>
      _t('加密状态加载失败', 'Couldn’t load encryption status');
  String get backupEncryptionNoKeyHint => _t(
    '尚未配置备份加密密钥。请点击「管理加密密钥」生成或导入密钥，加密备份前需要有效的当前密钥。',
    'No backup encryption key is configured. Click “Manage encryption keys” to generate or import one; encrypted backups need an active current key.',
  );
  // Backup key management dialog / reveal / confirmations.
  String get backupManageKeysAction => _t('管理加密密钥', 'Manage encryption keys');
  String get backupKeyDialogTitle => _t('管理加密密钥', 'Manage encryption keys');
  String get backupKeyDialogSubtitle => _t(
    '用于自动备份加密。生成的或导出的明文密钥只会在内存中短暂显示，请立即安全保存。',
    'Used for auto-backup encryption. Generated or exported plaintext keys are only shown transiently in memory — save them securely.',
  );
  String get backupKeyCloseAction => _t('关闭', 'Close');
  String get backupKeyStatusSectionTitle =>
      _t('当前加密状态', 'Current encryption status');
  String get backupKeyStatusHasKeyLabel => _t('当前密钥', 'Current key');
  String get backupKeyStatusHasKeyYes => _t('已有当前密钥', 'Current key configured');
  String get backupKeyStatusHasKeyNo => _t('无当前密钥', 'No current key');
  String get backupKeyStatusLoading =>
      _t('正在加载加密状态…', 'Loading encryption status…');
  String get backupKeyNoKeyHint => _t(
    '当前尚未配置加密密钥。请生成新主密钥或导入已有密钥；未配置时无法启用加密备份。',
    'No encryption key is configured. Generate a new master key or import an existing one; encrypted backups cannot be enabled without a key.',
  );
  String get backupKeyAlgorithmSectionTitle => _t('新密钥算法', 'New key algorithm');
  String get backupKeyAlgorithmNote => _t(
    '用于生成与导入：AES-256-GCM（默认）或 ChaCha20-Poly1305。',
    'Applies to generation and import: AES-256-GCM (default) or ChaCha20-Poly1305.',
  );
  String get backupKeyGenerateSectionTitle => _t('生成新密钥', 'Generate a new key');
  String get backupKeyGenerateBody => _t(
    '生成并安装新的当前主加密密钥。若已有当前密钥，旧密钥会转入历史，仅用于解密旧文件。',
    'Generate and install a new current master key. If a current key exists, it moves to history and is only used to decrypt older files.',
  );
  String get backupKeyGenerateAction => _t('生成新密钥', 'Generate new key');
  String get backupKeyGenerating => _t('正在生成…', 'Generating…');
  String get backupKeyGenerateConfirmTitle =>
      _t('生成新的加密主密钥？', 'Generate a new encryption master key?');
  String get backupKeyGenerateConfirmExistingBody => _t(
    '将生成新的当前主密钥；旧当前密钥会转入历史仅用于解密旧文件；新密钥关闭后只能再次导出查看，请立即安全备份。',
    'A new current master key will be generated. The old current key moves to history for decrypting older files only. After closing, the new key can only be viewed again via export — back it up safely right away.',
  );
  String get backupKeyGenerateConfirmNewBody => _t(
    '将生成新的当前主密钥；生成后仅在结果中显示，关闭后只能再次导出查看，请立即安全备份。',
    'A new current master key will be generated. It is shown only in the result — after closing, it can only be viewed again via export. Back it up safely right away.',
  );
  String get backupKeyGenerateConfirm => _t('生成密钥', 'Generate key');
  String get backupKeyImportSectionTitle =>
      _t('导入已有密钥', 'Import an existing key');
  String get backupKeyImportBody => _t(
    '粘贴 Base64 主密钥并设为当前。若已有当前密钥，旧当前密钥会转入历史，仅用于解密旧文件。',
    'Paste a Base64 master key to make it current. If a current key exists, it moves to history and is only used to decrypt older files.',
  );
  String get backupKeyImportLabel =>
      _t('加密密钥（Base64）', 'Encryption key (Base64)');
  String get backupKeyImportHint => _t(
    '粘贴已安全保存的主密钥；首尾空白会被去除，输入内容不会写入日志。',
    'Paste a master key you saved safely; surrounding whitespace is trimmed and the input is not logged.',
  );
  String get backupKeyImportAction => _t('导入密钥', 'Import key');
  String get backupKeyImporting => _t('正在导入…', 'Importing…');
  String get backupKeyImportEmptyError =>
      _t('请输入要导入的加密密钥', 'Enter the encryption key to import');
  String get backupKeyImportConfirmTitle =>
      _t('导入新密钥并替换当前密钥？', 'Import a new key and replace the current key?');
  String get backupKeyImportConfirmBody => _t(
    '将把导入的密钥设为当前主密钥；旧当前密钥会转入历史仅用于解密旧文件。请确认你已安全保存该密钥。',
    'The imported key becomes the current master key. The old current key moves to history for decrypting older files only. Make sure you have backed up this key safely.',
  );
  String get backupKeyImportConfirm => _t('导入并替换', 'Import and replace');
  String get backupKeyImportSuccessToast =>
      _t('加密密钥已导入并设为当前密钥', 'Encryption key imported as the current key');
  String get backupKeyCurrentActionsTitle =>
      _t('当前密钥操作', 'Current key actions');
  String get backupKeyExportBody => _t(
    '导出当前主密钥的明文（Base64）。导出前会再次确认；请确保周围无人窥屏。',
    'Export the current master key plaintext (Base64). We ask for confirmation first; make sure nobody can see your screen.',
  );
  String get backupKeyExportAction => _t('导出当前密钥', 'Export current key');
  String get backupKeyExporting => _t('正在导出…', 'Exporting…');
  String get backupKeyExportDisabledHint => _t(
    '尚未配置当前加密密钥，无法导出。',
    'No current encryption key is configured, so there is nothing to export.',
  );
  String get backupKeyExportConfirmTitle =>
      _t('显示明文主密钥？', 'Show the plaintext master key?');
  String get backupKeyExportConfirmBody => _t(
    '接下来将显示当前主密钥的明文。请确认周围无人窥屏；明文只在内存中短暂显示，不会写入磁盘，关闭窗口后不再显示。',
    'The current master key plaintext will be shown next. Make sure nobody is looking at your screen; it is only shown transiently in memory, is never written to disk, and is cleared when the window closes.',
  );
  String get backupKeyExportConfirm => _t('显示明文密钥', 'Show plaintext key');
  String get backupKeyDeprecateAction => _t('废弃当前密钥', 'Deprecate current key');
  String get backupKeyDeprecating => _t('正在废弃…', 'Deprecating…');
  String get backupKeyDeprecateTitle =>
      _t('废弃当前加密密钥？', 'Deprecate the current encryption key?');
  String get backupKeyDeprecateBody => _t(
    '将停用自动备份加密并把当前密钥移入历史；历史密钥保留用于解密旧加密文件；之后加密备份需重新生成或导入密钥。',
    'Encryption for auto-backup will be disabled and the current key moved to history. History keys remain for decrypting older encrypted files. Encrypted backups will need a newly generated or imported key.',
  );
  String get backupKeyDeprecateConfirm => _t('废弃当前密钥', 'Deprecate key');
  String get backupKeyDeprecatedToast => _t(
    '已废弃当前加密密钥，历史密钥已保留用于解密旧文件',
    'Current encryption key deprecated; history keys remain for decrypting older files',
  );
  String get backupKeyDeprecateDisabledHint =>
      _t('尚未配置当前加密密钥，无需废弃。', 'No current encryption key is configured.');
  String get backupKeyDangerSectionTitle => _t('危险操作', 'Danger zone');
  String get backupKeyForceDeleteBody => _t(
    '永久删除当前密钥及所有历史密钥。此操作不可恢复；所有已加密备份文件将永远无法解密。',
    'Permanently deletes the current key and every history key. This cannot be undone; all encrypted backup files would become permanently undecryptable.',
  );
  String get backupKeyForceDeleteAction =>
      _t('强制清除全部密钥', 'Force-delete all keys');
  String get backupKeyForceDeleteTitle =>
      _t('永久清除全部加密密钥？', 'Permanently delete all encryption keys?');
  String get backupKeyForceDeleteWarning => _t(
    '将永久删除当前及所有历史加密密钥；所有已加密备份文件将永远无法解密；此操作不可恢复。',
    'This permanently deletes the current key and all history keys. Every encrypted backup file would become permanently undecryptable. This cannot be undone.',
  );
  String get backupKeyForceDeleteAckLabel => _t(
    '我已知晓：所有已加密备份文件将永远无法解密，且此操作不可恢复',
    'I understand: all encrypted backup files will become permanently undecryptable, and this cannot be undone',
  );
  String get backupKeyForceDeleteConfirm => _t('永久清除', 'Permanently delete');
  String get backupKeyForceDeleting => _t('正在永久清除…', 'Permanently deleting…');
  String get backupKeyForceDeletedToast =>
      _t('已永久清除全部加密密钥', 'All encryption keys permanently deleted');
  String get backupKeyRevealGeneratedTitle =>
      _t('请立即保存新的加密主密钥', 'Save your new encryption master key now');
  String get backupKeyRevealExportTitle =>
      _t('当前加密主密钥', 'Current encryption master key');
  String get backupKeyRevealWarning => _t(
    '请立即复制并妥善保存主密钥；任何人获得该密钥都能解密你的加密备份；此密钥不会再次自动显示。',
    'Copy and safely store this master key right away. Anyone who obtains it can decrypt your encrypted backups. It will not be shown automatically again.',
  );
  String get backupKeyRevealMemoryNote => _t(
    '密钥仅在当前对话框内存中显示，关闭后即清除引用；不会写入日志或磁盘。',
    'The key exists only in this dialog’s memory, is cleared on close, and is never written to logs or disk.',
  );
  String get backupKeyCopyAction => _t('复制密钥', 'Copy key');
  String get backupKeyCopying => _t('正在复制…', 'Copying…');
  String get backupKeyCopiedToast => _t('密钥已复制到剪贴板', 'Key copied to clipboard');
  String get backupKeyCopyFailedToast => _t(
    '复制失败，请手动选择密钥文本复制',
    'Copy failed — select the key text and copy it manually',
  );
  String get backupKeyRevealClose => _t('我已保存，关闭', 'I saved it — close');
  String backupConfigsSectionTitle(int count) =>
      _t('备份配置（$count）', 'Backup configs ($count)');
  String get backupConfigsSectionSubtitle => _t(
    '展开配置可查看任务记录；启停、触发与删除会直接作用于 Core。',
    'Expand a config to see task history; toggle, trigger and delete act directly on Core.',
  );
  String get backupConfigsLoadErrorTitle =>
      _t('备份配置加载失败', 'Couldn’t load backup configs');
  String get backupConfigsEmptyTitle => _t('还没有备份配置', 'No backup configs yet');
  String get backupConfigsEmptyBody => _t(
    '新建一个配置，把本地文件夹自动备份到网盘，或从云端同步到本地。',
    'Create a config to back up local folders to the cloud or sync cloud content to local.',
  );
  String get backupConfigsEmptyCta => _t('新建备份配置', 'Create backup config');
  String get backupDirUpload => _t('上传备份', 'Upload backup');
  String get backupDirDownload => _t('下载备份', 'Download backup');
  String get backupDirSync => _t('双向同步', 'Two-way sync');
  String backupDirUnknown(String raw) => _t(
    '未知方向（${raw.trim().isEmpty ? 'unknown' : raw.trim()}）',
    'Unknown direction (${raw.trim().isEmpty ? 'unknown' : raw.trim()})',
  );
  String get backupConfigEncryptBadge => _t('加密', 'Encrypted');
  String get backupConfigDisabledBadge => _t('已停用', 'Disabled');
  String get backupConfigEnabledLabel => _t('已启用', 'Enabled');
  String get backupConfigDisabledLabel => _t('已停用', 'Disabled');
  String get backupConfigLocalPathLabel => _t('本地路径', 'Local path');
  String get backupConfigRemotePathLabel => _t('云端路径', 'Cloud path');
  String backupConfigUpdatedAt(String time) => _t('更新于 $time', 'Updated $time');
  String get backupConfigTriggerAction => _t('立即备份', 'Back up now');
  String get backupConfigTriggering => _t('正在触发…', 'Starting…');
  String get backupConfigDeleteAction => _t('删除配置', 'Delete config');
  String get backupConfigDeleting => _t('正在删除…', 'Deleting…');
  String get backupConfigDeleteTitle => _t('删除备份配置？', 'Delete backup config?');
  String backupConfigDeleteBody(String name) => _t(
    '将删除配置「$name」及其全部任务记录，正在运行的备份会停止。已备份到网盘的文件和本地文件不会被删除。',
    'This deletes “$name” and its task records and stops running backups. Files already saved in the cloud or locally are not deleted.',
  );
  String get backupConfigDeleteConfirm => _t('删除配置', 'Delete config');
  String get backupConfigDeleteDismiss => _t('保留', 'Keep');
  String get backupConfigDeletedToast => _t('已删除备份配置', 'Backup config deleted');
  String get backupConfigEnabledToast => _t('已启用备份配置', 'Backup config enabled');
  String get backupConfigDisabledToast =>
      _t('已停用备份配置', 'Backup config disabled');
  String backupTriggeredToast(String taskId) =>
      _t('已创建备份任务（$taskId）', 'Backup task created ($taskId)');
  String get backupConfigShowTasks => _t('查看任务', 'View tasks');
  String get backupConfigHideTasks => _t('收起任务', 'Hide tasks');
  String get backupTasksLoadErrorTitle =>
      _t('任务记录加载失败', 'Couldn’t load task history');
  String get backupTasksEmptyTitle => _t('暂无备份任务', 'No backup tasks yet');
  String get backupTasksEmptyBody => _t(
    '点击「立即备份」创建首个任务，或下拉刷新页面。',
    'Choose “Back up now” to create the first task, or pull down to refresh.',
  );
  String backupTasksCount(int total) =>
      _t('任务记录（共 $total 条）', 'Task history ($total total)');
  String get backupTasksLoadMore => _t('加载更多', 'Load more');
  String get backupTasksLoadingMore => _t('正在加载更多…', 'Loading more…');
  String get backupTasksRetryLoadMore => _t('重试加载更多', 'Retry load more');
  String backupTasksLoadMoreError(String message) =>
      _t('加载更多任务失败：$message', 'Couldn’t load more tasks: $message');
  String get backupTaskStatusQueued => _t('排队中', 'Queued');
  String get backupTaskStatusPreparing => _t('准备中', 'Preparing');
  String get backupTaskStatusTransferring => _t('传输中', 'Transferring');
  String get backupTaskStatusCompleted => _t('已完成', 'Completed');
  String get backupTaskStatusPartiallyCompleted =>
      _t('部分完成', 'Partially completed');
  String get backupTaskStatusCancelled => _t('已取消', 'Cancelled');
  String get backupTaskStatusFailed => _t('失败', 'Failed');
  String get backupTaskStatusPaused => _t('已暂停', 'Paused');
  String get backupTaskStatusUnknown => _t('未知状态', 'Unknown status');
  String backupTaskStatusUnknownRaw(String raw) => _t(
    '未知状态（${raw.trim().isEmpty ? 'unknown' : raw.trim()}）',
    'Unknown status (${raw.trim().isEmpty ? 'unknown' : raw.trim()})',
  );
  String get backupTriggerWatch => _t('监听触发', 'Watcher');
  String get backupTriggerPoll => _t('轮询触发', 'Scheduled poll');
  String get backupTriggerManual => _t('手动触发', 'Manual');
  String backupTriggerUnknown(String raw) => _t(
    '未知触发（${raw.trim().isEmpty ? 'unknown' : raw.trim()}）',
    'Unknown trigger (${raw.trim().isEmpty ? 'unknown' : raw.trim()})',
  );
  String backupTaskCreatedAt(String time) => _t('创建于 $time', 'Created $time');
  String backupTaskCompletedAt(String time) =>
      _t('完成于 $time', 'Completed $time');
  String backupTaskCompletedFiles(int completed, int total) =>
      _t('已完成 $completed/$total 个文件', '$completed/$total files completed');
  String backupTaskFailedCount(int count) => _t('失败 $count', 'Failed $count');
  String backupTaskSkippedCount(int count) => _t('跳过 $count', 'Skipped $count');
  String backupTaskBytes(String done, String total) =>
      _t('已传输 $done / $total', 'Transferred $done / $total');
  String backupTaskScanProgress(int dirs, int files) =>
      _t('已扫描 $dirs 个目录、$files 个文件', '$dirs folders, $files files scanned');
  String backupTaskScanCurrentDir(String dir) =>
      _t('当前目录：$dir', 'Current folder: $dir');
  String backupTaskScanLastAt(String time) =>
      _t('最近扫描：$time', 'Last scan: $time');
  String backupTaskSubPhase(String label) => _t('阶段：$label', 'Phase: $label');
  String get backupSubPhaseDedupChecking => _t('去重检查中', 'Checking duplicates');
  String get backupSubPhaseWaitingSlot => _t('等待槽位', 'Waiting for a slot');
  String get backupSubPhaseEncrypting => _t('加密中', 'Encrypting');
  String get backupSubPhaseUploading => _t('上传中', 'Uploading');
  String get backupSubPhaseDownloading => _t('下载中', 'Downloading');
  String get backupSubPhaseDecrypting => _t('解密中', 'Decrypting');
  String get backupSubPhasePreempted => _t('已挂起（等待恢复）', 'Preempted');
  String get backupSubPhaseSyncScanning => _t('同步扫描中', 'Scanning for sync');
  String get backupSubPhaseSyncPlanning => _t('同步规划中', 'Planning sync');
  String get backupSubPhaseSyncUploading =>
      _t('同步上传中', 'Uploading sync changes');
  String get backupSubPhaseSyncDownloading =>
      _t('同步下载中', 'Downloading sync changes');
  String get backupTaskPauseAction => _t('暂停', 'Pause');
  String get backupTaskPausing => _t('正在暂停…', 'Pausing…');
  String get backupTaskResumeAction => _t('恢复', 'Resume');
  String get backupTaskResuming => _t('正在恢复…', 'Resuming…');
  String get backupTaskCancelAction => _t('取消任务', 'Cancel task');
  String get backupTaskCancelling => _t('正在取消…', 'Cancelling…');
  String get backupTaskDeleteAction => _t('删除记录', 'Delete record');
  String get backupTaskDeleting => _t('正在删除…', 'Deleting…');
  String get backupTaskUnsupportedHint =>
      _t('当前状态暂不支持操作', 'No actions available for this status');
  String get backupTaskPausedToast => _t('已暂停备份任务', 'Backup task paused');
  String get backupTaskResumedToast => _t('已恢复备份任务', 'Backup task resumed');
  String get backupTaskCancelledToast => _t('已取消备份任务', 'Backup task cancelled');
  String get backupTaskDeletedToast => _t('已删除任务记录', 'Task record deleted');
  String get backupTaskDeleteTitle => _t('删除任务记录？', 'Delete task record?');
  String get backupTaskDeleteBody => _t(
    '将删除该任务的记录，不会删除已备份到网盘或本地的文件。',
    'This removes the task record only. Files already backed up in the cloud or locally are not deleted.',
  );
  String get backupTaskDeleteConfirm => _t('删除记录', 'Delete record');
  String get backupTaskDeleteDismiss => _t('保留', 'Keep');
  String get backupCreateTitle => _t('新建备份配置', 'New backup config');
  String get backupCreateSubtitle => _t(
    '填写基础信息并按需展开高级选项；默认值与 Core 对齐。',
    'Fill in the basics and expand advanced options as needed; defaults match Core.',
  );
  String get backupCreateNameLabel => _t('配置名称', 'Config name');
  String get backupCreateNameHint =>
      _t('例如：工作文档自动备份', 'e.g. Work documents backup');
  String get backupCreateNameRequired => _t('请输入配置名称', 'Enter a config name');
  String get backupCreateLocalLabel => _t('本地路径', 'Local path');
  String get backupCreateLocalHint => _t(
    r'绝对路径，例如 D:\WorkDocs 或 /home/user/docs',
    r'Absolute path, e.g. D:\WorkDocs or /home/user/docs',
  );
  String get backupCreateLocalRequired => _t('请输入本地路径', 'Enter a local path');
  String get backupCreateLocalInvalid => _t(
    '请输入绝对路径（以 / 或盘符开头）',
    'Enter an absolute path (starting with / or a drive letter)',
  );
  String get backupCreateRemoteLabel => _t('云端路径', 'Cloud path');
  String get backupCreateRemoteHint =>
      _t('以 / 开头，例如 /工作文档/自动备份', 'Starts with /, e.g. /WorkDocs/Backup');
  String get backupCreateRemoteRequired => _t('请输入云端路径', 'Enter a cloud path');
  String get backupCreateRemoteInvalid =>
      _t('云端路径必须以 / 开头', 'Cloud path must start with /');
  String get backupCreateDirectionLabel => _t('备份方向', 'Backup direction');
  String get backupCreateDirectionUploadDesc => _t('本地 → 云端', 'Local → cloud');
  String get backupCreateDirectionDownloadDesc =>
      _t('云端 → 本地', 'Cloud → local');
  String get backupCreateDirectionSyncDesc => _t('本地 ↔ 云端', 'Local ↔ cloud');
  String get backupCreateSyncNote => _t(
    '双向同步为高级特性：首次运行可能需要完整比对，可在高级选项中调整同步冲突策略与初始化模式；同步模式暂不支持加密。',
    'Two-way sync is an advanced feature: the first run may do a full comparison; adjust sync conflict strategy and init mode under advanced options; encryption is not supported for sync.',
  );
  String get backupCreateEncryptLabel => _t('加密上传', 'Encrypt uploads');
  String get backupCreateEncryptDesc => _t(
    '开启后，此配置的备份内容会按 Core 的加密策略处理。',
    'When on, this config’s backup content is processed using Core’s encryption policy.',
  );
  String get backupCreateNoKeyHint => _t(
    '当前尚无备份加密密钥。可先创建配置，但在生成或导入密钥前无法完成加密备份；请关闭对话框后点击「管理加密密钥」生成或导入。',
    'No backup encryption key is configured yet. You can still create the config, but encrypted backups cannot complete until a key is generated or imported; close this dialog and click “Manage encryption keys”.',
  );
  String get backupCreateDefaultsNote => _t(
    '高级选项默认使用 Core 默认值；展开后可调整监听、轮询、过滤与冲突策略。',
    'Advanced options default to Core values; expand to adjust watch, poll, filters and conflict policies.',
  );
  String get backupCreateCancel => _t('取消', 'Cancel');
  String get backupCreateSubmit => _t('创建配置', 'Create config');
  String get backupCreateSubmitting => _t('正在创建…', 'Creating…');
  String get backupCreateSuccessToast => _t('备份配置已创建', 'Backup config created');
  String get backupCreateWarningsTitle =>
      _t('配置已创建，请留意以下提示', 'Config created — please note');
  String get backupCreateWarningsClose => _t('知道了', 'Got it');
  String get backupConfigEditAction => _t('编辑配置', 'Edit config');
  String get backupConfigEditing => _t('编辑中…', 'Editing…');
  String get backupConfigUpdatedToast => _t('备份配置已更新', 'Backup config updated');
  String get backupEditTitle => _t('编辑备份配置', 'Edit backup config');
  String get backupEditSubtitle => _t(
    '仅提交实际改动的字段或高级分组；备份方向与加密状态在创建后不可更改。',
    'Only changed fields or advanced groups are submitted; direction and encryption are fixed after creation.',
  );
  String get backupEditPathsNote => _t(
    '名称可随时修改。Core 创建后通常不允许更换本地或云端目录（仅同一路径的等价写法除外），如需更换目录请新建配置。',
    'The name can always be changed. Core normally rejects changing local or cloud folders after creation (except equivalent spelling); create a new config to use a different folder.',
  );
  String get backupEditDirectionLockedHint =>
      _t('备份方向创建后不可修改', 'Backup direction cannot be changed after creation');
  String get backupEditEncryptOn => _t('已开启加密', 'Encryption on');
  String get backupEditEncryptOff => _t('未开启加密', 'Encryption off');
  String get backupEditEncryptLockedHint =>
      _t('加密状态创建后不可修改', 'Encryption cannot be changed after creation');
  String get backupEditNoKeyHint => _t(
    '此配置已开启加密，但当前尚未配置备份加密密钥，生成或导入密钥前无法完成加密备份；请关闭对话框后点击「管理加密密钥」生成或导入。',
    'This config enables encryption but no backup encryption key is configured; encrypted backups cannot complete until a key is generated or imported. Close this dialog and click “Manage encryption keys”.',
  );
  String get backupEditCancel => _t('取消', 'Cancel');
  String get backupEditSubmit => _t('保存修改', 'Save changes');
  String get backupEditSubmitting => _t('正在保存…', 'Saving…');

  // Auto backup advanced create/edit options (watch, poll, filter, strategies).
  String get backupAdvancedOptionsTitle => _t('高级选项', 'Advanced options');
  String backupAdvancedSummary(int count) =>
      _t('已自定义 $count 项', '$count customized item(s)');
  String get backupAdvancedExpand => _t('展开', 'Expand');
  String get backupAdvancedCollapse => _t('收起', 'Collapse');
  String get backupAdvancedIntro => _t(
    '监听、轮询、过滤与冲突策略可在下方调整；提交前会校验数值范围。编辑时仅发送实际改动的分组或策略字段。',
    'Adjust watch, poll, filters and conflict policies below; values are validated before submit. Edits send only changed groups or strategy fields.',
  );
  String get backupWatchSectionTitle => _t('监听（Watch）', 'File watch');
  String get backupWatchEnabledLabel => _t('启用文件监听', 'Enable file watching');
  String get backupWatchDebounceLabel => _t('防抖（毫秒）', 'Debounce (ms)');
  String get backupWatchDebounceHelper => _t(
    '100–60000 毫秒，默认 3000。客户端建议范围；Core 字段为 u64，当前未额外校验范围。',
    '100–60000 ms, default 3000. Client-side recommended range; Core stores a u64 and currently imposes no extra range check.',
  );
  String get backupWatchDebounceInvalid => _t(
    '防抖时间必须是 100–60000 之间的整数（毫秒）',
    'Debounce must be a whole number between 100 and 60000 ms',
  );
  String get backupWatchDownloadDisabledNote => _t(
    '下载备份不支持文件监听：此处已强制关闭，提交时 watch_config.enabled=false。',
    'Download backups do not support file watching: forced off here and sent as watch_config.enabled=false.',
  );
  String get backupWatchDisabledNote => _t(
    '监听已关闭：提交 enabled=false，防抖数值仍会保留。',
    'Watching is off: enabled=false is sent; the debounce value is still preserved.',
  );
  String get backupPollSectionTitle => _t('轮询（Poll）', 'Polling');
  String get backupPollEnabledLabel => _t('启用轮询', 'Enable polling');
  String get backupPollModeLabel => _t('轮询模式', 'Polling mode');
  String get backupPollModeInterval => _t('固定间隔', 'Fixed interval');
  String get backupPollModeScheduled => _t('每天定时', 'Daily schedule');
  String get backupPollModeDisabled => _t('禁用轮询', 'Disabled');
  String get backupPollIntervalLabel => _t('间隔（分钟）', 'Interval (minutes)');
  String get backupPollIntervalHelper => _t(
    '1–4294967295 的整数，默认 30 分钟；本地拦截 0、负数、非整数与溢出（Core 字段为 u32）。',
    'Whole number 1–4294967295, default 30 minutes; zero, negatives, non-integers and overflow are rejected locally (Core type u32).',
  );
  String get backupPollIntervalInvalid => _t(
    '轮询间隔必须为 1 及以上的整数（分钟）',
    'Poll interval must be a whole number of at least 1 minute',
  );
  String get backupPollIntervalTooLarge => _t(
    '轮询间隔过大（最大 4294967295 分钟）',
    'Poll interval is too large (maximum 4294967295 minutes)',
  );
  String get backupPollScheduledHelper => _t(
    '每天在指定时刻轮询（24 小时制）；缺少定时字段时按默认 03:30 显示并提示。',
    'Polls daily at the chosen time (24-hour clock); missing schedule fields display a safe 03:30 default with a note.',
  );
  String get backupPollScheduledHourLabel => _t('小时（0–23）', 'Hour (0–23)');
  String get backupPollScheduledMinuteLabel => _t('分钟（0–59）', 'Minute (0–59)');
  String get backupPollScheduledHourInvalid => _t(
    '小时必须为 0–23 的整数',
    'Hour must be a whole number between 0 and 23',
  );
  String get backupPollScheduledMinuteInvalid => _t(
    '分钟必须为 0–59 的整数',
    'Minute must be a whole number between 0 and 59',
  );
  String get backupPollDisabledNote => _t(
    '轮询已禁用：提交 enabled=false、mode=disabled，不按轮询自动触发；仍可手动触发备份。',
    'Polling disabled: sends enabled=false, mode=disabled and no automatic poll trigger; manual backup remains available.',
  );
  String get backupPollEnabledOffNote => _t(
    '轮询已关闭：保留当前模式与参数并提交 enabled=false。',
    'Polling is off: the current mode/parameters are kept and enabled=false is sent.',
  );
  String get backupPollAbnormalNote => _t(
    '原轮询配置存在未知模式或异常参数，已按安全默认值显示；未修改轮询不会发送 poll_config，改动后以完整有效配置替换。',
    'The existing poll config has an unknown mode or malformed values and is shown with safe defaults; untouched polling sends no poll_config, editing replaces it with a complete valid config.',
  );
  String get backupFilterSectionTitle => _t('过滤规则（Filter）', 'Filters');
  String get backupFilterIntro => _t(
    '规则在扫描时应用：扩展名不含前导点并按小写比较（如 jpg），排除目录按相对路径子串区分大小写匹配。输入按换行或逗号分隔，逐项去空白、忽略空项、去重保序；不改变其余拼写。',
    'Rules apply while scanning: extensions have no leading dot and compare case-insensitively (e.g. jpg); excluded directories are case-sensitive relative-path substrings. Inputs split on newline/comma, trim items, drop blanks and dedupe in order without otherwise rewriting them.',
  );
  String get backupFilterIncludeExtensionsLabel =>
      _t('包含扩展名', 'Include extensions');
  String get backupFilterIncludeExtensionsHint =>
      _t('例如：jpg, png（留空=全部）', 'e.g. jpg, png (empty = all)');
  String get backupFilterExcludeExtensionsLabel =>
      _t('排除扩展名', 'Exclude extensions');
  String get backupFilterExcludeExtensionsHint =>
      _t('例如：tmp, bak（留空=不排除）', 'e.g. tmp, bak (empty = none)');
  String get backupFilterExcludeDirectoriesLabel =>
      _t('排除目录（相对路径子串）', 'Exclude directories (relative substring)');
  String get backupFilterExcludeDirectoriesHint =>
      _t('例如：缓存, /临时, node_modules', 'e.g. cache, /tmp, node_modules');
  String get backupFilterMaxSizeLabel =>
      _t('最大文件大小（字节）', 'Max file size (bytes)');
  String get backupFilterMinSizeLabel =>
      _t('最小文件大小（字节）', 'Min file size (bytes)');
  String get backupFilterSizeHint => _t('0 = 不限', '0 = unlimited');
  String get backupFilterSizeHelper => _t(
    '单位：字节；0 表示不限。客户端校验非负 64 位整数（Core 字段为 u64）。',
    'Unit: bytes; 0 means unlimited. Client validates a non-negative signed-64-bit integer (Core type u64).',
  );
  String get backupFilterSizeInvalid => _t(
    '文件大小必须为非负整数（字节，0 表示不限）',
    'File size must be a non-negative whole number of bytes (0 = unlimited)',
  );
  String get backupFilterSizeTooLarge => _t(
    '文件大小超过可表示上限（最大 9223372036854775807 字节）',
    'File size exceeds the supported limit (maximum 9223372036854775807 bytes)',
  );
  String get backupFilterSizeConflictWarning => _t(
    '最大大小小于最小大小（且最大值非 0）：没有任何文件能通过过滤；Core 不会拒绝此配置，仍可保存。',
    'Max is smaller than min (and max is nonzero): no file can pass this filter; Core accepts it and saving remains allowed.',
  );
  String get backupStrategySectionTitle => _t('冲突与同步策略', 'Conflict & sync policies');
  String get backupStrategyIntro => _t(
    '仅提交当前备份方向相关的策略字段；其它方向字段不发送。',
    'Only strategy fields for the current backup direction are sent; unrelated direction fields are omitted.',
  );
  String get backupStrategyUploadLabel => _t('上传冲突策略', 'Upload conflict strategy');
  String get backupStrategyDownloadLabel => _t('下载冲突策略', 'Download conflict strategy');
  String get backupStrategySyncLabel => _t('同步冲突策略', 'Sync conflict strategy');
  String get backupStrategySyncInitLabel => _t('同步初始化模式', 'Sync initialization mode');
  String get backupUploadStrategySmartDedupe => _t('智能去重（推荐）', 'Smart dedupe (recommended)');
  String get backupUploadStrategyAutoRename => _t('自动重命名', 'Auto rename');
  String get backupUploadStrategyOverwrite => _t('覆盖远端', 'Overwrite remote');
  String get backupDownloadStrategyOverwrite => _t('覆盖本地', 'Overwrite local');
  String get backupDownloadStrategySkip => _t('跳过', 'Skip');
  String get backupDownloadStrategyAutoRename => _t('自动重命名', 'Auto rename');
  String get backupSyncStrategyLocalWins => _t('本地优先', 'Local wins');
  String get backupSyncStrategyRemoteWins => _t('远端优先', 'Remote wins');
  String get backupSyncStrategyNewerWins => _t('较新优先（默认）', 'Newer wins (default)');
  String get backupSyncStrategySkip => _t('跳过冲突', 'Skip conflicts');
  String get backupSyncInitAutoDetect => _t('自动检测', 'Auto detect');
  String get backupSyncInitAdoptBothSides => _t('采纳两端现状', 'Adopt both sides');
  String get backupStrategyUnknownLabelFallback => _t('未知策略', 'Unknown strategy');
  String backupStrategyUnknownLabel(String raw) {
    final String value = raw.trim();
    return value.isEmpty
        ? backupStrategyUnknownLabelFallback
        : _t('未知策略（$value）', 'Unknown strategy ($value)');
  }
  String get backupStrategyRiskUploadOverwrite => _t(
    '覆盖远端：目标已存在时会直接覆盖云端同名文件，可能导致数据丢失。',
    'Overwrite remote: existing cloud files are overwritten and data may be lost.',
  );
  String get backupStrategyRiskDownloadOverwrite => _t(
    '覆盖本地：目标已存在时会直接覆盖本地同名文件，可能导致数据丢失。',
    'Overwrite local: existing local files are overwritten and data may be lost.',
  );
  String get backupStrategyRiskSyncLocalWins => _t(
    '本地优先：冲突时以本地版本为准，可能覆盖远端修改。',
    'Local wins: local versions overwrite remote changes on conflicts.',
  );
  String get backupStrategyRiskSyncRemoteWins => _t(
    '远端优先：冲突时以云端版本为准，可能覆盖本地修改。',
    'Remote wins: cloud versions overwrite local changes on conflicts.',
  );
  String get backupStrategyRiskSyncAdoptBothSides => _t(
    '采纳两端现状：首次同步保留两侧已有文件并记为已同步，不合并内容；请确认两端内容都需保留。',
    'Adopt both sides: existing files on both sides are kept and marked synced on first run without merging; confirm both sides should be kept.',
  );
  String get backupStrategySafeNote => _t(
    '智能去重仅在内容相同时秒传、不同时重命名；较新优先按修改时间选择；跳过冲突不覆盖任意一侧。',
    'Smart dedupe reuses identical content and renames differing files; newer-wins compares modification times; skip conflicts overwrites neither side.',
  );
  String get backupStrategyUnknownOriginalNote => _t(
    '原策略值无法识别：未修改时不会发送该字段并保留 Core 原值；选择新选项后才会替换。',
    'The existing strategy value is unrecognized: unless changed it is not sent and the original Core value is preserved; choosing an option replaces it.',
  );
  String get backupStrategyMissingOriginalNote => _t(
    '原配置未显式设置策略，按 Core 默认值显示；未改动不会发送该字段。',
    'No strategy was explicitly set; the Core default is shown. Leaving it untouched sends no field.',
  );
  String get backupStrategyUnknownDirectionNote => _t(
    '备份方向未知：不显示也不提交冲突/初始化策略。',
    'Unknown backup direction: conflict/init policies are neither shown nor sent.',
  );
  String get backupSummaryWatchOn => _t('监听：开', 'Watch: on');
  String get backupSummaryWatchOff => _t('监听：关', 'Watch: off');
  String get backupSummaryWatchUnsupported =>
      _t('监听：不支持（下载）', 'Watch: unsupported (download)');
  String backupSummaryWatchDebounce(int ms) =>
      _t('防抖 ${ms}ms', 'debounce ${ms}ms');
  String backupSummaryPollInterval(int minutes) =>
      _t('轮询：每 $minutes 分钟', 'Poll: every $minutes min');
  String backupSummaryPollScheduled(String time) =>
      _t('轮询：每天 $time', 'Poll: daily $time');
  String get backupSummaryPollDisabled => _t('轮询：已禁用', 'Poll: disabled');
  String backupSummaryPollOff(String mode) =>
      _t('轮询：已关闭（$mode）', 'Poll: off ($mode)');
  String backupSummaryPollUnknown(String raw) => _t(
    '轮询：未知模式（${raw.trim().isEmpty ? 'unknown' : raw.trim()}）',
    'Poll: unknown mode (${raw.trim().isEmpty ? 'unknown' : raw.trim()})',
  );
  String backupSummaryFilter(int rules, String sizeText) => _t(
    '过滤：$rules 条规则 · 大小 $sizeText',
    'Filter: $rules rule(s) · size $sizeText',
  );
  String get backupSummaryFilterUnlimited => _t('不限', 'unlimited');
  String backupSummaryFilterRange(int min, int max) =>
      _t('$min–$max 字节', '$min–$max bytes');
  String backupSummaryFilterAtLeast(int min) =>
      _t('≥ $min 字节', '≥ $min bytes');
  String backupSummaryFilterAtMost(int max) =>
      _t('≤ $max 字节', '≤ $max bytes');
  String backupSummaryUploadStrategy(String label) =>
      _t('上传冲突：$label', 'Upload conflict: $label');
  String backupSummaryDownloadStrategy(String label) =>
      _t('下载冲突：$label', 'Download conflict: $label');
  String backupSummarySyncStrategy(String label, String initLabel) => _t(
    '同步冲突：$label · 初始化：$initLabel',
    'Sync conflict: $label · init: $initLabel',
  );
  String backupSummaryStrategyUnknown(String raw) => _t(
    '策略：未知（${raw.trim().isEmpty ? 'unknown' : raw.trim()}）',
    'Policy: unknown (${raw.trim().isEmpty ? 'unknown' : raw.trim()})',
  );

  // Auto backup record statistics & expired-record cleanup.
  String get backupRecordsPanelTitle => _t('备份记录', 'Backup records');
  String get backupRecordsLoadErrorTitle =>
      _t('记录统计加载失败', 'Couldn’t load record statistics');
  String get backupRecordsUploadLabel => _t('上传记录', 'Upload records');
  String get backupRecordsDownloadLabel =>
      _t('下载记录', 'Download records');
  String get backupRecordsSnapshotLabel =>
      _t('加密快照', 'Encrypted snapshots');
  String get backupRecordsTotalLabel => _t('记录总数', 'Total records');
  String get backupRecordsCleanupAction =>
      _t('清理过期记录', 'Clean expired records');
  String get backupRecordsPanelNote => _t(
    '记录数来自自动备份数据库；清理只删除历史记录，不删除文件、配置或任务。',
    'Counts come from the auto-backup database; cleanup removes history records only, not files, configs or tasks.',
  );
  String get backupRecordsCleanupTitle =>
      _t('清理过期备份记录', 'Clean expired backup records');
  String get backupRecordsCleanupStatsTitle =>
      _t('当前记录数', 'Current records');
  String get backupRecordsCleanupStatsLoading =>
      _t('正在加载记录统计…', 'Loading record statistics…');
  String get backupRecordsCleanupStatsErrorTitle =>
      _t('记录统计加载失败', 'Couldn’t load record statistics');
  String get backupRecordsCleanupIntro => _t(
    '按保留天数清理自动备份记录数据库中的历史条目。此操作不可撤销，请仔细核对天数并勾选确认。',
    'Remove history rows from the auto-backup database by retention days. This cannot be undone; verify the days and tick the confirmation first.',
  );
  String get backupRecordsCleanupDaysLabel =>
      _t('清理早于（天）', 'Delete records older than (days)');
  String get backupRecordsCleanupDaysSuffix => _t('天', 'days');
  String backupRecordsCleanupDaysHelper(String daysText) => _t(
    '只清理早于 $daysText 天的记录（1–36500 天，默认 30 天）。',
    'Only records older than $daysText days are cleaned (1–36500, default 30).',
  );
  String get backupRecordsCleanupDaysPlaceholder =>
      _t('所选天数', 'the selected number of days');
  String get backupRecordsCleanupDaysInvalid => _t(
    '清理天数必须为 1–36500 之间的整数（天）',
    'Days must be a whole number between 1 and 36500',
  );
  String backupRecordsCleanupWarning(String daysText) => _t(
    '即将永久删除早于 $daysText 天的上传记录、下载记录及已完成的加密快照映射。\n'
        '未完成的加密快照、任务、备份配置、本地文件与云盘文件不受影响。\n'
        '清理已完成的加密快照映射可能使旧加密备份的原始名称、映射与去重信息不可恢复，涉及加密备份请谨慎确认。',
    'Upload records, download records and completed encryption snapshot mappings older than $daysText days will be permanently deleted.\n'
        'Incomplete encryption snapshots, tasks, backup configs, local files and cloud files are not affected.\n'
        'Cleaning completed encryption snapshot mappings may make the original names, mappings and dedupe information for old encrypted backups unrecoverable; be careful with encrypted backups.',
  );
  String get backupRecordsCleanupAckLabel => _t(
    '我已知晓：过期记录/已完成快照将被永久删除且不可恢复',
    'I understand: expired records and completed snapshots will be permanently deleted and cannot be recovered',
  );
  String get backupRecordsCleanupConfirm => _t('确认清理', 'Clean records');
  String get backupRecordsCleanupSubmitting =>
      _t('正在清理…', 'Cleaning…');
  String get backupRecordsCleanupCancel => _t('取消', 'Cancel');
  String get backupRecordsCleanupResultTitle =>
      _t('清理结果', 'Cleanup result');
  String backupRecordsCleanupResult(
    int uploadDeleted,
    int downloadDeleted,
    int snapshotDeleted,
  ) {
    final int total = uploadDeleted + downloadDeleted + snapshotDeleted;
    final String counts =
        '已清理上传记录 $uploadDeleted 条、下载记录 $downloadDeleted 条、加密快照 $snapshotDeleted 条';
    final String countsEn =
        'Deleted $uploadDeleted upload record(s), $downloadDeleted download record(s) and $snapshotDeleted encrypted snapshot(s)';
    if (total == 0) {
      return _t(
        '$counts；没有可清理的过期记录',
        '$countsEn; no expired records were eligible for cleanup',
      );
    }
    return _t(counts, countsEn);
  }

  // ---------------------------------------------------------------------------
  // Share sync (分享同步) page, runs, details, subtasks & create dialog
  // ---------------------------------------------------------------------------
  String get shareSyncPageSubtitle => _t(
    '管理分享链接订阅，追踪同步运行与明细，并控制扫描。',
    'Manage shared-link subscriptions, follow sync runs and control scans.',
  );
  String get shareSyncRefreshAction => _t('刷新', 'Refresh');
  String get shareSyncRetryAction => _t('重试', 'Retry');
  String get shareSyncNewAction => _t('新建订阅', 'New subscription');
  String get shareSyncCreatedToast =>
      _t('分享同步订阅已创建', 'Share sync subscription created');
  String get shareSyncEnabledToast => _t('已启用订阅', 'Subscription enabled');
  String get shareSyncDisabledToast => _t('已停用订阅', 'Subscription disabled');
  String get shareSyncOverviewTitle => _t('同步概览', 'Sync overview');
  String get shareSyncOverviewTotal => _t('订阅总数', 'Subscriptions');
  String get shareSyncOverviewEnabled => _t('已启用', 'Enabled');
  String get shareSyncOverviewInvalid => _t('异常链接', 'Invalid links');
  String get shareSyncOverviewRunning => _t('运行中', 'Running');
  String get shareSyncOverviewSubtasks => _t('活动子任务', 'Active subtasks');
  String get shareSyncOverviewNote => _t(
    '运行中与活动子任务统计自已展开订阅的已加载数据。',
    'Running and active-subtask counts use loaded data from expanded subscriptions.',
  );
  String shareSyncSubscriptionsTitle(int count) =>
      _t('分享同步订阅（$count）', 'Share sync subscriptions ($count)');
  String get shareSyncSubscriptionsSubtitle => _t(
    '展开订阅可查看运行历史、明细与活动子任务；同步进度依赖刷新或操作后重载，不会自动轮询。',
    'Expand a subscription for run history, item details and active subtasks. Progress relies on refresh or post-action reloads; no automatic polling.',
  );
  String get shareSyncSubscriptionsLoadErrorTitle =>
      _t('订阅列表加载失败', 'Couldn’t load subscriptions');
  String get shareSyncEmptyTitle =>
      _t('还没有分享同步订阅', 'No share sync subscriptions yet');
  String get shareSyncEmptyBody => _t(
    '新建订阅，填写分享链接与目标目录，即可按计划自动同步新增内容。',
    'Create a subscription with a share link and target folder to sync new content on schedule.',
  );
  String get shareSyncEmptyCta => _t('新建同步订阅', 'Create sync subscription');
  String get shareSyncLinkInvalidBadge => _t('链接失效', 'Invalid link');
  String get shareSyncPasswordSetBadge => _t('已设提取码', 'Passcode set');
  String get shareSyncEnabledLabel => _t('已启用', 'Enabled');
  String get shareSyncDisabledLabel => _t('已停用', 'Disabled');
  String get shareSyncLinkInvalidDefault => _t(
    '分享链接已失效，订阅轮询已暂停。请更新分享链接后恢复订阅。',
    'The share link is invalid and polling is paused. Update the link and resume the subscription.',
  );
  String shareSyncConsecutiveFailures(int count) =>
      _t('连续失败 $count 次', '$count consecutive failure(s)');
  String shareSyncTargetNetdisk(String path) =>
      _t('网盘 → $path', 'Netdisk → $path');
  String shareSyncTargetLocal(String path, String mode) =>
      _t('本地 → $path · $mode', 'Local → $path · $mode');
  String shareSyncTargetUnknown(String rawKind, String path) => _t(
    '未知目标（${rawKind.trim().isEmpty ? 'unknown' : rawKind.trim()}）→ $path',
    'Unknown target (${rawKind.trim().isEmpty ? 'unknown' : rawKind.trim()}) → $path',
  );
  String get shareSyncModeShareDirect => _t('分享直下', 'Share direct');
  String get shareSyncModeTransferAndDownload =>
      _t('转存并下载', 'Transfer and download');
  String shareSyncModeUnknown(String raw) => _t(
    '未知模式（${raw.trim().isEmpty ? 'unknown' : raw.trim()}）',
    'Unknown mode (${raw.trim().isEmpty ? 'unknown' : raw.trim()})',
  );
  String get shareSyncConflictOverwrite => _t('覆盖', 'Overwrite');
  String get shareSyncConflictVersioned => _t('版本化保留', 'Keep versions');
  String get shareSyncConflictSkip => _t('跳过', 'Skip');
  String shareSyncConflictUnknown(String raw) => _t(
    '未知策略（${raw.trim().isEmpty ? 'unknown' : raw.trim()}）',
    'Unknown strategy (${raw.trim().isEmpty ? 'unknown' : raw.trim()})',
  );
  String shareSyncConflictSummary(String label) =>
      _t('冲突策略：$label', 'Conflict: $label');
  String get shareSyncDeleteMissingOn => _t('删除缺失文件：开', 'Delete missing: on');
  String get shareSyncDeleteMissingRisk => _t(
    '开启后，分享中已删除的文件也会从目标端删除。',
    'When on, files removed from the share are also deleted from the target.',
  );
  String get shareSyncPollDisabled => _t('轮询：已关闭', 'Polling: disabled');
  String shareSyncPollIntervalSeconds(int secs) =>
      _t('轮询：每 $secs 秒', 'Polling: every $secs seconds');
  String shareSyncPollIntervalMinutes(int mins) =>
      _t('轮询：每 $mins 分钟', 'Polling: every $mins minutes');
  String shareSyncPollScheduled(String time) =>
      _t('轮询：每天 $time', 'Polling: daily at $time');
  String shareSyncPollCron(String expr) =>
      _t('轮询：Cron $expr', 'Polling: cron $expr');
  String shareSyncPollUnknown(String raw) => _t(
    '轮询：${raw.trim().isEmpty ? 'unknown' : raw.trim()}',
    'Polling: ${raw.trim().isEmpty ? 'unknown' : raw.trim()}',
  );
  String shareSyncRulesSummary(int includeCount, int excludeCount) => _t(
    '包含规则 $includeCount 条 · 排除规则 $excludeCount 条',
    '$includeCount include rule(s) · $excludeCount exclude rule(s)',
  );
  String shareSyncUpdatedAt(String time) => _t('更新于 $time', 'Updated $time');
  String get shareSyncTriggerAction => _t('立即同步', 'Sync now');
  String get shareSyncTriggering => _t('正在触发…', 'Starting…');
  String get shareSyncCancelScanAction => _t('取消扫描', 'Cancel scan');
  String get shareSyncCancellingScan => _t('正在取消…', 'Cancelling…');
  String get shareSyncResumeAction => _t('恢复订阅', 'Resume subscription');
  String get shareSyncResuming => _t('正在恢复…', 'Resuming…');
  String get shareSyncDeleteAction => _t('删除订阅', 'Delete subscription');
  String get shareSyncDeleting => _t('正在删除…', 'Deleting…');
  String get shareSyncShowHistory => _t('查看运行历史', 'View run history');
  String get shareSyncHideHistory => _t('收起运行历史', 'Hide run history');
  String shareSyncTriggeredToast(String runId) =>
      _t('已开始同步（$runId）', 'Sync started ($runId)');
  String shareSyncTriggerResumedToast(String runId) =>
      _t('已恢复已有运行（$runId）', 'Resumed existing run ($runId)');
  String get shareSyncTriggerPendingToast => _t(
    '当前运行结束后将自动恢复同步',
    'Sync will resume automatically after the current run finishes',
  );
  String get shareSyncTriggerNoRunToast => _t('已触发同步', 'Sync triggered');
  String get shareSyncTriggerNotStartedToast =>
      _t('同步未触发（可能已有运行）', 'Sync was not started (a run may already exist)');
  String get shareSyncResumedToast =>
      _t('已恢复订阅，将重新同步', 'Subscription resumed; syncing again');
  String get shareSyncNotResumedToast =>
      _t('订阅未恢复（当前状态无需恢复）', 'Subscription was not resumed (no resume needed)');
  String shareSyncScanCancelledToast(String runId) =>
      _t('已取消扫描（$runId）', 'Scan cancelled ($runId)');
  String get shareSyncCancelRequestedToast =>
      _t('取消扫描请求已提交', 'Cancel scan request submitted');
  String get shareSyncDeletedToast =>
      _t('已删除分享同步订阅', 'Share sync subscription deleted');
  String get shareSyncDeleteTitle =>
      _t('删除分享同步订阅？', 'Delete share sync subscription?');
  String shareSyncDeleteBody(String name) => _t(
    '将删除订阅「$name」及其运行历史与快照，并停止后续轮询。已同步到网盘或本地的文件不会被删除。',
    'This deletes “$name”, its run history and snapshots, and stops future polling. Files already synced to the cloud or locally are not deleted.',
  );
  String get shareSyncDeleteConfirm => _t('删除订阅', 'Delete subscription');
  String get shareSyncDeleteDismiss => _t('保留', 'Keep');
  String get shareSyncRunsLoadErrorTitle =>
      _t('运行历史加载失败', 'Couldn’t load run history');
  String get shareSyncRunsEmptyTitle => _t('暂无运行记录', 'No runs yet');
  String get shareSyncRunsEmptyBody => _t(
    '点击「立即同步」手动触发一次，或等待订阅的下一次轮询。',
    'Choose “Sync now” to run once, or wait for the next scheduled poll.',
  );
  String shareSyncRunsLoadedCount(int count) =>
      _t('运行历史（已加载 $count 条）', 'Run history ($count loaded)');
  String get shareSyncRunsLoadMore => _t('加载更多运行记录', 'Load more runs');
  String get shareSyncRunsLoadingMore => _t('正在加载更多…', 'Loading more…');
  String get shareSyncRunsRetryLoadMore => _t('重试加载更多', 'Retry load more');
  String shareSyncRunsLoadMoreError(String message) =>
      _t('加载更多运行记录失败：$message', 'Couldn’t load more runs: $message');
  String get shareSyncRunStatusRunning => _t('运行中', 'Running');
  String get shareSyncRunStatusCompleted => _t('已完成', 'Completed');
  String get shareSyncRunStatusCompletedWithErrors =>
      _t('部分完成（有失败）', 'Completed with errors');
  String get shareSyncRunStatusFailed => _t('失败', 'Failed');
  String get shareSyncRunStatusInterrupted => _t('已中断', 'Interrupted');
  String get shareSyncRunStatusCancelled => _t('已取消', 'Cancelled');
  String shareSyncRunStatusUnknown(String raw) => _t(
    '未知状态（${raw.trim().isEmpty ? 'unknown' : raw.trim()}）',
    'Unknown status (${raw.trim().isEmpty ? 'unknown' : raw.trim()})',
  );
  String get shareSyncRunPhaseScanning => _t('扫描中', 'Scanning');
  String get shareSyncRunPhaseDiffing => _t('计算差异中', 'Diffing');
  String get shareSyncRunPhaseExecuting => _t('执行中', 'Executing');
  String shareSyncRunPhaseLabel(String label) =>
      _t('阶段：$label', 'Phase: $label');
  String shareSyncRunStartedAt(String time) => _t('开始于 $time', 'Started $time');
  String shareSyncRunFinishedAt(String time) =>
      _t('结束于 $time', 'Finished $time');
  String shareSyncRunStatTotal(int count) => _t('总数 $count', 'Total $count');
  String shareSyncRunStatAdded(int count) => _t('新增 $count', 'Added $count');
  String shareSyncRunStatModified(int count) =>
      _t('修改 $count', 'Modified $count');
  String shareSyncRunStatRemoved(int count) =>
      _t('删除 $count', 'Removed $count');
  String shareSyncRunStatUnchanged(int count) =>
      _t('未变 $count', 'Unchanged $count');
  String shareSyncRunStatFailed(int count) => _t('失败 $count', 'Failed $count');
  String shareSyncRunStatSkipped(int count) =>
      _t('跳过 $count', 'Skipped $count');
  String shareSyncRunStatOverwritten(int count) =>
      _t('覆盖 $count', 'Overwritten $count');
  String shareSyncRunStatExcluded(int count, bool truncated) => truncated
      ? _t('排除 $count（明细已截断）', 'Excluded $count (details truncated)')
      : _t('排除 $count', 'Excluded $count');
  String get shareSyncRunShowDetail => _t('查看明细', 'View details');
  String get shareSyncRunHideDetail => _t('收起明细', 'Hide details');
  String shareSyncRunItemsCount(int loaded, int total) =>
      _t('已加载明细 $loaded / 共 $total 条', 'Details loaded: $loaded of $total');
  String get shareSyncRunDetailLoadErrorTitle =>
      _t('运行明细加载失败', 'Couldn’t load run details');
  String get shareSyncRunDetailLoadMore => _t('加载更多明细', 'Load more details');
  String get shareSyncRunDetailLoadingMore =>
      _t('正在加载更多明细…', 'Loading more details…');
  String get shareSyncRunDetailRetryLoadMore =>
      _t('重试加载更多明细', 'Retry load more details');
  String shareSyncRunDetailLoadMoreError(String message) =>
      _t('加载更多明细失败：$message', 'Couldn’t load more details: $message');
  String get shareSyncRunItemsEmpty =>
      _t('本次运行暂无运行明细条目', 'No run items available');
  String shareSyncFacetsStatus(String details) =>
      _t('状态分布：$details', 'Status facets: $details');
  String shareSyncFacetsAction(String details) =>
      _t('动作分布：$details', 'Action facets: $details');
  String get shareSyncActionAdded => _t('新增', 'Added');
  String get shareSyncActionModified => _t('修改', 'Modified');
  String get shareSyncActionRemoved => _t('删除', 'Removed');
  String get shareSyncActionSkipped => _t('跳过', 'Skipped');
  String get shareSyncActionExcluded => _t('排除', 'Excluded');
  String shareSyncActionUnknown(String raw) => _t(
    '未知动作（${raw.trim().isEmpty ? 'unknown' : raw.trim()}）',
    'Unknown action (${raw.trim().isEmpty ? 'unknown' : raw.trim()})',
  );
  String get shareSyncItemPending => _t('等待中', 'Pending');
  String get shareSyncItemTransferring => _t('传输中', 'Transferring');
  String get shareSyncItemDownloading => _t('下载中', 'Downloading');
  String get shareSyncItemDeleting => _t('删除中', 'Deleting');
  String get shareSyncItemCompleted => _t('已完成', 'Completed');
  String get shareSyncItemFailed => _t('失败', 'Failed');
  String get shareSyncItemSkipped => _t('跳过', 'Skipped');
  String get shareSyncItemExcluded => _t('排除', 'Excluded');
  String shareSyncItemStatusUnknown(String raw) => _t(
    '未知状态（${raw.trim().isEmpty ? 'unknown' : raw.trim()}）',
    'Unknown status (${raw.trim().isEmpty ? 'unknown' : raw.trim()})',
  );
  String shareSyncRunItemTarget(String target) =>
      _t('目标：$target', 'Target: $target');
  String shareSyncRunItemTransferTask(String id) =>
      _t('转存任务：$id', 'Transfer task: $id');
  String shareSyncRunItemDownloadTask(String id) =>
      _t('下载任务：$id', 'Download task: $id');
  String shareSyncRunItemOldPath(String path) =>
      _t('旧路径：$path', 'Old path: $path');
  String shareSyncRunItemError(String message) =>
      _t('错误：$message', 'Error: $message');
  String shareSyncRunItemReason(String message) =>
      _t('原因：$message', 'Reason: $message');
  String shareSyncSubtasksTitle(int count) =>
      _t('活动子任务（$count）', 'Active subtasks ($count)');
  String get shareSyncSubtasksLoadErrorTitle =>
      _t('活动子任务加载失败', 'Couldn’t load active subtasks');
  String get shareSyncSubtasksEmpty => _t('暂无进行中的子任务', 'No active subtasks');
  String get shareSyncSubtaskKindTransfer => _t('转存', 'Transfer');
  String get shareSyncSubtaskKindDownload => _t('下载', 'Download');
  String shareSyncSubtaskKindUnknown(String raw) => _t(
    '未知类型（${raw.trim().isEmpty ? 'unknown' : raw.trim()}）',
    'Unknown kind (${raw.trim().isEmpty ? 'unknown' : raw.trim()})',
  );
  String get shareSyncSubtaskStatusPending => _t('等待中', 'Pending');
  String get shareSyncSubtaskStatusQueued => _t('排队中', 'Queued');
  String get shareSyncSubtaskStatusRunning => _t('进行中', 'Running');
  String get shareSyncSubtaskStatusTransferring => _t('转存中', 'Transferring');
  String get shareSyncSubtaskStatusDownloading => _t('下载中', 'Downloading');
  String get shareSyncSubtaskStatusCompleted => _t('已完成', 'Completed');
  String get shareSyncSubtaskStatusFailed => _t('失败', 'Failed');
  String get shareSyncSubtaskStatusCancelled => _t('已取消', 'Cancelled');
  String get shareSyncSubtaskStatusPaused => _t('已暂停', 'Paused');
  String shareSyncSubtaskStatusUnknown(String raw) => _t(
    '未知状态（${raw.trim().isEmpty ? 'unknown' : raw.trim()}）',
    'Unknown status (${raw.trim().isEmpty ? 'unknown' : raw.trim()})',
  );
  String shareSyncSubtaskBytes(String done, String total) => '$done / $total';
  String shareSyncSubtaskCount(int done, int total) => '$done / $total 项';
  String shareSyncSubtaskSpeed(String speed) => _t('速度 $speed', 'Speed $speed');
  String shareSyncSubtaskEta(String eta) => _t('预计剩余 $eta', 'ETA $eta');
  String get shareSyncCreateTitle =>
      _t('新建分享同步订阅', 'New share sync subscription');
  String get shareSyncCreateSubtitle => _t(
    '填写分享链接与目标位置，选择轮询模式；可按需展开高级过滤规则配置包含/排除规则。',
    'Enter the share link and target, choose a polling mode, and optionally expand advanced filters to configure include/exclude rules.',
  );
  String get shareSyncCreateNameLabel => _t('订阅名称', 'Subscription name');
  String get shareSyncCreateNameHint =>
      _t('例如：追番合集同步', 'e.g. Anime collection sync');
  String get shareSyncCreateNameRequired =>
      _t('请输入订阅名称', 'Enter a subscription name');
  String get shareSyncCreateUrlLabel => _t('分享链接', 'Share link');
  String get shareSyncCreateUrlHint =>
      _t('https://pan.baidu.com/s/…', 'https://pan.baidu.com/s/…');
  String get shareSyncCreateUrlRequired => _t('请输入分享链接', 'Enter a share link');
  String get shareSyncCreateUrlInvalid => _t(
    '请输入有效的百度网盘分享链接（http/https 或 pan.baidu.com）',
    'Enter a valid Baidu Netdisk share link (http/https or pan.baidu.com)',
  );
  String get shareSyncCreatePasswordLabel =>
      _t('提取码（可选）', 'Passcode (optional)');
  String get shareSyncCreatePasswordHint => _t(
    '公开分享可留空；保存后不会明文展示',
    'Leave empty for public shares; never shown in plaintext after saving',
  );
  String get shareSyncCreateTargetLabel => _t('同步目标', 'Sync target');
  String get shareSyncCreateTargetNetdisk => _t('网盘', 'Netdisk');
  String get shareSyncCreateTargetLocal => _t('本地', 'Local');
  String get shareSyncCreateRemoteLabel => _t('云端同步目录', 'Cloud sync folder');
  String get shareSyncCreateRemoteHint =>
      _t('以 / 开头，例如 /同步/追番', 'Starts with /, e.g. /Sync/Anime');
  String get shareSyncCreateRemoteRequired =>
      _t('请输入云端同步目录', 'Enter a cloud sync folder');
  String get shareSyncCreateRemoteInvalid =>
      _t('网盘目标路径必须以 / 开头', 'Cloud target path must start with /');
  String get shareSyncCreateLocalLabel => _t('本地保存目录', 'Local save folder');
  String get shareSyncCreateLocalHint => _t(
    r'绝对路径，例如 D:\ShareSync 或 /home/user/sync',
    r'Absolute path, e.g. D:\ShareSync or /home/user/sync',
  );
  String get shareSyncCreateLocalRequired =>
      _t('请输入本地保存目录', 'Enter a local save folder');
  String get shareSyncCreateLocalInvalid => _t(
    '请输入本地绝对路径（以 / 或盘符开头）',
    'Enter a local absolute path (starting with / or a drive letter)',
  );
  String get shareSyncCreateConflictLabel => _t('冲突策略', 'Conflict strategy');
  String get shareSyncCreateConflictNote => _t(
    '默认使用版本化保留，避免直接覆盖目标端已有文件。',
    'Defaults to Keep versions so existing target files are not overwritten directly.',
  );
  String get shareSyncCreateDeleteMissingLabel =>
      _t('删除目标端已不存在的文件', 'Delete files missing from the share');
  String get shareSyncCreateDeleteMissingDesc => _t(
    '开启后，分享中已删除的文件也会从目标端删除。',
    'When on, files removed from the share are also deleted from the target.',
  );
  String get shareSyncCreateDeleteMissingRisk => _t(
    '风险提示：开启后目标端独有的文件也可能被移除，请先确认已有备份。',
    'Risk: target-only files may also be removed when enabled; make sure you have a backup.',
  );
  String get shareSyncCreatePollLabel =>
      _t('轮询间隔（秒）', 'Poll interval (seconds)');
  String get shareSyncCreatePollHint => _t(
    '默认 1800 秒；最短 600 秒（10 分钟）',
    'Default 1800s; minimum 600s (10 minutes)',
  );
  String get shareSyncCreatePollInvalid =>
      _t('请输入有效的轮询间隔（整数秒）', 'Enter a valid poll interval in whole seconds');
  String get shareSyncCreatePollTooShort =>
      _t('轮询间隔不能小于 600 秒', 'Poll interval cannot be less than 600 seconds');
  String get shareSyncCreateDefaultsNote => _t(
    '未填写的规则不发送，由 Core 默认值处理；并发限制沿用 Core 默认值。',
    'Empty rule lists are omitted and use Core defaults; concurrency limits keep Core defaults.',
  );
  String get shareSyncCreateCancel => _t('取消', 'Cancel');
  String get shareSyncCreateSubmit => _t('创建订阅', 'Create subscription');
  String get shareSyncCreateSubmitting => _t('正在创建…', 'Creating…');
  String get shareSyncUpdatedToast =>
      _t('分享同步订阅已更新', 'Share sync subscription updated');
  String get shareSyncEditAction => _t('编辑订阅', 'Edit subscription');
  String get shareSyncEditing => _t('编辑中…', 'Editing…');
  String get shareSyncEditTitle =>
      _t('编辑分享同步订阅', 'Edit share sync subscription');
  String get shareSyncEditSubtitle => _t(
    '仅提交实际修改的字段；分享链接创建后不可修改，未改动的配置项保持原值。',
    'Only changed fields are submitted; the share link is fixed after creation and untouched settings keep their values.',
  );
  String get shareSyncEditUrlReadonlyHint => _t(
    '分享链接创建后不可修改；如需更换链接请新建订阅。',
    'The share link cannot be changed after creation; create a new subscription to use another link.',
  );
  String get shareSyncEditPasswordStatusSet => _t(
    '已设置提取码；留空保留当前提取码，输入新值将替换。',
    'A passcode is set. Leave empty to keep it, or enter a new value to replace it.',
  );
  String get shareSyncEditPasswordStatusNone => _t(
    '未设置提取码；留空保持不变，或输入新的提取码。',
    'No passcode is set. Leave empty to keep it unset, or enter a new passcode.',
  );
  String get shareSyncEditPasswordHintKeep =>
      _t('留空保留当前提取码', 'Leave empty to keep the current passcode');
  String get shareSyncEditPasswordHintNew =>
      _t('留空不设置提取码', 'Leave empty for no passcode');
  String get shareSyncEditClearPassword =>
      _t('清除当前提取码', 'Clear current passcode');
  String get shareSyncEditClearPasswordDesc => _t(
    '开启后保存将清空已设置的提取码（发送 password: null）。',
    'When enabled, saving clears the current passcode (sends password: null).',
  );
  String get shareSyncEditTargetsLockedMulti => _t(
    '此订阅包含多个同步目标；为保留全部目标与高级选项，目标在此只读，仅可修改其它字段。',
    'This subscription has multiple sync targets. Targets stay read-only here so all of them and their advanced options are preserved; edit other fields instead.',
  );
  String get shareSyncEditTargetsLockedSingle => _t(
    '当前同步目标类型不受支持；目标将原样保留，仅可修改其它字段。',
    'This target type is not editable here; the target is preserved unchanged and only other fields can be edited.',
  );
  String get shareSyncEditTargetsEmpty => _t(
    '此订阅没有同步目标；无法在此编辑目标，其它字段可修改。',
    'This subscription has no sync targets; targets cannot be edited here, but other fields can.',
  );
  String get shareSyncEditTargetExtraNote => _t(
    '修改类型或路径时会重建该目标：同类型仅改路径会保留账号、模式等已有选项（网盘路径变化会清空旧目录标识）；改变类型会重置该目标的高级选项。',
    'Changing target type or path rebuilds it: same-type path edits keep account/mode options (a changed cloud path clears the old folder id); changing type resets advanced target options.',
  );
  String get shareSyncEditPollLabel => _t('轮询间隔（秒）', 'Poll interval (seconds)');
  String get shareSyncEditPollHelper => _t(
    '保持原值不会发送轮询配置；修改后保留原启用状态与模式，最短 600 秒。',
    'Keeping the current value sends no poll config; edits keep the enabled flag and mode, minimum 600s.',
  );
  String get shareSyncEditPollReadonlyHint => _t(
    '当前轮询为定时、Cron 或关闭/禁用状态：仅只读展示并保留原配置，不会发送 poll_config。',
    'Polling is scheduled, cron, or off/disabled: it is shown read-only and kept as-is; poll_config is not sent.',
  );
  String get shareSyncEditSubmit => _t('保存修改', 'Save changes');
  String get shareSyncEditSubmitting => _t('正在保存…', 'Saving…');

  // Advanced polling & filtering (share sync create/edit).
  String get shareSyncPollModeLabel => _t('轮询模式', 'Polling mode');
  String get shareSyncPollModeInterval => _t('固定间隔', 'Fixed interval');
  String get shareSyncPollModeScheduled => _t('每天定时', 'Daily schedule');
  String get shareSyncPollModeCron => _t('Cron 表达式', 'Cron expression');
  String get shareSyncPollModeDisabled => _t('禁用轮询', 'Disabled');
  String get shareSyncPollModeIntervalHint => _t(
    '按固定秒数间隔自动轮询，默认 1800 秒，最短 600 秒（10 分钟）。',
    'Poll every fixed number of seconds. Default 1800s; minimum 600s (10 minutes).',
  );
  String get shareSyncPollIntervalLabel =>
      _t('轮询间隔（秒）', 'Poll interval (seconds)');
  String get shareSyncPollIntervalHint => _t(
    '默认 1800 秒；最短 600 秒（10 分钟）',
    'Default 1800s; minimum 600s (10 minutes)',
  );
  String get shareSyncPollScheduledHourLabel =>
      _t('每天定时 · 小时（0–23）', 'Daily schedule · hour (0–23)');
  String get shareSyncPollScheduledMinuteLabel =>
      _t('每天定时 · 分钟（0–59）', 'Daily schedule · minute (0–59)');
  String get shareSyncPollScheduledHourHint =>
      _t('0–23 的整数，例如 3', 'Whole number 0–23, e.g. 3');
  String get shareSyncPollScheduledMinuteHint =>
      _t('0–59 的整数，例如 30', 'Whole number 0–59, e.g. 30');
  String get shareSyncPollScheduledHourInvalid =>
      _t('小时必须是 0–23 的整数', 'Hour must be a whole number between 0 and 23');
  String get shareSyncPollScheduledMinuteInvalid =>
      _t('分钟必须是 0–59 的整数', 'Minute must be a whole number between 0 and 59');
  String get shareSyncPollScheduledHelper => _t(
    '每天在服务器本地时区的指定时刻运行（24 小时制）；不会改变 Cron 原始设置，保存时按所选模式提交。',
    'Runs daily at the chosen server-local time (24-hour clock). The saved config uses this selected mode.',
  );
  String get shareSyncPollCronLabel => _t(
    'Cron 表达式（分 时 日 月 星期）',
    'Cron expression (minute hour day month weekday)',
  );
  String get shareSyncPollCronHint =>
      _t('例如 */10 * * * *（每 10 分钟）', 'e.g. */10 * * * * (every 10 minutes)');
  String get shareSyncPollCronHelper => _t(
    '共 5 个字段：分 时 日 月 星期，按服务器本地时区解析；相邻两次触发至少间隔 600 秒。可先点「校验下次运行」；直接提交时会自动校验，无效时不会创建/保存。',
    'Five fields: minute hour day month weekday, evaluated in the server local time zone; consecutive runs must be at least 600 seconds apart. Use "Validate next runs" first or submit directly; submission previews an unvalidated/changed expression automatically and is blocked when invalid.',
  );
  String get shareSyncPollCronRequired =>
      _t('请输入 Cron 表达式', 'Enter a cron expression');
  String get shareSyncPollCronPreviewAction =>
      _t('校验下次运行', 'Validate next runs');
  String get shareSyncPollCronPreviewLoading => _t('正在校验…', 'Validating…');
  String get shareSyncPollCronPreviewInvalidFallback =>
      _t('Cron 表达式无效', 'Invalid cron expression');
  String get shareSyncPollCronDescriptionLabel =>
      _t('规则说明', 'Schedule description');
  String get shareSyncPollCronNextRunsLabel =>
      _t('下次运行（服务器本地时间）', 'Next runs (server local time)');
  String shareSyncPollCronTimezone(String offset) =>
      _t('服务器本地时区：$offset', 'Server local time zone: $offset');
  String get shareSyncPollDisabledNote => _t(
    '关闭自动轮询：提交 enabled=false、mode=disabled，不显示时间/Cron 输入，也不会自动轮询；仍可手动触发同步。',
    'Disables automatic polling: sends enabled=false, mode=disabled, hides time/cron inputs, and still allows manual sync.',
  );
  String get shareSyncPollUnknownOriginalNote => _t(
    '原轮询配置无法识别或字段异常，已按固定间隔安全默认值显示；未改动轮询前保存不会发送 poll_config，改动后会替换为新配置并保留未知额外字段。',
    'The existing poll config is unknown or malformed and is shown with safe interval defaults. Saving without touching polling sends no poll_config; editing polling replaces it with the new config while preserving unknown extra fields.',
  );
  String get shareSyncEditPollSectionNote => _t(
    '仅当轮询设置发生改动时才发送完整的 poll_config；未改动保持原配置（包括原始 enabled/mode 与未知字段）。',
    'A complete poll_config is sent only when polling changes; otherwise the original config (including enabled/mode and unknown fields) is preserved.',
  );
  String get shareSyncFiltersTitle => _t('高级过滤规则', 'Advanced filters');
  String shareSyncFiltersSummary(int count) =>
      _t('已配置 $count 条规则', '$count rule(s) configured');
  String get shareSyncFiltersCollapse => _t('收起', 'Collapse');
  String get shareSyncFiltersExpand => _t('展开', 'Expand');
  String get shareSyncFiltersIntro => _t(
    '每行一条规则；每行会去除首尾空白，空白行忽略，重复项按首次出现去重保序。无通配符/正则路径不会做额外规范化或展开。编辑时未改动列表不发送；清空某个列表会显式发送 [] 以清除原规则。',
    'One rule per line; each line is trimmed, blank lines ignored, duplicates removed in first-seen order. Paths are not otherwise normalized or expanded. On edit, unchanged lists are omitted; clearing a list sends [] explicitly.',
  );
  String get shareSyncFilterGlobNote => _t(
    '通配符（glob）语法：* 匹配任意字符（可跨 /），? 匹配单个字符，其他字符按字面匹配；整条路径匹配、区分大小写。精确路径按原文字面匹配，命中目录时排除整棵子树。正则为 Rust 语法，由 Core 自动按整条路径锚定匹配；不支持 lookaround/反向引用，无效正则会由 Core 返回错误并内联显示。',
    'Glob syntax: * matches anything (crosses /), ? matches one character, all others are literal; whole-path and case-sensitive. Exact paths are literal (no wildcard expansion) and a directory match covers its subtree. Regex uses Rust syntax anchored to the whole path by Core; lookaround/backreferences are unsupported and Core validation errors are shown inline.',
  );
  String get shareSyncFilterIncludePatternsLabel =>
      _t('包含通配符', 'Include globs');
  String get shareSyncFilterIncludePatternsHint =>
      _t('每行一个，例如：*.mp4 或 /剧集/*', 'One per line, e.g. *.mp4 or /Shows/*');
  String get shareSyncFilterExcludePatternsLabel =>
      _t('排除通配符', 'Exclude globs');
  String get shareSyncFilterExcludePatternsHint =>
      _t('每行一个，例如：*.tmp 或 /广告/*', 'One per line, e.g. *.tmp or /ads/*');
  String get shareSyncFilterIncludePathsLabel =>
      _t('包含精确路径（可选）', 'Include exact paths (optional)');
  String get shareSyncFilterIncludePathsHint => _t(
    '每行一个相对分享根的路径，例如：/剧集 或 /电影/预告片',
    'One share-root-relative path per line, e.g. /Shows or /Movies/Trailers',
  );
  String get shareSyncFilterExcludePathsLabel =>
      _t('排除精确路径', 'Exclude exact paths');
  String get shareSyncFilterExcludePathsHint => _t(
    '每行一个相对分享根的路径，例如：/临时 或 /广告/banner.png',
    'One share-root-relative path per line, e.g. /Temp or /ads/banner.png',
  );
  String get shareSyncFilterIncludeRegexPatternsLabel =>
      _t('包含正则（Rust 语法）', 'Include regex (Rust syntax)');
  String get shareSyncFilterIncludeRegexPatternsHint => _t(
    r'每行一个，例如：^/剧集/.*SE\d+.*$（由 Core 按整条路径匹配）',
    r'One per line, e.g. ^/Shows/.*SE\d+.*$ (Core anchors to the whole path)',
  );
  String get shareSyncFilterExcludeRegexPatternsLabel =>
      _t('排除正则（Rust 语法）', 'Exclude regex (Rust syntax)');
  String get shareSyncFilterExcludeRegexPatternsHint => _t(
    r'每行一个，例如：^/广告/.*$ 或 ^/临时/.*\.tmp$',
    r'One per line, e.g. ^/ads/.*$ or ^/tmp/.*\.tmp$',
  );

  // ---------------------------------------------------------------------------
  // Not found
  // ---------------------------------------------------------------------------
  // ---------------------------------------------------------------------------
  // Android public Download folder/permission bootstrap
  // ---------------------------------------------------------------------------
  String get androidStoragePermissionTitle =>
      _t('允许访问下载文件夹', 'Allow access to Downloads');
  String get androidStorageErrorTitle =>
      _t('下载文件夹尚未就绪', 'Download folder is not ready');
  String get androidStoragePermissionBody => _t(
    '为了让下载的文件出现在手机「文件管理」的 Download/BaiduPCS 文件夹中，需要开启「所有文件访问权限」。该权限仅用于创建、写入和管理你选择的本地下载文件夹。',
    'To save downloads in Download/BaiduPCS so you can see them in the phone’s file manager, allow access to all files. This permission is only used to create, write and manage your local download folders.',
  );
  String get androidStoragePermissionDenied => _t(
    '尚未获得「所有文件访问权限」。请再次点「去授权」，在系统设置中打开「允许访问所有文件」开关后返回。',
    'All files access is still not granted. Tap “Grant access” again, turn on “Allow access to manage all files” in system settings, then return.',
  );
  String get androidStorageGrant => _t('去授权', 'Grant access');
  String get androidStorageRetryGrant => _t('重试授权', 'Try granting again');
  String get androidStorageLater => _t('稍后', 'Later');
  String get androidStorageRetry => _t('重试', 'Retry');
  String get androidStorageRequesting => _t(
    '正在打开系统授权页面…',
    'Opening system settings…',
  );
  String get androidStorageChecking =>
      _t('正在检查存储权限…', 'Checking storage permission…');
  String get androidStoragePreparing =>
      _t('正在准备公共下载目录…', 'Preparing the public download folder…');
  String get androidStorageAuthorize => _t('去授权', 'Grant access');
  String get androidStorageSettingsTitle =>
      _t('公共下载目录', 'Public download folder');
  String get androidStoragePermissionNeededHint => _t(
    '需要「所有文件访问权限」才能把文件保存到公共 Download/BaiduPCS，并在设置中选择公共文件夹。',
    'All files access is required to save downloads in the public Download/BaiduPCS folder and choose a public folder in settings.',
  );
  String get androidStorageReadyHint => _t(
    '已获得公共存储访问权限；默认下载目录为 Download/BaiduPCS，可在文件管理器中查看。',
    'Public storage access is granted. The default download folder is Download/BaiduPCS and is visible in the file manager.',
  );
  String androidStoragePublicFolderPath(String path) =>
      _t('公共下载目录：$path', 'Public download folder: $path');
  String get androidStorageReadySnack => _t(
    '已授予存储权限，下载目录已设为 Download/BaiduPCS',
    'Storage access granted; downloads now go to Download/BaiduPCS',
  );

  // ---------------------------------------------------------------------------
  // Cloud file copy / move
  // ---------------------------------------------------------------------------
  String get fileOpCopyAction => _t('复制到…', 'Copy to…');
  String get fileOpMoveAction => _t('移动到…', 'Move to…');
  String get fileOpCopyShort => _t('复制', 'Copy');
  String get fileOpMoveShort => _t('移动', 'Move');
  String get fileOpCopyTargetTitle =>
      _t('选择复制目标文件夹', 'Choose copy destination folder');
  String get fileOpMoveTargetTitle =>
      _t('选择移动目标文件夹', 'Choose move destination folder');
  String get fileOpTargetConfirmLabel => _t('选择此文件夹', 'Choose this folder');
  String get fileOpTargetSameParentCopy => _t(
    '不能复制到原文件夹，请选择其他目标文件夹',
    'Cannot copy into the original folder; choose another destination',
  );
  String get fileOpTargetSameParentMove => _t(
    '不能移动到原文件夹，请选择其他目标文件夹',
    'Cannot move into the original folder; choose another destination',
  );
  String get fileOpTargetCopyIntoSelf => _t(
    '不能复制到所选文件夹自身或其子目录',
    'Cannot copy a folder into itself or one of its subfolders',
  );
  String get fileOpTargetMoveIntoSelf => _t(
    '不能移动到所选文件夹自身或其子目录',
    'Cannot move a folder into itself or one of its subfolders',
  );
  String fileOpCopyDialogTitle(String target) =>
      _t('复制到 $target', 'Copy to $target');
  String fileOpMoveDialogTitle(String target) =>
      _t('移动到 $target', 'Move to $target');
  String fileOpSourcesLabel(int count) =>
      _t('源项目（$count 项）', 'Source items ($count)');
  String get fileOpTargetLabel => _t('目标文件夹', 'Destination folder');
  String get fileOpConflictPolicyTitle => _t('同名冲突处理', 'Name conflict handling');
  String get fileOpPolicyKeepBoth => _t('保留两者', 'Keep both');
  String get fileOpPolicyKeepBothDesc => _t(
    '自动为副本生成不冲突的名称（如 文件(1).pdf / 文件夹(1)）',
    'Automatically give the incoming copy a unique name (e.g. file(1).pdf / folder(1))',
  );
  String get fileOpPolicySkipExisting => _t('跳过同名项', 'Skip existing');
  String get fileOpPolicySkipExistingDesc => _t(
    '目标目录已有的同名项保持不动，其余项目照常处理',
    'Leave existing same-name target items untouched and process the rest',
  );
  String get fileOpPolicyOverwrite => _t('覆盖同名项', 'Overwrite existing');
  String get fileOpPolicyOverwriteDesc => _t(
    '用源项目替换目标目录中的同名项',
    'Replace same-name items in the destination with the source items',
  );
  String get fileOpOverwriteWarning => _t(
    '覆盖后不可恢复：同名文件将被源文件替换；同名文件夹会被整个替换（不是合并），目标文件夹内原有内容将丢失。',
    'Overwriting cannot be undone: same-name files are replaced by the source files; a same-name folder is replaced entirely (not merged), so its existing contents are lost.',
  );
  String get fileOpCopyConfirm => _t('确认复制', 'Copy now');
  String get fileOpMoveConfirm => _t('确认移动', 'Move now');
  String get fileOpCopying => _t('正在复制…', 'Copying…');
  String get fileOpMoving => _t('正在移动…', 'Moving…');
  String fileOpCopySuccess(int count, String target) =>
      _t('已复制 $count 项到 $target', 'Copied $count item(s) to $target');
  String fileOpMoveSuccess(int count, String target) =>
      _t('已移动 $count 项到 $target', 'Moved $count item(s) to $target');
  String fileOpAllConflicts(int count) => _t(
    '目标目录已有同名项，已跳过 $count 项',
    'Same-name items already exist in the destination; skipped $count item(s)',
  );
  String fileOpPartialCopy(int succeeded, int failed, String detail) => _t(
    '已复制 $succeeded 项，$failed 项未完成（$detail）',
    'Copied $succeeded item(s); $failed not completed ($detail)',
  );
  String fileOpPartialMove(int succeeded, int failed, String detail) => _t(
    '已移动 $succeeded 项，$failed 项未完成（$detail）',
    'Moved $succeeded item(s); $failed not completed ($detail)',
  );
  String fileOpAllCopyFailed(int failed, String detail) => _t(
    '复制失败，$failed 项未完成（$detail）',
    'Copy failed; $failed item(s) not completed ($detail)',
  );
  String fileOpAllMoveFailed(int failed, String detail) => _t(
    '移动失败，$failed 项未完成（$detail）',
    'Move failed; $failed item(s) not completed ($detail)',
  );
  String get fileOpDetailNameConflict => _t('同名冲突', 'name conflict');
  String fileOpDetailMixedConflicts(int count, String codes) => _t(
    '同名冲突 $count 项，其余错误码 $codes',
    '$count name conflict(s); other error code(s) $codes',
  );
  String fileOpDetailErrorCodes(String codes) =>
      _t('错误码 $codes', 'error code(s) $codes');
  String fileOpStillRunningCopy(int succeeded, int failed) {
    if (succeeded <= 0 && failed <= 0) {
      return _t(
        '复制任务仍在后台处理，请稍后刷新查看',
        'Copy is still running in the background; refresh later to check',
      );
    }
    if (failed > 0) {
      return _t(
        '已复制 $succeeded 项，$failed 项未完成，后台仍在处理剩余项目',
        'Copied $succeeded item(s); $failed not completed; the rest is still running in the background',
      );
    }
    return _t(
      '已复制 $succeeded 项，后台仍在处理剩余项目',
      'Copied $succeeded item(s); the rest is still running in the background',
    );
  }
  String fileOpStillRunningMove(int succeeded, int failed) {
    if (succeeded <= 0 && failed <= 0) {
      return _t(
        '移动任务仍在后台处理，请稍后刷新查看',
        'Move is still running in the background; refresh later to check',
      );
    }
    if (failed > 0) {
      return _t(
        '已移动 $succeeded 项，$failed 项未完成，后台仍在处理剩余项目',
        'Moved $succeeded item(s); $failed not completed; the rest is still running in the background',
      );
    }
    return _t(
      '已移动 $succeeded 项，后台仍在处理剩余项目',
      'Moved $succeeded item(s); the rest is still running in the background',
    );
  }

  // ---------------------------------------------------------------------------
  // Not found
  // ---------------------------------------------------------------------------
  String get notFoundTitle => _t('页面不存在', 'Page not found');
  String get notFoundBody => _t(
    '这个地址没有对应的页面，回到文件页继续吧。',
    'There is nothing at this address. Head back to your files.',
  );
}

class _AppStringsDelegate extends LocalizationsDelegate<AppStrings> {
  const _AppStringsDelegate();

  @override
  bool isSupported(Locale locale) =>
      locale.languageCode == 'zh' || locale.languageCode == 'en';

  @override
  Future<AppStrings> load(Locale locale) =>
      SynchronousFuture(AppStrings(locale));

  @override
  bool shouldReload(covariant LocalizationsDelegate<AppStrings> old) => false;
}
