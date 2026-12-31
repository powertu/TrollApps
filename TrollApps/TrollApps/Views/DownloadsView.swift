//
//  DownloadsView.swift
//  Download manager: half-screen sheet listing saved installation packages.
//  Tap a row to open the system share sheet; swipe right to reveal delete
//  (a long right swipe deletes immediately). Files expire after 30 days.
//

import SwiftUI
import UIKit

struct DownloadsView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var shareItem: ShareItem?
    @State private var openSwipeID: UUID?

    private struct ShareItem: Identifiable {
        let id = UUID()
        let url: URL
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if state.downloadedFiles.isEmpty {
                    emptyState
                } else {
                    fileList
                }
                Divider()
                Text("已下载文件默认保留 \(DownloadedFilesService.retentionDays) 天，到期自动删除 · 右滑删除 · 点击分享")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .background(Color(.systemGroupedBackground))
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("下载管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .tint(.celadon)
                }
            }
            .sheet(item: $shareItem) { item in
                ShareSheet(items: [item.url as Any])
            }
            .onAppear {
                state.cleanupExpiredDownloads()
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 36))
                .foregroundStyle(Color.celadon)
            Text("暂无已下载文件")
                .font(.headline)
            Text("下载完成的安装包会保留在这里，可直接分享或再次安装。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var fileList: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(state.downloadedFiles) { package in
                    SwipeToDeleteRow(
                        isOpen: openSwipeID == package.id,
                        onOpenChanged: { open in
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                if open {
                                    openSwipeID = package.id
                                } else if openSwipeID == package.id {
                                    openSwipeID = nil
                                }
                            }
                        },
                        onDelete: { delete(package) }
                    ) {
                        Button {
                            share(package)
                        } label: {
                            DownloadRow(package: package)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private func share(_ package: DownloadedPackage) {
        let url = state.downloadedFileURL(for: package)
        guard FileManager.default.fileExists(atPath: url.path) else {
            state.deleteDownloadedFile(package.id)
            state.alert = AppAlert(title: "文件不存在", message: "该安装包已被删除或已过期。")
            return
        }
        openSwipeID = nil
        shareItem = ShareItem(url: url)
    }

    private func delete(_ package: DownloadedPackage) {
        if openSwipeID == package.id { openSwipeID = nil }
        withAnimation(.easeInOut(duration: 0.2)) {
            state.deleteDownloadedFile(package.id)
        }
    }
}

// MARK: - Row

private struct DownloadRow: View {
    let package: DownloadedPackage

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    private var daysLeft: Int {
        let seconds = package.expiresAt.timeIntervalSince(Date())
        return max(0, Int(ceil(seconds / 86400)))
    }

    var body: some View {
        HStack(spacing: 12) {
            RemoteImage(urlString: package.iconURL, size: 46)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(package.name)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(package.format.displayName)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(package.format == .tipa ? Color.celadon : Color.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            (package.format == .tipa ? Color.celadon : Color.secondary).opacity(0.12),
                            in: Capsule()
                        )
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text("下载于 \(Self.dateFormatter.string(from: package.downloadedAt)) · 剩余 \(daysLeft) 天")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Image(systemName: "square.and.arrow.up")
                .font(.subheadline)
                .foregroundStyle(Color.celadon)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var subtitle: String {
        var parts: [String] = []
        if !package.version.isEmpty { parts.append("版本 \(package.version)") }
        if package.fileSize > 0 { parts.append(DownloadFormat.bytes(package.fileSize)) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Swipe right to delete

private struct SwipeToDeleteRow<Content: View>: View {
    let isOpen: Bool
    let onOpenChanged: (Bool) -> Void
    let onDelete: () -> Void
    let content: Content

    @State private var dragTranslation: CGFloat = 0

    init(isOpen: Bool,
         onOpenChanged: @escaping (Bool) -> Void,
         onDelete: @escaping () -> Void,
         @ViewBuilder content: () -> Content) {
        self.isOpen = isOpen
        self.onOpenChanged = onOpenChanged
        self.onDelete = onDelete
        self.content = content()
    }

    private let actionWidth: CGFloat = 84

    private var offsetX: CGFloat {
        let base: CGFloat = isOpen ? actionWidth : 0
        return min(max(0, base + dragTranslation), actionWidth + 36)
    }

    var body: some View {
        ZStack(alignment: .leading) {
            HStack(spacing: 0) {
                Button(action: onDelete) {
                    VStack(spacing: 3) {
                        Image(systemName: "trash")
                            .font(.subheadline)
                        Text("删除")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(width: actionWidth)
                    .frame(maxHeight: .infinity)
                    .background(Color.red)
                }
                .buttonStyle(.plain)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                Spacer(minLength: 0)
            }

            content
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .offset(x: offsetX)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            guard abs(value.translation.width) > abs(value.translation.height) else { return }
                            dragTranslation = value.translation.width
                        }
                        .onEnded { value in
                            guard abs(value.translation.width) > abs(value.translation.height) else {
                                dragTranslation = 0
                                return
                            }
                            let base: CGFloat = isOpen ? actionWidth : 0
                            let projected = base + value.predictedEndTranslation.width
                            dragTranslation = 0
                            if projected > 170 {
                                // Long right swipe deletes immediately.
                                onOpenChanged(false)
                                onDelete()
                            } else if projected > actionWidth * 0.55 {
                                onOpenChanged(true)
                            } else {
                                onOpenChanged(false)
                            }
                        }
                )
                .animation(.spring(response: 0.28, dampingFraction: 0.86), value: isOpen)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }
}

// MARK: - System share sheet

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {
        // iPad requires a popover anchor; anchor to the controller's own view.
        if let popover = uiViewController.popoverPresentationController {
            popover.sourceView = uiViewController.view
            popover.sourceRect = CGRect(x: uiViewController.view.bounds.midX,
                                        y: uiViewController.view.bounds.midY,
                                        width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
    }
}
