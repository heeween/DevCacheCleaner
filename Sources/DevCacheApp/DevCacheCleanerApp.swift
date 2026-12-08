import SwiftUI

@main
struct DevCacheCleanerApp: App {
    @StateObject private var viewModel = CacheViewModel()
    @StateObject private var cleanupWorkflow = CleanupWorkflowModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(viewModel)
                .environmentObject(cleanupWorkflow)
        }
        .defaultSize(width: 1280, height: 820)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
    }
}
