//
//  SourceModels.swift
//  TrollApps
//
//  Lenient, AltStore/TrollApps-compatible source models.
//  All decoding is defensive so a single malformed source can never take down the app.
//

import Foundation
import UIKit

// MARK: - Flexible numeric/string scalar

enum StringOrDouble: Codable, Equatable, Hashable {
    case string(String)
    case double(Double)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .string("")
            return
        }
        if let value = try? container.decode(Double.self), value.isFinite {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else {
            self = .string("")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        }
    }

    var stringValue: String {
        switch self {
        case .string(let value): return value
        case .double(let value):
            return value.rounded() == value ? String(Int(value)) : String(value)
        }
    }
}

// MARK: - Package format

enum PackageFormat: String, Codable, CaseIterable, Hashable {
    case tipa
    case ipa

    var displayName: String { rawValue.uppercased() }
}

// MARK: - Version

struct AppVersion: Codable, Identifiable, Hashable {
    var id: String { "\(fullVersion)|\(downloadURL)" }

    var absoluteVersion: String?
    var version: String
    /// Optional CFBundleVersion-style build number (e.g. Reza's "34676").
    var buildVersion: String?
    var date: String?
    var localizedDescription: String?
    var downloadURL: String
    var size: StringOrDouble?
    var minOSVersion: String?
    var maxOSVersion: String?

    /// Optional explicit .tipa fields used by community sources.
    var tipaURL: String?
    var tipaDownloadURL: String?
    var downloadURLTipa: String?
    var tipa: String?
    var tipaUrl: String?
    var extraDownloadURLs: [String]

    /// Resolved by SourceService when refreshing sources (nil until resolved).
    var preferredDownloadURL: String?
    var resolvedFormat: PackageFormat?

    enum CodingKeys: String, CodingKey {
        case absoluteVersion, version, buildVersion, date, localizedDescription, downloadURL, size
        case minOSVersion, minimumOSVersion, maxOSVersion
        case tipaURL, tipaDownloadURL, downloadURLTipa, tipa, tipaUrl
        case extraDownloadURLs = "downloadURLs"
        case alternativeDownloadURLs
        case preferredDownloadURL, resolvedFormat
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        absoluteVersion = try? c.decodeIfPresent(String.self, forKey: .absoluteVersion)
        version = (try? c.decodeIfPresent(String.self, forKey: .version)) ?? ""
        if let value = try? c.decodeIfPresent(String.self, forKey: .buildVersion), !value.isEmpty {
            buildVersion = value
        } else if let value = try? c.decodeIfPresent(Double.self, forKey: .buildVersion) {
            buildVersion = value.rounded() == value ? String(Int(value)) : String(value)
        } else {
            buildVersion = nil
        }
        date = try? c.decodeIfPresent(String.self, forKey: .date)
        localizedDescription = try? c.decodeIfPresent(String.self, forKey: .localizedDescription)
        downloadURL = (try? c.decodeIfPresent(String.self, forKey: .downloadURL)) ?? ""
        size = try? c.decodeIfPresent(StringOrDouble.self, forKey: .size)
        func osString(_ key: CodingKeys) -> String? {
            if let value = try? c.decodeIfPresent(String.self, forKey: key), !value.isEmpty { return value }
            if let value = try? c.decodeIfPresent(Double.self, forKey: key) { return String(value) }
            return nil
        }
        minOSVersion = osString(.minOSVersion) ?? osString(.minimumOSVersion)
        maxOSVersion = try? c.decodeIfPresent(String.self, forKey: .maxOSVersion)
        tipaURL = try c.decodeIfPresent(String.self, forKey: .tipaURL)
        tipaDownloadURL = try c.decodeIfPresent(String.self, forKey: .tipaDownloadURL)
        downloadURLTipa = try c.decodeIfPresent(String.self, forKey: .downloadURLTipa)
        tipa = try c.decodeIfPresent(String.self, forKey: .tipa)
        tipaUrl = try c.decodeIfPresent(String.self, forKey: .tipaUrl)

