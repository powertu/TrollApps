//
//  DownloadService.swift
//  TrollApps
//
//  Streaming IPA/TIPA download with real-time speed reporting, optional
//  multi-connection Range acceleration, and automatic .tipa -> .ipa fallback.
//

import Foundation

struct DownloadProgress {
    let fraction: Double
    let downloaded: Int64
    let total: Int64
    /// Smoothed bytes per second.
    let speed: Double
}

enum DownloadService {
    /// Parallel segments are only used for packages of at least 6 MB whose
    /// server advertises byte-range support.
    private static let minParallelSize: Int64 = 6 * 1024 * 1024
    private static let maxSegments = 4
    private static let probeTimeout: TimeInterval = 8

    static func download(item: QueueItem,
                         destination: URL,
                         accelerate: Bool,
                         onProgress: @escaping (DownloadProgress) -> Void) async -> Result<URL, AppError> {
        var candidates: [String] = []
        if let primary = item.downloadURL.map({ SourceService.normalizeURL($0) }), !primary.isEmpty {
            candidates.append(primary)
        }
        if let fallback = item.fallbackDownloadURL.map({ SourceService.normalizeURL($0) }), !fallback.isEmpty {
            candidates.append(fallback)
        }

        guard !candidates.isEmpty else {
            return .failure(AppError("软件源未提供下载地址"))
        }

        try? FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        let fm = FileManager.default

        for (index, candidate) in candidates.enumerated() {
            // Security: only HTTPS package URLs are accepted. Plain HTTP is
            // blocked by App Transport Security anyway; refusing it explicitly
            // stops a tampered source from downgrading the download.
            guard let url = URL(string: candidate),
                  url.scheme?.lowercased() == "https" else {
                if index + 1 < candidates.count {
                    onProgress(DownloadProgress(fraction: 0, downloaded: 0, total: 0, speed: 0))
                    continue
                }
                return .failure(AppError("下载失败：仅支持 HTTPS 安装包地址"))
            }
            do {
                let downloaded: URL
                if accelerate,
                   let info = try? await probeRangeSupport(for: url),
                   info.supportsRange,
                   info.size >= minParallelSize {
                    do {
                        downloaded = try await downloadSegmented(url,
                                                                 size: info.size,
                                                                 to: destination,
                                                                 onProgress: onProgress)
                    } catch {
                        cleanPartFiles(around: destination)
                        if fm.fileExists(atPath: destination.path) {
                            try? fm.removeItem(at: destination)
                        }
                        // Range server misbehaved: retry the same URL as one stream.
                        downloaded = try await performDownload(url, to: destination, onProgress: onProgress)
                    }
                } else {
                    downloaded = try await performDownload(url, to: destination, onProgress: onProgress)
                }

                // Reject HTML error pages, truncated files and archives without
                // the IPA Payload/ layout before the package is stored or handed
                // to TrollStore's root helper.
                do {
                    try PackageValidator.validatePackage(at: downloaded)
                    return .success(downloaded)
                } catch let validationError as AppError {
                    try? fm.removeItem(at: downloaded)
                    if index + 1 < candidates.count {
                        onProgress(DownloadProgress(fraction: 0, downloaded: 0, total: 0, speed: 0))
                        continue
                    }
                    return .failure(validationError)
                }
            } catch {
                cleanPartFiles(around: destination)
                if fm.fileExists(atPath: destination.path) {
                    try? fm.removeItem(at: destination)
                }
                if index + 1 < candidates.count {
                    onProgress(DownloadProgress(fraction: 0, downloaded: 0, total: 0, speed: 0))
                    continue
                }
                return .failure(AppError("下载失败：\(error.localizedDescription)"))
            }
        }
        return .failure(AppError("下载失败：没有可用的安装包"))
    }

    // MARK: - Range probing

    private struct RangeInfo {
        let size: Int64
        let supportsRange: Bool
    }

