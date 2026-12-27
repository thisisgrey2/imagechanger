import Foundation
import Testing
@testable import ImageRenamerApp

struct CLIAppLauncherTests {
    @Test
    func fileInputsOpenContainingFoldersOnce() throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("one.jpg")
        let second = root.appendingPathComponent("two.png")
        try Data().write(to: first)
        try Data().write(to: second)

        let folders = try CLIAppLauncher().accessFolders(for: [first, root, second])
        #expect(folders == [root.standardizedFileURL])
    }

    @Test
    func missingInputsFailBeforeLaunching() throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: (any Error).self) {
            try CLIAppLauncher().accessFolders(for: [root.appendingPathComponent("missing.jpg")])
        }
    }

    @Test
    func launcherPassesFoldersAsDocumentsAndReturnsAppFailureStatus() throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("one image.jpg")
        try Data().write(to: source)
        let logURL = root.appendingPathComponent("arguments")
        let executable = root.appendingPathComponent("fake-open")
        try """
        #!/bin/zsh
        printf '%s\\0' "$@" > '\(logURL.path)'
        while (( $# )); do
          if [[ "$1" == "--status-file" ]]; then
            printf '1' > "$2"
            exit 0
          fi
          shift
        done
        exit 2
        """.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)

        let status = try CLIAppLauncher(executableURL: executable).run(
            arguments: ["--format", "heic", source.path],
            inputURLs: [source],
            bundleURL: root.appendingPathComponent("ImageChanger.app")
        )
        #expect(status == 1)
        let arguments = try String(contentsOf: logURL, encoding: .utf8).components(separatedBy: "\0")
        let separator = try #require(arguments.firstIndex(of: "--args"))
        #expect(arguments[..<separator].contains(root.path))
        #expect(!arguments[..<separator].contains(source.path))
        #expect(arguments[(separator + 1)...].contains(source.path))
        #expect(arguments.contains("-n"))
        #expect(arguments.contains("-g"))
    }

    @Test
    func missingAppStatusIsAnError() throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: (any Error).self) {
            try CLIAppLauncher(executableURL: URL(fileURLWithPath: "/usr/bin/true")).run(
                arguments: [root.path],
                inputURLs: [root],
                bundleURL: root.appendingPathComponent("ImageChanger.app")
            )
        }
    }

    private func fixtureRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImageChanger CLI \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }
}
