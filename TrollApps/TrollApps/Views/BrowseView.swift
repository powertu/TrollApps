//
//  BrowseView.swift
//

import SwiftUI

struct BrowseView: View {
    @EnvironmentObject var state: AppState
    @State private var searchText = ""
    @State private var showScreenshots = false

    private var filteredApps: [RepoApp] {
        let apps = state.allApps
        let sorted = apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        guard !searchText.isEmpty else { return sorted }
        return sorted.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            ($0.bundleIdentifier?.localizedCaseInsensitiveContains(searchText) ?? false) ||
            ($0.developerName?.localizedCaseInsensitiveContains(searchText) ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(filteredApps) { app in
                    AppRow(app: app, showScreenshots: showScreenshots)
                        .listRowInsets(EdgeInsets())
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("浏览")
            .searchable(text: $searchText, prompt: "搜索应用名称、Bundle ID 或开发者")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showScreenshots.toggle()
                    } label: {
                        Image(systemName: showScreenshots ? "info.circle.fill" : "info.circle")
                    }
                }
            }
            .navigationDestination(for: RepoApp.self) { app in
                AppDetailView(app: app)
            }
        }
    }
}
