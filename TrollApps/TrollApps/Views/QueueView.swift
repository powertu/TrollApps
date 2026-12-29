//
//  QueueView.swift
//  Custom bottom panel for the download queue.
//
//  Presented inside RootView's ZStack (not a UIKit sheet) so the open/close
//  and half <-> expanded transitions are driven by one lightweight spring and
//  never collide with UIPresentationController. The panel opens at half
//  screen; dragging the grabber bar (小横条) up expands it, dragging down
//  collapses it back to half and a further downward drag minimizes it to the
//  persistent mini bar above the tab bar.
//
//  Performance: QueuePanelView only observes AppState (structural changes).
//  Live download progress is rendered by leaf views observing
//  QueueProgressStore, so 5–7 Hz progress ticks never rebuild the row list,
//  the footer or the rest of the app.
//

import Foundation
import SwiftUI
import UIKit

// MARK: - Panel sizing

enum QueuePanelDetent: Equatable {
    case half
    case expanded
}

struct QueuePanelMetrics: Equatable {
    let screenHeight: CGFloat
    let topInset: CGFloat
    let bottomInset: CGFloat

    /// Full-screen height measured from the physical bottom edge of the screen.
    var expandedHeight: CGFloat {
        max(260, screenHeight - topInset - 10)
    }

    /// Default half-screen height (includes the home indicator inset).
    var halfHeight: CGFloat {
        let raw = min(max(screenHeight * 0.54, 360), 620)
        return min(raw, expandedHeight)
    }

    func height(for detent: QueuePanelDetent) -> CGFloat {
        detent == .expanded ? expandedHeight : halfHeight
    }
}

private struct TopRoundedRectangle: Shape {
    var radius: CGFloat = 22

    func path(in rect: CGRect) -> Path {
        let path = UIBezierPath(roundedRect: rect,
                                byRoundingCorners: [.topLeft, .topRight],
                                cornerRadii: CGSize(width: radius, height: radius))
        return Path(path.cgPath)
    }
}

// MARK: - Panel

struct QueuePanelView: View {
    @EnvironmentObject var state: AppState
    @Binding var detent: QueuePanelDetent
    let metrics: QueuePanelMetrics

    @State private var dragTranslation: CGFloat = 0
    @State private var isDragging = false

    private var baseHeight: CGFloat { metrics.height(for: detent) }

    /// Live height while dragging: 1:1 with the finger, with rubber-banding
    /// beyond the expanded height and below the collapse threshold.
    private var panelHeight: CGFloat {
        guard isDragging else { return baseHeight }
        let proposed = baseHeight - dragTranslation
        let maxHeight = metrics.expandedHeight
        let minHeight = max(120, metrics.halfHeight * 0.72)
        if proposed > maxHeight {
            return maxHeight + (proposed - maxHeight) * 0.12
        }
        if proposed < minHeight {
            return minHeight - (minHeight - proposed) * 0.22
        }
        return proposed
    }

