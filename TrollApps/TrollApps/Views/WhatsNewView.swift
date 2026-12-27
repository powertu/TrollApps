//
//  WhatsNewView.swift
//

import SwiftUI

struct WhatsNewView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("3.2.1 崩溃修复与默认源") {
                    Label("修复多订阅源重复 Bundle ID 导致的搜索/列表闪退", systemImage: "checkmark.shield")
                    Label("修复添加软件源输入界面在 iOS 16 上的闪退", systemImage: "checkmark.shield")
                    Label("默认订阅源更新为 AltGallery 与 Sideload-Sources", systemImage: "shippingbox")
                }
                Section("3.2 静默安装对齐修复") {
                    Label("构建时注入 TrollStore entitlements（无需 Apple 证书），root persona 提权才能生效", systemImage: "key.fill")
                    Label("按上游方式经 SpringBoardFoundation 的 SBFApplication 定位 trollstorehelper", systemImage: "location.circle")
                    Label("安装包统一暂存至 /var/mobile/.TrollApps/tmp/<UUID>.ipa，与上游完全一致", systemImage: "folder")
                }
                Section("3.1 新功能与修复") {
                    Label("队列批量静默安装：直接调用 TrollStore root helper，不再跳转 TrollStore", systemImage: "bolt.fill")
                    Label("修复多订阅源下 .tipa 优先失效：刷新与入队双重探测，支持全部版本", systemImage: "doc.zipper")
                    Label("新增最低支持系统版本标签（iOS 16.0+），不兼容时橙色提示", systemImage: "iphone.badge.play")
                    Label("应用详情页可选同 Bundle ID 的全部历史版本，支持降级安装", systemImage: "clock.arrow.circlepath")
                }
                Section("3.0 新功能") {
                    Label("已安装应用批量更新：一键更新全部或勾选指定应用", systemImage: "arrow.triangle.2.circlepath")
                    Label("软件源更新优先选择 .tipa 安装包，缺失时自动回退 .ipa", systemImage: "doc.zipper")
                    Label("免签名 GitHub Actions 自动编译 IPA", systemImage: "hammer")
                }
                Section("稳定性修复") {
                    Label("修复版本列表越界导致的界面闪退", systemImage: "checkmark.shield")
                    Label("修复 iOS 16 / iPadOS 17 底部弹窗与标签栏崩溃", systemImage: "ipad")
                    Label("修复并发刷新软件源与强制解包引发的崩溃", systemImage: "checkmark.shield")
                }
            }
            .navigationTitle("更新说明")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("知道了") {
                        state.dismissWhatsNew()
                        dismiss()
                    }
                }
            }
        }
    }
}
