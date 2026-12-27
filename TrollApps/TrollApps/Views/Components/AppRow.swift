//
//  AppRow.swift
//  Reusable app list row.
//  Uses a sibling NavigationLink (not a hidden EmptyView link inside ZStack,
//  which crashes SwiftUI List on iOS 16 when search recomputes rows).
//

import SwiftUI

struct AppRow: View {
    @EnvironmentObject var state: AppState

    let app: RepoApp
    var showScreenshots: Bool = false

    private var version: AppVersion? { app.latestVersion }

    var body: some View {
        HStack(spacing: 8) {
            NavigationLink(value: app) {
                rowContent
            }
            .buttonStyle(.plain)

            if let version = version {
                ActionButton(app: app, version: version)
                    .fixedSize()
                    .padding(.trailing, 14)
            }
        }
        .padding(.vertical, 8)
        .padding(.leading, 14)
    }

    private var rowContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                RemoteImage(urlString: app.iconURL, size: 46)

                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    if let developer = app.developerName, !developer.isEmpty {
                        Text(developer)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    HStack(spacing: 6) {
                        if let version = version, !version.displayVersion.isEmpty {
                            Text(version.displayVersion)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if let version = version {
                            let rawOS = version.minOSVersion ?? app.minOSVersion
                            OSBadge(label: OSRequirement.label(for: rawOS),
                                    satisfied: OSRequirement.isSatisfied(rawOS))
                        }
                        if let version = version, let format = state.resolvedFormat(for: version) {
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
                Spacer(minLength: 4)
            }

            if showScreenshots && !app.screenshotURLs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(app.screenshotURLs, id: \.self) { url in
                            RemoteImage(urlString: url, size: 160, cornerRadius: 12)
                        }
                    }
                }
            }
        }
        .contentShape(Rectangle())
    }
}
