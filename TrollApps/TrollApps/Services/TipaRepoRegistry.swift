//
//  TipaRepoRegistry.swift
//  TrollApps
//
//  Persistent record of package repositories that have already been confirmed
//  to publish `.tipa` packages.
//
//  Screening is done at most once per repository: as soon as any version from
//  a repository resolves to a real `.tipa` asset, the repository name and the
//  observed `.ipa -> .tipa` filename rule are stored. Later versions from the
//  same repository are matched straight from the record without any network
//  probe, and their queue items skip the minimum-OS check.
//

import Foundation

final class TipaRepoRegistry {
    static let shared = TipaRepoRegistry()

    struct Rule: Codable {
        let ipaURL: String
        let tipaURL: String
        let date: Date
    }

    private let lock = NSLock()
    private let defaultsKey = "tipa_repo_registry_v1"
    private var loaded = false
    private var rules: [String: Rule] = [:]

    private init() {}

    private func loadLocked() {
        guard !loaded else { return }
        loaded = true
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([String: Rule].self, from: data) else { return }
        rules = decoded
    }

    private func saveLocked() {
        guard let data = try? JSONEncoder().encode(rules) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }

    /// Repository identifier used for deduplication. GitHub release assets and
    /// raw.githubusercontent.com paths both map to `github.com/owner/repo`;
    /// other hosts fall back to `host/first/second path segment`.
    static func repoKey(for urlString: String) -> String? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let host = components.host?.lowercased(), !host.isEmpty else { return nil }
        let parts = components.path.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        if host == "github.com" || host == "www.github.com" || host == "raw.githubusercontent.com" {
            let owner = parts[0].lowercased()
            let repo = parts[1].replacingOccurrences(of: ".git", with: "").lowercased()
            guard !owner.isEmpty, !repo.isEmpty else { return nil }
            return "github.com/\(owner)/\(repo)"
        }
        let first = parts[0].lowercased()
        let second = parts[1].lowercased()
        guard !first.isEmpty, !second.isEmpty else { return nil }
        return "\(host)/\(first)/\(second)"
    }

    /// True when the repository that serves `urlString` is already recorded as
    /// publishing `.tipa` packages.
    func isTipaRepo(for urlString: String) -> Bool {
        guard let key = Self.repoKey(for: urlString) else { return false }
        lock.lock()
        defer { lock.unlock() }
        loadLocked()
        return rules[key] != nil
    }

    /// Records a repository after a `.tipa` asset was confirmed. The first
    /// observation wins so the repository is only screened once.
    func record(ipaURL: String, tipaURL: String) {
        guard ipaURL != tipaURL,
              let ipaKey = Self.repoKey(for: ipaURL),
              let tipaKey = Self.repoKey(for: tipaURL),
              ipaKey == tipaKey else { return }
        lock.lock()
        defer { lock.unlock() }
        loadLocked()
        guard rules[ipaKey] == nil else { return }
        rules[ipaKey] = Rule(ipaURL: ipaURL, tipaURL: tipaURL, date: Date())
        saveLocked()
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        loaded = true
        rules.removeAll()
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }

    /// Maps a newly listed `.ipa` URL to its `.tipa` sibling using the
    /// filename transform learned when the repository was recorded.
    func matchedTipaURL(forIPA ipaURL: String) -> String? {
        guard let key = Self.repoKey(for: ipaURL) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        loadLocked()
        guard let rule = rules[key] else { return nil }
        return Self.apply(rule: rule, to: ipaURL)
    }

    private static func apply(rule: Rule, to ipaURL: String) -> String? {
        guard let ipaComponents = URLComponents(string: ipaURL),
              let tipaComponents = URLComponents(string: rule.tipaURL) else { return nil }
        let ipaPath = ipaComponents.path
        let tipaPath = tipaComponents.path
        let ipaName = (ipaPath as NSString).lastPathComponent
        let tipaName = (tipaPath as NSString).lastPathComponent
        let ipaStem = (ipaName as NSString).deletingPathExtension
        let tipaStem = (tipaName as NSString).deletingPathExtension
        guard !ipaStem.isEmpty, !tipaStem.isEmpty else { return nil }

        let newStem: String
        let lowerIPA = ipaStem.lowercased()
        let lowerTipa = tipaStem.lowercased()
        if lowerIPA == lowerTipa {
            // Same filename, only the extension differs (App.ipa -> App.tipa).
            newStem = ipaStem
        } else if lowerIPA.hasPrefix(lowerTipa) {
            // Recorded .tipa drops a suffix from the .ipa stem
            // (App-unsigned.ipa -> App.tipa).
            let suffix = String(ipaStem.dropFirst(tipaStem.count))
            guard lowerIPA.hasSuffix(suffix.lowercased()) else { return nil }
            newStem = String(ipaStem.dropLast(suffix.count))
        } else if lowerTipa.hasPrefix(lowerIPA) {
            // Recorded .tipa appends a suffix to the .ipa stem.
            let suffix = String(tipaStem.dropFirst(ipaStem.count))
            newStem = ipaStem + suffix
        } else {
            return nil
        }

        let ext = (tipaName as NSString).pathExtension
        let newName = newStem + "." + (ext.isEmpty ? "tipa" : ext)
        let directory = (ipaPath as NSString).deletingLastPathComponent
        var updated = ipaComponents
        if directory.isEmpty || directory == "/" {
            updated.path = "/\(newName)"
        } else {
            updated.path = "\(directory)/\(newName)"
        }
        updated.query = tipaComponents.query
        updated.fragment = nil
        return updated.url?.absoluteString
    }
}
