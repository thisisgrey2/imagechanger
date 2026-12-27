import AppKit

@MainActor
final class CLIFileOpenDelegate: NSObject, NSApplicationDelegate {
    private let arguments: [String]
    private let statusURL: URL
    private var started = false

    init(arguments: [String], statusURL: URL) {
        self.arguments = arguments
        self.statusURL = statusURL
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [self] in
            guard !started else { return }
            fputs("macOS did not deliver the CLI folder-open request.\n", stderr)
            try? "1".write(to: statusURL, atomically: true, encoding: .utf8)
            Foundation.exit(1)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !started else { return }
        started = true
        Task {
            let accessedURLs = urls.filter { $0.startAccessingSecurityScopedResource() }
            let code = await ImageChangerCLI.run(arguments: arguments)
            accessedURLs.forEach { $0.stopAccessingSecurityScopedResource() }
            do {
                try String(code).write(to: statusURL, atomically: true, encoding: .utf8)
            } catch {
                fputs("Could not report CLI exit status: \(error.localizedDescription)\n", stderr)
                Foundation.exit(1)
            }
            Foundation.exit(code)
        }
    }
}
