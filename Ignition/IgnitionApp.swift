import SwiftUI

@main
struct IgnitionApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @StateObject private var agentManager = LaunchAgentManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(agentManager)
                .frame(minWidth: 1050, minHeight: 600)
        }
        .windowStyle(.automatic)
        .defaultSize(width: 1280, height: 750)
    }
}

/// No menu bar item, so nothing should keep running once the window is gone.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
