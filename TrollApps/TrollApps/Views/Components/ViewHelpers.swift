//
//  ViewHelpers.swift
//  Safe subscripts and small view utilities.
//

import SwiftUI
import UIKit

enum DeviceMetrics {
    private static var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
    }

    /// Bottom safe area inset of the key window (home indicator on modern iPhones).
    static var bottomSafeArea: CGFloat {
        keyWindow?.safeAreaInsets.bottom ?? 0
    }

    static var topSafeArea: CGFloat {
        keyWindow?.safeAreaInsets.top ?? 0
    }

    static var screenBounds: CGRect {
        keyWindow?.bounds ?? UIScreen.main.bounds
    }

    /// Live geometry for the half-screen queue panel.
    static var panelMetrics: QueuePanelMetrics {
        QueuePanelMetrics(screenHeight: screenBounds.height,
                          topInset: topSafeArea,
                          bottomInset: bottomSafeArea)
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        guard index >= 0, index < count else { return nil }
        return self[index]
    }
}

extension Color {
    /// LCSign-inspired celadon accent ("碧潭一色，简洁如纸").
    static let celadon = Color(.sRGB, red: 0.24, green: 0.60, blue: 0.55)
    static let celadonTint = Color.celadon.opacity(0.12)

    init?(hex: String) {
        var sanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard sanitized.count == 6 || sanitized.count == 8 else { return nil }
        var rgb: UInt64 = 0
        guard Scanner(string: sanitized).scanHexInt64(&rgb) else { return nil }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        let a = sanitized.count == 8 ? Double((rgb >> 24) & 0xFF) / 255.0 : 1.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

/// Allows `.foregroundStyle(.celadon)`, `.tint(.celadon)` and similar ShapeStyle
/// contexts to use the shared celadon accent without spelling out `Color.celadon`.
extension ShapeStyle where Self == Color {
    static var celadon: Color { Color.celadon }
}

struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
    }
}

extension View {
    func cardStyle() -> some View {
        modifier(CardBackground())
    }
}

struct SettingsRoute: Hashable {}

/// iOS 16 compatible empty-state placeholder (ContentUnavailableView is iOS 17+).
struct ContentUnavailableCompatView: View {
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "tray")
                .font(.system(size: 40))
                .foregroundStyle(Color.celadon)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Minimum OS version badge; turns orange when the running iOS is too old.
struct OSBadge: View {
    let label: String?
    var satisfied: Bool = true

    var body: some View {
        if let label = label, !label.isEmpty {
            let tint: Color = satisfied ? .celadon : .orange
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(tint.opacity(0.12), in: Capsule())
        }
    }
}
