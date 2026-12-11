import SwiftUI

@main
struct MacCleanApp: App {
    var body: some Scene {
        WindowGroup("macOS Cleaner — Storage Manager") {
            ContentView()
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1040, height: 700)
    }
}
