//
//  RootView.swift
//  Native TabView + custom, gesture-driven queue panel.
//
//  The download queue is no longer a UIKit sheet: it is a lightweight overlay
//  inside the root ZStack that opens at half screen, expands to full height
//  when the grabber bar (小横条) is dragged up, collapses back to half when
//  dragged down, and minimizes to the persistent mini bar above the tab bar
//  when dragged down again. This removes the UIPresentationController stalls
//  on iOS 16 and makes opening/closing the queue a single cheap spring.
//
//  Other sheets (whatsNew / addSource) still use the single coordinated
//  system sheet so two UIKit presentations can never overlap.
//
//  Performance: RootView no longer reads per-tick download progress from
//  AppState. High-frequency progress is rendered by QueueMiniBar (and queue
//  rows / footer) which observe QueueProgressStore directly.
//

import SwiftUI
import Combine

private struct PresentationFlags: Equatable {
    let queuePanel: Bool
    let miniBar: Bool
}

struct RootView: View {
    @EnvironmentObject var state: AppState
    @State private var selectedTab = 0
    @State private var queueDetent: QueuePanelDetent = .half
    @State private var pendingDetent: QueuePanelDetent = .half
    @State private var metricsRevision = 0
    /// Incremented whenever the panel is opened manually so a pending
    /// auto-collapse from a finished queue never closes a panel the user
    /// deliberately reopened.
    @State private var autoCollapseGeneration = 0

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private var isQueuePresented: Bool { state.activeSheet == .queue }

    private var showQueueBar: Bool {
        !isQueuePresented && state.hasActiveQueueTasks
    }

    private var presentation: PresentationFlags {
        PresentationFlags(queuePanel: isQueuePresented, miniBar: showQueueBar)
    }

    private var metrics: QueuePanelMetrics {
        _ = metricsRevision
        return DeviceMetrics.panelMetrics
    }

    /// System sheet binding for non-queue sheets only; the queue is rendered
    /// by the custom overlay below.
    private var systemSheet: Binding<AppSheet?> {
        Binding(get: {
            state.activeSheet == .queue ? nil : state.activeSheet
        }, set: { newValue in
            guard state.activeSheet != .queue else { return }
            state.activeSheet = newValue
        })
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if isPad {
                    tabContent
                        .fullScreenCover(item: systemSheet) { sheet in
                            sheetContent(sheet)
                        }
                } else {
                    tabContent
                        .sheet(item: systemSheet) { sheet in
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
            .onChange(of: state.activeSheet) { newValue in
                DispatchQueue.main.async { KeyboardDismiss.hide() }
                if newValue == .queue {
                    // Always apply the requested detent before the panel enters;
                    // AppState-initiated opens default to half screen.
                    queueDetent = pendingDetent
                    pendingDetent = .half
                }
            }
            .onChange(of: state.isProcessingQueue) { processing in
                let generation = autoCollapseGeneration &+ 1
                autoCollapseGeneration = generation
                guard !processing, state.activeSheet == .queue else { return }
                // Queue processing just finished: auto-collapse the half-screen
                // panel back to the mini bar so no manual swipe is needed.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    guard generation == autoCollapseGeneration,
                          !state.isProcessingQueue,
                          state.activeSheet == .queue else { return }
                    // Only collapse when nothing is left waiting to be processed.
                    let hasPending = state.queue.contains {
                        $0.phase == .waiting || $0.phase == .resolving ||
                        $0.phase == .downloading || $0.phase == .installing
                    }
                    guard !hasPending else { return }
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.88)) {
                        state.activeSheet = nil
                        queueDetent = .half
                    }
                }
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
            .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
                DispatchQueue.main.async {
                    metricsRevision &+= 1
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                // Purge downloaded packages older than 30 days whenever the app returns.
                state.cleanupExpiredDownloads()
            }

            // MARK: Queue panel overlay (half by default)

            if isQueuePresented {
                Color.black.opacity(0.28)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { handleScrimTap() }
                    .transition(.opacity)
                    .zIndex(1)

                QueuePanelView(detent: $queueDetent, metrics: metrics)
                    .transition(.move(edge: .bottom))
                    .zIndex(2)
            }

            // MARK: Persistent mini bar while tasks are active

            if showQueueBar {
                QueueMiniBar(store: state.progressStore) { detent in
                    openQueue(detent)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 56 + metrics.bottomInset)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(3)
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.88), value: presentation)
    }

    // MARK: - Queue presentation

    private func openQueue(_ detent: QueuePanelDetent) {
        autoCollapseGeneration &+= 1
        pendingDetent = detent
        if state.activeSheet == .queue {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                queueDetent = detent
            }
        } else {
            state.activeSheet = .queue
        }
    }

    private func handleScrimTap() {
        if queueDetent == .expanded {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                queueDetent = .half
            }
        } else {
            // Minimize to the mini bar; active tasks stay reachable.
            state.activeSheet = nil
        }
    }

    @ViewBuilder
    private func sheetContent(_ sheet: AppSheet) -> some View {
        switch sheet {
        case .queue:
            // Never reached: .queue is rendered by the custom overlay.
            EmptyView()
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

// MARK: - Persistent queue mini bar

/// Lives above the tab bar whenever the queue is minimized with work left.
/// Observes QueueProgressStore for live speed / percentage so progress ticks
/// never re-render RootView or the tab content.
private struct QueueMiniBar: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var store: QueueProgressStore
    let onOpen: (QueuePanelDetent) -> Void

    private var activeItem: QueueItem? {
        state.queue.first { $0.phase == .downloading || $0.phase == .installing }
    }

    private var activeSpeed: Double {
        store.totalSpeed
    }

    private var overallProgress: Double {
        guard !state.queue.isEmpty else { return 0 }
        var sum = 0.0
        for item in state.queue {
            switch item.phase {
            case .finished, .installing:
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
                        Text(store.activeCount > 1
                             ? "正在并发下载 \(store.activeCount) 项"
                             : (activeItem?.name ?? "正在整理队列…"))
                            .lineLimit(1)
                        if activeSpeed > 0 {
                            Text(DownloadFormat.speed(activeSpeed))
                                .foregroundStyle(.celadon)
                                .monospacedDigit()
                        }
                    } else if state.retryableFailedCount > 0 {
                        Text("\(state.retryableFailedCount) 项失败，点击重试")
                            .foregroundStyle(.orange)
                    } else {
                        Text("上滑或点击展开队列")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text("\(Int(overallProgress * 100))%")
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
            onOpen(.half)
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 10)
                .onEnded { value in
                    let translation = value.translation.height
                    let projected = value.predictedEndTranslation.height
                    guard translation < -18 || projected < -40 else { return }
                    // A short swipe opens the half-screen queue; a long / fast
                    // upward swipe opens it fully expanded.
                    if projected < -140 {
                        onOpen(.expanded)
                    } else {
                        onOpen(.half)
                    }
                }
        )
    }
}
