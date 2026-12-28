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

    /// Background queue-only checks (minimum OS + .tipa preference) keyed by item ID.
    /// They start as soon as an item is optimistically added so the UI never waits on probes.
    private var upgradeTasks: [UUID: Task<Void, Never>] = [:]
    private var pendingQueueVersions: [UUID: (app: RepoApp, version: AppVersion)] = [:]
    private var isInitializing = true

    var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "3.4.0"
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

    /// Refreshes every subscribed source. Package format probing and minimum OS
    /// checks are deliberately NOT performed here — they only run after an app
    /// enters the download queue.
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

    /// Batch import, matching LCSign's "paste all and read once" workflow.
    @discardableResult
    func addSources(_ raw: String) async -> (added: Int, failed: Int, duplicates: Int) {
        let urls = Self.parseSourceURLs(raw)
        guard !urls.isEmpty else { return (0, 0, 0) }
        var added = 0
        var failed = 0
        var duplicates = 0
        for url in urls {
            if sourceURLs.contains(url) || brokenSources.contains(where: { $0.url == url }) {
                duplicates += 1
                continue
            }
            do {
                let repo = try await SourceService.fetchSourceRaw(url: url)
                sourceURLs.append(url)
                sources.append(SourceEntry(url: url, repo: repo))
                added += 1
            } catch {
                sourceURLs.append(url)
                brokenSources.append(BrokenSource(url: url, reason: error.localizedDescription))
                failed += 1
            }
        }
        return (added, failed, duplicates)
    }

    @discardableResult
    func addSource(_ raw: String) async -> Bool {
        let result = await addSources(raw)
        if result.added == 0 && result.failed == 0 {
            alert = AppAlert(title: "重复的软件源", message: "该软件源已在列表中。")
        }
        return result.added > 0 || result.failed > 0
    }

    /// Retries a single broken source without touching the rest of the list.
    func retrySource(url: String) async {
        brokenSources.removeAll { $0.url == url }
        do {
            let repo = try await SourceService.fetchSourceRaw(url: url)
            if !sources.contains(where: { $0.url == url }) {
                sources.append(SourceEntry(url: url, repo: repo))
            } else if let idx = sources.firstIndex(where: { $0.url == url }) {
                sources[idx].repo = repo
            }
        } catch {
            brokenSources.append(BrokenSource(url: url, reason: error.localizedDescription))
        }
    }

    /// Refreshes one source in place.
    func refreshSource(url: String) async {
        do {
            let repo = try await SourceService.fetchSourceRaw(url: url)
            if let idx = sources.firstIndex(where: { $0.url == url }) {
                sources[idx].repo = repo
            } else {
                sources.append(SourceEntry(url: url, repo: repo))
            }
            brokenSources.removeAll { $0.url == url }
        } catch {
            brokenSources.removeAll { $0.url == url }
            brokenSources.append(BrokenSource(url: url, reason: error.localizedDescription))
        }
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
        brokenSources.removeAll()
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
                         iconURL: iconURL,
                         bundleIdentifier: bundleIdentifier,
                         downloadURL: primary,
                         fallbackDownloadURL: fallback,
                         format: nil,
                         phase: .waiting)
    }

    /// Runs both queue-only checks for an item: minimum OS compatibility and
    /// .tipa-first package resolution. Never called before the item is in the queue.
    private func startQueueChecks(for itemID: UUID, app: RepoApp, version: AppVersion) {
        upgradeTasks.removeValue(forKey: itemID)?.cancel()
        let rawOS = version.minOSVersion ?? app.minOSVersion
        let satisfied = OSRequirement.isSatisfied(rawOS)
        guard let idx = queue.firstIndex(where: { $0.id == itemID }) else { return }
        queue[idx].minOSVersion = rawOS
        queue[idx].osSatisfied = satisfied
        if !satisfied {
            queue[idx].format = nil
            queue[idx].phase = .failed
            let required = OSRequirement.label(for: rawOS) ?? (rawOS ?? "")
            queue[idx].errorMessage = "系统版本不兼容：需要 \(required)，当前为 iOS \(UIDevice.current.systemVersion)"
            return
        }
        queue[idx].phase = .resolving
        upgradeTasks[itemID] = Task { [weak self] in
            guard let self = self else { return }
            let resolved = await SourceService.resolvePreferredURL(for: version, preferTIPA: self.preferTIPA)
            guard !Task.isCancelled else { return }
            guard let idx = self.queue.firstIndex(where: { $0.id == itemID }) else { return }
            let primary = resolved?.0 ?? self.resolvedURL(for: version)
            self.queue[idx].downloadURL = primary
            self.queue[idx].format = resolved?.1 ?? self.resolvedFormat(for: version)
            self.queue[idx].fallbackDownloadURL = SourceService.candidateURLs(for: version).ipa.first { $0 != primary }
            if self.queue[idx].phase == .resolving { self.queue[idx].phase = .waiting }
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
        pendingQueueVersions[item.id] = (app, version)
        activeSheet = .queue
        startQueueChecks(for: item.id, app: app, version: version)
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
                pendingQueueVersions[item.id] = (candidate.app, candidate.version)
                startQueueChecks(for: item.id, app: candidate.app, version: candidate.version)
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
            // Incompatible OS versions were rejected during queue-only detection.
            if item.osSatisfied == false {
                index += 1
                continue
            }
            switch item.action {
            case .download, .install:
                // All queue-only checks run concurrently; awaiting one item's task
                // costs a single probe round-trip rather than N sequential probes.
                if let task = upgradeTasks.removeValue(forKey: item.id) {
                    await task.value
                }
                guard index < queue.count else { break }
                let current = queue[index]
                if current.osSatisfied == false || current.downloadURL == nil {
                    index += 1
                    continue
                }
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
        pendingQueueVersions.removeAll()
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
