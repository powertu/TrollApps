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

## 3.2.2 彻底移除 iOS 16 崩溃源（输入订阅源 / 搜索闪退）

3.2.1 只修复了重复 ID 与 `.searchable`，闪退仍然存在，说明根因在 **SwiftUI 的 `UICollectionViewDiffableDataSource` 与 `UIPresentationController`**，而非数据模型。3.2.2 做结构性重构：

| # | 根因 | 触发路径 | 修复 |
|---|---|---|---|
| 1 | iOS 16 `List` / `Form` 内部使用 `UICollectionViewDiffableDataSource`，当 `TextField` 位于 `List` 中或搜索输入实时改变 `List` 行数时，collection view 在快照更新与键盘/第一响应者切换之间触发 `NSInternalInconsistencyException: Invalid update: invalid number of items in section` | 输入订阅源、点击搜索并输入文字 | 全应用移除 `List` 与 `Form`：输入源、浏览、源详情、软件源列表、已安装、精选、队列、设置、更新说明全部改为 `ScrollView + LazyVStack`；搜索栏为普通 `VStack` 头部，不再使用 `.safeAreaInset` 或 `.searchable` |
| 2 | `RootView` 上同时挂载多个 `.sheet` / `.fullScreenCover`；iOS 16 在同一运行循环内出现两个 sheet 状态变化时抛出“Attempt to present … while … is already presenting” | 首次启动弹更新说明时添加源/打开队列、重置源等 | 引入 `AppSheet` 单一呈现协调器（`activeSheet`），所有弹窗由一个 `item` binding 驱动，物理上不可能双重呈现；去掉 `.presentationDetents` 自定义表单配置 |
| 3 | `List(selection:)` + `EditMode` + `.swipeActions` 在 iOS 16 切换编辑模式时插入/删除行导致 diff 崩溃 | 软件源/已安装页编辑模式 | 改为 `ScrollView + LazyVStack` + 显式勾选圆钮与删除按钮，彻底移除 `EditMode` 与 `swipeActions` |
| 4 | `Dictionary(uniqueKeysWithValues:)` 遇到重复 key 直接 `fatalError`；`sourceURLs` 来自旧版 UserDefaults 可能含重复地址 | 刷新、已安装页渲染 | 改为带去重的安全构造；`AppState.init()` 与 `addSource()` 对源地址去重 |
| 5 | `AppRow` 中 `NavigationLink` 依赖 `List` cell 复用与 `.buttonStyle(.plain)` | 搜索结果滚动/点击 | `NavigationLink` 改为 `LazyVStack` 卡片内布局，并限制截图数量为 6 张以降低 iOS 16 `AsyncImage` 内存压力 |

## 3.2.4 崩溃日志实证：IOKit GPU 用户客户端例外权限缺失（最终根因）

用户提供的真机崩溃日志 `TrollApps-2026-12-27-110756.ips`（iPhone 14,5 / iOS 16.1 / 3.2.3 build 323）显示：

```
Exception Type: EXC_BAD_ACCESS (SIGSEGV), KERN_INVALID_ADDRESS at 0x0000000000000000
Thread 0 Crashed (com.apple.main-thread):
  0  ???                     +0        <-- 空函数指针调用
  1  CoreImage               CI::GLContext::GLContext(...)
  3  CoreImage               +[CIContext(Internal) internalContextWithEAGLContext:options:]
  5  CoreImage               +[CIContext contextWithOptions:]
  6  CoreUI                  __38+[CUIShapeEffectStack sharedCIContext]_block_invoke
  9  CoreUI                  +[CUIShapeEffectStack sharedCIContext]
 10  CoreUI                  -[CUICatalog imageByStylingImage:stylePresetName:...]
 11  UIKitCore               -[UIImage _imageWithStylePresets:tintColor:traitCollection:]
 26  UIKitCore               -[UIImageView setImage:]
 30  TextInputUI             -[TUICandidateArrowButton layoutSubviews]
 42  UIKitCore               -[UIKeyboardCandidateController loadCandidateBar]
 55  UIKitCore               -[UITextField becomeFirstResponder]
 ...
 86  SwiftUI                 (UIApplicationMain)
```

