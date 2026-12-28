//
//  SourcesView.swift
//  LCSign-inspired subscription management.
//  Single celadon accent, quiet paper-like cards, one-tap import and clear
//  source list. All subscribed sources stay visible — no validity screening
//  or hiding. iOS 16 safe: ScrollView + LazyVStack (no List / Form /
//  .searchable / .swipeActions).
//

import SwiftUI

struct SourcesView: View {
    @EnvironmentObject var state: AppState
    @State private var selection = Set<String>()
    @State private var isEditing = false
    @State private var quickInput = ""
    @FocusState private var isInputFocused = false

    private var sortedSources: [SourceEntry] {
        state.sources.sorted {
            ($0.repo.name ?? SourceService.displayHost(for: $0.url))
                .localizedCaseInsensitiveCompare($1.repo.name ?? SourceService.displayHost(for: $1.url)) == .orderedAscending
        }
    }

    private var totalApps: Int {
        state.sources.reduce(0) { $0 + $1.repo.apps.count }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    overviewCard
                    quickImportCard
                    sourcesSection
                    footerActions
                }
                .padding(14)
            }
            .background(Color(.systemGroupedBackground))
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("订阅源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if isEditing {
                        Button("完成") {
                            isEditing = false
                            selection.removeAll()
                            isInputFocused = false
                            KeyboardDismiss.hide()
                        }
                    } else {
                        Button("编辑") {
                            isInputFocused = false
                            KeyboardDismiss.hide()
                            isEditing = true
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 14) {
                        if isInputFocused {
                            Button("收起键盘") {
                                isInputFocused = false
                                KeyboardDismiss.hide()
                            }
                            .tint(.celadon)
                        }
                        Button {
                            isInputFocused = false
                            KeyboardDismiss.hide()
                            state.activeSheet = .addSource
                        } label: {
                            Image(systemName: "plus")
                        }
                    }
                }
            }
            .refreshable {
                KeyboardDismiss.hide()
                await state.refresh()
            }
            .navigationDestination(for: SourceEntry.self) { entry in
                SourceDetailView(entry: entry)
            }
            .navigationDestination(for: RepoApp.self) { app in
                AppDetailView(app: app)
            }
        }
        .onDisappear {
            selection.removeAll()
            KeyboardDismiss.hide()
        }
    }

    // MARK: - Overview

    private var overviewCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("订阅源")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button {
                    isInputFocused = false
                    KeyboardDismiss.hide()
                    Task { await state.refresh() }
                } label: {
                    HStack(spacing: 5) {
                        if state.isRefreshing {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text("刷新")
                    }
                    .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.celadon)
                .disabled(state.isRefreshing)
            }

            HStack(spacing: 20) {
                metric("\(state.sources.count)", label: "订阅源")
                metric("\(totalApps)", label: "应用")
            }

            if let last = state.lastRefresh {
                Text("上次同步 \(relativeTime(last))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .cardStyle()
    }

    private func metric(_ value: String, label: String, tint: Color = .celadon) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.title2.weight(.semibold))
                .foregroundStyle(tint)
                .monospacedDigit()
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func relativeTime(_ date: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(seconds / 60) 分钟前" }
        if seconds < 86400 { return "\(seconds / 3600) 小时前" }
        return "\(seconds / 86400) 天前"
    }

    // MARK: - One-tap import

    private var quickImportCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "link.badge.plus")
                    .foregroundStyle(.celadon)
                    .font(.caption)
                Text("快速添加")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Button("批量粘贴") {
                    isInputFocused = false
                    KeyboardDismiss.hide()
                    state.activeSheet = .addSource
                }
                    .font(.caption.weight(.medium))
                    .tint(.celadon)
            }

            HStack(spacing: 8) {
                TextField("JSON 地址 / GitHub 仓库 / 分享码", text: $quickInput)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($isInputFocused)
                    .onSubmit { submitQuick() }
                    .frame(minHeight: 36)
                    .padding(.horizontal, 10)
                    .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.celadon.opacity(0.3), lineWidth: 1)
                    )

                Button {
                    submitQuick()
                } label: {
                    Text("读取")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                .tint(.celadon)
                .disabled(quickInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .cardStyle()
    }

    @MainActor
    private func submitQuick() {
        let raw = quickInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        isInputFocused = false
        KeyboardDismiss.hide()
        Task { @MainActor in
            let result = await state.addSources(raw)
            quickInput = ""
            if result.added > 0 {
                state.alert = AppAlert(title: "已添加 \(result.added) 个订阅源", message: "正在后台同步应用列表。")
            } else if result.duplicates > 0 {
                state.alert = AppAlert(title: "重复的软件源", message: "该订阅源已在列表中。")
            }
        }
    }

    // MARK: - Sources

    private var sourcesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("已订阅")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if isEditing && !selection.isEmpty {
                    Button("导出") {
                        let urls = sortedSources.filter { selection.contains($0.id) }.map(\.url)
                        UIPasteboard.general.string = SourceService.encodeSources(urls)
                        state.alert = AppAlert(title: "已复制", message: "已复制 \(urls.count) 个订阅源的分享码。")
                    }
                    .font(.caption.weight(.medium))
                    .tint(.celadon)
                    Button("删除") {
                        state.removeSources(ids: selection)
                        selection.removeAll()
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 4)

            if sortedSources.isEmpty {
                Text("暂无订阅源，可在上方快速添加。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 28)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(sortedSources) { entry in
                        sourceRow(entry)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func sourceRow(_ entry: SourceEntry) -> some View {
        let selected = selection.contains(entry.id)
        HStack(spacing: 10) {
            if isEditing {
                Button {
                    if selected { selection.remove(entry.id) } else { selection.insert(entry.id) }
                } label: {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.celadon : Color.secondary)
                        .font(.title3)
                }
                .buttonStyle(.plain)
            }

            NavigationLink(value: entry) {
                HStack(spacing: 10) {
                    RemoteImage(urlString: entry.repo.iconURL,
                                size: state.compactSources ? 36 : 44,
                                cornerRadius: 11)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(entry.repo.name ?? SourceService.displayHost(for: entry.url))
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(SourceService.sourceKind(for: entry.url).rawValue)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.celadon)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.celadonTint, in: Capsule())
                        }
                        if !state.compactSources {
                            Text(SourceService.displayHost(for: entry.url))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(entry.repo.apps.count)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.celadon)
                            .monospacedDigit()
                        Text("应用")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isEditing)
        }
        .cardStyle()
        .contextMenu {
            Button("复制软件源地址") { UIPasteboard.general.string = entry.url }
            Button("复制分享码") { UIPasteboard.general.string = SourceService.encodeSources([entry.url]) }
            Button("刷新此源") { Task { await state.refreshSource(url: entry.url) } }
            Button("删除", role: .destructive) { state.removeSources(ids: [entry.id]) }
        }
    }

    private var footerActions: some View {
        HStack(spacing: 10) {
            Button("导出全部订阅源") {
                UIPasteboard.general.string = SourceService.encodeSources(state.sourceURLs)
                state.alert = AppAlert(title: "已复制", message: "已复制全部订阅源的分享码。")
            }
            .font(.caption.weight(.medium))
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(.celadon)

            Button("恢复默认") {
                state.resetSources()
            }
            .font(.caption.weight(.medium))
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }
}
