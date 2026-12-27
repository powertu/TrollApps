//
//  SourcesView.swift
//  iOS 16 safe source management: ScrollView + LazyVStack instead of
//  List(selection:) + EditMode + swipeActions (a known iOS 16 crash combo).
//

import SwiftUI

struct SourcesView: View {
    @EnvironmentObject var state: AppState
    @State private var selection = Set<String>()
    @State private var brokenSelection = Set<String>()
    @State private var isEditing = false
    @State private var showBroken = false

    private var sortedSources: [SourceEntry] {
        state.sources.sorted {
            ($0.repo.name ?? "未命名软件源").localizedCaseInsensitiveCompare($1.repo.name ?? "未命名软件源") == .orderedAscending
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if showBroken {
                    brokenList
                } else {
                    sourceList
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(showBroken ? "异常软件源" : "软件源")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(isEditing ? "完成" : "编辑") {
                        isEditing.toggle()
                        if !isEditing {
                            selection.removeAll()
                            brokenSelection.removeAll()
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if selection.isEmpty && brokenSelection.isEmpty {
                        HStack {
                            if !state.brokenSources.isEmpty && !showBroken {
                                Button {
                                    showBroken = true
                                } label: {
                                    Image(systemName: "exclamationmark.triangle")
                                        .foregroundStyle(.pink)
                                }
                            }
                            if showBroken {
                                Button {
                                    showBroken = false
                                } label: {
                                    Image(systemName: "arrow.backward")
                                }
                            }
                            Button {
                                state.activeSheet = .addSource
                            } label: {
                                Image(systemName: "plus")
                            }
                        }
                    } else {
                        HStack {
                            Button("导出") {
                                let urls = showBroken
                                    ? state.brokenSources.filter { brokenSelection.contains($0.id) }.map { $0.url }
                                    : sortedSources.filter { selection.contains($0.id) }.map { $0.url }
                                UIPasteboard.general.string = SourceService.encodeSources(urls)
                                state.alert = AppAlert(title: "已复制", message: "已复制软件源分享码到剪贴板。")
                            }
                            Button("删除", role: .destructive) {
                                if showBroken {
                                    state.removeBrokenSources(ids: brokenSelection)
                                    brokenSelection.removeAll()
                                    if state.brokenSources.isEmpty { showBroken = false }
                                } else {
                                    state.removeSources(ids: selection)
                                    selection.removeAll()
                                }
                            }
                        }
                    }
                }
            }
            .refreshable { await state.refresh() }
            .navigationDestination(for: SourceEntry.self) { entry in
                SourceDetailView(entry: entry)
            }
            .navigationDestination(for: RepoApp.self) { app in
                AppDetailView(app: app)
            }
        }
    }

    private var sourceList: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(sortedSources) { entry in
                    sourceRow(entry)
                }
            }
            .padding(12)
        }
        .onDisappear { selection.removeAll() }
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
                        .foregroundStyle(selected ? Color.pink : Color.secondary)
                        .font(.title3)
                }
                .buttonStyle(.plain)
            }

            NavigationLink(value: entry) {
                HStack(spacing: 10) {
                    RemoteImage(urlString: entry.repo.iconURL,
                                size: state.compactSources ? 36 : 48,
                                cornerRadius: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.repo.name ?? "未命名软件源")
                            .font(.body.weight(.medium))
                        if !state.compactSources {
                            Text(entry.url)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    Spacer()
                    Text("\(entry.repo.apps.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isEditing)

            if isEditing {
                Button(role: .destructive) {
                    state.removeSources(ids: [entry.id])
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.pink)
            }
        }
        .cardStyle()
        .contextMenu {
            Button("复制软件源地址") { UIPasteboard.general.string = entry.url }
            Button("复制分享码") { UIPasteboard.general.string = SourceService.encodeSources([entry.url]) }
            Button("删除", role: .destructive) { state.removeSources(ids: [entry.id]) }
        }
    }

    private var brokenList: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(state.brokenSources) { broken in
                    let selected = brokenSelection.contains(broken.id)
                    HStack(spacing: 10) {
                        if isEditing {
                            Button {
                                if selected { brokenSelection.remove(broken.id) } else { brokenSelection.insert(broken.id) }
                            } label: {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected ? Color.pink : Color.secondary)
                                    .font(.title3)
                            }
                            .buttonStyle(.plain)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(broken.url)
                                .font(.subheadline.weight(.medium))
                            Text(broken.reason.isEmpty ? "无法加载" : broken.reason)
                                .font(.caption)
                                .foregroundStyle(.pink)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            state.removeBrokenSources(ids: [broken.id])
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.pink)
                    }
                    .cardStyle()
                }
            }
            .padding(12)
        }
        .onDisappear { brokenSelection.removeAll() }
    }
}