结论：**崩溃完全发生在系统键盘候选栏（中文输入法候选词箭头按钮）渲染 SF Symbol 时，CoreUI 需要创建 CoreImage EAGL GPU 上下文，`CI::GLContext::init()` 因拿不到 GPU/IOSurface 用户客户端而解引用空指针**。与 SwiftUI 的 `List`/`Form`/`.searchable`/重复 ID 无关，这也解释了为什么 3.2.1/3.2.2 的列表重构无效。

与用户提供的「从静默安装成功开始出现闪退」时间线完全吻合：
- 3.2（commit `9134415`）首次在构建工作流中用 `ldid -S TrollApps/TrollApps/TrollApps.entitlements` 注入 `platform-application` + `com.apple.private.security.no-sandbox` 等权限，静默安装由此生效，同时也**首次让应用进入 platform-application 沙箱模式**。
- TrollStore 官方 README 明确说明：`platform-application` 会使沙箱某些部分变得更严格，必须为要访问的每个 IOKit user client class 添加例外权限。
- 对照 TrollStore 官方 `TrollStore/entitlements.plist`，其中带有：
  ```xml
  <key>com.apple.security.exception.iokit-user-client-class</key>
  <array>
      <string>AGXDeviceUserClient</string>
      <string>IOSurfaceRootUserClient</string>
  </array>
  ```
  而上游 `TheResonanceTeam/TrollApps/entitlements.plist` 与本工程 3.2～3.2.3 的 entitlements **恰好漏掉了这一项**，因此上游原仓库同样在 iOS 16 输入文本时闪退。

修复：在 `TrollApps/TrollApps/TrollApps.entitlements` 中补回 `com.apple.security.exception.iokit-user-client-class`，包含 `AGXDeviceUserClient`、`IOSurfaceRootUserClient`（TrollStore 官方两项）以及旧设备的 `IOGPU`、`IOGPUMetalDeviceUserClient`。`persona-mgmt`、`platform-application`、`no-sandbox` 等静默安装必需权限全部保留，构建时仍由 `ldid -S` 写入 Mach-O，不经 Apple 签名。

## 3.2.3 排除项：SpringBoardFoundation 静态链接

3.2.2 已移除全部 `List`/`Form`/`.searchable`/`safeAreaInset`，闪退仍存在，说明崩溃并不来自 SwiftUI 列表 diff。对照「3.2 静默安装成功后开始闪退」，3.2 另一项在应用整个生命周期持续生效的改动是新增 `SpringBoardFoundation.tbd` 静态链接：

- 实测已编译 Mach-O 的 `LC_LOAD_DYLIB` 首项即 `/System/Library/PrivateFrameworks/SpringBoardFoundation.framework/SpringBoardFoundation` —— 每次启动就加载 SpringBoard 专属私有框架。
- 3.2.3 从工程移除该静态链接，桥接头删除 `@interface SBFApplication`，改为按需 `dlopen` + `NSInvocation` 动态调用，常规启动不再加载该私有框架，静默安装链路不受影响。
- 3.2.4 的崩溃日志进一步证实：真正的崩溃点是缺少 IOKit 例外权限，而非该框架。

## 3.7.1 修复 iOS 16.1 启动数秒后 SIGABRT（TaskGroup::offer）

崩溃日志 `TrollApps-2026-12-28-215713.ips`（3.7.0 / build 370，iPhone OS 16.1 20B82）：

```
Exception Type: EXC_CRASH (SIGABRT), abort() called
Triggered by Thread: 4
std::__1::__throw_system_error(int, char const*)
std::__1::mutex::lock()
swift::TaskGroup::offer(swift::AsyncTask*, swift::AsyncContext*)
swift::AsyncTask::completeFuture(swift::AsyncContext*)
```

同时 Thread 1 停留在 `SourceService.fetchSourceRaw(url:)` 的快照写入，Thread 0 正处于 SwiftUI AttributeGraph 更新——即启动后软件源并发刷新即将完成、任务组收尾的瞬间。

根因：iOS 16.1 搭载 Swift 5.7 并发运行时，`withTaskGroup` 在子任务收尾或任务组被取消时存在竞态，子任务调用 `TaskGroup::offer` 时对已销毁/损坏的组内互斥锁加锁，抛出 `std::system_error` 导致 `std::terminate` → `abort`。旧表第 6 项曾用 `withTaskGroup` 替代 DispatchGroup，在 iOS 16.1 上反而引入了这一崩溃。

