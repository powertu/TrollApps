//
//  AppState.swift
//  TrollApps
//
//  Single @MainActor state container: all @Published mutations happen on the main
//  thread, eliminating the concurrent-array-mutation crashes present in the original app.
//

import Foundation
import SwiftUI

struct AppAlert: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let message: String
}

/// Single presentation coordinator. iOS 16 / iPadOS 17 can crash when two
/// independent `.sheet` modifiers become true in the same run loop
/// ("Attempt to present ... while ... is already presenting").
/// Routing every sheet through one optional value makes overlap impossible.
enum AppSheet: Identifiable, Equatable {
    case queue
    case whatsNew
    case addSource

    var id: Int {
        switch self {
        case .queue: return 1
        case .whatsNew: return 2
        case .addSource: return 3
        }
    }
}

@MainActor
final class AppState: ObservableObject {

    static let defaultSources: [String] = [
        "https://raw.githubusercontent.com/bebound/AltGallery/master/all-apps.json",
        "https://kb01111.github.io/Sideload-Sources/source.json"
    ]

    private static let legacyDefaultSources: Set<String> = [
        "https://raw.githubusercontent.com/TheResonanceTeam/.default-sources/main/haxi0_2.0.json",
        "https://raw.githubusercontent.com/TheResonanceTeam/.default-sources/main/BonnieRepo_2.0.json",
        "https://raw.githubusercontent.com/TheResonanceTeam/.default-sources/main/ResonanceTeamRepo.json"
    ]

    // MARK: - Persisted settings

    @Published var sourceURLs: [String] {
        didSet { UserDefaults.standard.set(sourceURLs, forKey: "repos") }
    }
    @Published var preferTIPA: Bool {
        didSet {
            UserDefaults.standard.set(preferTIPA, forKey: "prefer_tipa")
            SourceService.clearResolutionCache()
            if !sources.isEmpty {
                Task { await refresh() }
            }
        }
    }
    @Published var skipInstallPrompt: Bool {
        didSet { UserDefaults.standard.set(skipInstallPrompt, forKey: "skip_install_prompt") }
    }
    @Published var compactSources: Bool {
        didSet { UserDefaults.standard.set(compactSources, forKey: "compact_repo_view") }
    }
    @Published var appLanguage: String {
        didSet { UserDefaults.standard.set(appLanguage, forKey: "lang") }
    }

    // MARK: - Runtime state

    @Published var sources: [SourceEntry] = []
    @Published var brokenSources: [BrokenSource] = []
    @Published var installedApps: [InstalledApp] = []
    @Published var queue: [QueueItem] = []
    @Published var isRefreshing = false
    @Published var isProcessingQueue = false
    @Published var activeSheet: AppSheet?
    @Published var lastRefresh: Date?
    @Published var alert: AppAlert?

