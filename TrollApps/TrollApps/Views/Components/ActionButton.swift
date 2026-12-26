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

    var body: some View {
        Group {
            if state.isInstalled(app.bundleIdentifier) {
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
                Button {
                    if let id = state.queue.first(where: { $0.bundleIdentifier == app.bundleIdentifier })?.id {
                        state.removeQueueItem(id)
                    }
                } label: {
                    Text("队列中")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.pink)
                .disabled(state.isProcessingQueue)
            } else {
                getButton
            }
        }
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
                state.enqueue(app: app, version: version)
            }
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .tint(.blue)
    }

    private var getButton: some View {
        Button("获取") {
            state.enqueue(app: app, version: version)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .tint(.blue)
    }
}
