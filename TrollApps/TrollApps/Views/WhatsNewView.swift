//
//  WhatsNewView.swift
//

import SwiftUI

struct WhatsNewView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    section("3.12.0 性能与安全加固") {
                        Label("搜索改为预构建索引并缓存上次查询结果：所有应用的名称、Bundle ID、开发者与副标题只做一次归一化与分词，输入时只对查询词打分，匹配与排序规则保持不变", systemImage: "magnifyingglass")
                        Label("图标与截图改用自建图片管线：内存缓存解码后的缩略图、同一地址并发请求去重、按显示像素降采样，滚动列表不再反复下载与解码原图", systemImage: "photo.on.rectangle.angled")
                        Label("缓存可更新列表映射、订阅源排序与详情页历史版本，详情页版本列表一次计算完成，减少视图刷新时的重复计算", systemImage: "bolt.fill")
                        Label("下载完成后校验安装包：必须为合法 ZIP 结构且包含 Payload/ 目录，拒绝错误页面、截断文件与伪装包；安装包大小上限 4 GB", systemImage: "checkmark.shield")
                        Label("软件源、安装包探测与下载仅允许 HTTPS；下载重定向若试图降级到 HTTP 会被拦截", systemImage: "lock.shield")
                        Label("安全加固：限制软件源 JSON（32 MB）与图片体积；下载管理索引的文件名增加路径穿越校验；安装暂存目录权限收紧为 0700", systemImage: "lock")
                    }
                    section("3.11.0 搜索重写、构建号更新检测与下载管理") {
                        Label("重写搜索：统一不区分大小写，仅匹配应用名、Bundle ID、开发者与副标题；移除易误伤的子序列与描述匹配，收紧拼写容错并修复编辑距离越界导致的无关结果", systemImage: "magnifyingglass")
                        Label("搜索排序按匹配质量（完全匹配 > 前缀 > 单词前缀 > 子串 > 缩写 > 容错）与字段权重综合评分，同分按名称排序", systemImage: "arrow.up.arrow.down")
                        Label("更新检测支持小括号构建号：解析源里的 buildVersion 字段（如 Reza 的 13.5 (34676)），并与已安装应用的 CFBundleVersion 比较，构建号变动也会提示更新", systemImage: "number")
                        Label("浏览页右上角新增「下载管理」：半屏展示已下载安装包，右滑删除、点击弹出系统分享，下载文件保存在应用文档目录", systemImage: "arrow.down.circle")
                        Label("已下载文件默认保留 30 天，到期自动删除；启动、回到前台与打开下载管理时都会清理过期文件与残留临时文件", systemImage: "clock.arrow.circlepath")
                    }
                    section("3.10.0 并发下载与进度条修复") {
                        Label("修复下载进度条中途左右横跳：分段下载改用文件总大小计算进度，不再累加各分段陆续上报的大小；进度按任务单调递增，Range 回退单流或回调乱序都不会让进度倒退", systemImage: "chart.line.uptrend.xyaxis")
                        Label("底部整体进度在下载完成、等待安装期间保持完成状态，不再突然回落；多个下载任务的进度与速度各自独立显示", systemImage: "arrow.up.arrow.down")
                        Label("安装队列最多 3 个下载任务并发下载，下载槽位完成后立即释放给下一项；安装与卸载仍串行执行，避免 TrollStore 安装冲突", systemImage: "square.stack.3d.down.right")
                        Label("队列底部栏与小横条汇总显示并发下载数量与合计速度", systemImage: "gauge.with.dots.needle.67percent")
                    }
                    section("3.9.0 小版本更新识别、TIPA 仓库记录与自动收起") {
                        Label("修复订阅源只识别大版本更新：更新检测改为取全部版本中语义版本号最大的一个，不再依赖软件源版本数组顺序或过期的顶层 version 字段（如 1.0 → 1.0.2 的小版本更新现在可正常识别）", systemImage: "arrow.triangle.2.circlepath")
                        Label("版本比较兼容 v 前缀与数字分段，1.0.10 正确大于 1.0.9", systemImage: "checkmark.circle")
                        Label("记录已确认提供 .tipa 安装包的仓库名与 .ipa → .tipa 命名规则；同一仓库只筛查一次，后续版本直接按记录匹配，不再重复网络探测", systemImage: "internaldrive")
                        Label("提供 .tipa 安装包的仓库跳过最低系统版本检查：队列项不再显示系统版本徽章与提示", systemImage: "iphone.badge.play")
                        Label("安装队列处理完毕后半屏面板自动收起为小横条，无需手动下滑；再次点击小横条仍可重新呼出", systemImage: "rectangle.bottomthird.inset.filled")
                        Label("从本版本起，推送 v* 标签构建的 .tipa 会自动发布到 GitHub Releases", systemImage: "shippingbox")
                    }
                    section("3.8.0 队列半屏面板与界面流畅性") {
                        Label("下载队列改为自绘底部面板，默认半屏显示；拖动顶部小横条上滑展开、下滑收起到半屏，再下滑最小化为 Tab 栏上方的小横条（点击小横条或上滑可重新呼出）", systemImage: "rectangle.bottomthird.inset.filled")
                        Label("下载进度从 AppState 拆分到独立的 QueueProgressStore，只刷新下载行、底部进度栏与小横条，不再带动整个界面重绘", systemImage: "bolt.fill")
                        Label("点击更新入队改为整批一次提交，TIPA 探测结果合并落库；应用合并列表、可更新列表与已安装排序全部按需缓存", systemImage: "square.stack.3d.down.right")
                        Label("队列面板使用单个轻量弹簧动画呈现与关闭，不再依赖 UIKit Sheet，打开与关闭更跟手", systemImage: "sparkles")
                    }
                    section("3.7.2 修复 iOS 16.1 字符串内存损坏闪退") {
                        Label("彻底移除软件源刷新中的子任务并发：改为顺序 async/await，字符串不再跨并发任务边界传递，消除 String 缓冲悬垂导致的 EXC_BAD_ACCESS", systemImage: "exclamationmark.octagon")
                        Label("缓存快照落盘与 TIPA 解析也改为纯 GCD / 顺序执行，避免 Swift 5.7 并发运行时的内存竞态", systemImage: "checkmark.shield")
                        Label("软件源逐源增量展示，首源加载完成即刻呈现", systemImage: "shippingbox")
                    }
                    section("3.7.1 修复 iOS 16.1 启动后闪退") {
                        Label("彻底移除 Swift withTaskGroup：iOS 16.1 的 Swift 5.7 并发运行时在任务组收尾时会在 TaskGroup::offer 触发互斥锁异常并 abort", systemImage: "exclamationmark.octagon")
                        Label("软件源刷新改为显式等待的有界并发任务（批量 3 路），启动刷新脱离视图任务生命周期，避免被 SwiftUI 取消打断", systemImage: "arrow.triangle.2.circlepath")
                        Label("源 JSON 快照落盘改用后台串行队列，降低并发运行时压力；TIPA 解析同样去除任务组", systemImage: "checkmark.shield")
                    }
                    section("3.7.0 应用合并、模糊搜索与队列小横条") {
                        Label("浏览页按 Bundle ID 合并多个软件源收录的同一应用，汇总全部历史版本与图标、截图、描述等元数据", systemImage: "square.stack.3d.down.right")
                        Label("模糊搜索：支持空格分词、缩写子序列、拼写容错与中文关键词，并按相关度排序", systemImage: "magnifyingglass")
                        Label("最低系统版本仅作橙色提示，不再阻断下载与安装，也不影响失败重试", systemImage: "iphone.badge.play")
                        Label("安装或卸载成功的任务自动从下载队列移除", systemImage: "checkmark.circle")
                        Label("队列弹窗下滑收起后会在 Tab 栏上方保留小横条，点击或上滑即可重新呼出队列", systemImage: "rectangle.bottomthird.inset.filled")
                    }
                    section("3.6.0 下载速度、加速与失败重试") {
                        Label("下载队列实时显示下载速度（MB/s / KB/s）、已下载大小与总大小，底部栏显示整体速度", systemImage: "gauge.with.dots.needle.67percent")
                        Label("多线程加速下载：对支持 Range 的 6 MB 以上安装包启用 4 路并行下载并自动合并，不支持时自动回退单流", systemImage: "bolt.fill")
                        Label("失败项提供「重试」按钮，底部栏提供「重试失败」一键重试；重试会重新检测 TIPA 与系统版本", systemImage: "arrow.clockwise")
                        Label("设置中新增「多线程加速下载」开关，可随时关闭", systemImage: "gearshape")
                    }
                    section("3.5.1 底部导航栏点击修复") {
                        Label("移除根视图的全局点击手势，避免与 iOS 16 原生 UITabBar 争抢触摸事件导致底部 tab 点击无反应", systemImage: "rectangle.bottomthird.inset.filled")
                        Label("键盘收起继续由各页面「收起键盘 / 完成」按钮、滚动下拉、提交与切换 tab 触发", systemImage: "keyboard.chevron.compact.down")
                    }
                    section("3.5.0 键盘收起与软件源刷新修复") {
                        Label("修复软件内键盘无法收起：新增显式「收起键盘 / 完成」按钮，滚动、提交、切换 tab 或关闭弹窗均自动收起", systemImage: "keyboard.chevron.compact.down")
                        Label("软件源不做有效性检测，不再隐藏或隔离加载失败的源；全部订阅源始终显示，可随时重试或删除", systemImage: "shippingbox")
                        Label("修复默认软件源无法刷新：解决 ETag 304 与本地快照缺失造成的死循环，放宽 Accept 头并将超时提高至 25 秒", systemImage: "arrow.clockwise")
                        Label("容错解码源 JSON，兼容可选字段类型差异；刷新失败时回退上次成功快照", systemImage: "checkmark.shield")
                    }
                    section("3.4.0 底部导航与订阅源重写") {
                        Label("删除「精选」tab，底部顺序调整为：已安装、软件源、浏览、设置", systemImage: "rectangle.bottomthird.inset.filled")
                        Label("订阅源界面按 sign.lc 风格重写：青瓷一色、极简卡片、快速添加与批量粘贴导入", systemImage: "shippingbox")
                        Label("新增 GitHub 仓库 / Releases 页面直接作为订阅源，自动聚合 .ipa / .tipa 资产与历史版本", systemImage: "link.badge.plus")
                        Label("TIPA 筛选与最低系统版本检测仅在加入下载队列后触发，浏览与刷新保持即时", systemImage: "bolt.fill")
                    }
                    section("3.3.1 首次启动与软件源刷新优化") {
                        Label("软件源刷新只下载并展示 JSON，TIPA 探测改为后台有预算执行，首屏秒开", systemImage: "bolt.fill")
                        Label("探测结果持久化缓存（24 小时），再次打开无需重复上千次网络探测", systemImage: "internaldrive")
                        Label("GitHub Release API 增加配额与 403/429 熔断，消除匿名限流导致的刷新异常", systemImage: "checkmark.shield")
                        Label("软件源 JSON 增加本地快照兜底，网络抖动时仍能显示上次成功的内容", systemImage: "wifi.exclamationmark")
                        Label("已安装应用图标分批加载，避免首次启动阻塞主线程", systemImage: "app.badge.checkmark")
                    }
                    section("3.3.0 界面与队列流畅性优化") {
                        Label("已安装页面改为 App Store 风格，可更新应用置顶显示并提供「全部更新」", systemImage: "app.badge.checkmark")
                        Label("点击获取/更新立即入队并打开队列，TIPA 探测改为后台并行升级，不再等待网络", systemImage: "bolt.fill")
                        Label("队列新增阶段动画、整体进度条与进度节流，安装状态更清晰", systemImage: "arrow.triangle.2.circlepath")
                        Label("增强 TIPA 优先：兼容更多源字段、GitHub Release 同名资源探测与断网容错", systemImage: "doc.zipper")
                    }
                    section("3.2.4 输入订阅源 / 搜索闪退最终修复") {
                        Label("补回 TrollStore 官方所需的 GPU / IOSurface IOKit 例外权限，修复键盘候选栏渲染时 CoreImage 空指针崩溃", systemImage: "checkmark.shield")
                        Label("保留全部静默安装 entitlements 与 .tipa 输出格式", systemImage: "bolt.fill")
                    }
                    section("3.2.3 静默安装引入的闪退根因修复") {
                        Label("移除启动时对 SpringBoardFoundation 私有框架的静态链接，避免其干扰 iOS 16 的文本输入与搜索界面", systemImage: "checkmark.shield")
                        Label("保留 TrollStore entitlements 与静默安装链路：优先标准路径 /Applications/TrollStore.app，SBFApplication 降级为按需动态加载", systemImage: "bolt.fill")
                        Label("编译产物继续统一为 .tipa 后缀", systemImage: "doc.zipper")
                    }
                    section("3.2.2 闪退根因修复与 .tipa 输出") {
                        Label("移除列表与输入框共存的 iOS 16 崩溃路径，搜索与添加软件源改用无 List 布局", systemImage: "checkmark.shield")
                        Label("全应用统一单 Sheet 呈现，消除多弹窗叠加导致的 UIPresentationController 崩溃", systemImage: "checkmark.shield")
                        Label("消除重复源与重复 Bundle ID 引发的字典/列表陷阱", systemImage: "checkmark.shield")
                        Label("编译产物统一为 .tipa 后缀", systemImage: "doc.zipper")
                    }
                    section("3.2.1 崩溃修复与默认源") {
                        Label("修复多订阅源重复 Bundle ID 导致的搜索/列表闪退", systemImage: "checkmark.shield")
                        Label("修复添加软件源输入界面在 iOS 16 上的闪退", systemImage: "checkmark.shield")
                        Label("默认订阅源更新为 AltGallery 与 Sideload-Sources", systemImage: "shippingbox")
                    }
                    section("3.2 静默安装对齐修复") {
                        Label("构建时注入 TrollStore entitlements（无需 Apple 证书），root persona 提权才能生效", systemImage: "key.fill")
                        Label("按上游方式经 SpringBoardFoundation 的 SBFApplication 定位 trollstorehelper", systemImage: "location.circle")
                        Label("安装包统一暂存至 /var/mobile/.TrollApps/tmp/<UUID>.ipa，与上游完全一致", systemImage: "folder")
                    }
                    section("3.1 新功能与修复") {
                        Label("队列批量静默安装：直接调用 TrollStore root helper，不再跳转 TrollStore", systemImage: "bolt.fill")
                        Label("修复多订阅源下 .tipa 优先失效：刷新与入队双重探测，支持全部版本", systemImage: "doc.zipper")
                        Label("新增最低支持系统版本标签（iOS 16.0+），不兼容时橙色提示", systemImage: "iphone.badge.play")
                        Label("应用详情页可选同 Bundle ID 的全部历史版本，支持降级安装", systemImage: "clock.arrow.circlepath")
                    }
                    section("3.0 新功能") {
                        Label("已安装应用批量更新：一键更新全部或勾选指定应用", systemImage: "arrow.triangle.2.circlepath")
                        Label("软件源更新优先选择 .tipa 安装包，缺失时自动回退 .ipa", systemImage: "doc.zipper")
                        Label("免签名 GitHub Actions 自动编译", systemImage: "hammer")
                    }
                }
                .padding(12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("更新说明")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("知道了") {
                        state.dismissWhatsNew()
                    }
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            content()
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .cardStyle()
    }
}