        var urls: [String] = []
        if let primary = try? c.decodeIfPresent([String].self, forKey: .extraDownloadURLs) {
            urls.append(contentsOf: primary)
        }
        if let alt = try? c.decodeIfPresent([String].self, forKey: .alternativeDownloadURLs) {
            urls.append(contentsOf: alt)
        }
        extraDownloadURLs = urls
        preferredDownloadURL = nil
        resolvedFormat = nil
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(absoluteVersion, forKey: .absoluteVersion)
        try c.encode(version, forKey: .version)
        try c.encodeIfPresent(buildVersion, forKey: .buildVersion)
        try c.encodeIfPresent(date, forKey: .date)
        try c.encodeIfPresent(localizedDescription, forKey: .localizedDescription)
        try c.encode(downloadURL, forKey: .downloadURL)
        try c.encodeIfPresent(size, forKey: .size)
        try c.encodeIfPresent(minOSVersion, forKey: .minOSVersion)
        try c.encodeIfPresent(maxOSVersion, forKey: .maxOSVersion)
        try c.encodeIfPresent(tipaURL, forKey: .tipaURL)
        try c.encodeIfPresent(tipaDownloadURL, forKey: .tipaDownloadURL)
        try c.encodeIfPresent(downloadURLTipa, forKey: .downloadURLTipa)
        try c.encodeIfPresent(tipa, forKey: .tipa)
        try c.encodeIfPresent(tipaUrl, forKey: .tipaUrl)
        if !extraDownloadURLs.isEmpty { try c.encode(extraDownloadURLs, forKey: .extraDownloadURLs) }
        try c.encodeIfPresent(preferredDownloadURL, forKey: .preferredDownloadURL)
        try c.encodeIfPresent(resolvedFormat, forKey: .resolvedFormat)
    }

    init(version: String = "",
         buildVersion: String? = nil,
         date: String? = nil,
         localizedDescription: String? = nil,
         downloadURL: String = "",
         size: StringOrDouble? = nil,
         minOSVersion: String? = nil,
         tipaURL: String? = nil,
         extraDownloadURLs: [String] = []) {
        self.version = version
        self.buildVersion = buildVersion
        self.date = date
        self.localizedDescription = localizedDescription
        self.downloadURL = downloadURL
        self.size = size
        self.minOSVersion = minOSVersion
        self.tipaURL = tipaURL
        self.extraDownloadURLs = extraDownloadURLs
    }

    /// Full version including the parenthesized build number when the source
    /// provides one, e.g. "13.5 (34676)". Used for both display and update
    /// detection so build-only updates (Reza b34675 -> b34676) are detected.
    var fullVersion: String {
        let base = (absoluteVersion?.isEmpty == false ? absoluteVersion : version) ?? ""
        let trimmedBase = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayBase = trimmedBase.isEmpty ? "未知版本" : trimmedBase
        guard let rawBuild = buildVersion?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawBuild.isEmpty,
              rawBuild != "0",
              rawBuild != displayBase else { return displayBase }
        return "\(displayBase) (\(rawBuild))"
    }

    var displayVersion: String { fullVersion }

    var osRequirementLabel: String? { OSRequirement.label(for: minOSVersion) }

