//
//  RemoteImage.swift
//  Safe replacement for force-unwrapped Kingfisher image URLs.
//

import SwiftUI

struct RemoteImage: View {
    let urlString: String?
    var size: CGFloat = 48
    var cornerRadius: CGFloat = 10

    var body: some View {
        Group {
            if let string = urlString,
               let url = URL(string: string),
               (url.scheme == "https" || url.scheme == "http") {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .failure, .empty:
                        placeholder
                    @unknown default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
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
