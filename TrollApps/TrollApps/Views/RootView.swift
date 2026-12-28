//
//  RootView.swift
//  Single presentation coordinator (one sheet at a time) + native TabView.
//  No .presentationDetents / custom sheet presentation controllers on iOS 16,
//  which are a common source of UIPresentationController crashes.
//

import SwiftUI

struct RootView: View {
    @EnvironmentObject var state: AppState
    @State private var selectedTab = 0

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    var body: some View {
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
        .task {
            await state.refresh()
        }
        .onOpenURL { url in
            handleURL(url)
        }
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
