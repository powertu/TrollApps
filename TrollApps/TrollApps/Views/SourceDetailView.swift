//
//  SourceDetailView.swift
//

import SwiftUI

struct SourceDetailView: View {
    let entry: SourceEntry
    @State private var searchText = ""

    private var apps: [RepoApp] {
        let sorted = entry.repo.apps.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return sorted }
        return sorted.filter { $0.name.lowercased().contains(query) }
    }

    var body: some View {
        List(apps) { app in
            AppRow(app: app)
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索软件源内应用", text: $searchText)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .frame(minHeight: 32)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(.systemGroupedBackground))
        }
        .navigationTitle(entry.repo.name ?? "未命名软件源")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: RepoApp.self) { app in
            AppDetailView(app: app)
        }
    }
}
