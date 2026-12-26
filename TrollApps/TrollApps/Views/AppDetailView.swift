//
//  AppDetailView.swift
//  Uses safe array subscripting and clamped version selection to eliminate
//  the out-of-bounds crash when source data refreshes while a detail page is open.
//

import SwiftUI

struct AppDetailView: View {
    @EnvironmentObject var state: AppState
    let app: RepoApp

    @State private var selectedVersionIndex = 0
    @State private var expandDescription = false
    @State private var expandWhatsNew = false

    private var versions: [AppVersion] { app.availableVersions }
    private var currentVersion: AppVersion? { versions[safe: selectedVersionIndex] ?? versions.first }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if let subtitle = app.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .cardStyle()
                }
                if let version = currentVersion, let notes = version.localizedDescription, !notes.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("更新日志")
                            .font(.headline)
                        Text("版本 \(version.displayVersion)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(notes)
                            .lineLimit(expandWhatsNew ? nil : 3)
                            .font(.footnote)
                            .onTapGesture { withAnimation { expandWhatsNew.toggle() } }
                    }
                    .cardStyle()
                }
                if !app.screenshotURLs.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(app.screenshotURLs, id: \.self) { url in
                                RemoteImage(urlString: url, size: 180, cornerRadius: 12)
                            }
                        }
                        .padding(.horizontal, 2)
                    }
                }
                if let description = app.localizedDescription, !description.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("应用介绍")
                            .font(.headline)
                        Text(description)
                            .lineLimit(expandDescription ? nil : 4)
                            .font(.footnote)
                            .onTapGesture { withAnimation { expandDescription.toggle() } }
                    }
                    .cardStyle()
                }
            }
            .padding()
        }
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: versions.count) { _ in
            selectedVersionIndex = 0
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            RemoteImage(urlString: app.iconURL, size: 96, cornerRadius: 22)
            VStack(alignment: .leading, spacing: 5) {
                Text(app.name)
                    .font(.title3.bold())
                Text(app.developerName ?? "未知开发者")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let version = currentVersion {
                    HStack(spacing: 6) {
                        Text(version.displayVersion)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let format = state.resolvedFormat(for: version) {
                            Text(format.displayName)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(format == .tipa ? Color.pink : Color.blue)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    (format == .tipa ? Color.pink : Color.blue).opacity(0.12),
                                    in: Capsule()
                                )
                        }
                    }
                }
                HStack(spacing: 8) {
                    if let version = currentVersion {
                        ActionButton(app: app, version: version)
                    }
                    if versions.count > 1 {
                        Picker("版本", selection: $selectedVersionIndex) {
                            ForEach(versions.indices, id: \.self) { index in
                                Text(versions[index].displayVersion).tag(index)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                    }
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }
}
