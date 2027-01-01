//
//  RemoteImage.swift
//  Safe replacement for force-unwrapped Kingfisher image URLs.
//  Loads through ImagePipeline: memory-cached, request-deduplicated, and
//  downsampled to the pixel size actually displayed.
//

import SwiftUI
import UIKit

struct RemoteImage: View {
    let urlString: String?
    var size: CGFloat = 48
    var cornerRadius: CGFloat = 10

    @State private var image: UIImage?

    private var pixelSize: CGFloat {
        min(720, max(32, size * UIScreen.main.scale))
    }

    /// Changes whenever the URL or displayed pixel size changes, so `.task(id:)`
    /// reloads for a recycled cell instead of keeping the previous icon.
    private var requestKey: String {
        "\(urlString ?? "")|\(Int(pixelSize.rounded()))"
    }

    private var resolvedURL: URL? {
        guard let string = urlString,
              let url = URL(string: string),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return nil }
        return url
    }

    var body: some View {
        Group {
            if let image = image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .task(id: requestKey) {
            guard let url = resolvedURL else {
                image = nil
                return
            }
            let pixel = pixelSize
            if let cached = ImagePipeline.shared.cachedImage(for: url, pixelSize: pixel) {
                image = cached
                return
            }
            if image != nil { image = nil }
            let loaded: UIImage? = await withCheckedContinuation { continuation in
                ImagePipeline.shared.load(url: url, pixelSize: pixel) { loaded in
                    continuation.resume(returning: loaded)
                }
            }
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }

    private var placeholder: some View {
        ZStack {
            Color(.tertiarySystemFill)
            Image(systemName: "app.dashed")
                .foregroundStyle(.secondary)
                .font(.system(size: size * 0.35))
        }
    }
}
