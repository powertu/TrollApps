# iOS 16 / iPadOS 17 闪退修复说明

本工程独立重写了原 TrollApps 的 SwiftUI 实现。以下列出了在原仓库源码中定位到的崩溃/异常隐患，以及本工程的对应修复方式。

| # | 原仓库问题（位置） | 触发系统与表现 | 本工程修复 |
|---|---|---|---|
| 1 | `AppDetailsView.swift:28,98`、`DynamicButton.swift:28,112,150,158`、`AppCell.swift:16` 直接下标 `versions?[selectedVersionIndex]` / `versions?[0]` | iOS 16 / iPadOS 17：软件源刷新后 `versions` 变空或索引越界，`NSRangeException` 立即闪退 | 统一使用 `Array[safe:]` 安全下标；`AppDetailView` 监听 `versions.count` 自动重置选择；`AppVersion` 由 `availableVersions` 统一派生 |
| 2 | `QueueManagerView.swift:167` `KFImage(URL(string: queueItem.icon)!)` 强制解包 | iOS 16：软件源 `iconURL` 非法/含空格时崩溃 | `RemoteImage` 全链路可选 URL，失败显示占位图，零 `!` |
| 3 | `BottomSheet` 第三方库 + `.absoluteBottom` / 动态 `switchablePositions` / `.enableFloatingIPadSheet(false)` | iOS 16 键盘弹出、iPadOS 17 弹窗拖拽/旋转时 `UIPresentationController` 崩溃 | 移除 BottomSheet 依赖；iPhone 使用原生 `.sheet` + `.presentationDetents`，iPad 使用 `.fullScreenCover` |
| 4 | `SwipeActions` 第三方库 + `SwiftUIIntrospect` 直接修改 `UITabBar` | iPadOS 17 SwiftUI 布局失效与 TabBar 崩溃 | 移除全部第三方依赖；改用原生 `.swipeActions` 与标准 `TabView` |
| 5 | `QueueManagerView.swift:112-123` `addObserver(forName:...)` 返回的 token 未保存，`onDisappear` 仅调用 `removeObserver(self)` | iOS 16：观察者重复注册、闭包持有已释放对象导致崩溃 | 不再手动注册键盘观察者；原生 sheet 由系统管理键盘避让 |
| 6 | `RepoManager.swift:304-333` 并发 URLSession 回调中无锁 `results.append` / `errors.append` | iOS 16：Swift 数组并发写导致 `EXC_BAD_ACCESS` | `@MainActor AppState` + Swift 并发 `withTaskGroup`，所有 `@Published` 状态仅在主线程变更 |
| 7 | `RepoManager.swift:150-197` `DispatchGroup` 在 base64 解码失败分支未 `leave()` | iOS 16：添加分享码失败后永久卡死在「请稍候」弹窗 | 改为 `async/await` 直线流程，不存在 group 不平衡 |
| 8 | `Apps.swift:25,32,35,45,49` 大量 `as! [LSApplicationProxy]`、`as! UIImage`、`as! String`，以及 `UIImage._applicationIconImage` 直接调用 | iOS 16 / iPadOS 17：系统应用、iPad 分屏或图标 API 返回 nil 时崩溃 | `TSUtil.m` 使用 `NSClassFromString` + `respondsToSelector` + `NSInvocation` 安全调用，逐项可选解包并跳过异常条目 |
| 9 | `AlertManager.swift:37,54`、`SettingsView.swift:103` `UIApplication.shared.windows.first` | iPadOS 17 多窗口场景下取到错误 window 或 nil | `InstalledAppsService.keyWindow()` 通过 `connectedScenes` 获取当前场景 keyWindow |
| 10 | `SettingsView.swift:104-107` `while true { window.snapshotView(...) }` 主线程死循环模拟 Respring | iOS 16 看门狗超时强杀、界面假死 | 移除该危险操作；提供安全的缓存/源重置功能 |
| 11 | `ChangelogManager.swift:79,92`、`SettingsView.swift:191,266` 等 `as! String` 与 `URL(string: ...)!` | 缺少版本字段或 URL 异常时崩溃 | 全部改为 `??` 默认值与 `if let` |
| 12 | `RepoManager.swift:44-57` `apps: [Application]`、`iconURL: String` 非可选；单个字段异常导致整个源解析失败 | iOS 16：第三方源 JSON 版本不一导致源列表空白 | `Codable` 自定义容错解码，兼容 `screenshots`/`screenshotURLs`、`size` 字符串或数字，缺省字段使用安全默认值 |
| 13 | `DownloadManager.swift:44` `totalBytesExpectedToWrite` 为 0 时除零产生 `NaN` 进度 | 服务器未返回 Content-Length 时进度条异常 | 先校验 `> 0`，并钳制到 `0...1` |

## 3.2.1 新增崩溃修复（多订阅源 / 搜索 / 添加源）

| # | 根因 | 触发系统与表现 | 修复 |
|---|---|---|---|
| 1 | `RepoApp.id` 原为 `bundleIdentifier ?? name`，多个订阅源包含相同 Bundle ID 时 `ForEach` 出现重复 ID | iOS 16 / iPadOS 17：点击搜索、列表 diff 重算时 `NSInternalInconsistencyException` 闪退 | `RepoApp` 增加 `stableID`（由 `SourceService` 按 `源URL#索引` 分配），`id` 与 `Hashable` 均基于唯一 `stableID`；`SourceEntry`/`BrokenSource` 改用稳定 URL id；`FeaturedView` 分组按 offset 唯一标识；截图 URL 解码时去重 |
| 2 | `AppRow` 在 `ZStack` 中嵌入 `.opacity(0)` 的 `NavigationLink(value:) { EmptyView() }` | iOS 16：搜索列表重建时隐藏 NavigationLink 引发 SwiftUI 布局崩溃 | 改为 `NavigationLink` 与 `ActionButton` 兄弟布局，移除隐藏 EmptyView 链接 |
| 3 | `.searchable` + `NavigationStack` + 动态 `List` | iOS 16：点击搜索框弹出 `UISearchController` 时崩溃 | `BrowseView` 与 `SourceDetailView` 改用 `safeAreaInset(edge: .top)` 原生搜索栏，彻底避开系统搜索控制器 |
| 4 | `AddSourceView` 在 `Task` 中非主线程修改 `@State` 并调用 `dismiss()`；`Form` + `TextField` 嵌在外层 `NavigationStack` 的 `.sheet` 中 | iOS 16：输入/提交订阅源时主线程检查失败或 sheet 布局崩溃 | 改为自带 `NavigationStack` 的 `List`，`@MainActor` 提交方法 + `Task { @MainActor in }`，键盘/输入使用最小 modifier 组合 |
| 5 | `SourcesView` 编辑模式下 `List(selection:)` 与 `.swipeActions` 同时存在 | iOS 16：编辑模式切换时列表崩溃 | `sourceRow` 按 `editMode` 分支，仅非编辑模式附加 `.swipeActions` |

## 兼容性说明

- 最低部署版本：`iOS 16.0`（原生 `NavigationStack`、`AsyncImage`、`presentationDetents` 所需）。
- 支持设备：iPhone / iPad（`TARGETED_DEVICE_FAMILY = 1,2`），iPad 上所有弹窗使用全屏覆盖以规避 iPadOS 17 表单弹窗崩溃。
- 零第三方 SwiftPM 依赖：避免 CI 拉取依赖失败，也去除了引发崩溃的第三方展示层。
