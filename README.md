# TrollApps（独立重写版）

面向 TrollStore 的 iOS 第三方应用商店，功能与 [TheResonanceTeam/TrollApps](https://github.com/TheResonanceTeam/TrollApps) 对齐，并针对 iOS 16 / iPadOS 17 的已知闪退、`.tipa` 优先下载与已安装应用批量更新做了增强。

## 功能

- **订阅源（sign.lc 风格）**：青瓷一色、极简卡片、快速添加与批量粘贴导入；支持 JSON 地址、GitHub 仓库 / Releases 页面、`repo[Base64]` 分享码与 `trollapps://add?url=`；不做有效性检测、不隐藏无效源，所有订阅源始终可见，支持一键导出全部分享码。
- **键盘收起**：输入框提供「收起键盘 / 完成」按钮，滚动、提交、切换 tab 或关闭弹窗时自动收起第一响应者；不在根视图挂载全局点击手势，避免影响原生底部 TabBar 点击。
- 底部导航：已安装（带更新角标）、软件源、浏览、设置。已删除「精选」tab。
- 应用浏览：按 Bundle ID 合并多源重复应用、汇总历史版本；模糊搜索（分词、缩写、拼写容错、中文关键词）按相关度排序；应用详情与历史版本选择。
- **队列静默安装与下载加速**：通过 TrollStore root helper（`spawnRoot` + `trollstorehelper install`）逐项静默下载安装，不跳转 TrollStore；队列实时显示速度、已下载/总大小与整体进度；支持卸载、失败项「重试」与「重试全部失败」，安装成功的任务自动从队列移除；对支持 Range 的 6 MB 以上安装包启用 4 路并行下载并自动合并，不支持或失败时回退单流（设置中可关闭加速）。
- **搜索**：不区分大小写的相关度搜索，仅匹配应用名 / Bundle ID / 开发者 / 副标题，支持前缀、单词前缀、子串、词首缩写与 4 字符以上的拼写容错；结果按匹配质量与字段权重排序，同分按名称排序。目录变化时一次性构建归一化搜索索引并缓存上次查询结果，输入时只对查询词打分，匹配与排序规则不变。
- **性能优化（3.12.0）**：图标与截图使用自建图片管线（`ImagePipeline`）：内存缓存解码后的缩略图、同一地址并发请求去重、按显示像素降采样，滚动列表不再反复下载与解码原图；缓存可更新应用映射、订阅源排序与详情页历史版本列表，减少视图刷新时的重复计算。
- **安全校验（3.12.0）**：下载完成后校验安装包结构（ZIP 头、`Payload/` 目录与大小上限 4 GB），拒绝错误页面、截断文件与伪装包；软件源、安装包探测与下载仅允许 HTTPS，并拦截降级到 HTTP 的重定向；限制软件源 JSON（32 MB）与图片体积；下载索引文件名做路径穿越校验；安装暂存目录权限收紧为 0700；root helper 调用修复 `waitpid` 被信号打断与空 `UTF8String` 保护。
- **构建号更新检测**：解析软件源的 `buildVersion` 字段（如 `13.5 (34676)`），与已安装应用的 `CFBundleVersion` 对比，同版本号下的构建号更新也能识别；源未提供构建号时不会误报。
- **下载管理**：浏览页右上角入口以半屏面板列出已下载安装包，右滑删除、点击分享（系统分享面板）；文件保存在应用文档目录，默认保留 30 天并自动清理过期与残留文件。
- **三路并发下载与稳定进度**：下载队列最多同时下载 3 个安装包（安装阶段仍串行，避免 TrollStore 安装冲突）；分段下载以 HEAD 探测到的文件总大小作为分母，并对每个任务的进度做单调递增钳制，Range 回退单流或回调乱序时进度条不再左右横跳；底部整体进度在下载完成待安装阶段保持为 1，不会回退。
- **队列常驻小横条与半屏面板**：下载队列以自绘底部面板呈现，默认半屏；拖动面板顶部小横条上滑展开为全屏、下滑收起到半屏，半屏再下滑则最小化。队列处理完毕后面板自动收起为小横条，无需手动滑动；队列未结束时 Tab 栏上方常驻小横条，点击或上滑重新呼出（长上滑直接展开）。下载进度由独立的 `QueueProgressStore` 发布，只刷新下载行 / 底部进度栏 / 小横条；应用合并、可更新列表与已安装排序按需缓存，打开与关闭队列不再卡顿。
- **.tipa 优先（仅入队后检测）**：兼容显式 tipa 字段、GitHub Release 同名 `.tipa` 资源与文件名变体探测；软件源刷新不发起网络探测，加入下载队列后并行解析，缺失时回退 `.ipa`，下载阶段再次兜底。首次确认某仓库提供 `.tipa` 后记录仓库名与 `.ipa → .tipa` 命名规则：同一仓库只筛查一次，后续版本直接按记录匹配，不再重复探测。
- **已安装应用（App Store 风格）**：可更新应用置顶显示并提供「全部更新」，其余已安装应用按名称分组；支持检查更新、批量更新与选择模式。
- **更新检测**：按语义版本号比较全部可用版本并取最大值来检测更新，不依赖软件源版本数组顺序或顶层 `version` 字段，可正确识别 `1.0 → 1.0.2` 等小版本更新；支持 `v` 前缀与多位数字分段。
- **最低系统版本检测（仅入队后触发）**：加入队列后检查 `minOSVersion`，在队列项显示 `iOS xx+` 徽章；低于要求时橙色提示但仍正常尝试安装，不阻断下载与重试。已记录提供 `.tipa` 包的仓库跳过最低系统版本检查。
- **历史版本可选**：应用详情聚合同一 Bundle ID 的全部历史版本（含来源软件源），支持选择并降级安装。
- GitHub Actions 自动编译并注入 TrollStore entitlements（无需 Apple 证书或描述文件）。
- 默认订阅源：`https://raw.githubusercontent.com/bebound/AltGallery/master/all-apps.json` 与 `https://kb01111.github.io/Sideload-Sources/source.json`（旧版默认源会自动迁移，自定义源不受影响）。

## 构建（无需 Mac、无需签名证书）

把本仓库推送到 GitHub 后，`.github/workflows/build.yml` 会在 GitHub 托管的 macOS 运行器上执行 `xcodebuild`：

```
xcodebuild -project TrollApps/TrollApps.xcodeproj -scheme TrollApps \
  -configuration Release -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="" clean build
```

随后把 `TrollApps.app` 打包为 `Payload/`，用 `ldid -S TrollApps/TrollApps/TrollApps.entitlements` 把权限写入 Mach-O，再压缩成 `TrollApps-unsigned.tipa`（统一 `.tipa` 后缀），作为 Actions Artifact 提供下载；推送 `v*` 标签时会自动附带到 GitHub Release。

> 说明：iOS 应用的编译必须使用 macOS + Xcode（苹果工具链限制），但**不需要你本机有 Mac**，使用 GitHub 免费的托管 macOS 运行器即可。整个流程**不使用任何 Apple 签名证书、描述文件，也不调用 `codesign`**。但与原仓库 `build.command` 相同，必须用 `ldid -S` 把 `TrollApps.entitlements` 以伪签名形式嵌入可执行文件——这是 `com.apple.private.persona-mgmt` 生效、`posix_spawn` 得以提权到 root 并调用 `trollstorehelper install` 的必要条件。包内无 `_CodeSignature` 目录、无 `embedded.mobileprovision`，可直接用 TrollStore 安装。原因与逐项对照见 [静默安装审核报告](docs/SILENT_INSTALL.md)。

## 运行环境要求

- iOS 16.0 及以上，已安装最新版 TrollStore（需具备 root helper / 持久化权限）。安装过程完全静默，不需要开启 TrollStore URL Scheme；`trollapps://add?url=` 仍可用于添加软件源。
- 设备需为 TrollStore 1.0 / 2.0 兼容设备。

## 目录结构

```
TrollApps/
  TrollApps.xcodeproj/          # Xcode 工程（零 SwiftPM 依赖）
  TrollApps/
    Models/                     # 容错 JSON 模型、队列与更新模型
    Services/                   # 源解析、.tipa 探测、下载、TrollStore 安装
    Managers/AppState.swift     # @MainActor 全局状态
    Views/                      # 原生 SwiftUI 页面与组件
    Bridging/                   # spawnRoot 与 LaunchServices 安全桥接
    SpringBoardFoundation.tbd   # SBFApplication 按需动态加载存根（不参与启动链接）
    TrollApps.entitlements      # TrollStore 权限（由 ldid 伪签名嵌入）
.github/workflows/build.yml     # 免 Apple 证书 IPA 自动构建
scripts/generate_xcodeproj.py   # 重新生成 pbxproj 的脚本
docs/CRASH_FIXES.md             # iOS 16 / iPadOS 17 崩溃修复对照表
docs/SOURCE_FORMAT.md           # 软件源 JSON 与 .tipa 优先规则
```

## 许可

GPL-3.0，与上游项目保持一致。图标资源取自上游仓库 `assets/ResonanceStoreIcon.png`。
