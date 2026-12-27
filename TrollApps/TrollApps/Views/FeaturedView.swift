//
//  FeaturedView.swift
//  ScrollView + LazyVStack (no iOS 16 diffable List).
//

import SwiftUI

struct FeaturedView: View {
    @EnvironmentObject var state: AppState

    private var sections: [(String, [RepoApp])] {
        state.sources.compactMap { entry in
            guard let ids = entry.repo.featuredApps, !ids.isEmpty else { return nil }
            var seen = Set<String>()
            let apps = ids.flatMap { id in
                entry.repo.apps.filter { $0.bundleIdentifier == id || $0.name == id }
            }.filter { seen.insert($0.id).inserted }
            return apps.isEmpty ? nil : (entry.repo.name ?? "未命名软件源", apps)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if sections.isEmpty {
                    ContentUnavailableCompatView(
                        title: "暂无精选应用",
                        message: "软件源加载完成后，精选应用会显示在这里。"
                    )
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(Array(sections.enumerated()), id: \.offset) { _, entry in
                                let (title, apps) = entry
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(title)
                                        .font(.headline)
                                        .padding(.horizontal, 4)
                                    ForEach(apps) { app in
                                        AppRow(app: app)
                                    }
                                }
                            }
                        }
                        .padding(12)
                    }
                    .background(Color(.systemGroupedBackground))
                }
            }
            .navigationTitle("精选")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink(value: SettingsRoute()) {
                        Image(systemName: "slider.horizontal.3")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await state.refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(state.isRefreshing)
                }
            }
            .refreshable { await state.refresh() }
            .navigationDestination(for: RepoApp.self) { app in
                AppDetailView(app: app)
            }
            .navigationDestination(for: SettingsRoute.self) { _ in
                SettingsView()
            }
        }
    }
}

struct ContentUnavailableCompatView: View {
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "tray")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
