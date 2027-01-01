//
//  PackageValidator.swift
//  TrollApps
//
//  Structural validation of downloaded installation packages before they are
//  saved to the download manager or handed to TrollStore's root helper.
//
//  A download can "succeed" at the HTTP level while the body is an HTML error
//  page, a captive-portal page or a truncated file. Installing such a file
//  either fails obscurely or, worse, installs attacker-controlled content that
//  was never a real IPA/TIPA. Every package is therefore required to:
//    1. be within a sane size range (non-empty and <= 4 GB);
//    2. start with a ZIP local-file header ("PK\x03\x04");
//    3. contain a top-level `Payload/` directory entry (IPA/TIPA layout).
//

import Foundation

enum PackageValidator {
    /// Upper bound on accepted package size. Protects against a misbehaving
    /// or malicious server exhausting the device's storage.
    static let maximumPackageSize: Int64 = 4 * 1024 * 1024 * 1024
    private static let minimumPackageSize: Int64 = 512
    private static let scanChunkSize = 1024 * 1024

    static func validatePackage(at url: URL) throws {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value else {
            throw AppError("下载的安装包不存在")
        }
        guard size >= minimumPackageSize else {
            throw AppError("下载的安装包不完整（文件过小）")
        }
        guard size <= maximumPackageSize else {
            throw AppError("安装包超过 4 GB 大小上限，已拒绝")
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            throw AppError("无法读取下载的安装包")
        }
        defer { try? handle.close() }

        // 1. ZIP magic: IPA and TIPA are ZIP archives starting with PK\x03\x04.
        let header = (try? handle.read(upToCount: 4)) ?? Data()
        let magic = [UInt8](header)
        guard magic.count == 4,
              magic[0] == 0x50, magic[1] == 0x4B,
              magic[2] == 0x03, magic[3] == 0x04 else {
            throw AppError("下载的文件不是有效的安装包（可能是错误页面或被截断）")
        }

        // 2. IPA / TIPA archives must contain a top-level Payload/ directory.
        do {
            try handle.seek(toOffset: 0)
        } catch {
            throw AppError("无法读取下载的安装包")
        }
        guard (try? containsPayloadDirectory(handle)) == true else {
            throw AppError("安装包结构无效：缺少 Payload 目录")
        }
    }

    /// Streams the archive in fixed chunks looking for the `Payload/` entry
    /// name (stored uncompressed in ZIP local headers / central directory).
    private static func containsPayloadDirectory(_ handle: FileHandle) throws -> Bool {
        let needle = Data("Payload/".utf8)
        var carry = Data()
        while true {
            let chunk = (try? handle.read(upToCount: scanChunkSize)) ?? Data()
            if chunk.isEmpty { break }
            var window = carry
            window.append(chunk)
            if window.range(of: needle) != nil { return true }
            carry = Data(window.suffix(needle.count - 1))
        }
        return false
    }
}
