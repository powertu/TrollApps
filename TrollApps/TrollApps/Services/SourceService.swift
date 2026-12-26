//
//  SourceService.swift
//  TrollApps
//
//  Source fetching, URL normalization, base64 source bundles and
//  ".tipa preferred, .ipa fallback" package resolution.
//

import Foundation

enum SourceService {

    // MARK: - Cache for HEAD probes

    private struct Resolution {
        let url: String
        let format: PackageFormat
        let date: Date
    }

    private static let cacheLock = NSLock()
    private static var resolutionCache: [String: Resolution] = [:]
    private static let cacheTTL: TimeInterval = 5 * 60

    static func clearResolutionCache() {
        cacheLock.lock(); defer { cacheLock.unlock() }
        resolutionCache.removeAll()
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

        let primary = version.downloadURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !primary.isEmpty {
            switch pathExtension(of: primary) {
            case "tipa":
                addIPA(replacingExtension(primary, with: "ipa"))
                addTipa(primary)
            case "ipa":
                addTipa(replacingExtension(primary, with: "tipa"))
                addIPA(primary)
            default:
                addTipa(primary + ".tipa")
                addIPA(primary)
            }
        }

        // Explicit tipa fields from community sources take top priority.
        addTipa(version.tipaURL)
        addTipa(version.tipaDownloadURL)
        addTipa(version.downloadURLTipa)
        for url in version.extraDownloadURLs {
            switch pathExtension(of: url) {
            case "tipa": addTipa(url)
            case "ipa": addIPA(url)
            default: break
            }
        }

        return (tipa.deduped, ipa.deduped)
    }

    // MARK: - Existence probe

    /// Returns true only if the URL is confirmed to exist on the server.
    /// Servers rejecting HEAD (405/501) are probed with a 1-byte Range GET.
    static func urlExists(_ urlString: String) async -> Bool {
        guard let url = URL(string: normalizeURL(urlString)),
              (url.scheme == "https" || url.scheme == "http") else { return false }
        if let cached = cachedResolution(for: urlString) {
            return cached.format == .tipa
        }

        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 6
        request.cachePolicy = .reloadIgnoringLocalCacheData

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            if (200...299).contains(http.statusCode) {
                storeResolution(for: urlString, result: (urlString, .tipa))
                return true
            }
            if http.statusCode == 405 || http.statusCode == 501 {
                return await rangeProbe(url)
            }
            return false
        } catch {
            return await rangeProbe(url)
        }
    }

    private static func rangeProbe(_ url: URL) async -> Bool {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 6
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            return (200...299).contains(http.statusCode)
        } catch {
            return false
        }
    }

    private static func cachedResolution(for url: String) -> Resolution? {
        cacheLock.lock(); defer { cacheLock.unlock() }
        guard let entry = resolutionCache[url],
              Date().timeIntervalSince(entry.date) < cacheTTL else { return nil }
        return entry
    }

    private static func storeResolution(for url: String, result: (String, PackageFormat)) {
        cacheLock.lock(); defer { cacheLock.unlock() }
        resolutionCache[url] = Resolution(url: result.0, format: result.1, date: Date())
    }

    // MARK: - Preferred package resolution

    /// Resolves the best available download URL for a version.
    /// When `preferTIPA` is true, every .tipa candidate is verified before falling back to .ipa.
    static func resolvePreferredURL(for version: AppVersion,
                                    preferTIPA: Bool) async -> (url: String, format: PackageFormat)? {
        let key = version.downloadURL + "|" + (preferTIPA ? "tipa" : "ipa")
        if let cached = cachedResolution(for: key) {
            return (cached.url, cached.format)
        }

        let candidates = candidateURLs(for: version)
        let order: [(String, PackageFormat)] = preferTIPA
            ? candidates.tipa.map { ($0, .tipa) } + candidates.ipa.map { ($0, .ipa) }
            : candidates.ipa.map { ($0, .ipa) } + candidates.tipa.map { ($0, .tipa) }

        for (url, format) in order {
            if format == .ipa {
                // Once every .tipa candidate has failed, accept the declared .ipa URL.
                if preferTIPA || url == version.downloadURL {
                    storeResolution(for: key, result: (url, format))
                    return (url, format)
                }
            }
            if await urlExists(url) {
                storeResolution(for: key, result: (url, format))
                return (url, format)
            }
        }

        if let fallback = order.first {
            storeResolution(for: key, result: fallback)
            return fallback
        }
        return nil
    }

    /// Resolves versions concurrently in bounded batches so large sources stay responsive.
    static func resolveVersions(in apps: [RepoApp], preferTIPA: Bool) async -> [RepoApp] {
        var resolved = apps

        struct Job { let appIndex: Int; let versionIndex: Int; let version: AppVersion }
        var jobs: [Job] = []
        for (appIndex, app) in resolved.enumerated() {
            for (versionIndex, version) in app.availableVersions.enumerated() {
                guard !version.downloadURL.isEmpty else { continue }
                jobs.append(Job(appIndex: appIndex, versionIndex: versionIndex, version: version))
                if jobs.count >= 160 { break }
            }
            if jobs.count >= 160 { break }
        }
        guard !jobs.isEmpty else { return resolved }

        let batchSize = 8
        var index = 0
        while index < jobs.count {
            let end = min(index + batchSize, jobs.count)
            let batch = Array(jobs[index..<end])
            let results = await withTaskGroup(of: (Int, (String, PackageFormat)?).self) { group in
                for (offset, job) in batch.enumerated() {
                    group.addTask {
                        let value = await resolvePreferredURL(for: job.version, preferTIPA: preferTIPA)
                        return (offset, value)
                    }
                }
                var collected: [Int: (String, PackageFormat)?] = [:]
                for await (offset, value) in group {
                    collected[offset] = value
                }
                return collected
            }
            for (offset, job) in batch.enumerated() {
                guard let resolution = results[offset] ?? nil else { continue }
                resolved[job.appIndex].versions[job.versionIndex].preferredDownloadURL = resolution.0
                resolved[job.appIndex].versions[job.versionIndex].resolvedFormat = resolution.1
            }
            index = end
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
        repo.apps = repo.apps.map { app in
            var copy = app
            // Materialize top-level fields into `versions` so resolution covers them too.
            copy.versions = app.availableVersions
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