    private static func probeRangeSupport(for url: URL) async throws -> RangeInfo? {
        guard url.scheme?.lowercased() == "https" else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = probeTimeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else { return nil }
        let size = http.value(forHTTPHeaderField: "Content-Length").flatMap { Int64($0) }
            ?? http.expectedContentLength
        guard size > 0, size <= PackageValidator.maximumPackageSize else { return nil }
        let ranges = http.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased() ?? ""
        return RangeInfo(size: size, supportsRange: ranges.contains("bytes"))
    }

    private static func fastConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 900
        config.httpMaximumConnectionsPerHost = 6
        config.allowsCellularAccess = true
        config.waitsForConnectivity = false
        config.urlCache = nil
        return config
    }

    private static func cleanPartFiles(around destination: URL) {
        let folder = destination.deletingLastPathComponent()
        let prefix = destination.lastPathComponent + ".part"
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        for name in files where name.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    // MARK: - Single stream fallback

    private static func performDownload(_ url: URL,
                                        to destination: URL,
                                        onProgress: @escaping (DownloadProgress) -> Void) async throws -> URL {
        guard url.scheme?.lowercased() == "https" else {
            throw URLError(.unsupportedURL)
        }

        let delegate = DownloadDelegate(destination: destination, onProgress: onProgress)
        let session = URLSession(configuration: fastConfiguration(),
                                 delegate: delegate,
                                 delegateQueue: nil)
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

    // MARK: - Multi-connection segmented download

    private static func downloadSegmented(_ url: URL,
                                          size: Int64,
                                          to destination: URL,
                                          onProgress: @escaping (DownloadProgress) -> Void) async throws -> URL {
        guard url.scheme?.lowercased() == "https" else { throw URLError(.unsupportedURL) }
        let folder = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        cleanPartFiles(around: destination)

        let segmentCount = Int(min(Int64(maxSegments), max(1, size / (2 * 1024 * 1024))))
        let chunk = size / Int64(segmentCount)
        let tracker = ParallelTracker(destination: destination,
                                      count: segmentCount,
                                      totalSize: size,
                                      onProgress: onProgress)

        return try await withCheckedThrowingContinuation { continuation in
            tracker.completion = { result in
                continuation.resume(with: result)
            }
            // Keep strong references to delegates for the lifetime of the tasks.
            var delegates: [SegmentDelegate] = []
            for i in 0..<segmentCount {
                let start = Int64(i) * chunk
                let end = i == segmentCount - 1 ? size - 1 : (Int64(i + 1) * chunk - 1)
                var request = URLRequest(url: url)
                request.timeoutInterval = 30
                request.cachePolicy = .reloadIgnoringLocalCacheData
                request.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")

                let partURL = folder.appendingPathComponent("\(destination.lastPathComponent).part\(i)")
                let delegate = SegmentDelegate(index: i, tracker: tracker, partURL: partURL)
                let config = fastConfiguration()
                config.httpMaximumConnectionsPerHost = 1
                let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
                delegate.session = session
                delegates.append(delegate)

                let task = session.downloadTask(with: request)
                delegate.task = task
                tracker.registerTask(task)
                task.resume()
            }
            tracker.retainDelegates(delegates)
        }
    }
}

// MARK: - Speed sampling

private struct SpeedSampler {
    private var lastTime = Date()
    private var lastBytes: Int64 = 0
    private var smoothed: Double = 0

    mutating func reset() {
        lastTime = Date()
        lastBytes = 0
        smoothed = 0
    }

    mutating func sample(bytes: Int64, now: Date = Date()) -> Double {
        let dt = now.timeIntervalSince(lastTime)
        if dt >= 0.25 {
            let instant = Double(max(0, bytes - lastBytes)) / max(0.01, dt)
            smoothed = smoothed == 0 ? instant : smoothed * 0.55 + instant * 0.45
            lastTime = now
            lastBytes = bytes
        }
        return smoothed
    }
}

// MARK: - Single stream delegate

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate {
    let destination: URL
    let onProgress: (DownloadProgress) -> Void
    var completion: ((Result<URL, Error>) -> Void)?
    weak var task: URLSessionDownloadTask?
    private var hasCompleted = false
    private var lastEmit = Date.distantPast
    private var lastPercent = -1.0
    private var lastFraction = 0.0
    private var sampler = SpeedSampler()

    init(destination: URL, onProgress: @escaping (DownloadProgress) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
    }

    private func emit(_ progress: DownloadProgress, force: Bool = false) {
        let percent = min(100, max(0, progress.fraction * 100))
        let now = Date()
        guard force || percent >= 100 ||
                (percent - lastPercent >= 1 && now.timeIntervalSince(lastEmit) >= 0.15) else { return }
        lastPercent = percent
        lastEmit = now
        onProgress(progress)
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
            let total = max(downloadTask.countOfBytesReceived, downloadTask.countOfBytesExpectedToReceive)
            emit(DownloadProgress(fraction: 1,
                                  downloaded: downloadTask.countOfBytesReceived,
                                  total: total,
                                  speed: sampler.sample(bytes: downloadTask.countOfBytesReceived)),
                 force: true)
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
        // Refuse packages above the size cap instead of filling the device.
        if totalBytesExpectedToWrite > PackageValidator.maximumPackageSize {
            downloadTask.cancel()
            finish(.failure(URLError(.dataLengthExceedsMaximum)))
            return
        }
        let now = Date()
        let speed = sampler.sample(bytes: totalBytesWritten, now: now)
        // Fraction is high-water marked: an unknown/fluctuating expected size
        // must never make the progress bar jump backwards.
        let computed = totalBytesExpectedToWrite > 0
            ? min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
            : lastFraction
        let fraction = max(lastFraction, computed)
        lastFraction = fraction
        emit(DownloadProgress(fraction: fraction,
                              downloaded: totalBytesWritten,
                              total: max(0, totalBytesExpectedToWrite),
                              speed: speed))
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        if let error = error {
            finish(.failure(error))
        }
    }

    /// Security: block redirects that would downgrade HTTPS to HTTP (or to any
    /// non-HTTPS scheme) during a package download.
    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        if request.url?.scheme?.lowercased() == "https" {
            completionHandler(request)
        } else {
            completionHandler(nil)
        }
    }
}

