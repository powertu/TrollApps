//
//  ActionButton.swift
//  Get / Open / Update / Queued button with safe state handling.
//

import SwiftUI

struct ActionButton: View {
    @EnvironmentObject var state: AppState

    let app: RepoApp
    let version: AppVersion
    var compact: Bool = false
    /// When selecting an explicit historical version in AppDetailView, allow installing/downgrading it.
    var allowInstallAnyVersion: Bool = false

    var body: some View {
        Group {
            if allowInstallAnyVersion {
                installVersionButton
            } else if state.isInstalled(app.bundleIdentifier) {
                switch state.updateStatus(for: app, version: version) {
                case .updateAvailable:
                    updateButton
                case .upToDate:
                    openButton
                case .olderVersion:
                    Text("已安装新版")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                case .notInstalled:
                    getButton
                }
            } else if state.hasQueuedItem(app.bundleIdentifier) {
                queuedButton
            } else {
                getButton
            }
        }
    }

    private var queuedButton: some View {
        Button {
            if let id = state.queue.first(where: { $0.bundleIdentifier == app.bundleIdentifier })?.id {
                state.removeQueueItem(id)
            }
        } label: {
            Text("队列中")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(.celadon)
        .disabled(state.isProcessingQueue)
    }

    private var openButton: some View {
        Button("打开") {
            if let bundleID = app.bundleIdentifier {
                state.openApp(bundleID)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(app.bundleIdentifier == Bundle.main.bundleIdentifier)
    }

    private var updateButton: some View {
        Button("更新") {
            guard let bundleID = app.bundleIdentifier else { return }
            if !state.isTrollStoreManaged(bundleID) {
                state.alert = AppAlert(title: "无法更新", message: "该应用不是由 TrollStore 安装的。")
            } else if bundleID == Bundle.main.bundleIdentifier {
                state.alert = AppAlert(title: "更新 TrollApps", message: "TrollApps 自身更新会关闭当前应用，请在应用详情页确认。")
            } else {
                Task { await state.enqueue(app: app, version: version) }
            }
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .tint(.celadon)
    }

    private var getButton: some View {
        Button("获取") {
            Task { await state.enqueue(app: app, version: version) }
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .tint(.celadon)
    }

    private var installVersionButton: some View {
        Group {
            if state.hasQueuedItem(app.bundleIdentifier) {
                queuedButton
            } else {
                let title = installVersionTitle
                Button(title) {
                    Task { await state.enqueue(app: app, version: version) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(title == "降级安装" ? .orange : .celadon)
            }
        }
    }

    private var installVersionTitle: String {
        guard let installed = state.installedVersion(for: app.bundleIdentifier) else { return "获取" }
        let candidate = version.version.isEmpty ? (app.version ?? "") : version.fullVersion
        let order = VersionCompare.compare(candidate, installed)
        if order > 0 { return "更新" }
        if order < 0 { return "降级安装" }
        return "重新安装"
    }
}
