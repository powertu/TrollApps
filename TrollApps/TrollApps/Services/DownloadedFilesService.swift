//
//  DownloadedFilesService.swift
//  TrollApps
//
//  Persistent storage for downloaded installation packages shown in the
//  download manager (Browse tab -> top-right). Files are kept in the app's
//  Documents/Downloads folder with a JSON index and are deleted automatically
//  after 30 days (or immediately when the user swipes to delete).
//

import Foundation

struct DownloadedPackage: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var bundleIdentifier: String?
    var version: String
    var format: PackageFormat
    var fileName: String
    var fileSize: Int64
    var downloadedAt: Date
    var iconURL: String

    var expiresAt: Date {
        downloadedAt.addingTimeInterval(TimeInterval(DownloadedFilesService.retentionDays) * 86400)
    }
}

enum DownloadedFilesService {
    /// Downloaded packages are kept for 30 days by default.
    static let retentionDays = 30
    private static let directoryName = "Downloads"
    private static let indexName = "downloads.json"

    static func directory() -> URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let dir = base.appendingPathComponent(directoryName, isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private static func indexURL() -> URL {
        directory().appendingPathComponent(indexName)
    }

    static func fileURL(for package: DownloadedPackage) -> URL {
        directory().appendingPathComponent(package.fileName)
    }

    static func load() -> [DownloadedPackage] {
        guard let data = try? Data(contentsOf: indexURL()),
              let items = try? JSONDecoder().decode([DownloadedPackage].self, from: data) else { return [] }
        // The index lives on disk: never trust a persisted file name that
        // could escape the Downloads folder (path traversal via "../").
        return items.filter { isSafeFileName($0.fileName) }
    }

    /// True when `name` is a single path component that resolves directly
    /// inside the Downloads folder.
    static func isSafeFileName(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != ".." else { return false }
        guard !name.contains("/"), !name.contains("\\"), !name.contains("\0") else { return false }
        guard (name as NSString).lastPathComponent == name else { return false }
        let directory = self.directory().standardizedFileURL
        let candidate = directory.appendingPathComponent(name).standardizedFileURL
        return candidate.deletingLastPathComponent().path == directory.path
    }

    static func save(_ items: [DownloadedPackage]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(items) else { return }
        try? data.write(to: indexURL(), options: .atomic)
    }

    /// Loads the index, removes expired / missing entries and orphan files.
    static func loadAndCleanup() -> [DownloadedPackage] {
        let stored = load().sorted { $0.downloadedAt > $1.downloadedAt }
        let cleaned = cleanup(stored)
        if cleaned != stored { save(cleaned) }
        return cleaned
    }

    /// Deletes packages older than `retentionDays` and orphan files. Recently
    /// modified orphan files are spared because an in-progress download writes
    /// its temporary parts into the same folder.
    @discardableResult
    static func cleanup(_ items: [DownloadedPackage]) -> [DownloadedPackage] {
        let now = Date()
        let maxAge = TimeInterval(retentionDays) * 86400
        let fm = FileManager.default
        var kept: [DownloadedPackage] = []
        var keptNames = Set<String>()
        for item in items {
            guard isSafeFileName(item.fileName) else { continue }
            let url = fileURL(for: item)
            let exists = fm.fileExists(atPath: url.path)
            let expired = now.timeIntervalSince(item.downloadedAt) > maxAge
            if expired || !exists {
                if exists { try? fm.removeItem(at: url) }
                continue
            }
            kept.append(item)
            keptNames.insert(item.fileName)
        }
        // Clean up orphan files (interrupted downloads, crash leftovers).
        if let names = try? fm.contentsOfDirectory(atPath: directory().path) {
            for name in names where name != indexName && !keptNames.contains(name) {
                let url = directory().appendingPathComponent(name)
                let modified = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
                if let modified = modified, now.timeIntervalSince(modified) < 3600 { continue }
                try? fm.removeItem(at: url)
            }
        }
        return kept
    }

    static func deleteFile(for package: DownloadedPackage) {
        try? FileManager.default.removeItem(at: fileURL(for: package))
    }

    /// Destination URL inside the persistent Downloads folder for a new download.
    /// Same app + version overwrites its previous file; a different app sharing
    /// the same display name gets a suffix so nothing is clobbered.
    static func makeDestinationURL(name: String,
                                   bundleIdentifier: String?,
                                   version: String,
                                   format: PackageFormat,
                                   existing: [DownloadedPackage]) -> URL {
        let safeName = sanitize(name, fallback: "App")
        let safeVersion = sanitize(version, fallback: "unknown")
        var base = "\(safeName)-\(safeVersion)"
        let ext = format.rawValue
        var fileName = "\(base).\(ext)"
        if let clash = existing.first(where: {
            $0.fileName == fileName && $0.bundleIdentifier != bundleIdentifier
        }) {
            let suffix = sanitize(bundleIdentifier ?? String(clash.id.uuidString.prefix(4)), fallback: "alt")
            base += "-\(suffix)"
            fileName = "\(base).\(ext)"
        }
        return directory().appendingPathComponent(fileName)
    }

    private static func sanitize(_ raw: String, fallback: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let cleaned = raw.components(separatedBy: invalid).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmed = String(cleaned.prefix(80))
        return trimmed.isEmpty ? fallback : trimmed
    }
}
