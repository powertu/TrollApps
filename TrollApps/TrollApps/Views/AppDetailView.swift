//
//  AppDetailView.swift
//  Uses safe array subscripting and stable version IDs to eliminate
//  the out-of-bounds crash when source data refreshes while a detail page is open.
//

import SwiftUI

struct AppDetailView: View {
    @EnvironmentObject var state: AppState
    let app: RepoApp

    @State private var selectedVersionID: String?
    @State private var expandDescription = false
    @State private var expandWhatsNew = false

    /// All historical versions of this bundle ID across subscribed sources, newest first.
    private var options: [VersionOption] {
        state.versions(for: app.bundleIdentifier, preferredApp: app)
    }
    private var currentOption: VersionOption? {
        options.first { $0.id == selectedVersionID } ?? options.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if let subtitle = app.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .cardStyle()
                }
                if let option = currentOption,
                   let notes = option.version.localizedDescription, !notes.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("更新日志")
                            .font(.headline)
                        Text("版本 \(option.displayVersion)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(notes)
                            .lineLimit(expandWhatsNew ? nil : 3)
                            .font(.footnote)
                            .onTapGesture { withAnimation { expandWhatsNew.toggle() } }
                    }
                    .cardStyle()
                }
                if options.count > 1 {
                    versionHistory
                }
                if !app.screenshotURLs.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Array(app.screenshotURLs.prefix(6)), id: \.self) { url in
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
        .onChange(of: options.count) { _ in
            selectedVersionID = nil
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
                if let option = currentOption {
                    HStack(spacing: 6) {
                        Text(option.displayVersion)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        let rawOS = option.version.minOSVersion ?? option.app.minOSVersion
                        OSBadge(label: OSRequirement.label(for: rawOS),
                                satisfied: OSRequirement.isSatisfied(rawOS))
                        if let format = state.resolvedFormat(for: option.version) {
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
                    if let option = currentOption {
                        ActionButton(app: option.app,
                                     version: option.version,
                                     allowInstallAnyVersion: true)
                    }
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }

    private var versionHistory: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("可选历史版本 (\(options.count))")
                .font(.headline)
            ForEach(options) { option in
                let rawOS = option.version.minOSVersion ?? option.app.minOSVersion
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(option.displayVersion)
                                .font(.subheadline.weight(.medium))
                            if let format = option.format {
                                Text(format.displayName)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(format == .tipa ? Color.pink : Color.blue)
                            }
                            OSBadge(label: OSRequirement.label(for: rawOS),
                                    satisfied: OSRequirement.isSatisfied(rawOS))
                        }
                        Text("来源：\(option.sourceName)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button(option.id == currentOption?.id ? "已选" : "选择") {
                        selectedVersionID = option.id
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(option.id == currentOption?.id ? .pink : .blue)
                    .disabled(state.isProcessingQueue)
                }
                .padding(.vertical, 3)
                if option.id != options.last?.id {
                    Divider().opacity(0.4)
                }
            }
        }
        .cardStyle()
    }
}
