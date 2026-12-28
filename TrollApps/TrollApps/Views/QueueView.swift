//
//  QueueView.swift
//  Native sheet content with animated per-item phases and smooth progress.
//  ScrollView + LazyVStack instead of List/swipeActions for iOS 16 safety.
//

import Foundation
import SwiftUI

struct QueueView: View {
    @EnvironmentObject var state: AppState

    private var finishedCount: Int {
        state.queue.filter { $0.phase == .finished }.count
    }

    private var activeIndex: Int? {
        state.queue.firstIndex { $0.phase == .downloading || $0.phase == .installing }
    }

    private var totalSpeed: Double {
        state.queue.reduce(0.0) { $0 + ($1.phase == .downloading ? $1.speedBytesPerSecond : 0) }
    }

    private var overallProgress: Double {
        guard !state.queue.isEmpty else { return 0 }
        let sum = state.queue.reduce(0.0) { total, item in
            switch item.phase {
            case .finished: return total + 1
            case .downloading: return total + min(1, item.progress / 100)
            default: return total
            }
        }
        return sum / Double(state.queue.count)
    }

    var body: some View {
        NavigationStack {
            Group {
                if state.queue.isEmpty {
                    ContentUnavailableCompatView(
                        title: "队列为空",
                        message: "从软件源获取应用或执行批量更新后，任务会显示在这里。"
                    )
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(state.queue) { item in
                                queueRow(item)
                                    .transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                        }
                        .padding(12)
                        .animation(.easeInOut(duration: 0.22), value: state.queue.map(\.id))
                    }
                    .background(Color(.systemGroupedBackground))
                }
            }
            .navigationTitle("下载队列")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { state.activeSheet = nil }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 14) {
                        if finishedCount > 0 && !state.isProcessingQueue {
                            Button("清除已完成") { state.clearFinishedQueueItems() }
                        }
                        if !state.isProcessingQueue && !state.queue.isEmpty {
                            Button("清空") { state.clearQueue() }
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                bottomBar
            }
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if state.isProcessingQueue {
                VStack(spacing: 6) {
                    HStack {
                        if let idx = activeIndex {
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
                        if totalSpeed > 0 {
                            Text(DownloadFormat.speed(totalSpeed))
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
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }

    @ViewBuilder
    private func queueRow(_ item: QueueItem) -> some View {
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
                phaseView(item)
            }

            Spacer(minLength: 4)

            if !state.isProcessingQueue {
                Button(role: .destructive) {
                    state.removeQueueItem(item.id)
                } label: {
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
    private func phaseView(_ item: QueueItem) -> some View {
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
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("正在下载")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if item.speedBytesPerSecond > 0 {
                        Text(DownloadFormat.speed(item.speedBytesPerSecond))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.celadon)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 4)
                    Text("\(Int(min(100, max(0, item.progress))))%")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                ProgressView(value: min(100, max(0, item.progress)), total: 100)
                    .progressViewStyle(.linear)
                    .animation(.easeOut(duration: 0.15), value: item.progress)
                if item.downloadedBytes > 0 {
                    let totalText = item.totalBytes > 0 ? DownloadFormat.bytes(item.totalBytes) : "计算中"
                    Text("\(DownloadFormat.bytes(item.downloadedBytes)) / \(totalText)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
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
                    Button {
                        state.retryQueueItem(item.id)
                    } label: {
                        Label(item.retryCount > 0 ? "再次重试" : "重试", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(.celadon)
                    .disabled(state.isProcessingQueue)
                }
            }
        }
    }
}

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