    /// All explicit .tipa fields declared by the source, in priority order.
    var explicitTipaURLs: [String] {
        [tipaURL, tipaDownloadURL, downloadURLTipa, tipa, tipaUrl]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

// MARK: - Application

struct RepoApp: Codable, Identifiable, Hashable {
    /// Stable, globally unique identifier assigned by SourceService from the
    /// source URL and the app's index. Multiple subscribed repos commonly ship
    /// the same bundleIdentifier; without this, SwiftUI List/ForEach crashes on
    /// duplicate IDs when search recomputes the filtered array.
    var stableID: String = ""
    var sourceURL: String = ""

    var id: String {
        stableID.isEmpty ? "\(bundleIdentifier ?? name)|\(name)|\(downloadURL ?? "")" : stableID
    }

    static func == (lhs: RepoApp, rhs: RepoApp) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var name: String
    var subtitle: String?
    var bundleIdentifier: String?
    var version: String?
    var versionDate: String?
    var size: StringOrDouble?
    var minOSVersion: String?
    var downloadURL: String?
    var tipaURL: String?
    var tipaDownloadURL: String?
    var downloadURLTipa: String?
    var tipa: String?
    var developerName: String?
    var localizedDescription: String?
    var tintColor: String?
    var iconURL: String
    var screenshotURLs: [String]
    var versions: [AppVersion]

    enum CodingKeys: String, CodingKey {
        case name, subtitle, bundleIdentifier, version, versionDate, size
        case minOSVersion, minimumOSVersion
        case downloadURL, tipaURL, tipaDownloadURL, downloadURLTipa, tipa
        case developerName, localizedDescription, tintColor
        case iconURL, screenshotURLs, screenshots, versions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "未知应用"
        subtitle = try? c.decodeIfPresent(String.self, forKey: .subtitle)
        bundleIdentifier = try? c.decodeIfPresent(String.self, forKey: .bundleIdentifier)
        version = try? c.decodeIfPresent(String.self, forKey: .version)
        versionDate = try? c.decodeIfPresent(String.self, forKey: .versionDate)
        size = try? c.decodeIfPresent(StringOrDouble.self, forKey: .size)
        minOSVersion = (try? c.decodeIfPresent(String.self, forKey: .minOSVersion))
            ?? (try? c.decodeIfPresent(String.self, forKey: .minimumOSVersion))
        downloadURL = try? c.decodeIfPresent(String.self, forKey: .downloadURL)
        tipaURL = try? c.decodeIfPresent(String.self, forKey: .tipaURL)
        tipaDownloadURL = try? c.decodeIfPresent(String.self, forKey: .tipaDownloadURL)
        downloadURLTipa = try? c.decodeIfPresent(String.self, forKey: .downloadURLTipa)
        tipa = try? c.decodeIfPresent(String.self, forKey: .tipa)
        developerName = try? c.decodeIfPresent(String.self, forKey: .developerName)
        localizedDescription = try? c.decodeIfPresent(String.self, forKey: .localizedDescription)
        tintColor = try? c.decodeIfPresent(String.self, forKey: .tintColor)
        iconURL = (try? c.decodeIfPresent(String.self, forKey: .iconURL)) ?? ""
        let modern = (try? c.decodeIfPresent([String].self, forKey: .screenshotURLs)) ?? []
        let legacy = (try? c.decodeIfPresent([String].self, forKey: .screenshots)) ?? []
        let allScreenshots = modern.isEmpty ? legacy : modern
        var seenShots = Set<String>()
        screenshotURLs = allScreenshots.filter { seenShots.insert($0).inserted }
        versions = (try? c.decodeIfPresent([AppVersion].self, forKey: .versions)) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(subtitle, forKey: .subtitle)
        try c.encodeIfPresent(bundleIdentifier, forKey: .bundleIdentifier)
        try c.encodeIfPresent(version, forKey: .version)
        try c.encodeIfPresent(versionDate, forKey: .versionDate)
        try c.encodeIfPresent(size, forKey: .size)
        try c.encodeIfPresent(minOSVersion, forKey: .minOSVersion)
        try c.encodeIfPresent(downloadURL, forKey: .downloadURL)
        try c.encodeIfPresent(tipaURL, forKey: .tipaURL)
        try c.encodeIfPresent(tipaDownloadURL, forKey: .tipaDownloadURL)
        try c.encodeIfPresent(downloadURLTipa, forKey: .downloadURLTipa)
        try c.encodeIfPresent(tipa, forKey: .tipa)
        try c.encodeIfPresent(developerName, forKey: .developerName)
        try c.encodeIfPresent(localizedDescription, forKey: .localizedDescription)
        try c.encodeIfPresent(tintColor, forKey: .tintColor)
        try c.encode(iconURL, forKey: .iconURL)
        if !screenshotURLs.isEmpty { try c.encode(screenshotURLs, forKey: .screenshotURLs) }
        try c.encode(versions, forKey: .versions)
    }

    init(name: String,
         subtitle: String? = nil,
         bundleIdentifier: String? = nil,
         version: String? = nil,
         versionDate: String? = nil,
         size: StringOrDouble? = nil,
         minOSVersion: String? = nil,
         downloadURL: String? = nil,
         developerName: String? = nil,
         localizedDescription: String? = nil,
         iconURL: String = "",
         screenshotURLs: [String] = [],
         versions: [AppVersion] = []) {
        self.name = name
        self.subtitle = subtitle
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.versionDate = versionDate
        self.size = size
        self.minOSVersion = minOSVersion
        self.downloadURL = downloadURL
        self.developerName = developerName
        self.localizedDescription = localizedDescription
        self.iconURL = iconURL
        self.screenshotURLs = screenshotURLs
        self.versions = versions
    }

    /// Versions in source order, with top-level fields synthesized at index 0
    /// when they describe a download not already present in `versions`.
    var availableVersions: [AppVersion] {
        var result = versions
        let url = downloadURL ?? ""
        let topTipa = tipaURL
        let topTipa2 = tipaDownloadURL
        let topTipa3 = downloadURLTipa
        let topTipa4 = tipa
        let hasTipa = topTipa != nil || topTipa2 != nil || topTipa3 != nil || topTipa4 != nil
        guard !url.isEmpty || hasTipa else { return result }

        func mergeTipa(into version: inout AppVersion) {
            if version.tipaURL == nil { version.tipaURL = topTipa }
            if version.tipaDownloadURL == nil { version.tipaDownloadURL = topTipa2 }
            if version.downloadURLTipa == nil { version.downloadURLTipa = topTipa3 }
            if version.tipa == nil { version.tipa = topTipa4 }
        }

        if let idx = result.firstIndex(where: { $0.downloadURL == url }) {
            mergeTipa(into: &result[idx])
            return result
        }
        var synthesized = AppVersion(version: version ?? "",
                                     date: versionDate,
                                     localizedDescription: localizedDescription,
                                     downloadURL: url,
                                     size: size,
                                     minOSVersion: minOSVersion,
                                     tipaURL: topTipa)
        synthesized.tipaDownloadURL = topTipa2
        synthesized.downloadURLTipa = topTipa3
        synthesized.tipa = topTipa4
        result.insert(synthesized, at: 0)
        return result
    }

    /// Newest version by semantic comparison. Sources do not guarantee array
    /// order (some list versions ascending, and a stale top-level `version` can
    /// coexist with a newer minor version in `versions`), so comparing every
    /// entry is required to detect minor updates such as 1.0 -> 1.0.2.
    var latestVersion: AppVersion? {
        let all = availableVersions.filter {
            !$0.version.isEmpty && (!$0.downloadURL.isEmpty || !$0.explicitTipaURLs.isEmpty)
        }
        let candidates = all.isEmpty ? availableVersions : all
        guard !candidates.isEmpty else { return nil }
        return candidates.max { lhs, rhs in
            let order = VersionCompare.compare(lhs.fullVersion, rhs.fullVersion)
            if order != 0 { return order < 0 }
            // Same version text: prefer the entry that carries more URLs.
            let lhsRich = (lhs.downloadURL.isEmpty ? 0 : 1) + lhs.explicitTipaURLs.count
            let rhsRich = (rhs.downloadURL.isEmpty ? 0 : 1) + rhs.explicitTipaURLs.count
            return lhsRich < rhsRich
        }
    }

    var osRequirementLabel: String? { OSRequirement.label(for: minOSVersion) }
}

// MARK: - OS requirement helper

enum OSRequirement {
    /// Formats a source's `minOSVersion` as a compact badge, e.g. "iOS 16.0+".
    static func label(for raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let lower = raw.lowercased()
        if lower.contains("ios") || lower.contains("ipados") {
            return raw.hasSuffix("+") ? raw : raw + "+"
        }
        return "iOS \(raw)+"
    }

    /// Returns false only when the minimum version is clearly higher than the running OS.
    static func isSatisfied(_ raw: String?) -> Bool {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return true }
        let digits = raw.components(separatedBy: CharacterSet.decimalDigits.inverted)
            .filter { !$0.isEmpty }
        guard digits.first != nil else { return true }
        let normalized = digits.prefix(3).joined(separator: ".")
        let device = UIDevice.current.systemVersion
        return VersionCompare.compare(device, normalized) >= 0
    }
}

// MARK: - Version option (cross-source history)

struct VersionOption: Identifiable, Hashable {
    var id: String { "\(app.id)|\(version.id)" }
    let app: RepoApp
    let version: AppVersion
    let sourceName: String
    let sourceURL: String

