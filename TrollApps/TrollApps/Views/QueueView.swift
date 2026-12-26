//
//  QueueView.swift
//  Native sheet content; safe progress rendering and native swipe actions.
//

import SwiftUI

struct QueueView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if state.queue.isEmpty {
                    ContentUnavailableCompatView(
                        title: "队列为空",
                        message: "从软件源获取应用或执行批量更新后，任务会显示在这里。"
                    )
                } else {
                    List {
                        ForEach(state.queue) { item in
                            queueRow(item)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    if !state.isProcessingQueue {
                                        Button(role: .destructive) {
                                            state.removeQueueItem(item.id)
                                        } label: {
                                            Label("移除", systemImage: "trash")
                                        }
                                    }
                                }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("下载队列")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                        .disabled(state.isProcessingQueue)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if !state.isProcessingQueue && !state.queue.isEmpty {
                        Button("清空") { state.clearQueue() }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if state.isProcessingQueue {
                        HStack {
                            ProgressView()
                            Text("正在静默下载并安装，不会跳转 TrollStore…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if !state.queue.isEmpty {
                        Button("开始静默安装 (\(state.queue.count))") {
                            Task { await state.processQueue() }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding()
                .background(.bar)
            }
        }
    }

    @ViewBuilder
    private func queueRow(_ item: QueueItem) -> some View {
        HStack(spacing: 10) {
            RemoteImage(urlString: item.iconURL, size: 42)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.body.weight(.medium))
                    if let format = item.format {
                        Text(format.displayName)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(format == .tipa ? Color.pink : Color.blue)
                    }
                }
                if let error = item.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.pink)
                } else if item.action == .finished {
                    Text("已完成")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else if state.isProcessingQueue {
                    if item.progress > 0 {
                        ProgressView(value: min(100, max(0, item.progress)), total: 100)
                            .progressViewStyle(.linear)
                    } else {
                        Text("等待处理…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("等待确认")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }
}
