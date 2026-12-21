import SwiftUI

@main
struct IgnitionApp: App {
    @StateObject private var agentManager = LaunchAgentManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(agentManager)
                .frame(minWidth: 1050, minHeight: 600)
        }
        .windowStyle(.automatic)
        .defaultSize(width: 1280, height: 750)

        MenuBarExtra {
            MenuBarView()
                .environmentObject(agentManager)
        } label: {
            Image(systemName: "flame")
        }
        .menuBarExtraStyle(.window)
    }
}