// MARK: - Segmented download coordinator

private final class ParallelTracker {
    let destination: URL
    let count: Int
    /// Full file size reported by the HEAD probe. Using it as the denominator
    /// keeps the fraction monotonic: the old sum of *reported* segment sizes
    /// grew as segments checked in, which made the bar bounce left and right.
    let totalSize: Int64
    let onProgress: (DownloadProgress) -> Void
    var completion: ((Result<URL, Error>) -> Void)?

    private let lock = NSLock()
    private var retainedDelegates: [SegmentDelegate] = []
    private var activeTasks: [URLSessionDownloadTask] = []
    private var written: [Int: Int64] = [:]
    private var parts: [Int: URL] = [:]
    private var completedIndices = Set<Int>()
    private var firstError: Error?
    private var finalized = false
    private var lastEmit = Date.distantPast
    private var lastFraction = 0.0
    private var sampler = SpeedSampler()

    init(destination: URL, count: Int, totalSize: Int64, onProgress: @escaping (DownloadProgress) -> Void) {
        self.destination = destination
        self.count = count
        self.totalSize = totalSize
        self.onProgress = onProgress
    }

    func registerTask(_ task: URLSessionDownloadTask) {
        lock.lock()
        activeTasks.append(task)
        lock.unlock()
    }

    func retainDelegates(_ delegates: [SegmentDelegate]) {
        lock.lock()
        retainedDelegates = delegates
        lock.unlock()
    }

    func report(index: Int, written bytes: Int64, expected total: Int64) {
        lock.lock()
        guard !finalized else { lock.unlock(); return }
        // Bytes per segment only ever increase; finish callbacks may report a
        // slightly different counter than didWriteData.
        written[index] = max(written[index] ?? 0, bytes)
        let downloaded = written.values.reduce(0, +)
        let now = Date()
        let speed = sampler.sample(bytes: downloaded, now: now)
        let computed = totalSize > 0
            ? min(1.0, Double(downloaded) / Double(totalSize))
            : 0
        let fraction = max(lastFraction, computed)
        lastFraction = fraction
        let shouldEmit = now.timeIntervalSince(lastEmit) >= 0.2 || fraction >= 1
        if shouldEmit { lastEmit = now }
        lock.unlock()

        if shouldEmit {
            let knownTotal = totalSize > 0 ? totalSize : max(0, total)
            let progress = DownloadProgress(fraction: fraction,
                                            downloaded: downloaded,
                                            total: knownTotal,
                                            speed: speed)
            DispatchQueue.main.async { self.onProgress(progress) }
        }
    }

