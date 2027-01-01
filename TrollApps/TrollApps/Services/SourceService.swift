//
//  SourceService.swift
//  TrollApps
//
//  Source fetching, URL normalization, base64 source bundles and
//  ".tipa preferred, .ipa fallback" package resolution.
//

import Foundation

enum SourceService {

    // MARK: - Caches (actor-isolated for Swift 6 async safety, persisted on disk)

    private actor CacheStore {
        struct CachedResolution: Codable {
            let url: String
            let format: PackageFormat
            let date: Date
        }
        struct CachedProbe: Codable {
            let value: Bool
            let date: Date
        }
        struct CachedAssets: Codable {
            let urls: [String]
            let date: Date
        }
        struct Snapshot: Codable {
            var resolutions: [String: CachedResolution] = [:]
            var probes: [String: CachedProbe] = [:]
            var githubAssets: [String: CachedAssets] = [:]
            var etags: [String: String] = [:]
        }

        private let cacheTTL: TimeInterval = 24 * 60 * 60
        private let githubCacheTTL: TimeInterval = 24 * 60 * 60
        private var resolutions: [String: CachedResolution] = [:]
        private var probes: [String: CachedProbe] = [:]
        private var githubAssets: [String: CachedAssets] = [:]
        private var etags: [String: String] = [:]
        private var githubAssetsInflight: [String: Task<[String], Never>] = [:]
        /// Anonymous GitHub API allows 60 requests/hour; cap per launch and
        /// stop immediately on 403/429 so a large source never triggers rate-limit storms.
        private var githubAPIBudget = 12
        private var githubRateLimited = false
        private var githubRepoAPIBudget = 40
        private var githubRepoRateLimited = false
        private var persistScheduled = false
        private var persistGeneration = 0
        private static let persistLock = NSLock()
        private static var writeGeneration = 0

        private let snapshotURL: URL? = {
            guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
                return nil
            }
            return base.appendingPathComponent("TrollApps/package-cache.json", isDirectory: false)
        }()

        init() {
            guard let url = snapshotURL,
                  let data = try? Data(contentsOf: url),
                  let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
            let now = Date()
            resolutions = snapshot.resolutions.filter { now.timeIntervalSince($0.value.date) < cacheTTL }
            probes = snapshot.probes.filter { now.timeIntervalSince($0.value.date) < cacheTTL }
            githubAssets = snapshot.githubAssets.filter { now.timeIntervalSince($0.value.date) < githubCacheTTL }
            etags = snapshot.etags
        }

        func clear() {
            resolutions.removeAll()
            probes.removeAll()
            githubAssets.removeAll()
            etags.removeAll()
            githubAssetsInflight.removeAll()
            githubAPIBudget = 12
            githubRateLimited = false
            githubRepoAPIBudget = 40
            githubRepoRateLimited = false
            persistGeneration += 1
            Self.persistLock.lock()
            Self.writeGeneration += 1
            Self.persistLock.unlock()
            persistScheduled = false
            if let url = snapshotURL {
                try? FileManager.default.removeItem(at: url)
            }
        }

        func resolution(for key: String) -> CachedResolution? {
            guard let entry = resolutions[key],
                  Date().timeIntervalSince(entry.date) < cacheTTL else { return nil }
            return entry
        }

        func setResolution(_ url: String, format: PackageFormat, for key: String) {
            resolutions[key] = CachedResolution(url: url, format: format, date: Date())
            schedulePersist()
        }

        func probe(for url: String) -> Bool? {
            guard let entry = probes[url],
                  Date().timeIntervalSince(entry.date) < cacheTTL else { return nil }
            return entry.value
        }

        func setProbe(_ exists: Bool, for url: String) {
            probes[url] = CachedProbe(value: exists, date: Date())
            schedulePersist()
        }

        func githubAssets(for api: String) -> [String]? {
            guard let entry = githubAssets[api],
                  Date().timeIntervalSince(entry.date) < githubCacheTTL else { return nil }
            return entry.urls
        }

        func setGithubAssets(_ urls: [String], for api: String) {
            githubAssets[api] = CachedAssets(urls: urls, date: Date())
            schedulePersist()
        }

        func inflightGithubTask(for api: String) -> Task<[String], Never>? {
            githubAssetsInflight[api]
        }

        func setInflightGithubTask(_ task: Task<[String], Never>, for api: String) {
            githubAssetsInflight[api] = task
        }

