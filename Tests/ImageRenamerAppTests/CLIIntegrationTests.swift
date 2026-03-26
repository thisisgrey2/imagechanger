import Foundation
import Testing
@testable import ImageRenamerApp

struct CLIIntegrationTests {
    @Test
    func wrapperExecutesBundledCLIUsingSavedAppPath() throws {
        let tempRoot = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let wrapperDirectory = tempRoot.appendingPathComponent("bin", isDirectory: true)
        let stateFileURL = tempRoot.appendingPathComponent("state/cli-app-path.txt")
        let bundleURL = tempRoot.appendingPathComponent("ImageChanger.app", isDirectory: true)
        let executableURL = bundleURL.appendingPathComponent("Contents/MacOS/ImageRenamerApp")
        let logURL = tempRoot.appendingPathComponent("cli.log")

        try FileManager.default.createDirectory(at: executableURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try """
        #!/bin/zsh
        printf '%s\n' "$@" > "$IMAGECHANGER_TEST_LOG"
        """.write(to: executableURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executableURL.path)

        let installer = CLIWrapperInstaller(
            wrapperDirectoryURL: wrapperDirectory,
            stateFileURL: stateFileURL
        )
        try installer.refreshForCurrentApp(bundleURL: bundleURL)

        let result = try runShellScript(
            scriptURL: installer.wrapperURL,
            arguments: ["--help"],
            environment: ["IMAGECHANGER_TEST_LOG": logURL.path]
        )

        #expect(result.exitCode == 0)
        let loggedArguments = try String(contentsOf: logURL, encoding: .utf8)
        #expect(loggedArguments.contains("--cli"))
        #expect(loggedArguments.contains("--help"))
    }

    @Test
    func refreshForCurrentAppUpdatesSavedPathWhenAppMoves() throws {
        let tempRoot = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let wrapperDirectory = tempRoot.appendingPathComponent("bin", isDirectory: true)
        let stateFileURL = tempRoot.appendingPathComponent("state/cli-app-path.txt")
        let firstBundleURL = tempRoot.appendingPathComponent("First/ImageChanger.app", isDirectory: true)
        let secondBundleURL = tempRoot.appendingPathComponent("Second/ImageChanger.app", isDirectory: true)
        let installer = CLIWrapperInstaller(
            wrapperDirectoryURL: wrapperDirectory,
            stateFileURL: stateFileURL
        )

        try installer.refreshForCurrentApp(bundleURL: firstBundleURL)
        #expect(try String(contentsOf: stateFileURL, encoding: .utf8) == firstBundleURL.path)

        try installer.refreshForCurrentApp(bundleURL: secondBundleURL)
        #expect(try String(contentsOf: stateFileURL, encoding: .utf8) == secondBundleURL.path)
    }

    @Test
    func wrapperDeletesItselfAndPrintsFriendlyMessageWhenSavedAppPathIsMissing() throws {
        let tempRoot = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let wrapperDirectory = tempRoot.appendingPathComponent("bin", isDirectory: true)
        let stateFileURL = tempRoot.appendingPathComponent("state/cli-app-path.txt")
        let missingBundleURL = tempRoot.appendingPathComponent("Missing/ImageChanger.app", isDirectory: true)
        let installer = CLIWrapperInstaller(
            wrapperDirectoryURL: wrapperDirectory,
            stateFileURL: stateFileURL
        )

        try installer.refreshForCurrentApp(bundleURL: missingBundleURL)

        let result = try runShellScript(scriptURL: installer.wrapperURL, arguments: [])

        #expect(result.exitCode == 1)
        #expect(result.standardError.contains("moved or deleted"))
        #expect(FileManager.default.fileExists(atPath: installer.wrapperURL.path) == false)
    }
}

private func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private struct ProcessResult {
    let exitCode: Int32
    let standardOutput: String
    let standardError: String
}

private func runShellScript(
    scriptURL: URL,
    arguments: [String],
    environment: [String: String] = [:]
) throws -> ProcessResult {
    let process = Process()
    let outputPipe = Pipe()
    let errorPipe = Pipe()

    process.executableURL = URL(fileURLWithPath: "/bin/zsh")
    process.arguments = [scriptURL.path] + arguments
    process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
    process.standardOutput = outputPipe
    process.standardError = errorPipe

    try process.run()
    process.waitUntilExit()

    let standardOutput = String(data: outputPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    let standardError = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""

    return ProcessResult(
        exitCode: process.terminationStatus,
        standardOutput: standardOutput,
        standardError: standardError
    )
}
