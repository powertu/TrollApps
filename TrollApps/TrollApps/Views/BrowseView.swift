//
//  BrowseView.swift
//  Uses a plain top search bar instead of .searchable on iOS 16 NavigationStack,
//  which can crash when the filtered List recomputes its diffable data source.
//

import SwiftUI

struct BrowseView: View {
    @EnvironmentObject var state: AppState
    @State private var searchText = ""
    @State private var showScreenshots = false

    private var filteredApps: [RepoApp] {
        let apps = state.allApps
        let sorted = apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        guard !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return sorted }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return sorted.filter {
            $0.name.lowercased().contains(query) ||
            ($0.bundleIdentifier?.lowercased().contains(query) ?? false) ||
            ($0.developerName?.lowercased().contains(query) ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            List(filteredApps) { app in
                AppRow(app: app, showScreenshots: showScreenshots)
            }
            .listStyle(.insetGrouped)
            .safeAreaInset(edge: .top, spacing: 0) {
                searchBar
            }
            .navigationTitle("浏览")
            .navigationBarTitleDisplayMode(.inline)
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

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索应用名称、Bundle ID 或开发者", text: $searchText)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .frame(minHeight: 32)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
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
}
