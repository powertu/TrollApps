//
//  RootView.swift
//  Native TabView + native sheet presentation (no BottomSheet / SwipeActions /
//  SwiftUIIntrospect hacks that crash on iOS 16 and iPadOS 17).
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
                    .fullScreenCover(isPresented: $state.showQueue) {
                        QueueView()
                    }
            } else {
                tabContent
                    .sheet(isPresented: $state.showQueue) {
                        QueueView()
                            .presentationDetents([.medium, .large])
                            .presentationDragIndicator(.visible)
                    }
            }
        }
        .sheet(isPresented: $state.showWhatsNew) {
            WhatsNewView()
        }
        .alert(item: $state.alert) { alert in
            Alert(title: Text(alert.title),
                  message: Text(alert.message),
                  dismissButton: .default(Text("确定")))
        }
        .task {
            await state.refresh()
        }
        .onOpenURL { url in
            handleURL(url)
        }
    }

    private var tabContent: some View {
        TabView(selection: $selectedTab) {
            FeaturedView()
                .tabItem { Label("精选", systemImage: "star.fill") }
                .tag(0)

            SourcesView()
                .tabItem { Label("软件源", systemImage: "shippingbox") }
                .tag(1)

            BrowseView()
                .tabItem { Label("浏览", systemImage: "magnifyingglass") }
                .tag(2)

            InstalledView()
                .tabItem { Label("已安装", systemImage: "app.badge.checkmark") }
                .tag(3)
                .badge(state.updateCandidates.count)
        }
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
