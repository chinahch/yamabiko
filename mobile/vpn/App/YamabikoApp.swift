// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import SwiftUI
import UIKit

/// Yamabiko on iOS as a clean-room Shadowrocket-style VPN client.
@main
struct YamabikoApp: App {
  @StateObject private var model = TunnelModel()
  @StateObject private var settings = AppSettings()

  init() {
    let navAppearance = UINavigationBarAppearance()
    navAppearance.configureWithDefaultBackground()
    UINavigationBar.appearance().standardAppearance = navAppearance
    UINavigationBar.appearance().compactAppearance = navAppearance
    UINavigationBar.appearance().scrollEdgeAppearance = navAppearance

    let tabAppearance = UITabBarAppearance()
    tabAppearance.configureWithDefaultBackground()
    UITabBar.appearance().standardAppearance = tabAppearance
    UITabBar.appearance().scrollEdgeAppearance = tabAppearance
  }

  var body: some Scene {
    WindowGroup {
      ContentView()
        .environmentObject(model)
        .environmentObject(settings)
        .preferredColorScheme(settings.colorScheme)
        .accentColor(settings.accentColor)
        .task {
          model.testURL = settings.testURL
          await model.load()
        }
        .onChange(of: settings.testURL) { newValue in
          model.testURL = newValue
        }
    }
  }
}
