import SwiftUI

@main
struct ImageRenamerApp: App {
    init() {
        if let exitCode = ImageChangerCLI.runIfNeeded() {
            Foundation.exit(exitCode)
        }

        CLIBootstrapper.refreshWrapperForCurrentApp()
    }

    var body: some Scene {
        WindowGroup("Image Changer") {
            ContentView()
                .fontDesign(.monospaced)
                .frame(minWidth: 570, maxWidth: .infinity, maxHeight: .infinity)
        }
        .windowResizability(.contentMinSize)
    }
}
