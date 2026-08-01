import Foundation
import ImageIO
import UniformTypeIdentifiers

protocol ImageEncoding: Sendable {
    func isAnimatedGIF(at sourceURL: URL) throws -> Bool
    func convertImage(at sourceURL: URL, to destinationURL: URL, format: OutputFormat, quality: Double) throws
}

enum ImageConversionError: LocalizedError {
    case unreadableSource
    case unwritableDestination
    case finalizeFailed
    case metadataPreservationFailed
    case unsupportedOutputFormat(String)
    case webPEncodingFailed(String)

    var errorDescription: String? {
        switch self {
        case .unreadableSource:
            return "The image could not be read."
        case .unwritableDestination:
            return "The destination image could not be created."
        case .finalizeFailed:
            return "The converted image could not be finalized."
        case .metadataPreservationFailed:
            return "The converted image could not preserve the source metadata."
        case .unsupportedOutputFormat(let formatName):
            return "This Mac cannot write \(formatName) images."
        case .webPEncodingFailed(let message):
            return message.isEmpty ? "The WEBP encoder failed." : "The WEBP encoder failed: \(message)"
        }
    }
}

struct DefaultImageEncoder: ImageEncoding {
    func isAnimatedGIF(at sourceURL: URL) throws -> Bool {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil) else {
            throw ImageConversionError.unreadableSource
        }

        return CGImageSourceGetCount(source) > 1
    }

    func convertImage(at sourceURL: URL, to destinationURL: URL, format: OutputFormat, quality: Double) throws {
        if format == .webp {
            try convertImageToWebP(at: sourceURL, to: destinationURL, quality: quality)
            return
        }

        guard format.isWritable else {
            throw ImageConversionError.unsupportedOutputFormat(format.displayName)
        }

        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ImageConversionError.unreadableSource
        }

        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            format.utType.identifier as CFString,
            1,
            nil
        ) else {
            throw ImageConversionError.unwritableDestination
        }

        let sourceProperties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil)
        var destinationProperties = sourceProperties ?? [:]

        if format.supportsQuality {
            destinationProperties[kCGImageDestinationLossyCompressionQuality] = quality
        }

        let options = destinationProperties as CFDictionary

        if let metadata {
            CGImageDestinationAddImageAndMetadata(destination, image, metadata, options)
        } else {
            CGImageDestinationAddImage(destination, image, options)
        }

        guard CGImageDestinationFinalize(destination) else {
            throw ImageConversionError.finalizeFailed
        }
    }

    private func convertImageToWebP(at sourceURL: URL, to destinationURL: URL, quality: Double) throws {
        guard let cwebpURL = WebPEncoderTool.executableURL() else {
            throw ImageConversionError.unsupportedOutputFormat(OutputFormat.webp.displayName)
        }

        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImageChanger-\(UUID().uuidString)", isDirectory: true)
        let temporaryPNGURL = temporaryDirectory.appendingPathComponent("source.png")

        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try writePNGIntermediate(from: sourceURL, to: temporaryPNGURL)
        try runCWebP(cwebpURL: cwebpURL, sourceURL: temporaryPNGURL, destinationURL: destinationURL, quality: quality)
    }

    private func writePNGIntermediate(from sourceURL: URL, to destinationURL: URL) throws {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ImageConversionError.unreadableSource
        }

        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw ImageConversionError.unwritableDestination
        }

        let sourceProperties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil)
        let options = (sourceProperties ?? [:]) as CFDictionary

        if let metadata {
            CGImageDestinationAddImageAndMetadata(destination, image, metadata, options)
        } else {
            CGImageDestinationAddImage(destination, image, options)
        }

        guard CGImageDestinationFinalize(destination) else {
            throw ImageConversionError.finalizeFailed
        }
    }

    private func runCWebP(cwebpURL: URL, sourceURL: URL, destinationURL: URL, quality: Double) throws {
        let process = Process()
        let errorPipe = Pipe()
        let qualityValue = String(Int((quality * 100).rounded()))

        process.executableURL = cwebpURL
        process.arguments = [
            "-quiet",
            "-q",
            qualityValue,
            sourceURL.path,
            "-o",
            destinationURL.path,
        ]
        process.standardError = errorPipe

        do {
            try process.run()
        } catch {
            throw ImageConversionError.webPEncodingFailed(error.localizedDescription)
        }

        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            let message = String(data: errorData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw ImageConversionError.webPEncodingFailed(message)
        }
    }
}

enum WebPEncoderTool {
    static func executableURL() -> URL? {
        candidateExecutableURLs.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private static var candidateExecutableURLs: [URL] {
        var candidates: [URL] = []

        if let resourceURL = Bundle.main.resourceURL {
            candidates.append(
                resourceURL
                    .appendingPathComponent("Tools", isDirectory: true)
                    .appendingPathComponent("cwebp")
            )
        }

        candidates.append(
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Vendor/WebPEncoder/bin/cwebp")
        )

        candidates.append(URL(fileURLWithPath: "/opt/homebrew/bin/cwebp"))

        return candidates
    }
}
