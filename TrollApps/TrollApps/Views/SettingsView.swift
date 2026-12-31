//
//  SettingsView.swift
//  ScrollView-based settings (no Form / List on iOS 16).
//

import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                settingsSection("下载与软件源") {
                    Toggle("优先获取 .tipa 安装包", isOn: $state.preferTIPA)
                    Text("仅在加入下载队列后探测 .tipa，缺失时自动回退到 .ipa；同时检测最低系统版本。软件源浏览保持即时响应。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle("多线程加速下载", isOn: $state.accelerateDownloads)
                    Text("对支持 Range 的大安装包使用 4 路并行下载并自动合并；不支持时回退单流，不影响兼容性。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle("跳过下载确认", isOn: $state.skipInstallPrompt)
                    Toggle("紧凑软件源视图", isOn: $state.compactSources)
                    Button("立即刷新全部软件源") {
                        Task { await state.refresh() }
                    }
                    .disabled(state.isRefreshing)
                }

                settingsSection("维护") {
                    Button("清除下载缓存", role: .destructive) {
                        InstalledAppsService.clearTemporaryFiles()
                        SourceService.clearResolutionCache()
                        TipaRepoRegistry.shared.clear()
                        state.alert = AppAlert(title: "已清除", message: "临时安装缓存与探测缓存已清理；已下载的安装包请到浏览页右上角「下载管理」中删除。")
                    }
                    Text("已下载的安装包保存在浏览页右上角「下载管理」中，默认保留 \(DownloadedFilesService.retentionDays) 天，到期自动删除。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("重置为默认软件源", role: .destructive) {
                        state.resetSources()
                    }
                    Button("重新查看更新说明") {
                        state.activeSheet = .whatsNew
                    }
                }

                settingsSection("关于") {
                    HStack { Text("版本"); Spacer(); Text(state.appVersion).foregroundStyle(.secondary) }
                    HStack { Text("Bundle ID"); Spacer(); Text(Bundle.main.bundleIdentifier ?? "-").foregroundStyle(.secondary).font(.caption) }
                    Button("项目主页") {
                        if let url = URL(string: "https://github.com/TheResonanceTeam/TrollApps") {
                            openURL(url)
                        }
                    }
                    Text("本实现与 TrollApps 软件源格式及 trollapps:// URL Scheme 兼容，代码以 GPL-3.0 开源。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func settingsSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
            content()
        }
        .cardStyle()
    }
}
