import SwiftUI

@main
struct AutoClickerGUIApp: App {
    @StateObject private var engine = ClickerEngine()

    var body: some Scene {
        WindowGroup {
            ContentView(engine: engine)
        }
        .windowStyle(.titleBar)
    }
}