        func clearInflightGithubTask(for api: String) {
            githubAssetsInflight.removeValue(forKey: api)
        }

        func canRequestGithubAPI() -> Bool {
            !githubRateLimited && githubAPIBudget > 0
        }

        func consumeGithubAPI() {
            if githubAPIBudget > 0 { githubAPIBudget -= 1 }
        }

        func markGithubRateLimited() {
            githubRateLimited = true
        }

        func canRequestGithubRepoAPI() -> Bool {
            !githubRepoRateLimited && githubRepoAPIBudget > 0
        }

        func consumeGithubRepoAPI() {
            if githubRepoAPIBudget > 0 { githubRepoAPIBudget -= 1 }
        }

        func markGithubRepoRateLimited() {
            githubRepoRateLimited = true
        }

        func etag(for url: String) -> String? { etags[url] }

        func setEtag(_ etag: String, for url: String) {
            etags[url] = etag
            schedulePersist()
        }

        func clearEtag(for url: String) {
            guard etags.removeValue(forKey: url) != nil else { return }
            schedulePersist()
        }

        private func schedulePersist() {
            guard !persistScheduled, let url = snapshotURL else { return }
            persistScheduled = true
            let generation = persistGeneration
            let snapshot = Snapshot(resolutions: resolutions, probes: probes,
                                    githubAssets: githubAssets, etags: etags)
            Self.persistLock.lock()
            let writeToken = Self.writeGeneration
            Self.persistLock.unlock()
            // Pure GCD write: keep String-keyed snapshot data out of child tasks
            // on iOS 16.1, whose Swift 5.7 runtime can corrupt String storage.
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) {
                Self.persistLock.lock()
                let stillCurrent = writeToken == Self.writeGeneration
                Self.persistLock.unlock()
                if stillCurrent { Self.flush(snapshot: snapshot, to: url) }
                Task { [weak self] in await self?.clearPersistScheduled(generation: generation) }
            }
        }

        private func clearPersistScheduled(generation: Int) {
            guard persistGeneration == generation else { return }
            persistScheduled = false
        }

        private static func flush(snapshot: Snapshot, to url: URL) {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            let folder = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Caps simultaneous HEAD/Range probes across all source refreshes so
    /// transient connection failures never cause a false "TIPA not found".
    private actor ProbeLimiter {
        static let shared = ProbeLimiter()
        private let limit = 6
        private var available = 6
        private var waiters: [CheckedContinuation<Void, Never>] = []

        func acquire() async {
            if available > 0 {
                available -= 1
                return
            }
            await withCheckedContinuation { waiters.append($0) }
        }

        func release() {
            if let first = waiters.first {
                waiters.removeFirst()
                first.resume()
            } else if available < limit {
                available += 1
            }
        }
    }

    private static let cacheStore = CacheStore()

    static func clearResolutionCache() {
        Task { await cacheStore.clear() }
    }

    // MARK: - URL helpers

    static func normalizeURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("https://") || lower.hasPrefix("http://") { return trimmed }
        // Reject every other scheme (file://, javascript:, ftp:// ...) instead
        // of handing attacker-controlled schemes to URLSession or WebKit.
        if trimmed.contains("://") { return "" }
        return "https://" + trimmed
    }

    /// Compact host label for source cards, e.g. "raw.githubusercontent.com".
    static func displayHost(for rawURL: String) -> String {
        guard let components = URLComponents(string: normalizeURL(rawURL)),
              let host = components.host, !host.isEmpty else { return rawURL }
        return host.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
    }

    /// Stable, short filename for the last-good source JSON snapshot.
    private static func sourceCacheURL(for normalizedURL: String) -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in normalizedURL.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        let key = String(format: "%016llx", hash)
        return base.appendingPathComponent("TrollApps/source-cache/\(key).json", isDirectory: false)
    }

    static func encodeSources(_ urls: [String]) -> String {
        let joined = urls.joined(separator: ",")
        guard let data = joined.data(using: .utf8) else { return "" }
        return "repo[" + data.base64EncodedString() + "]"
    }

    static func decodeSources(_ raw: String) -> [String]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("repo["), trimmed.hasSuffix("]") else { return nil }
        let start = trimmed.index(trimmed.startIndex, offsetBy: 5)
        let end = trimmed.index(before: trimmed.endIndex)
        guard start < end else { return nil }
        let encoded = String(trimmed[start..<end])
        guard let data = Data(base64Encoded: encoded),
              let decoded = String(data: data, encoding: .utf8) else { return nil }
        return decoded.split(separator: ",")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Extracts package extension from a URL, ignoring query string and fragment.
    static func pathExtension(of urlString: String) -> String {
        guard let components = URLComponents(string: urlString),
              let path = components.path as String? else { return "" }
        return (path as NSString).pathExtension.lowercased()
    }

    static func replacingExtension(_ urlString: String, with ext: String) -> String? {
        guard var components = URLComponents(string: urlString),
              let path = components.path as String? else { return nil }
        return replacingPathExtension(path, in: &components, with: ext)
    }

    private static func replacingPathExtension(_ path: String,
                                               in components: inout URLComponents,
                                               with ext: String) -> String? {
        let base = (path as NSString).deletingPathExtension as NSString
        let directory = base.deletingLastPathComponent
        let filename = base.lastPathComponent
        guard !filename.isEmpty else { return nil }
        let newPath = directory.isEmpty ? "/\(filename).\(ext)" : "\(directory)/\(filename).\(ext)"
        components.path = path.hasPrefix("/") ? newPath : String(newPath.dropFirst())
        return components.url?.absoluteString
    }

    /// Derives likely sibling .tipa filenames when the repo publishes an .ipa
    /// whose name differs from the .tipa asset (e.g. App-1.0-unsigned.ipa vs App-1.0.tipa).
    private static func siblingTipaVariants(_ urlString: String) -> [String] {
        guard let components = URLComponents(string: urlString),
              let path = components.path as String? else { return [] }
        let nsPath = path as NSString
        guard nsPath.pathExtension.lowercased() == "ipa" else { return [] }
        let base = nsPath.deletingPathExtension as NSString
        let filename = base.lastPathComponent
        let directory = base.deletingLastPathComponent
        var stems = [filename]
        for suffix in ["-unsigned", "_unsigned", "-unencrypted", "-ipa", "-raw", "-trollstore"] {
            if filename.lowercased().hasSuffix(suffix.lowercased()) {
                stems.append(String(filename.dropLast(suffix.count)))
            }
        }
        return stems.compactMap { stem -> String? in
            guard !stem.isEmpty else { return nil }
            var copy = components
            let newPath = directory.isEmpty ? "/\(stem).tipa" : "\(directory)/\(stem).tipa"
            copy.path = path.hasPrefix("/") ? newPath : String(newPath.dropFirst())
            return copy.url?.absoluteString
        }.deduped
    }

    /// Maps a GitHub release asset URL to its releases API endpoint.
    private static func githubReleaseAPI(for urlString: String) -> String? {
        guard let components = URLComponents(string: urlString),
              components.host?.lowercased() == "github.com" else { return nil }
        let parts = components.path.split(separator: "/").map(String.init)
        guard parts.count >= 6, parts[2] == "releases", parts[3] == "download" else { return nil }
        let owner = parts[0], repo = parts[1], tag = parts[4]
        if tag == "latest" { return "https://api.github.com/repos/\(owner)/\(repo)/releases/latest" }
        guard let encodedTag = tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return "https://api.github.com/repos/\(owner)/\(repo)/releases/tags/\(encodedTag)"
    }

    /// Lists real .tipa asset URLs from a GitHub release (cached 15 min).
    /// Handles repos whose .tipa filename does not follow the .ipa filename.
    private static func githubTipaAssets(api: String) async -> [String] {
        if let cached = await cacheStore.githubAssets(for: api) { return cached }
        if let inflight = await cacheStore.inflightGithubTask(for: api) {
            return await inflight.value
        }
        let task = Task { await fetchGithubTipaAssets(api: api) }
        await cacheStore.setInflightGithubTask(task, for: api)
        let urls = await task.value
        await cacheStore.clearInflightGithubTask(for: api)
        return urls
    }

    private static func fetchGithubTipaAssets(api: String) async -> [String] {
        guard await cacheStore.canRequestGithubAPI(),
              let url = URL(string: api) else { return [] }
        await cacheStore.consumeGithubAPI()
        var request = URLRequest(url: url)
        request.timeoutInterval = 3
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return [] }
            if http.statusCode == 403 || http.statusCode == 429 {
                await cacheStore.markGithubRateLimited()
                return []
            }
            guard (200...299).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let assets = json["assets"] as? [[String: Any]] else {
                // Do not cache rate-limit / network errors; explicit and derived probes still run.
                return []
            }
            let urls = assets.compactMap { $0["browser_download_url"] as? String }
                .filter { pathExtension(of: $0) == "tipa" && $0.lowercased().hasPrefix("https://") }
            await cacheStore.setGithubAssets(urls, for: api)
            return urls
        } catch {
            return []
        }
    }

    // MARK: - Candidate construction

    static func candidateURLs(for version: AppVersion) -> (tipa: [String], ipa: [String]) {
        var tipa: [String] = []
        var ipa: [String] = []

        func addTipa(_ value: String?) {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { return }
            tipa.append(value)
        }
        func addIPA(_ value: String?) {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { return }
            ipa.append(value)
        }
        func addByExtension(_ value: String) {
            switch pathExtension(of: value) {
            case "tipa": addTipa(value)
            case "ipa": addIPA(value)
            default: break
            }
        }

        // 1. Explicit .tipa fields from community sources take top priority.
        for url in version.explicitTipaURLs { addTipa(url) }

        let primary = version.downloadURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !primary.isEmpty {
            switch pathExtension(of: primary) {
            case "tipa":
                addTipa(primary)
                addIPA(replacingExtension(primary, with: "ipa"))
            case "ipa":
                addIPA(primary)
                addTipa(replacingExtension(primary, with: "tipa"))
            default:
                addIPA(primary)
                addTipa(primary + ".tipa")
            }
        }

        for url in version.extraDownloadURLs {
            addByExtension(url)
        }

        // 2. Sibling filename variants for repos that name the two assets differently.
        if let primaryIPA = ipa.first {
            for variant in siblingTipaVariants(primaryIPA) {
                addTipa(variant)
            }
        }

        return (tipa.deduped, ipa.deduped)
    }

    // MARK: - Existence probe

    /// Returns true only when the URL is confirmed to exist on the server.
    /// Servers rejecting HEAD (405/501/403/400 or timeout) are probed with a
    /// 1-byte Range GET. Negative results from transient network errors are
    /// never cached so a brief hiccup cannot permanently hide a .tipa package.
    static func urlExists(_ urlString: String) async -> Bool {
        await ProbeLimiter.shared.acquire()
        let result = await probeUnbounded(urlString)
        await ProbeLimiter.shared.release()
        return result
    }

    private static func probeUnbounded(_ urlString: String) async -> Bool {
        let normalized = normalizeURL(urlString)
        guard let url = URL(string: normalized),
              url.scheme?.lowercased() == "https" else { return false }
        if let cached = await cacheStore.probe(for: normalized) { return cached }

        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 4
        request.cachePolicy = .reloadIgnoringLocalCacheData

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return await rangeProbe(url, normalized: normalized)
            }
            if (200...299).contains(http.statusCode) || http.statusCode == 416 {
                await cacheStore.setProbe(true, for: normalized)
                return true
            }
            // Only definitive statuses are cached as "missing".
            if http.statusCode == 404 || http.statusCode == 410 {
                await cacheStore.setProbe(false, for: normalized)
                return false
            }
            return await rangeProbe(url, normalized: normalized)
        } catch {
            return await rangeProbe(url, normalized: normalized)
        }
    }

    /// Reads at most one byte so servers that ignore `Range` never download the whole package.
    private static func rangeProbe(_ url: URL, normalized: String) async -> Bool {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 4
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            if (200...299).contains(http.statusCode) || http.statusCode == 416 {
                if http.statusCode != 416 {
                    for try await _ in bytes { break }
                }
                await cacheStore.setProbe(true, for: normalized)
                return true
            }
            if http.statusCode == 404 || http.statusCode == 410 || http.statusCode == 403 {
                await cacheStore.setProbe(false, for: normalized)
            }
            return false
        } catch {
            // Transient failure: do not cache a negative result.
            return false
        }
    }

    // MARK: - Preferred package resolution

    /// Resolves the best available download URL for a version.
    /// Priority with `preferTIPA`: explicit .tipa fields -> GitHub release .tipa
    /// assets -> derived sibling .tipa names -> .ipa candidates.
    static func resolvePreferredURL(for version: AppVersion,
                                    preferTIPA: Bool) async -> (url: String, format: PackageFormat)? {
        let candidates = candidateURLs(for: version)
        let explicitSet = Set(version.explicitTipaURLs)
        let explicitTipa = candidates.tipa.filter { explicitSet.contains($0) }
        let derivedTipa = candidates.tipa.filter { !explicitSet.contains($0) }
        let ipa = candidates.ipa

        var tipaOrder = explicitTipa
        if preferTIPA, let primaryIPA = ipa.first,
           let api = githubReleaseAPI(for: primaryIPA),
           !TipaRepoRegistry.shared.isTipaRepo(for: primaryIPA) {
            // Repositories already recorded as publishing .tipa are matched
            // from the registry below, so no GitHub API budget is spent again.
            let assets = await githubTipaAssets(api: api)
            tipaOrder.append(contentsOf: assets.filter { !tipaOrder.contains($0) })
        }
        tipaOrder.append(contentsOf: derivedTipa.filter { !tipaOrder.contains($0) })

        let order: [(String, PackageFormat)] = preferTIPA
            ? tipaOrder.map { ($0, .tipa) } + ipa.map { ($0, .ipa) }
            : ipa.map { ($0, .ipa) } + tipaOrder.map { ($0, .tipa) }

        // Include every candidate in the key; version.downloadURL alone collides
        // when two sources share a primary URL but declare different .tipa fields.
        let key = order.map { "\($0.0)|\($0.1.rawValue)" }.joined(separator: ";;")
            + "|\(preferTIPA ? "tipa" : "ipa")"
        if let cached = await cacheStore.resolution(for: key) {
            if preferTIPA, cached.format == .tipa, let primaryIPA = ipa.first {
                TipaRepoRegistry.shared.record(ipaURL: primaryIPA, tipaURL: cached.url)
            }
            return (cached.url, cached.format)
        }

        // Known .tipa repository: match the new version directly from the
        // recorded filename rule. Probing happens at most once per repository.
        if preferTIPA, let primaryIPA = ipa.first,
           TipaRepoRegistry.shared.isTipaRepo(for: primaryIPA) {
            if let explicit = explicitTipa.first {
                await cacheStore.setResolution(explicit, format: .tipa, for: key)
                return (explicit, .tipa)
            }
            if let matched = TipaRepoRegistry.shared.matchedTipaURL(forIPA: primaryIPA) {
                await cacheStore.setResolution(matched, format: .tipa, for: key)
                return (matched, .tipa)
            }
        }

        for (url, format) in order {
            if await urlExists(url) {
                await cacheStore.setResolution(url, format: format, for: key)
                if preferTIPA, format == .tipa, let primaryIPA = ipa.first, primaryIPA != url {
                    TipaRepoRegistry.shared.record(ipaURL: primaryIPA, tipaURL: url)
                }
                return (url, format)
            }
        }

        // No server confirmed any candidate; keep the first candidate as a last
        // resort. It is deliberately not cached so a failed probe is never
        // mistaken for a confirmed .tipa repository later.
        if let fallback = order.first {
            return fallback
        }
        let primary = version.downloadURL
        if !primary.isEmpty {
            let format: PackageFormat = pathExtension(of: primary) == "tipa" ? .tipa : .ipa
            return (primary, format)
        }
        return nil
    }

    /// Resolves package URLs with a bounded concurrency window and a strict
    /// time budget. On a cold launch only the newest version of each app is
    /// probed; historical versions are resolved on demand when enqueued.
    static func resolveVersions(in apps: [RepoApp],
                                preferTIPA: Bool,
                                budget: TimeInterval = 20) async -> [RepoApp] {
        let deadline = Date().addingTimeInterval(budget)
        struct Job { let appIndex: Int; let versionIndex: Int; let version: AppVersion }
        var jobs: [Job] = []
        var seenBundles: Set<String> = []
        for (appIndex, app) in apps.enumerated() {
            let key = app.bundleIdentifier ?? app.stableID
            guard seenBundles.insert(key).inserted else { continue }
            // Use the newest version by semantic comparison, never blindly the
            // first array entry: some sources list versions in ascending order
            // or keep a stale top-level version.
            guard let latest = app.latestVersion,
                  let versionIndex = app.versions.firstIndex(where: { $0.id == latest.id }) else { continue }
            jobs.append(Job(appIndex: appIndex,
                            versionIndex: versionIndex,
                            version: app.versions[versionIndex]))
        }
        guard !jobs.isEmpty else { return apps }

        var resolved = apps
        // Sequential on purpose: iOS 16.1's Swift 5.7 runtime can corrupt
        // String storage when values cross child-task boundaries.
        for job in jobs where Date() < deadline {
            let value = await resolvePreferredURL(for: job.version, preferTIPA: preferTIPA)
            guard let resolution = value else { continue }
            guard job.appIndex < resolved.count,
                  job.versionIndex < resolved[job.appIndex].versions.count else { continue }
            resolved[job.appIndex].versions[job.versionIndex].preferredDownloadURL = resolution.0
            resolved[job.appIndex].versions[job.versionIndex].resolvedFormat = resolution.1
        }
        return resolved
    }

    // MARK: - Source kinds

    enum SourceKind: String {
        case json = "JSON"
        case github = "GitHub"
    }

    static func sourceKind(for rawURL: String) -> SourceKind {
        githubRepoRef(from: rawURL) != nil ? .github : .json
    }

    struct GitHubRepoRef {
        let owner: String
        let repo: String
        let apiBase: String
    }

    /// Accepts a GitHub repository root or its /releases page as a source,
    /// matching LCSign's "paste the Releases URL directly" workflow.
    static func githubRepoRef(from rawURL: String) -> GitHubRepoRef? {
        let normalized = normalizeURL(rawURL)
        guard let components = URLComponents(string: normalized),
              components.host?.lowercased() == "github.com" else { return nil }
        let parts = components.path.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        let owner = parts[0]
        let repo = parts[1].replacingOccurrences(of: ".git", with: "")
        guard !owner.isEmpty, !repo.isEmpty else { return nil }
        if parts.count >= 3 {
            let segment = parts[2].lowercased()
            guard segment == "releases" || segment == "tags" || segment == "tree" else { return nil }
        }
        return GitHubRepoRef(owner: owner, repo: repo,
                             apiBase: "https://api.github.com/repos/\(owner)/\(repo)")
    }

    // MARK: - Fetch

    /// Upper bound for a source payload; a hostile or misconfigured server
    /// must not be able to exhaust memory with a huge JSON document.
    private static let maxSourceBytes = 32 * 1024 * 1024

    /// Decodes AltStore / SideStore / LCSign-compatible JSON (object or bare app array).
    private static func decodeRepo(_ data: Data, normalized: String) throws -> Repo {
        guard data.count <= maxSourceBytes else {
            throw URLError(.dataLengthExceedsMaximum)
        }
        var repo: Repo
        let firstMeaningful = data.first { !($0 == 0x20 || $0 == 0x09 || $0 == 0x0A || $0 == 0x0D) }
        if firstMeaningful == UInt8(ascii: "[") {
            let apps = try JSONDecoder().decode([RepoApp].self, from: data)
            let fallbackName = (normalized as NSString).lastPathComponent
            repo = Repo(name: fallbackName.isEmpty ? normalized : fallbackName, apps: apps)
        } else {
            repo = try JSONDecoder().decode(Repo.self, from: data)
        }
        // Materialize top-level fields into `versions` so `versionIndex` always matches.
        // Assign a unique stableID per app so multiple sources containing the same
        // bundleIdentifier never produce duplicate SwiftUI List identifiers.
        repo.apps = repo.apps.enumerated().map { index, app in
            var copy = app
            copy.versions = app.availableVersions
            copy.sourceURL = normalized
            copy.stableID = "\(normalized)#\(index)"
            return copy
        }
        return repo
    }

    /// Fetches a GitHub repository's releases and synthesises a source from
    /// .ipa / .tipa assets, so plain GitHub project URLs work like LCSign sources.
    private static func fetchGitHubRepoSource(ref: GitHubRepoRef,
                                              normalizedURL: String) async throws -> Repo {
        guard await cacheStore.canRequestGithubRepoAPI(),
              let apiURL = URL(string: "\(ref.apiBase)/releases?per_page=10") else {
            throw URLError(.badServerResponse)
        }
        await cacheStore.consumeGithubRepoAPI()
        var request = URLRequest(url: apiURL)
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 403 || http.statusCode == 429 {
            await cacheStore.markGithubRepoRateLimited()
            throw URLError(.badServerResponse)
        }
        guard (200...299).contains(http.statusCode),
              let releases = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              !releases.isEmpty else {
            throw URLError(.cannotParseResponse)
        }

        // Group sibling .ipa and .tipa assets from the same release into a
        // single version, so queue-only .tipa detection finds explicit .tipa
        // URLs even when the anonymous GitHub API budget is exhausted.
        struct ReleaseGroup {
            let displayName: String
            let version: String
            let date: String?
            let notes: String?
            var ipa: String?
            var tipa: String?
            var allURLs: [String] = []
            var size: StringOrDouble?
        }
        var groups: [String: ReleaseGroup] = [:]
        var groupOrder: [String] = []
        for release in releases {
            let tag = release["tag_name"] as? String ?? ""
            let releaseName = release["name"] as? String ?? ""
            let notes = release["body"] as? String
            let published = release["published_at"] as? String
            guard let assets = release["assets"] as? [[String: Any]] else { continue }
            for asset in assets {
                guard let name = asset["name"] as? String,
                      let downloadURL = asset["browser_download_url"] as? String else { continue }
                let ext = pathExtension(of: name)
                guard ext == "ipa" || ext == "tipa" else { continue }
                let displayName = appNameFromAsset(name, releaseName: releaseName, repo: ref.repo)
                let versionString = cleanVersion(tag.isEmpty ? name : tag)
                let key = "\(slugify(displayName))|\(versionString)"
                if groups[key] == nil { groupOrder.append(key) }
                var group = groups[key] ?? ReleaseGroup(displayName: displayName,
                                                        version: versionString,
                                                        date: published,
                                                        notes: notes)
                group.allURLs.append(downloadURL)
                if ext == "tipa" {
                    group.tipa = downloadURL
                } else {
                    group.ipa = downloadURL
                    if let size = (asset["size"] as? NSNumber)?.stringValue {
                        group.size = .string(size)
                    }
                }
                groups[key] = group
            }
        }
        guard !groupOrder.isEmpty else { throw URLError(.cannotParseResponse) }

        var appsByID: [String: RepoApp] = [:]
        var appOrder: [String] = []
        for key in groupOrder {
            guard let group = groups[key] else { continue }
            let slug = slugify(group.displayName)
            let bundleID = "com.github.\(ref.owner.lowercased()).\(ref.repo.lowercased()).\(slug)"
            let version = AppVersion(version: group.version,
                                     date: group.date,
                                     localizedDescription: group.notes,
                                     downloadURL: group.ipa ?? group.tipa ?? "",
                                     size: group.size,
                                     tipaURL: group.tipa,
                                     extraDownloadURLs: group.allURLs)
            if var app = appsByID[bundleID] {
                if !app.versions.contains(where: { $0.downloadURL == version.downloadURL }) {
                    app.versions.append(version)
                }
                appsByID[bundleID] = app
            } else {
                appOrder.append(bundleID)
                appsByID[bundleID] = RepoApp(name: group.displayName,
                                             bundleIdentifier: bundleID,
                                             version: group.version,
                                             versionDate: group.date,
                                             localizedDescription: group.notes,
                                             iconURL: "https://github.com/\(ref.owner).png?size=160",
                                             versions: [version])
            }
        }
        let apps = appOrder.enumerated().compactMap { index, id -> RepoApp? in
            guard var app = appsByID[id] else { return nil }
            app.versions.sort { VersionCompare.compare($0.fullVersion, $1.fullVersion) > 0 }
            app.version = app.versions.first?.version
            app.sourceURL = normalizedURL
            app.stableID = "\(normalizedURL)#\(index)"
            return app
        }
        return Repo(name: ref.repo,
                    website: "https://github.com/\(ref.owner)/\(ref.repo)",
                    iconURL: "https://github.com/\(ref.owner).png?size=160",
                    apps: apps)
    }

    private static func appNameFromAsset(_ filename: String,
                                         releaseName: String,
                                         repo: String) -> String {
        var stem = (filename as NSString).deletingPathExtension
        for suffix in ["-unsigned", "_unsigned", "-unencrypted", "-trollstore",
                       "-signed", "-ipa", "-tipa"] {
            if stem.lowercased().hasSuffix(suffix) {
                stem = String(stem.dropLast(suffix.count))
            }
        }
        let tokens = stem.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        var nameTokens: [String] = []
        for token in tokens {
            if token.first?.isNumber == true { break }
            if token.lowercased() == "v" || token.lowercased() == "version" { break }
            nameTokens.append(token)
        }
        let candidate = nameTokens.joined(separator: " ")
        if !candidate.isEmpty { return candidate }
        let fallback = releaseName.isEmpty ? repo : releaseName
        return fallback.isEmpty ? "应用" : fallback
    }

    private static func slugify(_ name: String) -> String {
        let slug = name.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        return slug.isEmpty ? "app" : slug
    }

    private static func cleanVersion(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^[vV]"#, with: "", options: .regularExpression)
    }

    /// Instant local snapshot first, then incremental refresh with ETag.
    /// Network failures fall back to the last good snapshot instead of breaking the source.
    static func fetchSourceRaw(url rawURL: String) async throws -> Repo {
        let normalized = normalizeURL(rawURL)
        // Sources are fetched over HTTPS only: a tampered or downgraded source
        // list could otherwise inject arbitrary package URLs.
        guard let url = URL(string: normalized),
              url.scheme?.lowercased() == "https" else {
            throw URLError(.unsupportedURL)
        }
        let cacheURL = sourceCacheURL(for: normalized)
        let cachedData = cacheURL.flatMap { try? Data(contentsOf: $0) }

        let repo: Repo
        var snapshotData: Data?
        if let ref = githubRepoRef(from: normalized) {
            do {
                repo = try await fetchGitHubRepoSource(ref: ref, normalizedURL: normalized)
            } catch {
                if let cachedData = cachedData,
                   let fallback = try? decodeRepo(cachedData, normalized: normalized) {
                    return fallback
                }
                throw error
            }
        } else {
            var request = URLRequest(url: url)
            request.timeoutInterval = 25
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            if let etag = await cacheStore.etag(for: normalized) {
                request.setValue(etag, forHTTPHeaderField: "If-None-Match")
            }
            do {
                let (fetched, response) = try await URLSession.shared.data(for: request)
                let data: Data
                if let http = response as? HTTPURLResponse {
                    if http.statusCode == 304 {
                        if let cachedData = cachedData {
                            data = cachedData
                        } else {
                            // ETag is persisted but the JSON snapshot is missing (e.g. app
                            // terminated before the detached write finished). Re-fetch
                            // unconditionally instead of looping on 304 forever.
                            var retry = URLRequest(url: url)
                            retry.timeoutInterval = 25
                            retry.cachePolicy = .reloadIgnoringLocalCacheData
                            retry.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
                            let (fresh, freshResponse) = try await URLSession.shared.data(for: retry)
                            guard let freshHTTP = freshResponse as? HTTPURLResponse,
                                  (200...299).contains(freshHTTP.statusCode) else {
                                throw URLError(.badServerResponse)
                            }
                            data = fresh
                            snapshotData = fresh
                            if let etag = freshHTTP.value(forHTTPHeaderField: "ETag") {
                                await cacheStore.setEtag(etag, for: normalized)
                            } else {
                                await cacheStore.clearEtag(for: normalized)
                            }
                        }
                    } else if (200...299).contains(http.statusCode) {
                        data = fetched
                        snapshotData = fetched
                        if let etag = http.value(forHTTPHeaderField: "ETag") {
                            await cacheStore.setEtag(etag, for: normalized)
                        } else {
                            await cacheStore.clearEtag(for: normalized)
                        }
                    } else {
                        throw URLError(.badServerResponse)
                    }
                } else {
                    data = fetched
                    snapshotData = fetched
                }
                repo = try decodeRepo(data, normalized: normalized)
            } catch {
                guard let cachedData = cachedData,
                      let fallback = try? decodeRepo(cachedData, normalized: normalized) else { throw error }
                return fallback
            }
        }

        // Persist the exact server JSON for JSON sources so the 304 fallback
        // always decodes identically to the original payload.
        if let cacheURL = cacheURL,
           let snapshot = snapshotData ?? (try? JSONEncoder().encode(repo)) {
            DispatchQueue.global(qos: .utility).async {
                let folder = cacheURL.deletingLastPathComponent()
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? snapshot.write(to: cacheURL, options: .atomic)
            }
        }
        return repo
    }

    /// Phase 2: probe package URLs and annotate preferredDownloadURL / resolvedFormat.
    static func resolveRepoPackages(_ repo: Repo, preferTIPA: Bool) async -> Repo {
        var copy = repo
        copy.apps = await resolveVersions(in: copy.apps, preferTIPA: preferTIPA)
        return copy
    }

    /// Convenience wrapper combining both phases.
    static func fetchSource(url rawURL: String, preferTIPA: Bool) async throws -> Repo {
        let repo = try await fetchSourceRaw(url: rawURL)
        return await resolveRepoPackages(repo, preferTIPA: preferTIPA)
    }
}

private extension Array where Element == String {
    var deduped: [String] {
        var seen = Set<String>()
        return filter { seen.insert($0).inserted }
    }
}
