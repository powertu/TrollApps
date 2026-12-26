//
//  DownloadService.swift
//  TrollApps
//
//  Streaming IPA/TIPA download with progress and automatic fallback
//  from .tipa to .ipa if the preferred package disappears mid-refresh.
//

import Foundation

enum DownloadService {

    static func download(item: QueueItem,
                         onProgress: @escaping (Double) -> Void) async -> Result<URL, AppError> {
        var candidates: [(String, PackageFormat)] = []
        if let primary = item.downloadURL.map({ SourceService.normalizeURL($0) }), !primary.isEmpty {
            let format: PackageFormat = item.format
                ?? (SourceService.pathExtension(of: primary) == "tipa" ? .tipa : .ipa)
            candidates.append((primary, format))
        }
        if let fallback = item.fallbackDownloadURL.map({ SourceService.normalizeURL($0) }), !fallback.isEmpty {
            let format: PackageFormat = SourceService.pathExtension(of: fallback) == "tipa" ? .tipa : .ipa
            candidates.append((fallback, format))
        }

        guard !candidates.isEmpty else {
            return .failure(AppError("软件源未提供下载地址"))
        }

        for (index, candidate) in candidates.enumerated() {
            let destination = InstalledAppsService.temporaryDirectory()
                .appendingPathComponent("\(item.id.uuidString).\(candidate.1.rawValue)")
            do {
                let url = try await performDownload(candidate.0, to: destination, onProgress: onProgress)
                return .success(url)
            } catch {
                if index + 1 < candidates.count {
                    onProgress(0)
                    continue
                }
                return .failure(AppError("下载失败：\(error.localizedDescription)"))
            }
        }
        return .failure(AppError("下载失败：没有可用的安装包"))
    }

    private static func performDownload(_ urlString: String,
                                        to destination: URL,
                                        onProgress: @escaping (Double) -> Void) async throws -> URL {
        guard let url = URL(string: urlString),
              (url.scheme == "https" || url.scheme == "http") else {
            throw URLError(.badURL)
        }

        let delegate = DownloadDelegate(destination: destination, onProgress: onProgress)
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        return try await withCheckedThrowingContinuation { continuation in
            delegate.completion = { result in
                continuation.resume(with: result)
            }
            let task = session.downloadTask(with: url)
            delegate.task = task
            task.resume()
        }
    }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate {
    let destination: URL
    let onProgress: (Double) -> Void
    var completion: ((Result<URL, Error>) -> Void)?
    weak var task: URLSessionDownloadTask?
    private var hasCompleted = false

    init(destination: URL, onProgress: @escaping (Double) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
    }

    private func finish(_ result: Result<URL, Error>) {
        guard !hasCompleted else { return }
        hasCompleted = true
        completion?(result)
        completion = nil
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse,
           !(200...299).contains(http.statusCode) {
            finish(.failure(URLError(.badServerResponse)))
            return
        }

        do {
            let folder = destination.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: location, to: destination)
            onProgress(1)
            finish(.success(destination))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        onProgress(fraction)
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        if let error = error {
            finish(.failure(error))
        }
    }
}
