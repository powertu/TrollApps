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