    var displayVersion: String { version.displayVersion }
    var format: PackageFormat? {
        version.resolvedFormat ?? (SourceService.pathExtension(of: version.preferredDownloadURL ?? version.downloadURL) == "tipa" ? .tipa : .ipa)
    }
    var osRequirementLabel: String? {
        version.osRequirementLabel ?? app.osRequirementLabel
    }
}

// MARK: - Repository

struct Repo: Codable, Identifiable, Hashable {
    var id: String { name ?? "UNNAMED_REPO" }
    var name: String?
    var website: String?
    var iconURL: String?
    var headerURL: String?
    var featuredApps: [String]?
    var tintColor: String?
    var apps: [RepoApp]

    enum CodingKeys: String, CodingKey {
        case name, website, iconURL, headerURL, featuredApps, tintColor, apps
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        website = try? c.decodeIfPresent(String.self, forKey: .website)
        iconURL = try? c.decodeIfPresent(String.self, forKey: .iconURL)
        headerURL = try? c.decodeIfPresent(String.self, forKey: .headerURL)
        featuredApps = try? c.decodeIfPresent([String].self, forKey: .featuredApps)
        tintColor = try? c.decodeIfPresent(String.self, forKey: .tintColor)
        apps = (try? c.decodeIfPresent([RepoApp].self, forKey: .apps)) ?? []
    }