    func finish(index: Int, location: URL?, error: Error?) {
        lock.lock()
        guard !finalized, completedIndices.insert(index).inserted else { lock.unlock(); return }
        if let error = error, firstError == nil { firstError = error }
        if let location = location { parts[index] = location }
        let allDone = completedIndices.count >= count
        let failure = firstError
        let collectedParts = parts
        let target = destination
        var tasksToCancel: [URLSessionDownloadTask] = []
        if allDone {
            finalized = true
        } else if failure != nil {
            // Fail fast instead of waiting on cancellation callbacks.
            for i in 0..<count where !completedIndices.contains(i) {
                completedIndices.insert(i)
            }
            finalized = true
            tasksToCancel = activeTasks
        }
        lock.unlock()

        tasksToCancel.forEach { $0.cancel() }
        let result: Result<URL, Error>
        if let failure = failure {
            cleanup(around: target)
            result = .failure(failure)
        } else {
            do {
                try merge(parts: collectedParts, to: target)
                cleanup(around: target)
                result = .success(target)
            } catch {
                cleanup(around: target)
                result = .failure(error)
            }
        }
        completion?(result)
        completion = nil
        lock.lock()
        retainedDelegates.removeAll()
        activeTasks.removeAll()
        lock.unlock()
    }

    private func merge(parts: [Int: URL], to destination: URL) throws {
        let folder = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try Data().write(to: destination)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        for i in 0..<count {
            guard let part = parts[i] else { throw URLError(.cannotOpenFile) }
            let input = try FileHandle(forReadingFrom: part)
            defer { try? input.close() }
            while true {
                let chunk = input.readData(ofLength: 1024 * 1024)
                if chunk.isEmpty { break }
                try output.write(contentsOf: chunk)
            }
        }
    }

    private func cleanup(around destination: URL) {
        let folder = destination.deletingLastPathComponent()
        let prefix = destination.lastPathComponent + ".part"
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        for name in files where name.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}

private final class SegmentDelegate: NSObject, URLSessionDownloadDelegate {
    let index: Int
    let tracker: ParallelTracker
    let partURL: URL
    weak var session: URLSession?
    weak var task: URLSessionDownloadTask?

    init(index: Int, tracker: ParallelTracker, partURL: URL) {
        self.index = index
        self.tracker = tracker
        self.partURL = partURL
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > PackageValidator.maximumPackageSize {
            tracker.finish(index: index, location: nil, error: URLError(.dataLengthExceedsMaximum))
            downloadTask.cancel()
            return
        }
        tracker.report(index: index,
                       written: totalBytesWritten,
                       expected: totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        // A 200 here means the server ignored Range and sent the whole file;
        // abort the parallel attempt so the caller falls back to one stream.
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 206 {
            tracker.finish(index: index, location: nil, error: URLError(.badServerResponse))
            return
        }
        do {
            if FileManager.default.fileExists(atPath: partURL.path) {
                try FileManager.default.removeItem(at: partURL)
            }
            try FileManager.default.moveItem(at: location, to: partURL)
            tracker.report(index: index,
                           written: downloadTask.countOfBytesReceived,
                           expected: downloadTask.countOfBytesExpectedToReceive)
            tracker.finish(index: index, location: partURL, error: nil)
        } catch {
            tracker.finish(index: index, location: nil, error: error)
        }
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        if let error = error {
            tracker.finish(index: index, location: nil, error: error)
        }
        session.finishTasksAndInvalidate()
    }

    /// Security: segmented downloads never follow a redirect away from HTTPS.
    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        if request.url?.scheme?.lowercased() == "https" {
            completionHandler(request)
        } else {
            completionHandler(nil)
        }
    }
}