    var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "3.2.3"
    }

    init() {
        let defaults = UserDefaults.standard
        let saved = defaults.array(forKey: "repos") as? [String] ?? []
        let rawSources = saved.isEmpty
            ? Self.defaultSources
            : (Set(saved) == Self.legacyDefaultSources ? Self.defaultSources : saved)
        // Deduplicate persisted URLs: Dictionary(uniqueKeysWithValues:) in refresh()
        // and SwiftUI ForEach both trap on duplicate identifiers.
        var seen = Set<String>()
        sourceURLs = rawSources.filter { seen.insert($0).inserted }
        preferTIPA = defaults.object(forKey: "prefer_tipa") as? Bool ?? true
        skipInstallPrompt = defaults.object(forKey: "skip_install_prompt") as? Bool ?? true
        compactSources = defaults.object(forKey: "compact_repo_view") as? Bool ?? false
        appLanguage = defaults.string(forKey: "lang") ?? ""
        activeSheet = defaults.string(forKey: "appVersion") != appVersion ? .whatsNew : nil
        installedApps = InstalledAppsService.installedApps()
    }

    // MARK: - Computed helpers

    var allApps: [RepoApp] {
        sources.flatMap { $0.repo.apps }
    }

    var updateCandidates: [UpdateCandidate] {
        let installed = installedApps.filter { $0.isTrollStore }
        var result: [UpdateCandidate] = []
        for app in installed {
            guard let match = allApps.first(where: { $0.bundleIdentifier == app.id }),
                  let version = match.latestVersion,
                  !version.version.isEmpty,
                  VersionCompare.isNewer(version.version, than: app.version),
                  let resolved = resolvedURL(for: version),
                  let format = resolvedFormat(for: version) else { continue }
            result.append(UpdateCandidate(bundleIdentifier: app.id,
                                          installedVersion: app.version,
                                          availableVersion: version.displayVersion,
                                          app: match,
                                          version: version,
                                          format: format))
        }
        return result.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    func isInstalled(_ bundleID: String?) -> Bool {
        guard let bundleID = bundleID, !bundleID.isEmpty else { return false }
        return installedApps.contains { $0.id == bundleID }
    }

    func isTrollStoreManaged(_ bundleID: String?) -> Bool {
        guard let bundleID = bundleID, !bundleID.isEmpty else { return false }
        return installedApps.contains { $0.id == bundleID && $0.isTrollStore }
    }

    func installedVersion(for bundleID: String?) -> String? {
        guard let bundleID = bundleID else { return nil }
        return installedApps.first { $0.id == bundleID }?.version
    }

    func updateStatus(for app: RepoApp, version: AppVersion) -> AppUpdateStatus {
        guard let bundleID = app.bundleIdentifier, isInstalled(bundleID) else { return .notInstalled }
        guard let installed = installedVersion(for: bundleID) else { return .notInstalled }
        let candidate = version.version.isEmpty ? (app.version ?? "") : version.version
        if !candidate.isEmpty && VersionCompare.isNewer(candidate, than: installed) {
            return .updateAvailable
        }
        if !candidate.isEmpty && VersionCompare.isNewer(installed, than: candidate) {
            return .olderVersion
        }
        return .upToDate
    }

    func resolvedURL(for version: AppVersion) -> String? {
        if let preferred = version.preferredDownloadURL, !preferred.isEmpty { return preferred }
        return version.downloadURL.isEmpty ? nil : version.downloadURL
    }

    func resolvedFormat(for version: AppVersion) -> PackageFormat? {
        if let format = version.resolvedFormat { return format }
        guard let url = resolvedURL(for: version) else { return nil }
        return SourceService.pathExtension(of: url) == "tipa" ? .tipa : .ipa
    }

    func fallbackIPAURL(for version: AppVersion) -> String? {
        let candidates = SourceService.candidateURLs(for: version).ipa
        return candidates.first { $0 != resolvedURL(for: version) }
    }

    /// All versions of the same bundle identifier across subscribed sources,
    /// sorted newest first so historical versions can be selected in the detail view.
    func versions(for bundleIdentifier: String?, preferredApp: RepoApp? = nil) -> [VersionOption] {
        guard let bundleID = bundleIdentifier, !bundleID.isEmpty else { return [] }
        var entries: [(app: RepoApp, sourceName: String, sourceURL: String)] = []
        if let preferredApp = preferredApp {
            entries.append((preferredApp, "当前应用", ""))
        }
        for entry in sources {
            for app in entry.repo.apps
                where app.bundleIdentifier?.caseInsensitiveCompare(bundleID) == .orderedSame {
                entries.append((app, entry.repo.name ?? entry.url, entry.url))
            }
        }

        var options: [VersionOption] = []
        var seen = Set<String>()
        for item in entries {
            for version in item.app.availableVersions {
                let key = "\(version.displayVersion)|\(resolvedURL(for: version) ?? version.downloadURL)"
                guard seen.insert(key).inserted else { continue }
                options.append(VersionOption(app: item.app,
                                             version: version,
                                             sourceName: item.sourceName,
                                             sourceURL: item.sourceURL))
            }
        }
        return options.sorted { lhs, rhs in
            let order = VersionCompare.compare(lhs.version.version, rhs.version.version)
            if order != 0 { return order > 0 }
            if lhs.format == .tipa && rhs.format != .tipa { return true }
            if rhs.format == .tipa && lhs.format != .tipa { return false }
            return lhs.sourceName < rhs.sourceName
        }
    }

    func hasQueuedItem(_ bundleID: String?) -> Bool {
        guard let bundleID = bundleID, !bundleID.isEmpty else { return false }
        return queue.contains { $0.bundleIdentifier == bundleID }
    }

    // MARK: - Source operations

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        var fetched: [SourceEntry] = []
        var broken: [BrokenSource] = []

        let urls = sourceURLs
        let preferTIPA = self.preferTIPA
        let group = await withTaskGroup(of: (String, Result<Repo, Error>).self) { group -> [(String, Result<Repo, Error>)] in
            var iterator = urls.makeIterator()
            for _ in 0..<min(6, urls.count) {
                guard let url = iterator.next() else { break }
                group.addTask {
                    do {
                        let repo = try await SourceService.fetchSource(url: url, preferTIPA: preferTIPA)
                        return (url, .success(repo))
                    } catch {
                        return (url, .failure(error))
                    }
                }
            }
            var results: [(String, Result<Repo, Error>)] = []
            for await result in group {
                results.append(result)
                if let next = iterator.next() {
                    let url = next
                    group.addTask {
                        do {
                            let repo = try await SourceService.fetchSource(url: url, preferTIPA: preferTIPA)
                            return (url, .success(repo))
                        } catch {
                            return (url, .failure(error))
                        }
                    }
                }
            }
            return results
        }

        for (url, result) in group {
            switch result {
            case .success(let repo):
                fetched.append(SourceEntry(url: url, repo: repo))
            case .failure(let error):
                broken.append(BrokenSource(url: url, reason: error.localizedDescription))
            }
        }

        // Preserve original source order without trapping on duplicate URLs.
        var order: [String: Int] = [:]
        for (offset, url) in urls.enumerated() where order[url] == nil {
            order[url] = offset
        }
        sources = fetched.sorted { (order[$0.url] ?? Int.max) < (order[$1.url] ?? Int.max) }
        brokenSources = broken
        installedApps = InstalledAppsService.installedApps()
        lastRefresh = Date()
    }

    func addSource(_ raw: String) async -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let decoded: [String]
        if let bundle = SourceService.decodeSources(trimmed) {
            decoded = bundle
        } else {
            decoded = [SourceService.normalizeURL(trimmed)]
        }
        var seen = Set<String>()
        let urls = decoded.filter { seen.insert($0).inserted }

        var added = 0
        for url in urls where !sourceURLs.contains(url) {
            do {
                let repo = try await SourceService.fetchSource(url: url, preferTIPA: preferTIPA)
                sourceURLs.append(url)
                sources.append(SourceEntry(url: url, repo: repo))
                added += 1
            } catch {
                sourceURLs.append(url)
                brokenSources.append(BrokenSource(url: url, reason: error.localizedDescription))
                added += 1
            }
        }

        if added == 0 {
            alert = AppAlert(title: "重复的软件源", message: "该软件源已在列表中。")
        }
        return added > 0
    }

    func removeSources(ids: Set<String>) {
        sourceURLs.removeAll { ids.contains($0) }
        sources.removeAll { ids.contains($0.id) }
    }

    func removeBrokenSources(ids: Set<String>) {
        sourceURLs.removeAll { ids.contains($0) }
        brokenSources.removeAll { ids.contains($0.id) }
    }

    func resetSources() {
        sourceURLs = Self.defaultSources
        UserDefaults.standard.removeObject(forKey: "appVersion")
        activeSheet = .whatsNew
        Task { await refresh() }
    }

    func dismissWhatsNew() {
        activeSheet = nil
        UserDefaults.standard.set(appVersion, forKey: "appVersion")
    }

    // MARK: - Queue operations

    func enqueue(app: RepoApp, version: AppVersion) async {
        guard !isProcessingQueue else { return }
        guard let bundleID = app.bundleIdentifier, !bundleID.isEmpty else {
            alert = AppAlert(title: "无法安装", message: "该应用缺少 Bundle Identifier。")
            return
        }
        guard !hasQueuedItem(bundleID) else {
            alert = AppAlert(title: "已在队列中", message: "「\(app.name)」已在下载队列内。")
            return
        }
        // Resolve at enqueue time so every subscribed source honours the .tipa preference
        // even when a source refresh was interrupted or its HEAD probes were throttled.
        let resolved = await SourceService.resolvePreferredURL(for: version, preferTIPA: preferTIPA)
        guard let primary = resolved?.0 ?? resolvedURL(for: version) else {
            alert = AppAlert(title: "无法安装", message: "该版本没有下载地址。")
            return
        }
        let format = resolved?.1 ?? resolvedFormat(for: version)
        let fallback = SourceService.candidateURLs(for: version).ipa.first { $0 != primary }
        let item = QueueItem(action: .download,
                             name: app.name,
                             iconURL: app.iconURL,
                             bundleIdentifier: bundleID,
                             downloadURL: primary,
                             fallbackDownloadURL: fallback,
                             format: format)
        queue.append(item)
        activeSheet = .queue
    }

    func removeQueueItem(_ id: UUID) {
        guard !isProcessingQueue else { return }
        queue.removeAll { $0.id == id }
    }

    func clearQueue() {
        guard !isProcessingQueue else { return }
        queue.removeAll()
        InstalledAppsService.clearTemporaryFiles()
    }

    /// Batch-updates all outdated TrollStore-managed apps, or a selected subset.
    func enqueueBatchUpdates(bundleIDs: Set<String>? = nil) async {
        let candidates = updateCandidates.filter { bundleIDs?.contains($0.bundleIdentifier) ?? true }
        guard !candidates.isEmpty else { return }
        guard !isProcessingQueue else { return }

        let selfBundle = Bundle.main.bundleIdentifier
        var added = 0
        var skippedSelf = false

        for candidate in candidates {
            if candidate.bundleIdentifier == selfBundle {
                skippedSelf = true
                continue
            }
            if hasQueuedItem(candidate.bundleIdentifier) { continue }
            let resolved = await SourceService.resolvePreferredURL(for: candidate.version, preferTIPA: preferTIPA)
            let primary = resolved?.0 ?? resolvedURL(for: candidate.version)
            guard let downloadURL = primary else { continue }
            let format = resolved?.1 ?? candidate.format
            let fallback = SourceService.candidateURLs(for: candidate.version).ipa.first { $0 != downloadURL }
            let item = QueueItem(action: .download,
                                 name: candidate.displayName,
                                 iconURL: candidate.app.iconURL,
                                 bundleIdentifier: candidate.bundleIdentifier,
                                 downloadURL: downloadURL,
                                 fallbackDownloadURL: fallback,
                                 format: format)
            queue.append(item)
            added += 1
        }

        if added > 0 {
            activeSheet = .queue
            await processQueue()
        } else if skippedSelf {
            alert = AppAlert(title: "仅 TrollApps 自身有更新", message: "请前往应用详情手动更新 TrollApps。")
        }
        if skippedSelf && added > 0 {
            alert = AppAlert(title: "已加入批量更新", message: "已跳过 TrollApps 自身，请在应用详情中单独更新。")
        }
    }

    func processQueue() async {
        guard !isProcessingQueue, !queue.isEmpty else { return }
        isProcessingQueue = true
        activeSheet = .queue
        defer { isProcessingQueue = false }

        var index = 0
        while index < queue.count {
            let item = queue[index]
            switch item.action {
            case .download, .install:
                let result = await DownloadService.download(item: item) { [weak self] (fraction: Double) in
                    Task { @MainActor in
                        guard let self = self,
                              let pos = self.queue.firstIndex(where: { $0.id == item.id }) else { return }
                        self.queue[pos].progress = fraction * 100
                    }
                }
                switch result {
                case .success(let fileURL):
                    let installResult = await Task.detached(priority: .userInitiated) {
                        TrollStoreService.installPackage(at: fileURL)
                    }.value
                    switch installResult {
                    case .success:
                        queue[index].action = .finished
                        queue[index].progress = 100
                        // Keep the resolved package format (TIPA/IPA) from the source,
                        // even though the staged file is always named .ipa.
                    case .failure(let message):
                        queue[index].errorMessage = message.localizedDescription
                        try? FileManager.default.removeItem(at: fileURL)
                    }
                case .failure(let message):
                    queue[index].errorMessage = message.localizedDescription
                }

            case .uninstall:
                if let bundleID = item.bundleIdentifier {
                    let result = await Task.detached(priority: .userInitiated) {
                        TrollStoreService.uninstallApp(bundleIdentifier: bundleID)
                    }.value
                    switch result {
                    case .success:
                        queue[index].action = .finished
                    case .failure(let message):
                        queue[index].errorMessage = message.localizedDescription
                    }
                }

            case .finished:
                break
            }
            index += 1
        }

        installedApps = InstalledAppsService.installedApps()
        let failed = queue.filter { $0.errorMessage != nil }.count
        if failed > 0 {
            alert = AppAlert(title: "队列执行完毕", message: "有 \(failed) 项失败，请在队列中查看详情。")
        }
    }

    func uninstall(app: InstalledApp) async {
        let result = await Task.detached(priority: .userInitiated) {
            TrollStoreService.uninstallApp(bundleIdentifier: app.id)
        }.value
        switch result {
        case .success:
            installedApps = InstalledAppsService.installedApps()
            alert = AppAlert(title: "已卸载", message: "已卸载「\(app.name)」。")
        case .failure(let message):
            alert = AppAlert(title: "卸载失败", message: message.localizedDescription)
        }
    }

    func openApp(_ bundleIdentifier: String) {
        guard bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        InstalledAppsService.openApp(bundleIdentifier)
    }
}

enum AppUpdateStatus: Equatable {
    case notInstalled
    case upToDate
    case updateAvailable
    case olderVersion
}
