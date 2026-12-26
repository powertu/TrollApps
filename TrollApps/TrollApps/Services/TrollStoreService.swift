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
        if code == 0 {
            didInstall()
            try? FileManager.default.removeItem(at: fileURL)
            return .success(())
        }

        // Some TrollStore builds expect an .ipa extension when installing.
        // Retry a .tipa package under an .ipa filename before reporting failure.
        if fileURL.pathExtension.lowercased() == "tipa" {
            let ipaURL = fileURL.deletingPathExtension().appendingPathExtension("ipa")
            try? FileManager.default.removeItem(at: ipaURL)
            if (try? FileManager.default.copyItem(at: fileURL, to: ipaURL)) != nil {
                let retryCode = TASpawnRoot(helper, ["install", ipaURL.path])
                try? FileManager.default.removeItem(at: ipaURL)
                if retryCode == 0 {
                    didInstall()
                    try? FileManager.default.removeItem(at: fileURL)
                    return .success(())
                }
            }
        }

        return .failure(AppError("TrollStore 静默安装失败（返回码 \(code)）"))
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
