//
//  ImagePipeline.swift
//  TrollApps
//
//  Lightweight remote image pipeline for list icons and screenshots.
//  AsyncImage re-decodes and re-downloads whenever a LazyVStack cell is
//  recycled and keeps full-resolution bitmaps; this pipeline instead:
//    1. caches decoded, downsampled images in an NSCache (cost limited);
//    2. keeps an HTTP disk/memory cache via a dedicated URLCache;
//    3. de-duplicates concurrent requests for the same URL + pixel size;
//    4. downscales icons to the pixels actually displayed (saves memory and
//       keeps scrolling smooth).
//

import UIKit

final class ImagePipeline {
    static let shared = ImagePipeline()

    private let cache = NSCache<NSString, UIImage>()
    private let lock = NSLock()
    /// Pending completion handlers keyed by cache key; shared by all waiters.
    private var inFlight: [String: [(UIImage?) -> Void]] = [:]
    private let session: URLSession
    private let maxPixelSize: CGFloat = 720
    private static let maxImageBytes = 12 * 1024 * 1024

    private init() {
        cache.totalCostLimit = 64 * 1024 * 1024
        cache.countLimit = 400
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.httpMaximumConnectionsPerHost = 6
        config.urlCache = URLCache(memoryCapacity: 8 * 1024 * 1024,
                                   diskCapacity: 96 * 1024 * 1024,
                                   directory: nil)
        config.requestCachePolicy = .returnCacheDataElseLoad
        session = URLSession(configuration: config)
    }

    static func cacheKey(url: URL, pixelSize: CGFloat) -> String {
        "\(url.absoluteString)|\(Int(clampedPixelSize(pixelSize).rounded()))"
    }

    private static func clampedPixelSize(_ value: CGFloat) -> CGFloat {
        max(32, min(value, 720))
    }

    func cachedImage(for url: URL, pixelSize: CGFloat) -> UIImage? {
        cache.object(forKey: Self.cacheKey(url: url, pixelSize: pixelSize) as NSString)
    }

    /// Loads and downsamples `url`. `completion` is always invoked on the main
    /// thread, even when the image is already cached.
    func load(url: URL, pixelSize: CGFloat, completion: @escaping (UIImage?) -> Void) {
        let key = Self.cacheKey(url: url, pixelSize: pixelSize)
        if let cached = cache.object(forKey: key as NSString) {
            DispatchQueue.main.async { completion(cached) }
            return
        }
        lock.lock()
        if inFlight[key] != nil {
            inFlight[key]?.append(completion)
            lock.unlock()
            return
        }
        inFlight[key] = [completion]
        lock.unlock()

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.cachePolicy = .returnCacheDataElseLoad
        let task = session.dataTask(with: request) { [weak self] data, response, _ in
            guard let self = self else { return }
            var image: UIImage?
            if let data = data, data.count <= Self.maxImageBytes,
               let http = response as? HTTPURLResponse,
               (200...299).contains(http.statusCode) {
                image = Self.decodeDownsampled(data, maxPixel: pixelSize)
            }
            if let image = image {
                self.cache.setObject(image, forKey: key as NSString, cost: Self.cost(of: image))
            }
            self.lock.lock()
            let callbacks = self.inFlight.removeValue(forKey: key) ?? []
            self.lock.unlock()
            DispatchQueue.main.async {
                for callback in callbacks { callback(image) }
            }
        }
        task.resume()
    }

    /// Decodes on the URLSession callback thread (off the main thread) and
    /// scales the longest side down to the displayed pixel size.
    private static func decodeDownsampled(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        guard let image = UIImage(data: data) else { return nil }
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        let longest = max(pixelWidth, pixelHeight)
        let target = clampedPixelSize(maxPixel)
        guard longest > target * 1.2 else { return image }
        let ratio = target / longest
        let size = CGSize(width: max(1, (pixelWidth * ratio).rounded()),
                          height: max(1, (pixelHeight * ratio).rounded()))
        if let thumbnail = image.preparingThumbnail(of: size) { return thumbnail }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private static func cost(of image: UIImage) -> Int {
        if let cgImage = image.cgImage {
            return cgImage.bytesPerRow * cgImage.height
        }
        return Int(image.size.width * image.size.height * image.scale * image.scale * 4)
    }
}
