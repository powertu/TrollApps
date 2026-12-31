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
    @State private var showDownloads = false
    @FocusState private var isSearchFocused: Bool

    private var filteredApps: [RepoApp] {
        // Apps duplicated across sources are merged by Bundle ID; fuzzy ranking
        // supports multi-token, abbreviation, typo and CJK substring queries.
        let sorted = state.sortedMergedApps
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return sorted }
        return FuzzySearch.rankApps(sorted, query: query)
    }

    var body: some View {
        let results = filteredApps
        let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return NavigationStack {
            VStack(spacing: 0) {
                searchBar
                Divider()
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if isSearching {
                            HStack {
                                Text("找到 \(results.count) 个应用")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            .padding(.horizontal, 2)
                        }
                        ForEach(results) { app in
                            AppRow(app: app, showScreenshots: showScreenshots)
                        }
                        if results.isEmpty {
                            Text("没有匹配的应用，试试更短的关键词")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 32)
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
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showScreenshots.toggle()
                    } label: {
                        Image(systemName: showScreenshots ? "info.circle.fill" : "info.circle")
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if isSearchFocused {
                        Button("完成") {
                            isSearchFocused = false
                            KeyboardDismiss.hide()
                        }
                        .tint(.celadon)
                    }
                    Button {
                        isSearchFocused = false
                        KeyboardDismiss.hide()
                        showDownloads = true
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "arrow.down.circle")
                            if !state.downloadedFiles.isEmpty {
                                Text("\(state.downloadedFiles.count)")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Color.red, in: Capsule())
                                    .offset(x: 7, y: -6)
                            }
                        }
                    }
                    .accessibilityLabel("下载管理")
                }
            }
            .sheet(isPresented: $showDownloads) {
                DownloadsView()
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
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
            TextField("模糊搜索应用名称、Bundle ID 或开发者", text: $searchText)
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
