//
//  InstalledView.swift
//  Installed TrollStore apps + batch update support.
//

import SwiftUI

struct InstalledView: View {
    @EnvironmentObject var state: AppState
    @State private var selection = Set<String>()
    @State private var editMode: EditMode = .inactive
    @State private var isChecking = false

    private var installed: [InstalledApp] {
        state.installedApps.filter { $0.isTrollStore }
    }

    private var candidatesByID: [String: UpdateCandidate] {
        Dictionary(uniqueKeysWithValues: state.updateCandidates.map { ($0.bundleIdentifier, $0) })
    }

    var body: some View {
        NavigationStack {
            Group {
                if installed.isEmpty {
                    ContentUnavailableCompatView(
                        title: "暂无 TrollStore 应用",
                        message: "由 TrollStore 安装的应用会显示在这里，并支持批量检查更新。"
                    )
                } else {
                    List(selection: $selection) {
                        ForEach(installed) { app in
                            installedRow(app)
                                .contextMenu {
                                    Button("打开") { state.openApp(app.id) }
                                        .disabled(app.id == Bundle.main.bundleIdentifier)
                                    if app.id != "com.opa334.TrollStore" && app.id != Bundle.main.bundleIdentifier {
                                        Button("卸载", role: .destructive) {
                                            Task { await state.uninstall(app: app) }
                                        }
                                    }
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    if app.id != "com.opa334.TrollStore" && app.id != Bundle.main.bundleIdentifier {
                                        Button(role: .destructive) {
                                            Task { await state.uninstall(app: app) }
                                        } label: {
                                            Label("卸载", systemImage: "trash")
                                        }
                                    }
                                }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("已安装")
            .environment(\.editMode, $editMode)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(editMode == .active ? "完成" : "选择") {
                        withAnimation { editMode = (editMode == .active) ? .inactive : .active }
                        if editMode == .active { selection.removeAll() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        if !selection.isEmpty {
                            Button("更新所选 (\(selection.count))") {
                                Task { await state.enqueueBatchUpdates(bundleIDs: selection) }
                                selection.removeAll()
                                editMode = .inactive
                            }
                        } else {
                            Button(isChecking ? "检查中" : "检查更新") {
                                isChecking = true
                                Task {
                                    await state.refresh()
                                    isChecking = false
                                    if state.updateCandidates.isEmpty {
                                        state.alert = AppAlert(title: "已是最新", message: "所有已安装应用均为最新版本。")
                                    }
                                }
                            }
                            .disabled(isChecking || state.isRefreshing)

                            Button("全部更新 (\(state.updateCandidates.count))") {
                                Task { await state.enqueueBatchUpdates() }
                            }
                            .disabled(state.updateCandidates.isEmpty || state.isProcessingQueue)
                        }
                    }
                }
            }
            .refreshable { await state.refresh() }
            .onDisappear { selection.removeAll() }
        }
    }

    @ViewBuilder
    private func installedRow(_ app: InstalledApp) -> some View {
        HStack(spacing: 10) {
            Group {
                if let icon = app.icon {
                    Image(uiImage: icon).resizable()
                } else {
                    ZStack {
                        Color(.tertiarySystemFill)
                        Image(systemName: "app.dashed").foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 46, height: 46)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(app.name)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    if let candidate = candidatesByID[app.id] {
                        Text("可更新 → \(candidate.availableVersion)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.pink, in: Capsule())
                        let rawOS = candidate.version.minOSVersion ?? candidate.app.minOSVersion
                        OSBadge(label: OSRequirement.label(for: rawOS),
                                satisfied: OSRequirement.isSatisfied(rawOS))
                    }
                }
                Text(app.id)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text("版本 \(app.version)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if editMode == .inactive {
                Button("打开") { state.openApp(app.id) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(app.id == Bundle.main.bundleIdentifier)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