    init(name: String? = nil,
         website: String? = nil,
         iconURL: String? = nil,
         headerURL: String? = nil,
         featuredApps: [String]? = nil,
         tintColor: String? = nil,
         apps: [RepoApp] = []) {
        self.name = name
        self.website = website
        self.iconURL = iconURL
        self.headerURL = headerURL
        self.featuredApps = featuredApps
        self.tintColor = tintColor
        self.apps = apps
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encodeIfPresent(website, forKey: .website)
        try c.encodeIfPresent(iconURL, forKey: .iconURL)
        try c.encodeIfPresent(headerURL, forKey: .headerURL)
        try c.encodeIfPresent(featuredApps, forKey: .featuredApps)
        try c.encodeIfPresent(tintColor, forKey: .tintColor)
        try c.encode(apps, forKey: .apps)
    }
}

struct SourceEntry: Identifiable, Hashable {
    var id: String { url }
    var url: String
    var repo: Repo
    var lastUpdated: Date = Date()
}

// MARK: - Installed app

struct InstalledApp: Identifiable {
    let id: String          // bundle identifier
    let name: String
    let version: String
    let isTrollStore: Bool
    let icon: UIImage?

    static func == (lhs: InstalledApp, rhs: InstalledApp) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name &&
        lhs.version == rhs.version && lhs.isTrollStore == rhs.isTrollStore
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(name)
        hasher.combine(version)
        hasher.combine(isTrollStore)
    }
}

// MARK: - Download / install queue

enum QueueAction: String, Codable, Equatable, Hashable {
    case download
    case install
    case uninstall
    case finished
}

/// Visual phase of a queue item, independent of its action.
enum QueuePhase: String, Codable, Equatable, Hashable {
    case waiting
    case resolving
    case downloading
    case installing
    case finished
    case failed
}

struct QueueItem: Identifiable, Equatable, Hashable {
    let id: UUID
    var action: QueueAction
    var name: String
    /// Display version of the package being installed (used for saved file names).
    var version: String?
    var iconURL: String
    var bundleIdentifier: String?
    var downloadURL: String?
    var fallbackDownloadURL: String?
    /// Resolved only after the item enters the queue (nil before detection).
    var format: PackageFormat?
    /// Declared minimum OS version, evaluated only after the item enters the queue.
    var minOSVersion: String?
    var osSatisfied: Bool?
    // NOTE: live download progress (fraction / bytes / speed) is intentionally
    // not stored here. It lives in QueueProgressStore so progress ticks never
    // mutate AppState or re-render the rest of the app.
    var retryCount: Int = 0
    var errorMessage: String?
    var phase: QueuePhase = .waiting
    var isQueued: Bool = false

    init(id: UUID = UUID(),
         action: QueueAction,
         name: String,
         version: String? = nil,
         iconURL: String = "",
         bundleIdentifier: String? = nil,
         downloadURL: String? = nil,
         fallbackDownloadURL: String? = nil,
         format: PackageFormat? = nil,
         minOSVersion: String? = nil,
         osSatisfied: Bool? = nil,
         phase: QueuePhase = .waiting) {
        self.id = id
        self.action = action
        self.name = name
        self.version = version
        self.iconURL = iconURL
        self.bundleIdentifier = bundleIdentifier
        self.downloadURL = downloadURL
        self.fallbackDownloadURL = fallbackDownloadURL
        self.format = format
        self.minOSVersion = minOSVersion
        self.osSatisfied = osSatisfied
        self.phase = phase
    }
}

// MARK: - Update candidate

struct UpdateCandidate: Identifiable, Hashable {
    var id: String { bundleIdentifier }
    let bundleIdentifier: String
    let installedVersion: String
    let availableVersion: String
    let app: RepoApp
    let version: AppVersion
    let format: PackageFormat

    var displayName: String { app.name }
}

// MARK: - App error

struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
