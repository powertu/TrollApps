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
            guard !isInitializing else { return }
            UserDefaults.standard.set(preferTIPA, forKey: "prefer_tipa")
            SourceService.clearResolutionCache()
            // TIPA detection only runs in the queue: re-check pending items.
            for item in queue where item.phase == .waiting || item.phase == .resolving {
                if let pending = pendingQueueVersions[item.id] {
                    startQueueChecks(for: item.id, app: pending.app, version: pending.version)
                }
            }
        }
    }
    @Published var skipInstallPrompt: Bool {
        didSet { UserDefaults.standard.set(skipInstallPrompt, forKey: "skip_install_prompt") }
    }
    @Published var accelerateDownloads: Bool {
        didSet { UserDefaults.standard.set(accelerateDownloads, forKey: "accelerate_downloads") }
    }
    @Published var compactSources: Bool {
        didSet { UserDefaults.standard.set(compactSources, forKey: "compact_repo_view") }
    }
    @Published var appLanguage: String {
        didSet { UserDefaults.standard.set(appLanguage, forKey: "lang") }
    }

    // MARK: - Runtime state

    @Published var sources: [SourceEntry] = [] {
        didSet {
            cachedMergedApps = nil
            cachedSortedMergedApps = nil
            cachedSortedSources = nil
            cachedUpdateCandidates = nil
            cachedUpdateCandidatesByBundleID = nil
            cachedVersionOptions.removeAll()
            cachedSearchIndex = nil
            cachedSearchQuery = nil
            cachedSearchResults = []
        }
    }
    @Published var installedApps: [InstalledApp] = [] {
        didSet {
            cachedSortedTrollStoreApps = nil
            cachedUpdateCandidates = nil
            cachedUpdateCandidatesByBundleID = nil
            cachedVersionOptions.removeAll()
        }
    }
    @Published var queue: [QueueItem] = []
    /// Saved installation packages shown in the download manager (30-day retention).
    @Published var downloadedFiles: [DownloadedPackage] = []
    @Published var isRefreshing = false
    @Published var isProcessingQueue = false
    @Published var activeSheet: AppSheet?
    @Published var lastRefresh: Date?
    @Published var alert: AppAlert?

    /// Download progress ticks are published here instead of on AppState, so a
    /// smooth 5–7 Hz progress stream never invalidates the whole view tree.
    let progressStore = QueueProgressStore()

    /// Background queue-only checks (minimum OS + .tipa preference) keyed by item ID.
    /// They start as soon as an item is optimistically added so the UI never waits on probes.
    private var upgradeTasks: [UUID: Task<Void, Never>] = [:]
    private var pendingQueueVersions: [UUID: (app: RepoApp, version: AppVersion)] = [:]
    private var isInitializing = true

    // Derived-data caches: computed once per real change instead of on every
    // SwiftUI body evaluation (previously recomputed dozens of times per tick).
    private var cachedMergedApps: [RepoApp]?
    private var cachedSortedMergedApps: [RepoApp]?
    private var cachedSortedSources: [SourceEntry]?
    private var cachedUpdateCandidates: [UpdateCandidate]?
    private var cachedUpdateCandidatesByBundleID: [String: UpdateCandidate]?
    private var cachedSortedTrollStoreApps: [InstalledApp]?
    private var cachedVersionOptions: [String: [VersionOption]] = [:]
    private var cachedSearchIndex: FuzzySearch.SearchIndex?
    private var cachedSearchQuery: String?
    private var cachedSearchResults: [RepoApp] = []

    /// Package resolution results waiting to be written into `queue` as one
    /// batched AppState emission (keyed by queue item ID).
    private struct ResolutionResult {
        let primary: String?
        let format: PackageFormat?
        let fallback: String?
    }
    private var pendingResolutions: [UUID: ResolutionResult] = [:]
    private var resolutionFlushScheduled = false

    var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "3.12.0"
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
        accelerateDownloads = defaults.object(forKey: "accelerate_downloads") as? Bool ?? true
        compactSources = defaults.object(forKey: "compact_repo_view") as? Bool ?? false
        appLanguage = defaults.string(forKey: "lang") ?? ""
        activeSheet = defaults.string(forKey: "appVersion") != appVersion ? .whatsNew : nil
        isInitializing = false
        downloadedFiles = DownloadedFilesService.loadAndCleanup()
        loadInstalledApps()
    }

    /// Loads installed apps in chunks so decoding icons never blocks the first frame.
    private func loadInstalledApps() {
        Task.detached(priority: .utility) { [weak self] in
            let bases = InstalledAppsService.installedAppBases()
            await MainActor.run {
                self?.assembleInstalledApps(bases)
            }
        }
    }

    private func assembleInstalledApps(_ bases: [InstalledAppsService.AppBase]) {
        Task { [weak self] in
            guard let self = self else { return }
            let scale = UIScreen.main.scale
            let iconFormat: Int32 = UIDevice.current.userInterfaceIdiom == .pad ? 8 : 10
            var result: [InstalledApp] = []
            result.reserveCapacity(bases.count)
            for (index, base) in bases.enumerated() {
                let icon = InstalledAppsService.appIcon(for: base.id, format: iconFormat, scale: scale)
                result.append(InstalledApp(id: base.id,
                                           name: base.name,
                                           version: base.version,
                                           isTrollStore: base.isTrollStore,
                                           icon: icon))
                // Yield to the main run loop every few icons so scrolling and
                // closing the queue panel stay smooth.
                if index % 8 == 7 { await Task.yield() }
            }
            self.installedApps = result
        }
    }

    // MARK: - Computed helpers

    var allApps: [RepoApp] {
        sources.flatMap { $0.repo.apps }
    }

    /// Deduplicated catalogue for the Browse tab: multiple sources listing the
    /// same app (same Bundle ID, or normalized name as fallback) become one row.
    /// Versions and metadata from every source are merged so no history is lost.
    var mergedApps: [RepoApp] {
        if let cached = cachedMergedApps { return cached }
        let result = computeMergedApps()
        cachedMergedApps = result
        return result
    }

    /// Alphabetically sorted `mergedApps` for the Browse tab (cached so a
    /// queue update never re-sorts the whole catalogue).
    var sortedMergedApps: [RepoApp] {
        if let cached = cachedSortedMergedApps { return cached }
        let result = mergedApps.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        cachedSortedMergedApps = result
        return result
    }

    /// Subscribed sources sorted by display name (cached per source change so
    /// the Sources tab does not re-sort on every body evaluation).
    var sortedSources: [SourceEntry] {
        if let cached = cachedSortedSources { return cached }
        let result = sources.sorted {
            ($0.repo.name ?? SourceService.displayHost(for: $0.url))
                .localizedCaseInsensitiveCompare($1.repo.name ?? SourceService.displayHost(for: $1.url)) == .orderedAscending
        }
        cachedSortedSources = result
        return result
    }

    /// Browse-tab search: the normalized search index and the last query's
    /// results are cached, so a keystroke only ranks tokens and unrelated state
    /// changes (e.g. queue progress) cost a single equality check.
    func searchApps(_ rawQuery: String) -> [RepoApp] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return sortedMergedApps }
        if cachedSearchQuery == query { return cachedSearchResults }
        if cachedSearchIndex == nil {
            cachedSearchIndex = FuzzySearch.SearchIndex(apps: sortedMergedApps)
        }
        let results = cachedSearchIndex?.rank(query: query) ?? []
        cachedSearchQuery = query
        cachedSearchResults = results
        return results
    }

    private func computeMergedApps() -> [RepoApp] {
        var groups: [String: [RepoApp]] = [:]
        var order: [String] = []
        for entry in sources {
            for app in entry.repo.apps {
                let key = Self.mergeKey(for: app)
                if groups[key] == nil { order.append(key) }
                groups[key, default: []].append(app)
            }
        }
        return order.compactMap { key -> RepoApp? in
            guard let list = groups[key], let best = Self.bestApp(in: list) else { return nil }
            var merged = best
            merged.stableID = "merged:\(key)"
            var versions: [AppVersion] = []
            var seen = Set<String>()
            for candidate in list {
                for version in candidate.availableVersions {
                    let versionKey = "\(version.displayVersion)|\(version.preferredDownloadURL ?? version.downloadURL)"
                    if seen.insert(versionKey).inserted { versions.append(version) }
                }
            }
            versions.sort { VersionCompare.compare($0.fullVersion, $1.fullVersion) > 0 }
            merged.versions = versions
            // Top-level URLs are cleared because their synthesized version has
            // already been merged into `versions`; keeping them would duplicate it.
            merged.downloadURL = nil
            merged.tipaURL = nil
            merged.tipaDownloadURL = nil
            merged.downloadURLTipa = nil
            merged.tipa = nil
            for candidate in list {
                if merged.iconURL.isEmpty, !candidate.iconURL.isEmpty { merged.iconURL = candidate.iconURL }
                if (merged.developerName?.isEmpty ?? true), let dev = candidate.developerName, !dev.isEmpty {
                    merged.developerName = dev
                }
                if merged.screenshotURLs.isEmpty, !candidate.screenshotURLs.isEmpty {
                    merged.screenshotURLs = candidate.screenshotURLs
                }
                if (merged.localizedDescription?.isEmpty ?? true), let desc = candidate.localizedDescription, !desc.isEmpty {
                    merged.localizedDescription = desc
                }
                if (merged.subtitle?.isEmpty ?? true), let sub = candidate.subtitle, !sub.isEmpty {
                    merged.subtitle = sub
                }
                if merged.minOSVersion == nil, let os = candidate.minOSVersion { merged.minOSVersion = os }
            }
            if let newest = versions.first {
                merged.version = newest.displayVersion
                merged.versionDate = newest.date ?? merged.versionDate
            }
            return merged
        }
    }

    private static func mergeKey(for app: RepoApp) -> String {
        if let bundleID = app.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           !bundleID.isEmpty {
            return "bundle:\(bundleID.lowercased())"
        }
        let name = app.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let dev = (app.developerName ?? "").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return "name:\(name)|\(dev)"
    }

    private static func bestApp(in list: [RepoApp]) -> RepoApp? {
        list.max { lhs, rhs in
            let lv = lhs.latestVersion?.fullVersion ?? lhs.version ?? ""
            let rv = rhs.latestVersion?.fullVersion ?? rhs.version ?? ""
            let cmp = VersionCompare.compare(lv, rv)
            if cmp != 0 { return cmp < 0 }
            return appRichness(lhs) < appRichness(rhs)
        }
    }

    private static func appRichness(_ app: RepoApp) -> Int {
        var score = min(app.availableVersions.count, 6)
        if !app.iconURL.isEmpty { score += 4 }
        if !app.screenshotURLs.isEmpty { score += 2 }
        if !(app.localizedDescription?.isEmpty ?? true) { score += 2 }
        if !(app.developerName?.isEmpty ?? true) { score += 1 }
        return score
    }

    /// True while the queue still holds tasks worth surfacing in the mini bar.
    var hasActiveQueueTasks: Bool {
        queue.contains { $0.phase != .finished }
    }

    /// TrollStore-managed installed apps sorted by name (cached per change).
    var sortedTrollStoreApps: [InstalledApp] {
        if let cached = cachedSortedTrollStoreApps { return cached }
        let result = installedApps.filter { $0.isTrollStore }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        cachedSortedTrollStoreApps = result
        return result
    }

    var updateCandidatesByBundleID: [String: UpdateCandidate] {
        if let cached = cachedUpdateCandidatesByBundleID { return cached }
        let result = Dictionary(updateCandidates.map { ($0.bundleIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        cachedUpdateCandidatesByBundleID = result
        return result
    }

    var updateCandidates: [UpdateCandidate] {
        if let cached = cachedUpdateCandidates { return cached }
        let result = computeUpdateCandidates()
        cachedUpdateCandidates = result
        return result
    }

    private func computeUpdateCandidates() -> [UpdateCandidate] {
        let installed = installedApps.filter { $0.isTrollStore }
        // Match against the merged catalogue: every source listing the same
        // Bundle ID contributes versions, and `latestVersion` picks the newest
        // by semantic comparison (so minor updates hidden behind a stale
        // top-level version or an ascending `versions` array are still found).
        var byBundleID: [String: RepoApp] = [:]
        for app in mergedApps {
            guard let id = app.bundleIdentifier, !id.isEmpty else { continue }
            let key = id.lowercased()
            if byBundleID[key] == nil { byBundleID[key] = app }
        }
        var result: [UpdateCandidate] = []
        for app in installed {
            guard let match = byBundleID[app.id.lowercased()],
                  let version = match.latestVersion,
                  !version.version.isEmpty,
                  VersionCompare.isNewer(version.fullVersion, than: app.version),
                  resolvedURL(for: version) != nil,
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

    // MARK: - Downloaded files (download manager)

    /// Records a successfully downloaded package in the persistent index.
    private func recordDownloadedPackage(for item: QueueItem, fileURL: URL, format: PackageFormat) {
        let fileName = fileURL.lastPathComponent
        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let package = DownloadedPackage(id: UUID(),
                                        name: item.name,
                                        bundleIdentifier: item.bundleIdentifier,
                                        version: item.version ?? "",
                                        format: format,
                                        fileName: fileName,
                                        fileSize: size,
                                        downloadedAt: Date(),
                                        iconURL: item.iconURL)
        // Re-downloading the same app + version replaces the previous entry.
        var kept: [DownloadedPackage] = []
        for existing in downloadedFiles {
            let isSame: Bool
            if let lhs = existing.bundleIdentifier, let rhs = package.bundleIdentifier {
                isSame = lhs == rhs && existing.version == package.version
            } else {
                isSame = existing.name == package.name && existing.version == package.version
            }
            if isSame {
                if existing.fileName != package.fileName {
                    DownloadedFilesService.deleteFile(for: existing)
                }
            } else {
                kept.append(existing)
            }
        }
        var updated = kept
        updated.insert(package, at: 0)
        downloadedFiles = updated
        DownloadedFilesService.save(updated)
    }

    func deleteDownloadedFile(_ id: UUID) {
        guard let index = downloadedFiles.firstIndex(where: { $0.id == id }) else { return }
        let package = downloadedFiles.remove(at: index)
        DownloadedFilesService.deleteFile(for: package)
        DownloadedFilesService.save(downloadedFiles)
    }

    /// Deletes downloads older than 30 days (also called on launch/foreground
    /// and whenever the download manager opens).
    func cleanupExpiredDownloads() {
        let cleaned = DownloadedFilesService.cleanup(downloadedFiles)
        if cleaned != downloadedFiles {
            downloadedFiles = cleaned
            DownloadedFilesService.save(cleaned)
        }
    }

    func downloadedFileURL(for package: DownloadedPackage) -> URL {
        DownloadedFilesService.fileURL(for: package)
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
        let candidate = version.version.isEmpty ? (app.version ?? "") : version.fullVersion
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
        // Detail views read this on every body evaluation: reuse the sorted
        // result until the catalogue changes.
        let cacheKey = "\(bundleID.lowercased())|\(preferredApp?.stableID ?? "")"
        if let cached = cachedVersionOptions[cacheKey] { return cached }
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
        let sorted = options.sorted { lhs, rhs in
            let order = VersionCompare.compare(lhs.version.fullVersion, rhs.version.fullVersion)
            if order != 0 { return order > 0 }
            if lhs.format == .tipa && rhs.format != .tipa { return true }
            if rhs.format == .tipa && lhs.format != .tipa { return false }
            return lhs.sourceName < rhs.sourceName
        }
        cachedVersionOptions[cacheKey] = sorted
        return sorted
    }

    func hasQueuedItem(_ bundleID: String?) -> Bool {
        guard let bundleID = bundleID, !bundleID.isEmpty else { return false }
        return queue.contains { $0.bundleIdentifier == bundleID }
    }

    // MARK: - Source operations

    /// Refreshes every subscribed source. No validity screening or hiding:
    /// every URL remains in `sources`, falling back to its previous / empty
    /// placeholder when a fetch fails. Package format probing and minimum OS
    /// checks only run after an app enters the download queue.
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let urls = sourceURLs
        let previous = sources
        var seen = Set<String>()
        var updated: [SourceEntry] = []
        updated.reserveCapacity(urls.count)
        for url in urls {
            guard seen.insert(url).inserted else { continue }
            let repo: Repo
            if let fetched = try? await SourceService.fetchSourceRaw(url: url) {
                repo = fetched
            } else {
                repo = previous.first(where: { $0.url == url })?.repo
                    ?? Repo(name: SourceService.displayHost(for: url), apps: [])
            }
            updated.append(SourceEntry(url: url, repo: repo))
            // Publish incrementally so the first source appears immediately.
            sources = updated
        }
        lastRefresh = Date()
    }

    /// Parses one or many source addresses: JSON URLs, GitHub repository /
    /// Releases pages, repo[Base64] share codes, newline / comma separated lists.
    static func parseSourceURLs(_ raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if let decoded = SourceService.decodeSources(trimmed) {
            var seen = Set<String>()
            return decoded.compactMap { SourceService.normalizeURL($0) }
                .filter { !$0.isEmpty && seen.insert($0).inserted }
        }
        let separators = CharacterSet(charactersIn: ",\n\r;")
        let pieces = trimmed.components(separatedBy: separators)
            + trimmed.components(separatedBy: .whitespaces)
        var seen = Set<String>()
        return pieces.compactMap { piece in
            let part = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !part.isEmpty, !part.contains(" ") else { return nil }
            if let decoded = SourceService.decodeSources(part) { return decoded.first }
            return part
        }.compactMap { SourceService.normalizeURL($0) }
         .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Batch import without pre-validating reachability. Every parsed URL is
    /// added immediately and then refreshed in the background, so an unreachable
    /// source is still visible and can be retried or removed by the user.
    @discardableResult
    func addSources(_ raw: String) async -> (added: Int, duplicates: Int) {
        let urls = Self.parseSourceURLs(raw)
        guard !urls.isEmpty else { return (0, 0) }
        var added = 0
        var duplicates = 0
        var fresh: [String] = []
        for url in urls {
            if sourceURLs.contains(url) {
                duplicates += 1
                continue
            }
            sourceURLs.append(url)
            sources.append(SourceEntry(url: url,
                                       repo: Repo(name: SourceService.displayHost(for: url), apps: [])))
            fresh.append(url)
            added += 1
        }
        for url in fresh {
            Task { await refreshSource(url: url) }
        }
        return (added, duplicates)
    }

    @discardableResult
    func addSource(_ raw: String) async -> Bool {
        let result = await addSources(raw)
        if result.added == 0 && result.duplicates > 0 {
            alert = AppAlert(title: "重复的软件源", message: "该软件源已在列表中。")
        }
        return result.added > 0
    }

    /// Refreshes one source in place. On failure the existing entry (or its
    /// placeholder) is kept — sources are never hidden or classified as broken.
    func refreshSource(url: String) async {
        guard let repo = try? await SourceService.fetchSourceRaw(url: url) else { return }
        if let idx = sources.firstIndex(where: { $0.url == url }) {
            sources[idx].repo = repo
        } else {
            sources.append(SourceEntry(url: url, repo: repo))
        }
    }

    func removeSources(ids: Set<String>) {
        sourceURLs.removeAll { ids.contains($0) }
        sources.removeAll { ids.contains($0.id) }
    }

    func resetSources() {
        sourceURLs = Self.defaultSources
        sources.removeAll()
        UserDefaults.standard.removeObject(forKey: "appVersion")
        activeSheet = .whatsNew
        Task { await refresh() }
    }

    func dismissWhatsNew() {
        activeSheet = nil
        UserDefaults.standard.set(appVersion, forKey: "appVersion")
    }

    // MARK: - Queue operations

    private func makeQueueItem(name: String,
                               iconURL: String,
                               bundleIdentifier: String,
                               version: AppVersion) -> QueueItem {
        let candidates = SourceService.candidateURLs(for: version)
        let primary = resolvedURL(for: version) ?? candidates.ipa.first ?? candidates.tipa.first
        let fallback = candidates.ipa.first { $0 != primary }
        // format / osSatisfied remain nil here: both are detected only after enqueue.
        return QueueItem(action: .download,
                         name: name,
                         version: version.displayVersion,
                         iconURL: iconURL,
                         bundleIdentifier: bundleIdentifier,
                         downloadURL: primary,
                         fallbackDownloadURL: fallback,
                         format: nil,
                         phase: .waiting)
    }

    /// True when the package repository of `version` is already recorded as
    /// publishing .tipa packages. Those repositories skip the minimum-OS check.
    private func repositoryProvidesTipa(for version: AppVersion) -> Bool {
        let candidates = SourceService.candidateURLs(for: version)
        if let ipa = candidates.ipa.first, TipaRepoRegistry.shared.isTipaRepo(for: ipa) { return true }
        if let tipa = candidates.tipa.first, TipaRepoRegistry.shared.isTipaRepo(for: tipa) { return true }
        return false
    }

    /// Fills in queue-only metadata (minimum OS hint, resolving phase) before
    /// the item is appended, so enqueueing N items costs one AppState emission
    /// for the whole batch instead of N separate ones.
    private func prepareQueueItem(_ item: QueueItem, app: RepoApp, version: AppVersion) -> QueueItem {
        var prepared = item
        // Repositories known to publish .tipa skip the minimum-OS check entirely.
        let skipOS = repositoryProvidesTipa(for: version)
        let rawOS = skipOS ? nil : (version.minOSVersion ?? app.minOSVersion)
        prepared.minOSVersion = rawOS
        prepared.osSatisfied = skipOS ? nil : OSRequirement.isSatisfied(rawOS)
        prepared.errorMessage = nil
        prepared.phase = .resolving
        return prepared
    }

    /// Starts queue-only .tipa-first package resolution for an item already in
    /// `.resolving`. Results are coalesced and written with one queue mutation.
    private func launchResolution(for itemID: UUID, app: RepoApp, version: AppVersion) {
        upgradeTasks.removeValue(forKey: itemID)?.cancel()
        upgradeTasks[itemID] = Task { [weak self] in
            guard let self = self else { return }
            let resolved = await SourceService.resolvePreferredURL(for: version, preferTIPA: self.preferTIPA)
            guard !Task.isCancelled else { return }
            guard self.queue.contains(where: { $0.id == itemID }) else { return }
            let primary = resolved?.0 ?? self.resolvedURL(for: version)
            let result = ResolutionResult(
                primary: primary,
                format: resolved?.1 ?? self.resolvedFormat(for: version),
                fallback: SourceService.candidateURLs(for: version).ipa.first { $0 != primary }
            )
            self.enqueueResolution(result, for: itemID)
        }
    }

    private func enqueueResolution(_ result: ResolutionResult, for itemID: UUID) {
        pendingResolutions[itemID] = result
        guard !resolutionFlushScheduled else { return }
        resolutionFlushScheduled = true
        // Coalesce bursts of probe completions into one queue mutation.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            guard let self = self else { return }
            Task { @MainActor in
                self.flushResolutions()
            }
        }
    }

    private func flushResolutions() {
        resolutionFlushScheduled = false
        guard !pendingResolutions.isEmpty else { return }
        let results = pendingResolutions
        pendingResolutions.removeAll()
        var updatedQueue = queue
        var changed = false
        for idx in updatedQueue.indices {
            guard let result = results[updatedQueue[idx].id] else { continue }
            updatedQueue[idx].downloadURL = result.primary
            updatedQueue[idx].format = result.format
            updatedQueue[idx].fallbackDownloadURL = result.fallback
            // A resolved .tipa package comes from a .tipa repository: drop the
            // minimum-OS metadata now that the repository is known.
            if result.format == .tipa ||
                (result.primary.map { TipaRepoRegistry.shared.isTipaRepo(for: $0) } ?? false) {
                updatedQueue[idx].minOSVersion = nil
                updatedQueue[idx].osSatisfied = nil
            }
            if updatedQueue[idx].phase == .resolving { updatedQueue[idx].phase = .waiting }
            changed = true
        }
        if changed { queue = updatedQueue }
    }

    /// Re-runs queue-only checks for an item already in the queue: minimum OS
    /// hint (never blocking) and .tipa-first package resolution.
    private func startQueueChecks(for itemID: UUID, app: RepoApp, version: AppVersion) {
        guard let idx = queue.firstIndex(where: { $0.id == itemID }) else { return }
        let skipOS = repositoryProvidesTipa(for: version)
        let rawOS = skipOS ? nil : (version.minOSVersion ?? app.minOSVersion)
        let satisfied: Bool? = skipOS ? nil : OSRequirement.isSatisfied(rawOS)
        var updated = queue[idx]
        if updated.minOSVersion != rawOS || updated.osSatisfied != satisfied || updated.phase != .resolving {
            updated.minOSVersion = rawOS
            updated.osSatisfied = satisfied
            updated.errorMessage = nil
            updated.phase = .resolving
            queue[idx] = updated
        }
        launchResolution(for: itemID, app: app, version: version)
    }

    /// Mutates one queue item with a single @Published emission.
    @discardableResult
    private func updateQueueItem(_ id: UUID, _ mutate: (inout QueueItem) -> Void) -> Bool {
        guard let idx = queue.firstIndex(where: { $0.id == id }) else { return false }
        var copy = queue[idx]
        mutate(&copy)
        guard copy != queue[idx] else { return true }
        queue[idx] = copy
        return true
    }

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
        let base = makeQueueItem(name: app.name,
                                 iconURL: app.iconURL,
                                 bundleIdentifier: bundleID,
                                 version: version)
        guard base.downloadURL != nil else {
            alert = AppAlert(title: "无法安装", message: "该版本没有下载地址。")
            return
        }
        let item = prepareQueueItem(base, app: app, version: version)
        queue.append(item)
        pendingQueueVersions[item.id] = (app, version)
        activeSheet = .queue
        launchResolution(for: item.id, app: app, version: version)
    }

    func removeQueueItem(_ id: UUID) {
        guard !isProcessingQueue else { return }
        upgradeTasks.removeValue(forKey: id)?.cancel()
        pendingQueueVersions.removeValue(forKey: id)
        withAnimation(.easeInOut(duration: 0.2)) {
            queue.removeAll { $0.id == id }
        }
    }

    func clearQueue() {
        guard !isProcessingQueue else { return }
        upgradeTasks.values.forEach { $0.cancel() }
        upgradeTasks.removeAll()
        pendingQueueVersions.removeAll()
        progressStore.clear()
        withAnimation(.easeInOut(duration: 0.2)) { queue.removeAll() }
        InstalledAppsService.clearTemporaryFiles()
    }

    func clearFinishedQueueItems() {
        guard !isProcessingQueue else { return }
        let finishedIDs = queue.filter { $0.phase == .finished }.map(\.id)
        guard !finishedIDs.isEmpty else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            queue.removeAll { finishedIDs.contains($0.id) }
        }
        finishedIDs.forEach { pendingQueueVersions.removeValue(forKey: $0) }
    }

    /// Adds all outdated TrollStore apps in one @Published emission, opens the
    /// queue panel immediately, upgrades .tipa in parallel, then starts
    /// processing. Kept cheap on purpose: tapping "更新" must never stall the
    /// main thread while the queue panel slides in.
    func enqueueBatchUpdates(bundleIDs: Set<String>? = nil) async {
        let candidates = updateCandidates.filter { bundleIDs?.contains($0.bundleIdentifier) ?? true }
        guard !candidates.isEmpty else { return }
        guard !isProcessingQueue else { return }

        let selfBundle = Bundle.main.bundleIdentifier
        let alreadyQueued = Set(queue.compactMap { $0.bundleIdentifier })
        var newItems: [QueueItem] = []
        var pending: [(item: QueueItem, app: RepoApp, version: AppVersion)] = []
        var skippedSelf = false

        for candidate in candidates {
            if candidate.bundleIdentifier == selfBundle {
                skippedSelf = true
                continue
            }
            if alreadyQueued.contains(candidate.bundleIdentifier) { continue }
            let base = makeQueueItem(name: candidate.displayName,
                                     iconURL: candidate.app.iconURL,
                                     bundleIdentifier: candidate.bundleIdentifier,
                                     version: candidate.version)
            guard base.downloadURL != nil else { continue }
            let item = prepareQueueItem(base, app: candidate.app, version: candidate.version)
            newItems.append(item)
            pending.append((item, candidate.app, candidate.version))
        }

        guard !newItems.isEmpty else {
            if skippedSelf {
                alert = AppAlert(title: "仅 TrollApps 自身有更新", message: "请前往应用详情手动更新 TrollApps。")
            }
            return
        }

        // One emission appends the whole batch; opening the panel is a second.
        queue.append(contentsOf: newItems)
        for entry in pending {
            pendingQueueVersions[entry.item.id] = (entry.app, entry.version)
        }
        activeSheet = .queue
        for entry in pending {
            launchResolution(for: entry.item.id, app: entry.app, version: entry.version)
        }
        if skippedSelf {
            alert = AppAlert(title: "已加入批量更新", message: "已跳过 TrollApps 自身，请在应用详情中单独更新。")
        }
        await processQueue()
    }

    /// Maximum number of simultaneous downloads. Installations remain
    /// serialized so TrollStore's installer never gets overlapping requests.
    private static let maxConcurrentDownloads = 3

    func processQueue(onlyItemID: UUID? = nil) async {
        guard !isProcessingQueue, !queue.isEmpty else { return }
        isProcessingQueue = true
        if activeSheet != .queue { activeSheet = .queue }
        defer {
            progressStore.clear()
            isProcessingQueue = false
        }

        let targetIDs: [UUID] = queue.compactMap { (item: QueueItem) -> UUID? in
            if let onlyItemID = onlyItemID, item.id != onlyItemID { return nil }
            switch item.action {
            case .download, .install, .uninstall:
                return item.id
            case .finished:
                return nil
            }
        }
        guard !targetIDs.isEmpty else { return }

        // Each item runs in its own task: at most three download at once,
        // while installation is guarded by a serial gate. No TaskGroup is used
        // because iOS 16.1's Swift 5.7 runtime aborts inside TaskGroup::offer.
        let downloadSlots = AsyncSemaphore(Self.maxConcurrentDownloads)
        let installGate = AsyncMutex()
        var tasks: [Task<Bool, Never>] = []
        tasks.reserveCapacity(targetIDs.count)
        for itemID in targetIDs {
            tasks.append(Task<Bool, Never> { @MainActor [weak self] in
                guard let self = self else { return false }
                return await self.processQueueItem(itemID: itemID,
                                                   downloadSlots: downloadSlots,
                                                   installGate: installGate)
            })
        }

        var installedCount = 0
        for task in tasks {
            if await task.value { installedCount += 1 }
        }

        if let onlyItemID = onlyItemID {
            upgradeTasks.removeValue(forKey: onlyItemID)?.cancel()
            pendingQueueVersions.removeValue(forKey: onlyItemID)
        } else {
            upgradeTasks.values.forEach { $0.cancel() }
            upgradeTasks.removeAll()
            pendingQueueVersions.removeAll()
        }
        loadInstalledApps()
        let failed = queue.filter { $0.phase == .failed }.count
        if failed > 0 {
            alert = AppAlert(title: "队列执行完毕", message: "有 \(failed) 项失败，可在队列中点击「重试」。")
        } else if installedCount > 0 {
            alert = AppAlert(title: "安装完成", message: "已成功完成 \(installedCount) 项，并已从队列中移除。")
        }
    }

    /// Runs the full lifecycle of one queue item: resolve -> download (slot
    /// limited) -> serialized install. Always hops back to the main actor
    /// between stages; only value-type IDs are captured by child tasks.
    @MainActor
    private func processQueueItem(itemID: UUID,
                                  downloadSlots: AsyncSemaphore,
                                  installGate: AsyncMutex) async -> Bool {
        guard let initial = queue.first(where: { $0.id == itemID }) else { return false }
        switch initial.action {
        case .download, .install:
            // Queue-only checks (TIPA preference + minimum OS) already run in
            // the background; awaiting here costs one probe round-trip.
            if let task = upgradeTasks.removeValue(forKey: itemID) {
                await task.value
            }
            // Apply this item's probe result (and any other pending ones)
            // before reading downloadURL / format below.
            flushResolutions()
            guard let snapshot = queue.first(where: { $0.id == itemID }),
                  snapshot.downloadURL != nil else { return false }

            await downloadSlots.wait()
            // Progress ticks go to the dedicated store (never AppState), so
            // they only refresh the downloading row, footer and mini bar.
            progressStore.begin(id: itemID)
            updateQueueItem(itemID) {
                $0.phase = .downloading
                $0.errorMessage = nil
            }
            let format = snapshot.format
                ?? (SourceService.pathExtension(of: snapshot.downloadURL ?? "") == "tipa" ? .tipa : .ipa)
            let destination = DownloadedFilesService.makeDestinationURL(
                name: snapshot.name,
                bundleIdentifier: snapshot.bundleIdentifier,
                version: snapshot.version ?? "",
                format: format,
                existing: downloadedFiles
            )
            let result = await DownloadService.download(item: snapshot,
                                                        destination: destination,
                                                        accelerate: accelerateDownloads) { [weak self] progress in
                Task { @MainActor [weak self] in
                    self?.progressStore.update(id: itemID, progress)
                }
            }
            // Release the download slot before installing so other items can
            // start downloading immediately.
            downloadSlots.signal()
            progressStore.finish(id: itemID)
            switch result {
            case .success(let fileURL):
                // The downloaded package stays in Documents/Downloads (download
                // manager, 30-day retention); installing stages a temporary copy
                // so the saved file is never removed by TrollStore's helper.
                recordDownloadedPackage(for: snapshot, fileURL: fileURL, format: format)
                updateQueueItem(itemID) { $0.phase = .installing }
                await installGate.acquire()
                let installResult = await Task.detached(priority: .userInitiated) {
                    TrollStoreService.installSavedPackage(at: fileURL)
                }.value
                installGate.release()
                switch installResult {
                case .success:
                    // Successfully installed apps leave the queue immediately.
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        queue.removeAll { $0.id == itemID }
                    }
                    pendingQueueVersions.removeValue(forKey: itemID)
                    upgradeTasks.removeValue(forKey: itemID)?.cancel()
                    return true
                case .failure(let message):
                    updateQueueItem(itemID) {
                        $0.phase = .failed
                        $0.errorMessage = message.localizedDescription
                    }
                }
            case .failure(let message):
                updateQueueItem(itemID) {
                    $0.phase = .failed
                    $0.errorMessage = message.localizedDescription
                }
            }

        case .uninstall:
            if let bundleID = initial.bundleIdentifier {
                updateQueueItem(itemID) { $0.phase = .installing }
                await installGate.acquire()
                let result = await Task.detached(priority: .userInitiated) {
                    TrollStoreService.uninstallApp(bundleIdentifier: bundleID)
                }.value
                installGate.release()
                switch result {
                case .success:
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        queue.removeAll { $0.id == itemID }
                    }
                    pendingQueueVersions.removeValue(forKey: itemID)
                    upgradeTasks.removeValue(forKey: itemID)?.cancel()
                    return true
                case .failure(let message):
                    updateQueueItem(itemID) {
                        $0.phase = .failed
                        $0.errorMessage = message.localizedDescription
                    }
                }
            }

        case .finished:
            break
        }
        return false
    }

    // MARK: - Retry failed items

    private func pendingVersion(for item: QueueItem) -> (app: RepoApp, version: AppVersion)? {
        guard let bundleID = item.bundleIdentifier else { return nil }
        for entry in sources {
            for app in entry.repo.apps
                where app.bundleIdentifier?.caseInsensitiveCompare(bundleID) == .orderedSame {
                if let version = app.availableVersions.first(where: { resolvedURL(for: $0) == item.downloadURL }) {
                    return (app, version)
                }
                if let version = app.latestVersion {
                    return (app, version)
                }
            }
        }
        return nil
    }

    private func resetFailedItem(at index: Int) {
        let id = queue[index].id
        updateQueueItem(id) {
            $0.phase = .waiting
            $0.errorMessage = nil
            $0.retryCount += 1
        }
        progressStore.finish(id: id)
        if let pair = pendingVersion(for: queue[index]) {
            pendingQueueVersions[id] = pair
            startQueueChecks(for: id, app: pair.app, version: pair.version)
        }
    }

    func retryQueueItem(_ id: UUID) {
        guard !isProcessingQueue else { return }
        guard let index = queue.firstIndex(where: { $0.id == id }),
              queue[index].phase == .failed,
              queue[index].downloadURL != nil else { return }
        resetFailedItem(at: index)
        Task { await processQueue(onlyItemID: id) }
    }

    func retryFailedQueueItems() {
        guard !isProcessingQueue else { return }
        let retryable = queue.indices.filter {
            queue[$0].phase == .failed && queue[$0].downloadURL != nil
        }
        guard !retryable.isEmpty else { return }
        for index in retryable { resetFailedItem(at: index) }
        Task { await processQueue() }
    }

    var retryableFailedCount: Int {
        queue.filter { $0.phase == .failed && $0.downloadURL != nil }.count
    }

    func uninstall(app: InstalledApp) async {
        let result = await Task.detached(priority: .userInitiated) {
            TrollStoreService.uninstallApp(bundleIdentifier: app.id)
        }.value
        switch result {
        case .success:
            loadInstalledApps()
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

// MARK: - Async coordination primitives

/// Counting semaphore for async callers (limits concurrent downloads).
final class AsyncSemaphore: @unchecked Sendable {
    private let lock = NSLock()
    private var available: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(_ value: Int) {
        self.available = max(1, value)
    }

    func wait() async {
        lock.lock()
        if available > 0 {
            available -= 1
            lock.unlock()
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiters.append(continuation)
            lock.unlock()
        }
    }

    func signal() {
        lock.lock()
        if waiters.isEmpty {
            available += 1
            lock.unlock()
        } else {
            let next = waiters.removeFirst()
            lock.unlock()
            next.resume()
        }
    }
}

/// Non-reentrant async mutex (serializes TrollStore install/uninstall calls).
final class AsyncMutex: @unchecked Sendable {
    private let lock = NSLock()
    private var locked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        lock.lock()
        if !locked {
            locked = true
            lock.unlock()
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiters.append(continuation)
            lock.unlock()
        }
    }

    func release() {
        lock.lock()
        if waiters.isEmpty {
            locked = false
            lock.unlock()
        } else {
            let next = waiters.removeFirst()
            lock.unlock()
            next.resume()
        }
    }
}