修复（3.7.1）：
- `AppState.refresh()`：移除 `withTaskGroup` 与「迭代中动态 addTask」，改为**每批 3 路的 `Task.detached` + 显式 `await task.value`** 有界并发，全程不存在任务组对象。
- `SourceService.resolveVersions()`：同样改为每批 4 路 detached 任务显式等待。
- `RootView` 首启刷新改为脱离视图任务生命周期的 `Task.detached`，避免 SwiftUI 在 tab / sheet 变化时取消刷新触发任务组收尾竞态。
- 源 JSON 快照落盘由 `Task.detached` 改为 `DispatchQueue.global(qos: .utility)`，降低并发运行时的任务数量。

## 3.7.2 修复 iOS 16.1 String 悬垂导致的 EXC_BAD_ACCESS

崩溃日志 `TrollApps-2026-12-28-221242.ips`（3.7.1 / build 371，iPhone OS 16.1 20B82，启动约 4.3 秒后）：

```
Exception Type: EXC_BAD_ACCESS (SIGSEGV), KERN_INVALID_ADDRESS at 0x0000000000000018
Triggered by Thread: 0
_StringObject.getSharedUTF8Start()
_StringGutsSlice._fastNFCCheck(_:_:)
_StringGutsSlice._normalizedHash(into:)
specialized __RawDictionaryStorage.find<A>(_)
AppState.refresh()
```

3.7.1 虽然去掉了 `withTaskGroup`，但仍用 `Task.detached` 并发抓取软件源并让 `(String, Repo?)` 元组跨任务边界返回。iOS 16.1 的 Swift 5.7 运行时在处理跨并发任务边界的 `String` 引用计数时存在内存损坏，导致主线程随后用 `url` 作为字典键时读到已释放的 `_StringObject`。

修复（3.7.2）：
- `AppState.refresh()` 改为**顺序 `async/await`**，不再创建子任务，也不再将 URL 字符串跨任务返回；改为逐源增量发布 `sources`。
- `SourceService.resolveVersions()` 改为顺序执行；`CacheStore.schedulePersist()` 改为纯 GCD 延迟落盘（带写代次校验），不再把含字符串键的 `Snapshot` 放进 `Task`。

## 如何找到对应崩溃日志（关键字）

1. 设备「设置 → 隐私与安全性 → 分析与改进 → 分析数据」。
2. 只取文件名以 **`TrollApps-`** 开头、以 **`.ips`** 结尾的条目（例如 `TrollApps-2026-12-27_103000.ips`）；忽略 `JetsamEvent-`（内存不足）、`Symptom-`、`Analytics-`、`SysDiagnose` 等。
3. 打开后重点看 `Exception Type`、`Exception Subtype`、`Termination Reason`、`Triggered by Thread` 与 `Thread 0 Crashed` 前 30 行。
4. 检索关键字：`CI::GLContext`、`CUIShapeEffectStack`、`CIContext contextWithOptions`、`TUICandidateArrowButton`、`UIKeyboardCandidateController`、`TextInputUI`、`_imageWithStylePresets`、`EXC_BAD_ACCESS`、`SIGSEGV`、`SpringBoardFoundation`、`SBFApplication`、`dlopen`、`TASpawnRoot`、`posix_spawn`、`TAAllInstalledBundleURLs`、`NSInternalInconsistencyException`、`SIGABRT`、`TaskGroup::offer`、`mutex::lock`、`__throw_system_error`、`_StringObject.getSharedUTF8Start`、`_StringGutsSlice._normalizedHash`、`__RawDictionaryStorage.find`、`EXC_BAD_ACCESS`、`CODESIGNING`、`SwiftUI`、`UICollectionView`、`UIKeyboard`、`UIPresentationController`。

## 兼容性说明

- 最低部署版本：`iOS 16.0`（原生 `NavigationStack`、`AsyncImage`、`presentationDetents` 所需）。
- 支持设备：iPhone / iPad（`TARGETED_DEVICE_FAMILY = 1,2`），iPad 上所有弹窗使用全屏覆盖以规避 iPadOS 17 表单弹窗崩溃。
- 零第三方 SwiftPM 依赖：避免 CI 拉取依赖失败，也去除了引发崩溃的第三方展示层。
