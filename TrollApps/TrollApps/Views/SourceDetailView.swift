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
        guard !searchText.isEmpty else { return sorted }
        return sorted.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        List {
            ForEach(apps) { app in
                AppRow(app: app)
                    .listRowInsets(EdgeInsets())
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(entry.repo.name ?? "未命名软件源")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "搜索软件源内应用")
        .navigationDestination(for: RepoApp.self) { app in
            AppDetailView(app: app)
        }
    }
}
