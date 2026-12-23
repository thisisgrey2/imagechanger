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
                .frame(minWidth: 570, maxWidth: .infinity, maxHeight: .infinity)
        }
        .windowResizability(.contentMinSize)
    }
}
