//
//  RootView.swift
//  Single presentation coordinator (one sheet at a time) + native TabView.
//  No .presentationDetents / custom sheet presentation controllers on iOS 16,
//  which are a common source of UIPresentationController crashes.
//
//  When the queue sheet is dismissed while tasks are still running, a compact
//  bar stays pinned above the tab bar; tapping or swiping it up reopens the queue.
//

import SwiftUI

struct RootView: View {
    @EnvironmentObject var state: AppState
    @State private var selectedTab = 0

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private var showQueueBar: Bool {
        state.activeSheet != .queue && state.hasActiveQueueTasks
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if isPad {
                    tabContent
                        .fullScreenCover(item: $state.activeSheet) { sheet in
                            sheetContent(sheet)
                        }
                } else {
                    tabContent
                        .sheet(item: $state.activeSheet) { sheet in
                            sheetContent(sheet)
                        }
                }
            }
            .alert(item: $state.alert) { alert in
                Alert(title: Text(alert.title),
                      message: Text(alert.message),
                      dismissButton: .default(Text("确定")))
            }
            // Keyboard dismissal is handled by explicit controls inside each input
            // view plus these state transitions. Never attach a TapGesture to the
            // root view: on iOS 16 it installs a container-level gesture recognizer
            // that swallows native UITabBar button taps.
            .onChange(of: selectedTab) { _ in
                DispatchQueue.main.async { KeyboardDismiss.hide() }
            }
            .onChange(of: state.activeSheet) { _ in
                DispatchQueue.main.async { KeyboardDismiss.hide() }
            }
            // Detach from the view's task lifetime so SwiftUI tab/sheet
            // transitions cannot cancel an in-flight source refresh.
            .task {
                let appState = state
                Task.detached(priority: .utility) { await appState.refresh() }
            }
            .onOpenURL { url in
                handleURL(url)
            }

            if showQueueBar {
                queueMiniBar
                    .padding(.horizontal, 16)
                    .padding(.bottom, 56 + DeviceMetrics.bottomSafeArea)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: showQueueBar)
    }

    // MARK: - Persistent queue mini bar

    private var queueMiniBar: some View {
        HStack(spacing: 10) {
            if state.isProcessingQueue {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.celadon)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("下载队列 · \(state.queue.count) 项")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if state.isProcessingQueue {
                        Text(state.queue.first { $0.phase == .downloading || $0.phase == .installing }?.name
                             ?? "正在整理队列…")
                            .lineLimit(1)
                        if state.queueTotalSpeed > 0 {
                            Text(DownloadFormat.speed(state.queueTotalSpeed))
                                .foregroundStyle(.celadon)
                                .monospacedDigit()
                        }
                    } else if state.retryableFailedCount > 0 {
                        Text("\(state.retryableFailedCount) 项失败，点击重试")
                            .foregroundStyle(.orange)
                    } else {
                        Text("上滑或点击查看队列")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text("\(Int(state.queueOverallProgress * 100))%")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.celadon)
                .monospacedDigit()
            Image(systemName: "chevron.up")
                .font(.caption.weight(.bold))
                .foregroundStyle(.celadon)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.celadon.opacity(0.35), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.12), radius: 8, y: 3)
        .contentShape(Rectangle())
        .onTapGesture {
            state.activeSheet = .queue
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 10)
                .onEnded { value in
                    if value.translation.height < -18 {
                        state.activeSheet = .queue
                    }
                }
        )
    }

    @ViewBuilder
    private func sheetContent(_ sheet: AppSheet) -> some View {
        switch sheet {
        case .queue:
            QueueView()
        case .whatsNew:
            WhatsNewView()
        case .addSource:
            AddSourceView()
        }
    }

    private var tabContent: some View {
        TabView(selection: $selectedTab) {
            InstalledView()
                .tabItem { Label("已安装", systemImage: "app.badge.checkmark") }
                .tag(0)
                .badge(state.updateCandidates.count)

            SourcesView()
                .tabItem { Label("软件源", systemImage: "shippingbox") }
                .tag(1)

            BrowseView()
                .tabItem { Label("浏览", systemImage: "magnifyingglass") }
                .tag(2)

            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(3)
        }
        .tint(Color.celadon)
    }

    private func handleURL(_ url: URL) {
        guard url.scheme?.lowercased() == "trollapps" else { return }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let value = components.queryItems?.first(where: { $0.name == "url" })?.value,
              !value.isEmpty else { return }

        selectedTab = 1
        Task {
            let added = await state.addSource(value)
            if added {
                state.alert = AppAlert(title: "已添加软件源", message: SourceService.normalizeURL(value))
            }
        }
    }
}
