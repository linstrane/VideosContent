import SwiftUI

@main
struct VideosContentApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup("VideosContent") {
            ContentView()
                .environmentObject(appState)
                .frame(minWidth: 1200, minHeight: 760)
        }
    }
}
