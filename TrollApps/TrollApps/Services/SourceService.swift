//
//  SourceService.swift
//  TrollApps
//
//  Source fetching, URL normalization, base64 source bundles and
//  ".tipa preferred, .ipa fallback" package resolution.
//

import Foundation

enum SourceService {

    // MARK: - Caches (actor-isolated for Swift 6 async safety)

    private actor CacheStore {
        struct Resolution {
            let url: String
            let format: PackageFormat
            let date: Date
        }

        private let cacheTTL: TimeInterval = 5 * 60
        private let githubCacheTTL: TimeInterval = 15 * 60
        private var resolutionCache: [String: Resolution] = [:]
        private var probeCache: [String: (value: Bool, date: Date)] = [:]
        private var githubAssetsCache: [String: (urls: [String], date: Date)] = [:]
        private var githubAssetsInflight: [String: Task<[String], Never>] = [:]

        func clear() {
            resolutionCache.removeAll()
            probeCache.removeAll()
            githubAssetsCache.removeAll()
            githubAssetsInflight.removeAll()
        }

        func resolution(for key: String) -> Resolution? {
            guard let entry = resolutionCache[key],
                  Date().timeIntervalSince(entry.date) < cacheTTL else { return nil }
            return entry
        }

        func setResolution(_ url: String, format: PackageFormat, for key: String) {
            resolutionCache[key] = Resolution(url: url, format: format, date: Date())
        }

        func probe(for url: String) -> Bool? {
            guard let entry = probeCache[url],
                  Date().timeIntervalSince(entry.date) < cacheTTL else { return nil }
            return entry.value
        }

        func setProbe(_ exists: Bool, for url: String) {
            probeCache[url] = (exists, Date())
        }

        func githubAssets(for api: String) -> [String]? {
            guard let entry = githubAssetsCache[api],
                  Date().timeIntervalSince(entry.date) < githubCacheTTL else { return nil }
            return entry.urls
        }

        func setGithubAssets(_ urls: [String], for api: String) {
            githubAssetsCache[api] = (urls, Date())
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
    }

    /// Caps simultaneous HEAD/Range probes across all source refreshes so
    /// transient connection failures never cause a false "TIPA not found".
    private actor ProbeLimiter {
        static let shared = ProbeLimiter()
        private let limit = 8
        private var available = 8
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
        if trimmed.contains("://") { return trimmed }
        return "https://" + trimmed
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
        guard let url = URL(string: api) else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let assets = json["assets"] as? [[String: Any]] else {
            // Do not cache rate-limit / network errors; explicit and derived probes still run.
            return []
        }
        let urls = assets.compactMap { $0["browser_download_url"] as? String }
            .filter { pathExtension(of: $0) == "tipa" }
        await cacheStore.setGithubAssets(urls, for: api)
        return urls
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
              (url.scheme == "https" || url.scheme == "http") else { return false }
        if let cached = await cacheStore.probe(for: normalized) { return cached }

        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 8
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
        request.timeoutInterval = 8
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
           let api = githubReleaseAPI(for: primaryIPA) {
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
            return (cached.url, cached.format)
        }

        for (url, format) in order {
            if await urlExists(url) {
                await cacheStore.setResolution(url, format: format, for: key)
                return (url, format)
            }
        }

        // No server confirmed any candidate; keep the declared URL as a last resort.
        if let fallback = order.first {
            await cacheStore.setResolution(fallback.0, format: fallback.1, for: key)
            return fallback
        }
        let primary = version.downloadURL
        if !primary.isEmpty {
            let format: PackageFormat = pathExtension(of: primary) == "tipa" ? .tipa : .ipa
            await cacheStore.setResolution(primary, format: format, for: key)
            return (primary, format)
        }
        return nil
    }

    /// Resolves every version across all sources with a bounded concurrency window.
    static func resolveVersions(in apps: [RepoApp], preferTIPA: Bool) async -> [RepoApp] {
        struct Job { let appIndex: Int; let versionIndex: Int; let version: AppVersion }
        var jobs: [Job] = []
        for (appIndex, app) in apps.enumerated() {
            for (versionIndex, version) in app.versions.enumerated() {
                guard !version.downloadURL.isEmpty
                        || !version.explicitTipaURLs.isEmpty else { continue }
                jobs.append(Job(appIndex: appIndex, versionIndex: versionIndex, version: version))
            }
        }
        guard !jobs.isEmpty else { return apps }

        var resolved = apps
        let maxConcurrent = 6
        var cursor = 0
        while cursor < jobs.count {
            let end = min(cursor + maxConcurrent, jobs.count)
            let batch = Array(jobs[cursor..<end])
            let results = await withTaskGroup(of: (Int, (String, PackageFormat)?).self) { group in
                for (offset, job) in batch.enumerated() {
                    group.addTask {
                        let value = await resolvePreferredURL(for: job.version, preferTIPA: preferTIPA)
                        return (offset, value)
                    }
                }
                var collected: [Int: (String, PackageFormat)] = [:]
                for await (offset, value) in group {
                    if let value = value { collected[offset] = value }
                }
                return collected
            }
            for (offset, job) in batch.enumerated() {
                guard let resolution = results[offset] else { continue }
                guard job.appIndex < resolved.count,
                      job.versionIndex < resolved[job.appIndex].versions.count else { continue }
                resolved[job.appIndex].versions[job.versionIndex].preferredDownloadURL = resolution.0
                resolved[job.appIndex].versions[job.versionIndex].resolvedFormat = resolution.1
            }
            cursor = end
        }
        return resolved
    }

    // MARK: - Fetch

    /// Phase 1: decode JSON only, so the UI can render sources immediately.
    static func fetchSourceRaw(url rawURL: String) async throws -> Repo {
        let normalized = normalizeURL(rawURL)
        guard let url = URL(string: normalized),
              (url.scheme == "https" || url.scheme == "http") else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }

        var repo = try JSONDecoder().decode(Repo.self, from: data)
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
