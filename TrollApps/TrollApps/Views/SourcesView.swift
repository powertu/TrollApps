//
//  SourcesView.swift
//

import SwiftUI

struct SourcesView: View {
    @EnvironmentObject var state: AppState
    @State private var selection = Set<String>()
    @State private var brokenSelection = Set<String>()
    @State private var editMode: EditMode = .inactive
    @State private var showAddSource = false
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
            .navigationTitle(showBroken ? "异常软件源" : "软件源")
            .environment(\.editMode, $editMode)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(editMode == .active ? "完成" : "编辑") {
                        withAnimation { editMode = (editMode == .active) ? .inactive : .active }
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
                                showAddSource = true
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
            .sheet(isPresented: $showAddSource) {
                AddSourceView()
            }
        }
    }

    private var sourceList: some View {
        List(selection: $selection) {
            ForEach(sortedSources) { entry in
                sourceRow(entry)
            }
        }
        .listStyle(.insetGrouped)
        .onDisappear { selection.removeAll() }
    }

    @ViewBuilder
    private func sourceRow(_ entry: SourceEntry) -> some View {
        let row = HStack(spacing: 10) {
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
        .contextMenu {
            Button("复制软件源地址") { UIPasteboard.general.string = entry.url }
            Button("复制分享码") { UIPasteboard.general.string = SourceService.encodeSources([entry.url]) }
            Button("删除", role: .destructive) { state.removeSources(ids: [entry.id]) }
        }

        // Swipe actions are disabled while EditMode is active to avoid the
        // iOS 16 List(selection:) + swipeActions conflict.
        if editMode == .inactive {
            row.swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button(role: .destructive) {
                    state.removeSources(ids: [entry.id])
                } label: {
                    Label("删除", systemImage: "trash")
                }
            }
        } else {
            row
        }
    }

    private var brokenList: some View {
        List(selection: $brokenSelection) {
            ForEach(state.brokenSources) { broken in
                VStack(alignment: .leading, spacing: 3) {
                    Text(broken.url)
                        .font(.subheadline.weight(.medium))
                    Text(broken.reason.isEmpty ? "无法加载" : broken.reason)
                        .font(.caption)
                        .foregroundStyle(.pink)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        state.removeBrokenSources(ids: [broken.id])
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .onDisappear { brokenSelection.removeAll() }
    }
}
