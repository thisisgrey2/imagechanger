import Foundation

/// Deliver the containing folders as documents, rather than argv alone. macOS
/// supplies the same folder access as a Finder drop, including iCloud removals.
struct CLIAppLauncher {
    var executableURL = URL(fileURLWithPath: "/usr/bin/open")

    func run(arguments: [String], inputURLs: [URL], bundleURL: URL) throws -> Int32 {
        guard bundleURL.pathExtension == "app" else {
            throw CLIAppLaunchError.notBundled
        }

        let folders = try accessFolders(for: inputURLs)
        let jobURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("imagechanger-cli-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: jobURL,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        defer { try? FileManager.default.removeItem(at: jobURL) }

        let outputURL = jobURL.appendingPathComponent("stdout")
        let errorURL = jobURL.appendingPathComponent("stderr")
        let statusURL = jobURL.appendingPathComponent("status")
        for url in [outputURL, errorURL] {
            guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }

        let process = Process()
        process.executableURL = executableURL
        process.arguments = [
            "-n", "-g", "-W",
            "--stdout", outputURL.path,
            "--stderr", errorURL.path,
            "-a", bundleURL.path,
        ] + folders.map(\.path) + [
            "--args", "--cli-open", "--status-file", statusURL.path,
        ] + arguments
        try process.run()
        process.waitUntilExit()

        try FileHandle.standardOutput.write(contentsOf: Data(contentsOf: outputURL))
        try FileHandle.standardError.write(contentsOf: Data(contentsOf: errorURL))
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            return process.terminationStatus == 0 ? 1 : process.terminationStatus
        }
        guard let text = try? String(contentsOf: statusURL, encoding: .utf8),
              let status = Int32(text), (0 ... 255).contains(status) else {
            throw CLIAppLaunchError.missingStatus
        }
        return status
    }

    func accessFolders(for urls: [URL]) throws -> [URL] {
        var seen: Set<String> = []
        return try urls.compactMap { url in
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                throw CLIAppLaunchError.missingInput(url.path)
            }
            let folder = (isDirectory.boolValue ? url : url.deletingLastPathComponent()).standardizedFileURL
            return seen.insert(folder.path).inserted ? folder : nil
        }
    }
}

private enum CLIAppLaunchError: LocalizedError {
    case notBundled
    case missingInput(String)
    case missingStatus

    var errorDescription: String? {
        switch self {
        case .notBundled:
            return "Run the CLI using ImageChanger.app or the installed imagechanger command."
        case .missingInput(let path):
            return "Input does not exist or cannot be accessed: \(path)"
        case .missingStatus:
            return "Image Changer exited without reporting a conversion result."
        }
    }
}
