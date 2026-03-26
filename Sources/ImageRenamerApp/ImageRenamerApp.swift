import SwiftUI

@main
struct ImageRenamerApp: App {
    @StateObject private var viewModel: AppViewModel

    init() {
        if let exitCode = ImageChangerCLI.runIfNeeded() {
            Foundation.exit(exitCode)
        }

        _viewModel = StateObject(wrappedValue: AppViewModel())
        CLIBootstrapper.refreshWrapperForCurrentApp()
    }

    var body: some Scene {
        WindowGroup("Image Changer") {
            ContentView(viewModel: viewModel)
                .frame(width: 570)
        }
        .windowResizability(.contentSize)
    }
}
