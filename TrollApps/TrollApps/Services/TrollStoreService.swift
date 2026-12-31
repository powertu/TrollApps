//
//  TrollStoreService.swift
//  TrollApps
//
//  Silent installs / uninstalls through TrollStore's root helper.
//  Never redirects to the TrollStore UI so queued batches run unattended.
//

import Foundation
import UIKit

enum TrollStoreService {

    static func installPackage(at fileURL: URL) -> Result<Void, AppError> {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return .failure(AppError("安装包文件不存在"))
        }

        guard let helper = TATrollStoreHelperPath() else {
            return .failure(AppError("未找到 TrollStore root helper，请确认 TrollStore 已安装且具有持久化权限"))
        }

        let code = TASpawnRoot(helper, ["install", fileURL.path])
        guard code == 0 else {
            return .failure(AppError("TrollStore 静默安装失败（返回码 \(code)）；请确认 TrollApps 由 TrollStore 安装且 IPA 已注入 TrollStore entitlements"))
        }
        didInstall()
        try? FileManager.default.removeItem(at: fileURL)
        return .success(())
    }

    /// Installs a saved package from the download manager without deleting it:
    /// a copy is staged into the helper-readable temp folder and installed.
    static func installSavedPackage(at savedURL: URL) -> Result<Void, AppError> {
        let staging = InstalledAppsService.temporaryDirectory()
            .appendingPathComponent("\(UUID().uuidString).ipa")
        do {
            try InstalledAppsService.stageForInstall(from: savedURL, to: staging)
        } catch {
            return .failure(AppError("无法暂存安装包：\(error.localizedDescription)"))
        }
        let result = installPackage(at: staging)
        if case .failure = result {
            try? FileManager.default.removeItem(at: staging)
        }
        return result
    }

    static func uninstallApp(bundleIdentifier: String) -> Result<Void, AppError> {
        guard let helper = TATrollStoreHelperPath() else {
            return .failure(AppError("未找到 TrollStore root helper，无法卸载应用"))
        }
        let code = TASpawnRoot(helper, ["uninstall", bundleIdentifier])
        guard code == 0 else {
            return .failure(AppError("卸载失败（返回码 \(code)）"))
        }
        didInstall()
        return .success(())
    }

    private static func didInstall() {
        NotificationCenter.default.post(name: Notification.Name("ApplicationsChanged"), object: nil)
    }
}
