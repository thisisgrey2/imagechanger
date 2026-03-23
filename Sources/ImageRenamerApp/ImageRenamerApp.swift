import SwiftUI

@main
struct ImageRenamerApp: App {
    @StateObject private var viewModel = AppViewModel()

    var body: some Scene {
        WindowGroup("Image Changer") {
            ContentView(viewModel: viewModel)
                .frame(width: 570)
        }
        .windowResizability(.contentSize)
    }
}
