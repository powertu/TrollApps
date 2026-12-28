//
//  SourceDetailView.swift
//  LCSign-inspired source detail: concise metadata card, plain search bar and
//  lazy app rows. No .searchable / List on iOS 16.
//

import SwiftUI
import UIKit

struct SourceDetailView: View {
    @EnvironmentObject var state: AppState
    let entry: SourceEntry
    @State private var searchText = ""
    @FocusState private var isSearchFocused = false

    private var apps: [RepoApp] {
        let sorted = entry.repo.apps.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return sorted }
        return sorted.filter {
            $0.name.lowercased().contains(query) ||
            ($0.bundleIdentifier?.lowercased().contains(query) ?? false)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                headerCard
                searchBar
                LazyVStack(spacing: 10) {
                    ForEach(apps) { app in
                        AppRow(app: app)
                    }
                }
                if apps.isEmpty {
                    Text("没有匹配的应用")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 30)
                }
            }
            .padding(12)
        }
        .background(Color(.systemGroupedBackground))
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(entry.repo.name ?? SourceService.displayHost(for: entry.url))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 12) {
                    if isSearchFocused {
                        Button("完成") {
                            isSearchFocused = false
                            KeyboardDismiss.hide()
                        }
                        .tint(.celadon)
                    }
                    Button {
                        Task { await state.refreshSource(url: entry.url) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .tint(.celadon)
                }
            }
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                RemoteImage(urlString: entry.repo.iconURL, size: 52, cornerRadius: 12)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(entry.repo.name ?? SourceService.displayHost(for: entry.url))
                            .font(.headline)
                            .lineLimit(1)
                        Text(SourceService.sourceKind(for: entry.url).rawValue)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.celadon)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.celadonTint, in: Capsule())
                    }
                    Text(SourceService.displayHost(for: entry.url))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing) {
                    Text("\(entry.repo.apps.count)")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.celadon)
                        .monospacedDigit()
                    Text("应用")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Text(entry.url)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .textSelection(.enabled)

            HStack(spacing: 10) {
                Button("复制地址") { UIPasteboard.general.string = entry.url }
                Button("复制分享码") { UIPasteboard.general.string = SourceService.encodeSources([entry.url]) }
                if let website = entry.repo.website, let url = URL(string: website) {
                    Button("主页") { UIApplication.shared.open(url) }
                }
                Spacer()
                Button("移除", role: .destructive) {
                    state.removeSources(ids: [entry.id])
                }
            }
            .font(.caption.weight(.medium))
            .tint(.celadon)
        }
        .cardStyle()
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索应用名称或 Bundle ID", text: $searchText)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($isSearchFocused)
                .onSubmit {
                    isSearchFocused = false
                    KeyboardDismiss.hide()
                }
                .frame(minHeight: 34)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                    isSearchFocused = false
                    KeyboardDismiss.hide()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
