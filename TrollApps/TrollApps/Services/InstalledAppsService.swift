//
//  InstalledAppsService.swift
//  TrollApps
//
//  Safe enumeration of installed apps (no force casts, no linked private frameworks).
//

import Foundation
import UIKit

enum InstalledAppsService {

    struct AppBase: Sendable {
        let id: String
        let name: String
        let version: String
        let isTrollStore: Bool
    }

    /// Lightweight enumeration without decoding icons. Safe to call off the main thread.
    static func installedAppBases() -> [AppBase] {
        let bundleURLs = TAAllInstalledBundleURLs() ?? []
        var apps: [AppBase] = []

        for bundleURL in bundleURLs {
            let infoPath = bundleURL.appendingPathComponent("Info.plist").path
            guard let info = NSDictionary(contentsOfFile: infoPath) else { continue }
            guard let bundleID = info["CFBundleIdentifier"] as? String, !bundleID.isEmpty else { continue }

            let name = (info["CFBundleDisplayName"] as? String)
                ?? (info["CFBundleName"] as? String)
                ?? (info["CFBundleExecutable"] as? String)
                ?? bundleID
            let shortVersion = (info["CFBundleShortVersionString"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let buildVersion = (info["CFBundleVersion"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let version: String
            if let short = shortVersion, !short.isEmpty {
                if let build = buildVersion, !build.isEmpty, build != short, build != "0" {
                    version = "\(short) (\(build))"
                } else {
                    version = short
                }
            } else if let build = buildVersion, !build.isEmpty {
                version = build
            } else {
                version = "未知版本"
            }

            // TrollStore creates a `_TrollStore` sibling next to the installed .app bundle.
            let marker = bundleURL.deletingLastPathComponent().appendingPathComponent("_TrollStore")
            let isTrollStore = FileManager.default.fileExists(atPath: marker.path)

            apps.append(AppBase(id: bundleID, name: name, version: version, isTrollStore: isTrollStore))
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Must be called on the main thread (private UIKit icon API).
    static func appIcon(for bundleIdentifier: String, format: Int32, scale: CGFloat) -> UIImage? {
        UIImage.ta_applicationIconImage(
            forBundleIdentifier: bundleIdentifier,
            format: format,
            scale: scale
        )
    }

    static func installedApps() -> [InstalledApp] {
        let bases = installedAppBases()
        let scale = UIScreen.main.scale
        let iconFormat: Int32 = UIDevice.current.userInterfaceIdiom == .pad ? 8 : 10
        return bases.map { base in
            InstalledApp(id: base.id,
                         name: base.name,
                         version: base.version,
                         isTrollStore: base.isTrollStore,
                         icon: appIcon(for: base.id, format: iconFormat, scale: scale))
        }
    }

    static func openApp(_ bundleIdentifier: String) {
        guard let workspaceClass = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type else { return }
        let workspace = workspaceClass.perform(NSSelectorFromString("defaultWorkspace"))?.takeUnretainedValue()
        _ = workspace?.perform(NSSelectorFromString("openApplicationWithBundleID:"), with: bundleIdentifier)
    }

    /// Shared staging folder used by upstream TrollApps (/var/mobile/.TrollApps/tmp/).
    /// Keep this path so TrollStore's root helper can always read the staged package.
    static func temporaryDirectory() -> URL {
        URL(fileURLWithPath: "/var/mobile/.TrollApps/tmp/", isDirectory: true)
    }

    /// Copies a saved package from the app's Downloads folder into the
    /// TrollStore staging folder so the root helper can read it while the
    /// original downloaded file stays available for sharing.
    static func stageForInstall(from source: URL, to staging: URL) throws {
        let folder = staging.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Only the app (and root) may read staged packages while they wait.
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        if FileManager.default.fileExists(atPath: staging.path) {
            try FileManager.default.removeItem(at: staging)
        }
        try FileManager.default.copyItem(at: source, to: staging)
    }

    static func clearTemporaryFiles() {
        let folder = temporaryDirectory()
        do {
            if FileManager.default.fileExists(atPath: folder.path) {
                try FileManager.default.removeItem(at: folder)
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            NSLog("Failed to clear temporary files: %@", error.localizedDescription)
        }
    }

    static func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
    }
}