    private var finishedCount: Int {
        state.queue.reduce(0) { $0 + ($1.phase == .finished ? 1 : 0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            footer
        }
        .frame(maxWidth: .infinity)
        .frame(height: panelHeight, alignment: .top)
        .background(Color(.systemGroupedBackground), in: TopRoundedRectangle(radius: 22))
        .clipShape(TopRoundedRectangle(radius: 22))
        .shadow(color: Color.black.opacity(0.18), radius: 18, x: 0, y: -4)
    }

    // MARK: Header + grabber (小横条)

    private var header: some View {
        VStack(spacing: 2) {
            // Drag strip: the whole top band of the panel is draggable, the
            // visible capsule is the affordance. Tap toggles half <-> expanded.
            Capsule()
                .fill(Color.secondary.opacity(isDragging ? 0.6 : 0.32))
                .frame(width: 44, height: 5)
                .frame(maxWidth: .infinity)
                .frame(height: 26)
                .contentShape(Rectangle())
                .gesture(handleGesture)
                .accessibilityLabel("拖动调整队列高度")

            HStack(spacing: 8) {
                Text("下载队列")
                    .font(.headline)
                if !state.queue.isEmpty {
                    Text("\(state.queue.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.celadon)
                        .monospacedDigit()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.celadon.opacity(0.12), in: Capsule())
                }
                Spacer(minLength: 4)
                if finishedCount > 0 && !state.isProcessingQueue {
                    Button("清除已完成") { state.clearFinishedQueueItems() }
                        .font(.subheadline)
                        .foregroundStyle(Color.celadon)
                }
                if !state.isProcessingQueue && !state.queue.isEmpty {
                    Button("清空") { state.clearQueue() }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Button {
                    state.activeSheet = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    private var handleGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                if !isDragging {
                    isDragging = true
                }
                dragTranslation = value.translation.height
            }
            .onEnded { value in
                let translation = value.translation.height
                let predicted = value.predictedEndTranslation.height
                let projectedExtra = predicted - translation
                let isTap = abs(translation) < 8 && abs(projectedExtra) < 120

                var target = detent
                var close = false

                if isTap {
                    target = detent == .half ? .expanded : .half
                } else if detent == .expanded {
                    // Downward drag from expanded collapses to half first;
                    // minimizing needs a second downward drag from half.
                    let collapseDistance = max(1, metrics.expandedHeight - metrics.halfHeight)
                    if predicted > collapseDistance * 0.42 || projectedExtra > 900 {
                        target = .half
                    }
                } else {
                    if predicted < -60 || projectedExtra < -650 {
                        target = .expanded
                    } else if predicted > 90 || projectedExtra > 700 {
                        close = true
                    }
                }

                withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                    isDragging = false
                    dragTranslation = 0
                    if close {
                        state.activeSheet = nil
                    } else if target != detent {
                        detent = target
                    }
                }
            }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if state.queue.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "tray")
                    .font(.system(size: 34))
                    .foregroundStyle(Color.celadon)
                Text("队列为空")
                    .font(.headline)
                Text("从软件源获取应用或执行批量更新后，任务会显示在这里。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(state.queue) { item in
                        QueueRow(item: item,
                                 isProcessing: state.isProcessingQueue,
                                 store: state.progressStore,
                                 onRemove: { state.removeQueueItem(item.id) },
                                 onRetry: { state.retryQueueItem(item.id) })
                            .equatable()
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .animation(.easeInOut(duration: 0.2), value: state.queue.map(\.id))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var footer: some View {
        if state.isProcessingQueue || !state.queue.isEmpty {
            VStack(spacing: 0) {
                Divider()
                QueueFooterBar(store: state.progressStore)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 10 + metrics.bottomInset)
            }
            .background(Color(.secondarySystemGroupedBackground))
        }
    }
}

// MARK: - Footer (overall progress / retry actions)

private struct QueueFooterBar: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var store: QueueProgressStore

    private var finishedCount: Int {
        state.queue.reduce(0) { $0 + ($1.phase == .finished ? 1 : 0) }
    }

    private var activeIndex: Int? {
        state.queue.firstIndex { $0.phase == .downloading || $0.phase == .installing }
    }

    /// Combined speed of all concurrent downloads.
    private var activeSpeed: Double {
        store.totalSpeed
    }

    private var overallProgress: Double {
        guard !state.queue.isEmpty else { return 0 }
        var sum = 0.0
        for item in state.queue {
            switch item.phase {
            case .finished, .installing:
                // A finished download still waiting for its install slot counts
                // as 1 so the bar never dips when a download completes.
                sum += 1
            case .downloading:
                sum += store.progress(for: item.id)?.fraction ?? 0
            default:
                break
            }
        }
        return min(1, sum / Double(state.queue.count))
    }

    var body: some View {
        VStack(spacing: 10) {
            if state.isProcessingQueue {
                VStack(spacing: 6) {
                    HStack {
                        if store.activeCount > 1 {
                            Text("正在并发下载 \(store.activeCount) 个任务")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        } else if let idx = activeIndex, idx < state.queue.count {
                            Text("正在安装 \(idx + 1)/\(state.queue.count) · \(state.queue[idx].name)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        } else {
                            Text("正在整理队列…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if activeSpeed > 0 {
                            Text(DownloadFormat.speed(activeSpeed))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.celadon)
                                .monospacedDigit()
                        }
                        Text("\(Int(overallProgress * 100))%")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    ProgressView(value: overallProgress)
                        .progressViewStyle(.linear)
                        .animation(.easeOut(duration: 0.2), value: overallProgress)
                    Text("静默安装中，不会跳转 TrollStore")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if !state.queue.isEmpty {
                HStack(spacing: 10) {
                    if state.retryableFailedCount > 0 {
                        Button {
                            state.retryFailedQueueItems()
                        } label: {
                            Label("重试失败 (\(state.retryableFailedCount))", systemImage: "arrow.clockwise")
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .tint(.celadon)
                    }
                    Button {
                        Task { await state.processQueue() }
                    } label: {
                        Text(finishedCount == state.queue.count
                             ? "重新处理队列 (\(state.queue.count))"
                             : "开始静默安装 (\(state.queue.count))")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
            }
        }
    }
}

// MARK: - Row

private struct QueueRow: View, Equatable {
    let item: QueueItem
    let isProcessing: Bool
    let store: QueueProgressStore
    let onRemove: () -> Void
    let onRetry: () -> Void

    /// Rows are compared by content only: callback closures are recreated on
    /// every panel body evaluation (e.g. each drag frame) but behave the same.
    static func == (lhs: QueueRow, rhs: QueueRow) -> Bool {
        lhs.item == rhs.item &&
        lhs.isProcessing == rhs.isProcessing &&
        lhs.store === rhs.store
    }

    var body: some View {
        HStack(spacing: 12) {
            RemoteImage(urlString: item.iconURL, size: 46)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    // Both badges appear only after queue-only detection completes.
                    if let format = item.format {
                        Text(format.displayName)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(format == .tipa ? Color.celadon : Color.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                (format == .tipa ? Color.celadon : Color.secondary).opacity(0.12),
                                in: Capsule()
                            )
                    }
                    OSBadge(label: OSRequirement.label(for: item.minOSVersion),
                            satisfied: item.osSatisfied ?? true)
                }
                if item.osSatisfied == false {
                    let required = OSRequirement.label(for: item.minOSVersion) ?? (item.minOSVersion ?? "")
                    Text("提示：应用声明需要 \(required)，当前系统为 iOS \(UIDevice.current.systemVersion)，仍将尝试安装")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                }
                phaseView
            }

            Spacer(minLength: 4)

            if !isProcessing {
                Button(role: .destructive, action: onRemove) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.pink)
            }
        }
        .padding(.vertical, 4)
        .cardStyle()
    }

    @ViewBuilder
    private var phaseView: some View {
        switch item.phase {
        case .waiting:
            Text("等待确认")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .resolving:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("正在检测 TIPA…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .downloading:
            QueueDownloadProgressView(store: store, itemID: item.id)
        case .installing:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("正在静默安装…")
                    .font(.caption)
                    .foregroundStyle(.celadon)
            }
        case .finished:
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.caption)
                Text("已完成")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
            }
            .transition(.scale.combined(with: .opacity))
        case .failed:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.orange)
                        .font(.caption)
                    Text(item.errorMessage ?? "安装失败")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                }
                if item.downloadURL != nil {
                    Button(action: onRetry) {
                        Label(item.retryCount > 0 ? "再次重试" : "重试", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(.celadon)
                    .disabled(isProcessing)
                }
            }
        }
    }
}

/// Leaf view: the only place (besides footer / mini bar) that redraws on each
/// progress tick. Re-evaluating this tiny view is cheap and isolated.
private struct QueueDownloadProgressView: View {
    @ObservedObject var store: QueueProgressStore
    let itemID: UUID

    var body: some View {
        let active = store.progress(for: itemID)
        let fraction = active?.fraction ?? 0
        let speed = active?.speed ?? 0
        let downloaded = active?.downloaded ?? 0
        let total = active?.total ?? 0
        let percent = Int(min(100, max(0, fraction * 100)))

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("正在下载")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if speed > 0 {
                    Text(DownloadFormat.speed(speed))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.celadon)
                        .monospacedDigit()
                }
                Spacer(minLength: 4)
                Text("\(percent)%")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            ProgressView(value: Double(percent), total: 100)
                .progressViewStyle(.linear)
                .animation(.easeOut(duration: 0.2), value: percent)
            if downloaded > 0 {
                let totalText = total > 0 ? DownloadFormat.bytes(total) : "计算中"
                Text("\(DownloadFormat.bytes(downloaded)) / \(totalText)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }
}

// MARK: - Formatting

enum DownloadFormat {
    static func speed(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond > 0 else { return "--" }
        if bytesPerSecond >= 1_000_000 {
            return String(format: "%.1f MB/s", bytesPerSecond / 1_000_000)
        }
        if bytesPerSecond >= 1_000 {
            return String(format: "%.0f KB/s", bytesPerSecond / 1_000)
        }
        return String(format: "%.0f B/s", bytesPerSecond)
    }

    static func bytes(_ value: Int64) -> String {
        guard value > 0 else { return "0 B" }
        if value >= 1_000_000 {
            return String(format: "%.1f MB", Double(value) / 1_000_000)
        }
        if value >= 1_000 {
            return String(format: "%.0f KB", Double(value) / 1_000)
        }
        return "\(value) B"
    }
}
