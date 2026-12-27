//
//  SourceDetailView.swift
//  iOS 16 safe search: plain VStack header + ScrollView/LazyVStack results.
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
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索软件源内应用", text: $searchText)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .frame(minHeight: 34)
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
            .background(Color(.secondarySystemGroupedBackground))

            Divider()

            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(apps) { app in
                        AppRow(app: app)
                    }
                }
                .padding(12)
            }
            .background(Color(.systemGroupedBackground))
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(entry.repo.name ?? "未命名软件源")
        .navigationBarTitleDisplayMode(.inline)
    }
}
