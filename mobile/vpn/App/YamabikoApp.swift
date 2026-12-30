// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import SwiftUI
import UIKit

/// yamabiko on a phone, as a VPN: the switch that turns the tunnel on, with its
/// configuration and what it says of itself, and the machines of one's own.
@main
struct YamabikoApp: App {
  @StateObject private var model = TunnelModel()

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
        .task { await model.load() }
    }
  }
}
