//
//  BrowseView.swift
//  iOS 16 safe search: plain VStack header + ScrollView/LazyVStack results.
//  No .searchable (UISearchController), no .safeAreaInset, no List diffable
//  data source — all three are known iOS 16 crash triggers while typing.
//

import SwiftUI

struct BrowseView: View {
    @EnvironmentObject var state: AppState
    @State private var searchText = ""
    @State private var showScreenshots = false
    @FocusState private var isSearchFocused = false

    private var filteredApps: [RepoApp] {
        let apps = state.allApps
        let sorted = apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return sorted }
        return sorted.filter {
            $0.name.lowercased().contains(query) ||
            ($0.bundleIdentifier?.lowercased().contains(query) ?? false) ||
            ($0.developerName?.lowercased().contains(query) ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchBar
                Divider()
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredApps) { app in
                            AppRow(app: app, showScreenshots: showScreenshots)
                        }
                    }
                    .padding(12)
                }
                .background(Color(.systemGroupedBackground))
                .scrollDismissesKeyboard(.interactively)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("浏览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isSearchFocused {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完成") {
                            isSearchFocused = false
                            KeyboardDismiss.hide()
                        }
                        .tint(.celadon)
                    }
                }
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
        .background(Color(.secondarySystemGroupedBackground))
    }
}
