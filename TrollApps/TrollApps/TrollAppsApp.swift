//
//  TrollAppsApp.swift
//  TrollApps
//

import SwiftUI

@main
struct TrollAppsApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appState)
                .tint(Color.celadon)
                .environment(\.locale, Locale(identifier: appState.appLanguage.isEmpty
                                               ? Locale.current.identifier
                                               : appState.appLanguage))
        }
    }
}
