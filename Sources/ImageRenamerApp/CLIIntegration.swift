import AppKit
import Foundation

enum CLICommandConfiguration {
    static let commandName = "imagechanger"
    static let executableName = "ImageRenamerApp"
    static let stateFilename = "cli-app-path.txt"

    static var defaultWrapperDirectoryURL: URL {
        let systemDirectory = URL(fileURLWithPath: "/usr/local/bin", isDirectory: true)
        if FileManager.default.isWritableFile(atPath: systemDirectory.path) {
            return systemDirectory
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/bin", isDirectory: true)
    }

    static var defaultStateFileURL: URL {
        let applicationSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: ("~/Library/Application Support" as NSString).expandingTildeInPath, isDirectory: true)

        return applicationSupport
            .appendingPathComponent("ImageChanger", isDirectory: true)
            .appendingPathComponent(stateFilename)
    }
}

enum ImageChangerCLI {
    @MainActor
    static func runIfNeeded(arguments: [String] = CommandLine.arguments) -> Int32? {
        let rawArguments = Array(arguments.dropFirst())
        if rawArguments.first == "--cli-open" {
            guard rawArguments.count >= 3, rawArguments[1] == "--status-file" else {
                fputs("Missing internal CLI status file.\n", stderr)
                return 1
            }
            let delegate = CLIFileOpenDelegate(
                arguments: Array(rawArguments.dropFirst(3)),
                statusURL: URL(fileURLWithPath: rawArguments[2])
            )
            NSApplication.shared.setActivationPolicy(.prohibited)
            NSApplication.shared.delegate = delegate
            withExtendedLifetime(delegate) { NSApplication.shared.run() }
            return 1
        }
        if rawArguments == ["--install-cli"] {
            let installer = CLIWrapperInstaller()
            guard Bundle.main.bundleURL.pathExtension == "app" else {
                fputs("Run --install-cli using the executable inside ImageChanger.app.\n", stderr)
                return 1
            }
            do {
                try installer.refreshForCurrentApp(bundleURL: Bundle.main.bundleURL)
                print("Installed terminal command: \(installer.wrapperURL.path)")
                return 0
            } catch {
                fputs("Could not install the terminal command: \(error.localizedDescription)\n", stderr)
                return 1
            }
        }
        guard rawArguments.first == "--cli" else {
            return nil
        }

        let cliArguments = Array(rawArguments.dropFirst())
        do {
            let options = try CLIOptions(arguments: cliArguments)
            if options.showsHelp {
                print(helpText)
                return 0
            }
            return try CLIAppLauncher().run(
                arguments: options.backgroundArguments,
                inputURLs: options.inputURLs,
                bundleURL: Bundle.main.bundleURL
            )
        } catch let error as CLIError {
            fputs("\(error.description)\n\n\(helpText)\n", stderr)
            return 1
        } catch {
            fputs("\(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    static func run(arguments: [String]) async -> Int32 {
        do {
            let options = try CLIOptions(arguments: arguments)

            if options.showsHelp {
                print(helpText)
                return 0
            }

            let service = ImageConversionService(keepOriginals: options.keepOriginals)
            let discoveredURLs = service.expandDroppedItems(options.inputURLs)

            guard !discoveredURLs.isEmpty else {
                fputs("No supported image files were found in the provided paths.\n", stderr)
                return 1
            }

            if options.keepOriginals {
                print("Keeping original images; converted files will be saved alongside them.")
            }

            let summary = await service.convert(
                urls: discoveredURLs,
                format: options.format,
                quality: options.quality,
                recompressIfSameFormat: false
            ) { result in
                print(message(for: result))
            }

            print(finalSummaryText(for: summary, total: discoveredURLs.count))
            return summary.failed > 0 ? 1 : 0
        } catch let error as CLIError {
            fputs("\(error.description)\n\n\(helpText)\n", stderr)
            return 1
        } catch {
            fputs("\(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    private static func message(for result: ConversionResult) -> String {
        switch result.status {
        case .converted:
            return "Converted \(result.sourceURL.lastPathComponent) -> \(result.destinationURL?.lastPathComponent ?? "")"
        case .skipped:
            return "Skipped \(result.sourceURL.lastPathComponent): \(result.message)"
        case .failed:
            return "Failed \(result.sourceURL.lastPathComponent): \(result.message)"
        }
    }

    private static func finalSummaryText(for summary: ConversionSummary, total: Int) -> String {
        "Done. Processed \(total) file(s): \(summary.converted) converted, \(summary.skipped) skipped, \(summary.failed) failed."
    }

    static let helpText = """
Usage:
  \(CLICommandConfiguration.commandName) [options] <file-or-folder> ...

Options:
  -f, --format <heic|webp|png|jpg>   Output format. Defaults to heic.
  -q, --quality <value>             Quality for HEIC/WEBP/JPG. Accepts 40-100 or 0.40-1.00. Defaults to 85.
  --keep-originals                 Keep originals alongside converted files; no Trash access required.
  -h, --help                    Show this help message.

Setup (bundled executable):
  ImageChanger.app/Contents/MacOS/ImageRenamerApp --install-cli
  Installs imagechanger in /usr/local/bin when writable, otherwise ~/.local/bin.

Behavior:
  - Folders are scanned recursively.
  - macOS opens input folders in a background app process to supply file access.
  - Supported images are converted in place.
  - Originals go to Trash only after a successful conversion.
  - --keep-originals leaves originals untouched.
  - PNG ignores quality.
  - WEBP output uses the encoder bundled inside the app.
"""
}

struct CLIWrapperInstaller {
    let fileManager: FileManager
    let wrapperDirectoryURL: URL
    let stateFileURL: URL
    let executableName: String

    init(
        fileManager: FileManager = .default,
        wrapperDirectoryURL: URL = CLICommandConfiguration.defaultWrapperDirectoryURL,
        stateFileURL: URL = CLICommandConfiguration.defaultStateFileURL,
        executableName: String = CLICommandConfiguration.executableName
    ) {
        self.fileManager = fileManager
        self.wrapperDirectoryURL = wrapperDirectoryURL
        self.stateFileURL = stateFileURL
        self.executableName = executableName
    }

    var wrapperURL: URL {
        wrapperDirectoryURL.appendingPathComponent(CLICommandConfiguration.commandName)
    }

    func refreshForCurrentApp(bundleURL: URL) throws {
        guard bundleURL.pathExtension == "app" else {
            return
        }

        try fileManager.createDirectory(at: stateFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bundleURL.path.write(to: stateFileURL, atomically: true, encoding: .utf8)

        try fileManager.createDirectory(at: wrapperDirectoryURL, withIntermediateDirectories: true)
        try wrapperScript.write(to: wrapperURL, atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapperURL.path)
    }

    var wrapperScript: String {
        """
        #!/bin/zsh
        set -euo pipefail

        STATE_FILE=\(shellQuoted(stateFileURL.path))
        EXECUTABLE_NAME=\(shellQuoted(executableName))

        if [[ ! -f "$STATE_FILE" ]]; then
          echo "Image Changer terminal command is not ready yet. Launch Image Changer to refresh it." >&2
          exit 1
        fi

        APP_PATH="$(<"$STATE_FILE")"
        CLI_PATH="$APP_PATH/Contents/MacOS/$EXECUTABLE_NAME"

        if [[ -d "$APP_PATH" && -x "$CLI_PATH" ]]; then
          exec "$CLI_PATH" --cli "$@"
        fi

        rm -f "$0" 2>/dev/null || true
        echo "Image Changer has been moved or deleted. Launch Image Changer again from its new location to restore the terminal command." >&2
        exit 1
        """
    }

    private func shellQuoted(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }
}

enum CLIBootstrapper {
    static func refreshWrapperForCurrentApp() {
        let installer = CLIWrapperInstaller()
        let bundleURL = Bundle.main.bundleURL

        Task.detached(priority: .utility) {
            do {
                try installer.refreshForCurrentApp(bundleURL: bundleURL)
            } catch {
                fputs("Image Changer could not install its terminal command: \(error.localizedDescription)\n", stderr)
            }
        }
    }
}

private struct CLIOptions {
    let format: OutputFormat
    let quality: Double
    let inputURLs: [URL]
    let showsHelp: Bool
    let keepOriginals: Bool

    var backgroundArguments: [String] {
        // Launch Services does not inherit the terminal's working directory.
        ["--format", format.rawValue, "--quality", String(quality)]
            + (keepOriginals ? ["--keep-originals"] : [])
            + inputURLs.map(\.path)
    }

    init(arguments: [String]) throws {
        var format: OutputFormat = .heic
        var quality: Double = 0.85
        var inputPaths: [String] = []
        var showsHelp = false
        var keepOriginals = false

        var iterator = arguments.makeIterator()
        while let argument = iterator.next() {
            switch argument {
            case "-h", "--help":
                showsHelp = true
            case "--keep-originals":
                keepOriginals = true
            case "-f", "--format":
                guard let value = iterator.next(), let parsedFormat = OutputFormat(rawValue: value.lowercased()) else {
                    throw CLIError.invalidFormat
                }
                format = parsedFormat
            case "-q", "--quality":
                guard let value = iterator.next(), let parsedQuality = CLIOptions.parseQuality(value) else {
                    throw CLIError.invalidQuality
                }
                quality = parsedQuality
            default:
                if argument.hasPrefix("-") {
                    throw CLIError.unknownOption(argument)
                }
                inputPaths.append(argument)
            }
        }

        if !showsHelp && inputPaths.isEmpty {
            throw CLIError.missingInput
        }

        if !showsHelp && !format.isWritable {
            throw CLIError.unavailableFormat(format)
        }

        self.format = format
        self.quality = quality
        self.inputURLs = inputPaths.map(CLIOptions.url(for:))
        self.showsHelp = showsHelp
        self.keepOriginals = keepOriginals
    }

    private static func parseQuality(_ value: String) -> Double? {
        guard let parsed = Double(value) else {
            return nil
        }

        if (0.4 ... 1.0).contains(parsed) {
            return parsed
        }

        if (40 ... 100).contains(parsed) {
            return parsed / 100
        }

        return nil
    }

    private static func url(for path: String) -> URL {
        let expandedPath = (path as NSString).expandingTildeInPath
        if expandedPath.hasPrefix("/") {
            return URL(fileURLWithPath: expandedPath).standardizedFileURL
        }

        return URL(fileURLWithPath: expandedPath, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
            .standardizedFileURL
    }
}

private enum CLIError: Error {
    case invalidFormat
    case invalidQuality
    case missingInput
    case unknownOption(String)
    case unavailableFormat(OutputFormat)

    var description: String {
        switch self {
        case .invalidFormat:
            return "Invalid format. Use heic, webp, png, or jpg."
        case .invalidQuality:
            return "Invalid quality. Use 40-100 or 0.40-1.00."
        case .missingInput:
            return "Please provide at least one file or folder."
        case let .unknownOption(option):
            return "Unknown option: \(option)"
        case .unavailableFormat(let format):
            return "This Mac cannot write \(format.displayName) images."
        }
    }
}
