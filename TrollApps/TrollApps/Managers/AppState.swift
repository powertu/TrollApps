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
    @Published var isResolvingPackages = false
    @Published var isProcessingQueue = false
    @Published var activeSheet: AppSheet?
    @Published var lastRefresh: Date?
    @Published var alert: AppAlert?

    /// Background .tipa upgrade tasks keyed by queue item ID. They start as
    /// soon as an item is optimistically added so the UI never waits on probes.
    private var upgradeTasks: [UUID: Task<Void, Never>] = [:]
    private var resolutionTask: Task<Void, Never>?
    private var isInitializing = true

    var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "3.3.1"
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
        isInitializing = false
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
                // Yield to the main run loop every 20 icons so scrolling stays smooth.
                if index % 20 == 19 { await Task.yield() }
            }
            self.installedApps = result
        }
    }

    // MARK: - Computed helpers

    var allApps: [RepoApp] {
        sources.flatMap { $0.repo.apps }
    }

    var updateCandidatesByBundleID: [String: UpdateCandidate] {
        Dictionary(updateCandidates.map { ($0.bundleIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var updateCandidates: [UpdateCandidate] {
        let installed = installedApps.filter { $0.isTrollStore }
        var byBundleID: [String: RepoApp] = [:]
        for entry in sources {
            for app in entry.repo.apps {
                guard let id = app.bundleIdentifier, !id.isEmpty else { continue }
                if byBundleID[id] == nil { byBundleID[id] = app }
            }
        }
        var result: [UpdateCandidate] = []
        for app in installed {
            guard let match = byBundleID[app.id],
                  let version = match.latestVersion,
                  !version.version.isEmpty,
                  VersionCompare.isNewer(version.version, than: app.version),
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

    /// Fast source refresh: download and publish JSON only. Package format
    /// probing runs in a separate, budgeted background task so first launch
    /// renders the catalogue immediately instead of waiting on ~1,500 HEAD requests.
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let urls = sourceURLs
        let results = await withTaskGroup(of: (String, Result<Repo, Error>).self) { group -> [(String, Result<Repo, Error>)] in
            var iterator = urls.makeIterator()
            for _ in 0..<min(6, urls.count) {
                guard let url = iterator.next() else { break }
                group.addTask {
                    do { return (url, .success(try await SourceService.fetchSourceRaw(url: url))) }
                    catch { return (url, .failure(error)) }
                }
            }
            var collected: [(String, Result<Repo, Error>)] = []
            for await result in group {
                collected.append(result)
                if let next = iterator.next() {
                    let url = next
                    group.addTask {
                        do { return (url, .success(try await SourceService.fetchSourceRaw(url: url))) }
                        catch { return (url, .failure(error)) }
                    }
                }
            }
            return collected
        }

        var fetched: [SourceEntry] = []
        var broken: [BrokenSource] = []
        for (url, result) in results {
            switch result {
            case .success(let repo): fetched.append(SourceEntry(url: url, repo: repo))
            case .failure(let error): broken.append(BrokenSource(url: url, reason: error.localizedDescription))
            }
        }

        // Preserve original source order without trapping on duplicate URLs.
        var order: [String: Int] = [:]
        for (offset, url) in urls.enumerated() where order[url] == nil {
            order[url] = offset
        }
        sources = fetched.sorted { (order[$0.url] ?? Int.max) < (order[$1.url] ?? Int.max) }
        brokenSources = broken
        lastRefresh = Date()
        startBackgroundResolution()
    }

    /// Bounded background .tipa / .ipa resolution. Uses the persisted probe cache
    /// first, caps concurrency and total wall time, and never blocks source refresh.
    private func startBackgroundResolution() {
        resolutionTask?.cancel()
        let pending = sources
        let preferTIPA = self.preferTIPA
        guard !pending.isEmpty else {
            isResolvingPackages = false
            return
        }
        isResolvingPackages = true
        resolutionTask = Task { [weak self] in
            guard let self = self else { return }
            await withTaskGroup(of: (String, Repo).self) { group in
                var iterator = pending.makeIterator()
                for _ in 0..<min(2, pending.count) {
                    guard let entry = iterator.next() else { break }
                    group.addTask {
                        (entry.url, await SourceService.resolveRepoPackages(entry.repo, preferTIPA: preferTIPA))
                    }
                }
                for await (url, repo) in group {
                    guard !Task.isCancelled else { break }
                    if let idx = self.sources.firstIndex(where: { $0.url == url }) {
                        self.sources[idx].repo = repo
                    }
                    if let next = iterator.next() {
                        group.addTask {
                            (next.url, await SourceService.resolveRepoPackages(next.repo, preferTIPA: preferTIPA))
                        }
                    }
                }
            }
            if !Task.isCancelled { self.isResolvingPackages = false }
        }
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
                let repo = try await SourceService.fetchSourceRaw(url: url)
                sourceURLs.append(url)
                sources.append(SourceEntry(url: url, repo: repo))
                added += 1
            } catch {
                sourceURLs.append(url)
                brokenSources.append(BrokenSource(url: url, reason: error.localizedDescription))
                added += 1
            }
        }

        if added > 0 {
            startBackgroundResolution()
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

    private func makeQueueItem(name: String,
                               iconURL: String,
                               bundleIdentifier: String,
                               version: AppVersion) -> QueueItem {
        let candidates = SourceService.candidateURLs(for: version)
        let primary = resolvedURL(for: version) ?? candidates.ipa.first ?? candidates.tipa.first
        let format = resolvedFormat(for: version)
            ?? (primary.map { SourceService.pathExtension(of: $0) == "tipa" ? PackageFormat.tipa : .ipa })
        let fallback = candidates.ipa.first { $0 != primary }
        return QueueItem(action: .download,
                         name: name,
                         iconURL: iconURL,
                         bundleIdentifier: bundleIdentifier,
                         downloadURL: primary,
                         fallbackDownloadURL: fallback,
                         format: format,
                         phase: .waiting)
    }

    /// Upgrades an already-visible queue item to .tipa in the background.
    /// The caller never waits on network probes, so "获取/更新" responds instantly.
    private func startFormatUpgrade(for itemID: UUID, version: AppVersion) {
        guard preferTIPA, resolvedFormat(for: version) != .tipa else { return }
        upgradeTasks[itemID]?.cancel()
        if let idx = queue.firstIndex(where: { $0.id == itemID }), queue[idx].phase == .waiting {
            queue[idx].phase = .resolving
        }
        upgradeTasks[itemID] = Task { [weak self] in
            guard let self = self else { return }
            let resolved = await SourceService.resolvePreferredURL(for: version, preferTIPA: true)
            guard let resolved = resolved, !Task.isCancelled else { return }
            guard let idx = self.queue.firstIndex(where: { $0.id == itemID }) else { return }
            if self.queue[idx].phase == .resolving { self.queue[idx].phase = .waiting }
            if resolved.1 == .tipa || self.queue[idx].format != .tipa {
                self.queue[idx].downloadURL = resolved.0
                self.queue[idx].format = resolved.1
                if self.queue[idx].fallbackDownloadURL == nil {
                    self.queue[idx].fallbackDownloadURL = SourceService.candidateURLs(for: version).ipa.first { $0 != resolved.0 }
                }
            }
        }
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
        let item = makeQueueItem(name: app.name,
                                 iconURL: app.iconURL,
                                 bundleIdentifier: bundleID,
                                 version: version)
        guard item.downloadURL != nil else {
            alert = AppAlert(title: "无法安装", message: "该版本没有下载地址。")
            return
        }
        queue.append(item)
        activeSheet = .queue
        startFormatUpgrade(for: item.id, version: version)
    }

    func removeQueueItem(_ id: UUID) {
        guard !isProcessingQueue else { return }
        upgradeTasks.removeValue(forKey: id)?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) {
            queue.removeAll { $0.id == id }
        }
    }

    func clearQueue() {
        guard !isProcessingQueue else { return }
        upgradeTasks.values.forEach { $0.cancel() }
        upgradeTasks.removeAll()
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
    }

    /// Adds all outdated TrollStore apps in one @Published emission, opens the
    /// queue immediately, upgrades .tipa in parallel, then starts processing.
    func enqueueBatchUpdates(bundleIDs: Set<String>? = nil) async {
        let candidates = updateCandidates.filter { bundleIDs?.contains($0.bundleIdentifier) ?? true }
        guard !candidates.isEmpty else { return }
        guard !isProcessingQueue else { return }

        let selfBundle = Bundle.main.bundleIdentifier
        var newItems: [QueueItem] = []
        var skippedSelf = false

        for candidate in candidates {
            if candidate.bundleIdentifier == selfBundle {
                skippedSelf = true
                continue
            }
            if hasQueuedItem(candidate.bundleIdentifier) { continue }
            let item = makeQueueItem(name: candidate.displayName,
                                     iconURL: candidate.app.iconURL,
                                     bundleIdentifier: candidate.bundleIdentifier,
                                     version: candidate.version)
            guard item.downloadURL != nil else { continue }
            newItems.append(item)
        }

        guard !newItems.isEmpty else {
            if skippedSelf {
                alert = AppAlert(title: "仅 TrollApps 自身有更新", message: "请前往应用详情手动更新 TrollApps。")
            }
            return
        }

        queue.append(contentsOf: newItems)
        activeSheet = .queue
        for item in newItems {
            if let candidate = candidates.first(where: { $0.bundleIdentifier == item.bundleIdentifier }) {
                startFormatUpgrade(for: item.id, version: candidate.version)
            }
        }
        if skippedSelf {
            alert = AppAlert(title: "已加入批量更新", message: "已跳过 TrollApps 自身，请在应用详情中单独更新。")
        }
        await processQueue()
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
                // All upgrades run concurrently; awaiting one item's task costs
                // a single probe round-trip rather than N sequential probes.
                if let task = upgradeTasks.removeValue(forKey: item.id) {
                    await task.value
                }
                guard index < queue.count else { break }
                let current = queue[index]
                queue[index].phase = .downloading
                queue[index].progress = 0
                let result = await DownloadService.download(item: current) { [weak self] fraction in
                    Task { @MainActor in
                        guard let self = self,
                              let pos = self.queue.firstIndex(where: { $0.id == current.id }) else { return }
                        let percent = min(100, max(0, fraction * 100))
                        // Throttle @Published writes so SwiftUI does not re-render on every byte.
                        guard abs(percent - self.queue[pos].progress) >= 1 || percent >= 100 else { return }
                        self.queue[pos].progress = percent
                    }
                }
                switch result {
                case .success(let fileURL):
                    queue[index].phase = .installing
                    let installResult = await Task.detached(priority: .userInitiated) {
                        TrollStoreService.installPackage(at: fileURL)
                    }.value
                    switch installResult {
                    case .success:
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            queue[index].action = .finished
                            queue[index].phase = .finished
                            queue[index].progress = 100
                        }
                        // Keep the resolved package format (TIPA/IPA) from the source,
                        // even though the staged file is always named .ipa.
                    case .failure(let message):
                        queue[index].phase = .failed
                        queue[index].errorMessage = message.localizedDescription
                        try? FileManager.default.removeItem(at: fileURL)
                    }
                case .failure(let message):
                    queue[index].phase = .failed
                    queue[index].errorMessage = message.localizedDescription
                }

            case .uninstall:
                if let bundleID = item.bundleIdentifier {
                    queue[index].phase = .installing
                    let result = await Task.detached(priority: .userInitiated) {
                        TrollStoreService.uninstallApp(bundleIdentifier: bundleID)
                    }.value
                    switch result {
                    case .success:
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            queue[index].action = .finished
                            queue[index].phase = .finished
                        }
                    case .failure(let message):
                        queue[index].phase = .failed
                        queue[index].errorMessage = message.localizedDescription
                    }
                }

            case .finished:
                break
            }
            index += 1
        }

        upgradeTasks.values.forEach { $0.cancel() }
        upgradeTasks.removeAll()
        loadInstalledApps()
        let failed = queue.filter { $0.phase == .failed }.count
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
