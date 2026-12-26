//
//  TrollStoreService.swift
//  TrollApps
//
//  Installs / uninstalls packages through TrollStore's root helper.
//

import Foundation
import UIKit

enum TrollStoreService {

    static func installPackage(at fileURL: URL) -> Result<Void, AppError> {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return .failure(AppError("安装包文件不存在"))
        }

        if let helper = TATrollStoreHelperPath() {
            let code = TASpawnRoot(helper, ["install", fileURL.path])
            guard code == 0 else {
                return .failure(AppError("TrollStore 安装失败（返回码 \(code)）"))
            }
            NotificationCenter.default.post(name: Notification.Name("ApplicationsChanged"), object: nil)
            try? FileManager.default.removeItem(at: fileURL)
            return .success(())
        }

        // Fallback: hand the local file URL to TrollStore's URL scheme.
        let encoded = fileURL.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        if let url = URL(string: "apple-magnifier://install?url=" + encoded),
           UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            return .success(())
        }

        return .failure(AppError("未找到 TrollStore，请先安装并启用 TrollStore URL Scheme"))
    }

    static func uninstallApp(bundleIdentifier: String) -> Result<Void, AppError> {
        guard let helper = TATrollStoreHelperPath() else {
            return .failure(AppError("未找到 TrollStore，无法卸载应用"))
        }
        let code = TASpawnRoot(helper, ["uninstall", bundleIdentifier])
        guard code == 0 else {
            return .failure(AppError("卸载失败（返回码 \(code)）"))
        }
        NotificationCenter.default.post(name: Notification.Name("ApplicationsChanged"), object: nil)
        return .success(())
    }
}
