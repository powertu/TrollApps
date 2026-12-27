//
//  SourceService.swift
//  TrollApps
//
//  Source fetching, URL normalization, base64 source bundles and
//  ".tipa preferred, .ipa fallback" package resolution.
//

import Foundation

enum SourceService {

    // MARK: - Caches

    private struct Resolution {
        let url: String
        let format: PackageFormat
        let date: Date
    }

    private static let cacheLock = NSLock()
    private static var resolutionCache: [String: Resolution] = [:]
    private static var probeCache: [String: (value: Bool, date: Date)] = [:]
    private static let cacheTTL: TimeInterval = 5 * 60

    static func clearResolutionCache() {
        cacheLock.lock(); defer { cacheLock.unlock() }
        resolutionCache.removeAll()
        probeCache.removeAll()
    }

    private static func cachedResolution(for key: String) -> Resolution? {
        cacheLock.lock(); defer { cacheLock.unlock() }
        guard let entry = resolutionCache[key],
              Date().timeIntervalSince(entry.date) < cacheTTL else { return nil }
        return entry
    }

    private static func storeResolution(for key: String, url: String, format: PackageFormat) {
        cacheLock.lock(); defer { cacheLock.unlock() }
        resolutionCache[key] = Resolution(url: url, format: format, date: Date())
    }

    private static func cachedProbe(for url: String) -> Bool? {
        cacheLock.lock(); defer { cacheLock.unlock() }
        guard let entry = probeCache[url],
              Date().timeIntervalSince(entry.date) < cacheTTL else { return nil }
        return entry.value
    }

    private static func storeProbe(for url: String, exists: Bool) {
        cacheLock.lock(); defer { cacheLock.unlock() }
        probeCache[url] = (exists, Date())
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
        let nsPath = path as NSString
        let base = nsPath.deletingPathExtension
        let directory = (base as NSString).deletingLastPathComponent
        let filename = (base as NSString).lastPathComponent
        guard !filename.isEmpty else { return nil }
        let newPath = directory.isEmpty ? "/\(filename).\(ext)" : "\(directory)/\(filename).\(ext)"
        if !path.hasPrefix("/") && newPath.hasPrefix("/") {
            components.path = String(newPath.dropFirst())
        } else {
            components.path = newPath
        }
        return components.url?.absoluteString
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

        let primary = version.downloadURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !primary.isEmpty {
            switch pathExtension(of: primary) {
            case "tipa":
                addTipa(primary)
                addIPA(replacingExtension(primary, with: "ipa"))
            case "ipa":
                addTipa(replacingExtension(primary, with: "tipa"))
                addIPA(primary)
            default:
                addTipa(primary + ".tipa")
                addIPA(primary)
            }
        }

        // Explicit .tipa fields from community sources take top priority.
        addTipa(version.tipaURL)
        addTipa(version.tipaDownloadURL)
        addTipa(version.downloadURLTipa)
        for url in version.extraDownloadURLs {
            addByExtension(url)
        }

        return (tipa.deduped, ipa.deduped)
    }

    // MARK: - Existence probe

    /// Returns true only when the URL is confirmed to exist on the server.
    /// Servers rejecting HEAD (405/501/403) are probed with a 1-byte Range GET.
    static func urlExists(_ urlString: String) async -> Bool {
        let normalized = normalizeURL(urlString)
        guard let url = URL(string: normalized),
              (url.scheme == "https" || url.scheme == "http") else { return false }
        if let cached = cachedProbe(for: normalized) { return cached }

        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 6
        request.cachePolicy = .reloadIgnoringLocalCacheData

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            if (200...299).contains(http.statusCode) {
                storeProbe(for: normalized, exists: true)
                return true
            }
            if http.statusCode == 405 || http.statusCode == 501 || http.statusCode == 403 {
                let result = await rangeProbe(url)
                storeProbe(for: normalized, exists: result)
                return result
            }
            storeProbe(for: normalized, exists: false)
            return false
        } catch {
            let result = await rangeProbe(url)
            storeProbe(for: normalized, exists: result)
            return result
        }
    }

    /// Reads at most one byte so servers that ignore `Range` never download the whole package.
    private static func rangeProbe(_ url: URL) async -> Bool {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 6
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            guard (200...299).contains(http.statusCode) || http.statusCode == 416 else { return false }
            // Touch one byte (or finish immediately on 416) then cancel the task.
            if http.statusCode != 416 {
                for try await _ in bytes { break }
            }
            return true
        } catch {
            return false
        }
    }

    // MARK: - Preferred package resolution

    /// Resolves the best available download URL for a version.
    /// With `preferTIPA`, every .tipa candidate is probed before falling back to .ipa.
    static func resolvePreferredURL(for version: AppVersion,
                                    preferTIPA: Bool) async -> (url: String, format: PackageFormat)? {
        let key = version.downloadURL + "|" + (version.tipaURL ?? "")
            + "|" + (version.tipaDownloadURL ?? "")
            + "|" + (preferTIPA ? "tipa" : "ipa")
        if let cached = cachedResolution(for: key) {
            return (cached.url, cached.format)
        }

        let candidates = candidateURLs(for: version)
        let order: [(String, PackageFormat)] = preferTIPA
            ? candidates.tipa.map { ($0, .tipa) } + candidates.ipa.map { ($0, .ipa) }
            : candidates.ipa.map { ($0, .ipa) } + candidates.tipa.map { ($0, .tipa) }

        for (url, format) in order {
            if await urlExists(url) {
                storeResolution(for: key, url: url, format: format)
                return (url, format)
            }
        }

        // No server confirmed any candidate; keep the declared URL as a last resort.
        if let fallback = order.first {
            storeResolution(for: key, url: fallback.0, format: fallback.1)
            return fallback
        }
        let primary = version.downloadURL
        if !primary.isEmpty {
            let format: PackageFormat = pathExtension(of: primary) == "tipa" ? .tipa : .ipa
            storeResolution(for: key, url: primary, format: format)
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
                        || version.tipaURL != nil
                        || version.tipaDownloadURL != nil
                        || version.downloadURLTipa != nil else { continue }
                jobs.append(Job(appIndex: appIndex, versionIndex: versionIndex, version: version))
            }
        }
        guard !jobs.isEmpty else { return apps }

        var resolved = apps
        let maxConcurrent = 12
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

    static func fetchSource(url rawURL: String, preferTIPA: Bool) async throws -> Repo {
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
        repo.apps = await resolveVersions(in: repo.apps, preferTIPA: preferTIPA)
        return repo
    }
}

private extension Array where Element == String {
    var deduped: [String] {
        var seen = Set<String>()
        return filter { seen.insert($0).inserted }
    }
}
