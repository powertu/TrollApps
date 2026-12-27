//
//  InstalledView.swift
//  App Store-style installed apps view: "App Updates" pinned at the top,
//  followed by the remaining installed apps. ScrollView + LazyVStack keeps
//  the iOS 16 crash-safe layout introduced in 3.2.2.
//

import SwiftUI

struct InstalledView: View {
    @EnvironmentObject var state: AppState
    @State private var selection = Set<String>()
    @State private var isEditing = false
    @State private var isChecking = false

    private var installed: [InstalledApp] {
        state.installedApps.filter { $0.isTrollStore }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var candidates: [String: UpdateCandidate] { state.updateCandidatesByBundleID }

    private var updatable: [UpdateCandidate] { state.updateCandidates }

    private var otherInstalled: [InstalledApp] {
        installed.filter { candidates[$0.id] == nil }
    }

    var body: some View {
        NavigationStack {
            Group {
                if installed.isEmpty {
                    ContentUnavailableCompatView(
                        title: "暂无 TrollStore 应用",
                        message: "由 TrollStore 安装的应用会显示在这里，并支持检查更新与批量更新。"
                    )
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            if !updatable.isEmpty {
                                updatesSection
                            }
                            otherSection
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 24)
                    }
                    .background(Color(.systemGroupedBackground))
                }
            }
            .navigationTitle("已安装")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(isEditing ? "完成" : "选择") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isEditing.toggle()
                            if !isEditing { selection.removeAll() }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        if isEditing && !selection.isEmpty {
                            Button("更新所选 (\(selection.count))") {
                                Task { await state.enqueueBatchUpdates(bundleIDs: selection) }
                                selection.removeAll()
                                isEditing = false
                            }
                            .font(.subheadline.weight(.semibold))
                        } else {
                            Button {
                                isChecking = true
                                Task {
                                    await state.refresh()
                                    isChecking = false
                                    if state.updateCandidates.isEmpty {
                                        state.alert = AppAlert(title: "已是最新", message: "所有已安装应用均为最新版本。")
                                    }
                                }
                            } label: {
                                if isChecking || state.isResolvingPackages {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                }
                            }
                            .disabled(isChecking || state.isRefreshing)
                        }
                    }
                }
            }
            .navigationDestination(for: RepoApp.self) { app in
                AppDetailView(app: app)
            }
            .refreshable { await state.refresh() }
            .onDisappear { selection.removeAll() }
        }
    }

    // MARK: - App Updates (pinned at top)

    private var updatesSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("APP 更新")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    Task { await state.enqueueBatchUpdates() }
                } label: {
                    Text("全部更新")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.blue)
                .disabled(state.isProcessingQueue || updatable.allSatisfy { $0.bundleIdentifier == Bundle.main.bundleIdentifier })
            }
            .padding(.horizontal, 4)
            .padding(.top, 18)
            .padding(.bottom, 8)

            VStack(spacing: 0) {
                ForEach(Array(updatable.enumerated()), id: \.element.id) { index, candidate in
                    updateRow(candidate)
                    if index < updatable.count - 1 {
                        Divider().padding(.leading, 72)
                    }
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func updateRow(_ candidate: UpdateCandidate) -> some View {
        let rawOS = candidate.version.minOSVersion ?? candidate.app.minOSVersion
        return HStack(spacing: 12) {
            NavigationLink(value: candidate.app) {
                HStack(spacing: 12) {
                    RemoteImage(urlString: candidate.app.iconURL, size: 56, cornerRadius: 13)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(candidate.displayName)
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text("\(candidate.installedVersion) → \(candidate.availableVersion)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            Text(candidate.format.displayName)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(candidate.format == .tipa ? Color.pink : Color.blue)
                            OSBadge(label: OSRequirement.label(for: rawOS),
                                    satisfied: OSRequirement.isSatisfied(rawOS))
                        }
                        if let notes = candidate.version.localizedDescription, !notes.isEmpty {
                            Text(notes.replacingOccurrences(of: "\n", with: " "))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                if candidate.bundleIdentifier == Bundle.main.bundleIdentifier {
                    state.alert = AppAlert(title: "更新 TrollApps", message: "TrollApps 自身更新会关闭当前应用，请在应用详情页确认。")
                } else {
                    Task { await state.enqueue(app: candidate.app, version: candidate.version) }
                }
            } label: {
                Text("更新")
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 62)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .tint(.blue)
            .disabled(state.isProcessingQueue)
            .padding(.trailing, 12)
        }
        .padding(.vertical, 10)
        .padding(.leading, 12)
    }

    // MARK: - Remaining installed apps

    private var otherSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("已安装应用")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(installed.count) 个")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
            .padding(.top, 22)
            .padding(.bottom, 8)

            if otherInstalled.isEmpty {
                Text("所有已安装应用均有可用更新")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 28)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(otherInstalled.enumerated()), id: \.element.id) { index, app in
                        installedRow(app)
                        if index < otherInstalled.count - 1 {
                            Divider().padding(.leading, 72)
                        }
                    }
                }
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private func installedRow(_ app: InstalledApp) -> some View {
        let canModify = app.id != "com.opa334.TrollStore" && app.id != Bundle.main.bundleIdentifier
        let selected = selection.contains(app.id)
        HStack(spacing: 12) {
            if isEditing {
                Button {
                    if selected { selection.remove(app.id) } else { selection.insert(app.id) }
                } label: {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.blue : Color.secondary)
                        .font(.title3)
                }
                .buttonStyle(.plain)
            }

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
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(app.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text("版本 \(app.version)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(app.id)
                    .font(.caption2)
                    .foregroundStyle(Color(.tertiaryLabel))
                    .lineLimit(1)
            }
            .contextMenu {
                Button("打开") { state.openApp(app.id) }
                    .disabled(app.id == Bundle.main.bundleIdentifier)
                if canModify {
                    Button("卸载", role: .destructive) {
                        Task { await state.uninstall(app: app) }
                    }
                }
            }

            Spacer(minLength: 8)

            if isEditing {
                if canModify {
                    Button(role: .destructive) {
                        Task { await state.uninstall(app: app) }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.red)
                    .padding(.trailing, 12)
                }
            } else {
                Button("打开") { state.openApp(app.id) }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(.blue)
                    .disabled(app.id == Bundle.main.bundleIdentifier)
                    .padding(.trailing, 12)
            }
        }
        .padding(.vertical, 9)
        .padding(.leading, 12)
    }
}
