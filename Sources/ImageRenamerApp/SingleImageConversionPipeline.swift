import CryptoKit
import Foundation

struct SingleImageConversionPipeline: Sendable {
    private let fileSystem: FileSystemServing
    private let finderMetadataService: FinderMetadataServing
    private let imageEncoder: ImageEncoding
    private let keepOriginals: Bool

    init(
        fileSystem: FileSystemServing,
        finderMetadataService: FinderMetadataServing,
        imageEncoder: ImageEncoding,
        keepOriginals: Bool = false
    ) {
        self.fileSystem = fileSystem
        self.finderMetadataService = finderMetadataService
        self.imageEncoder = imageEncoder
        self.keepOriginals = keepOriginals
    }

    func convertSingle(
        url: URL,
        format: OutputFormat,
        quality: Double,
        recompressIfSameFormat: Bool
    ) -> ConversionResult {
        do {
            try fileSystem.materializeItemIfNeeded(at: url)
        } catch {
            return failedResult(
                sourceURL: url,
                message: "The file could not be downloaded from iCloud before conversion."
            )
        }

        let originalSize = fileSystem.fileSize(at: url)

        if Task.isCancelled {
            return cancelledResult(sourceURL: url, originalSize: originalSize)
        }

        guard InputFileClassifier.isSupportedImage(at: url) else {
            return skippedResult(
                sourceURL: url,
                message: "Unsupported file type.",
                size: originalSize
            )
        }

        if InputFileClassifier.imageFormat(for: url) == .gif {
            do {
                if try imageEncoder.isAnimatedGIF(at: url) {
                    return skippedResult(
                        sourceURL: url,
                        message: "Animated GIFs are left unchanged.",
                        size: originalSize
                    )
                }
            } catch {
                return failedResult(
                    sourceURL: url,
                    message: error.localizedDescription,
                    originalSize: originalSize
                )
            }
        }

        if format.matches(pathExtension: url.pathExtension), !recompressIfSameFormat {
            return skippedResult(
                sourceURL: url,
                message: "Already in \(format.displayName) format.",
                size: originalSize
            )
        }

        let writePlan = ConversionWritePlan(sourceURL: url, format: format, fileSystem: fileSystem)
        let isInPlaceRecompression = writePlan.destinationURL.standardizedFileURL == url.standardizedFileURL

        do {
            try imageEncoder.convertImage(at: url, to: writePlan.writeURL, format: format, quality: quality)

            if Task.isCancelled {
                cleanUpCancelledWrite(for: writePlan)
                return cancelledResult(sourceURL: url, originalSize: originalSize)
            }

            let metadataWasPreserved = copyFileMetadata(from: url, to: writePlan.writeURL)

            if Task.isCancelled {
                cleanUpCancelledWrite(for: writePlan)
                return cancelledResult(sourceURL: url, originalSize: originalSize)
            }

            if writePlan.destinationExists {
                try fileSystem.replaceItem(at: writePlan.destinationURL, with: writePlan.writeURL)
            }

            try fileSystem.ensureVisible(at: writePlan.destinationURL)
            let resultingSize = fileSystem.fileSize(at: writePlan.destinationURL)

            if !isInPlaceRecompression && !keepOriginals {
                try fileSystem.trashItem(at: url)
            }

            return ConversionResult(
                sourceURL: url,
                destinationURL: writePlan.destinationURL,
                status: .converted,
                message: conversionMessage(
                    for: writePlan.destinationURL,
                    metadataWasPreserved: metadataWasPreserved,
                    isInPlaceRecompression: isInPlaceRecompression
                ),
                originalSizeBytes: originalSize,
                resultingSizeBytes: resultingSize
            )
        } catch {
            try? fileSystem.removeItem(at: writePlan.writeURL)

            return failedResult(
                sourceURL: url,
                message: error.localizedDescription,
                originalSize: originalSize
            )
        }
    }

    private func cancelledResult(sourceURL: URL, originalSize: Int64) -> ConversionResult {
        skippedResult(
            sourceURL: sourceURL,
            message: "Cancelled.",
            size: originalSize
        )
    }

    private func skippedResult(sourceURL: URL, message: String, size: Int64) -> ConversionResult {
        ConversionResult(
            sourceURL: sourceURL,
            destinationURL: nil,
            status: .skipped,
            message: message,
            originalSizeBytes: size,
            resultingSizeBytes: size
        )
    }

    private func failedResult(sourceURL: URL, message: String, originalSize: Int64 = 0) -> ConversionResult {
        ConversionResult(
            sourceURL: sourceURL,
            destinationURL: nil,
            status: .failed,
            message: message,
            originalSizeBytes: originalSize,
            resultingSizeBytes: originalSize
        )
    }

    private func cleanUpCancelledWrite(for writePlan: ConversionWritePlan) {
        guard fileSystem.fileExists(atPath: writePlan.writeURL.path) else {
            return
        }

        try? fileSystem.removeItem(at: writePlan.writeURL)
    }

    private func copyFileMetadata(from sourceURL: URL, to destinationURL: URL) -> Bool {
        do {
            let metadata = try finderMetadataService.metadata(for: sourceURL)
            guard !metadata.isEmpty else {
                return true
            }

            try finderMetadataService.applyMetadata(metadata, to: destinationURL)
            return true
        } catch {
            return false
        }
    }

    private func conversionMessage(
        for destinationURL: URL,
        metadataWasPreserved: Bool,
        isInPlaceRecompression: Bool
    ) -> String {
        let baseMessage: String

        if isInPlaceRecompression {
            baseMessage = "Recompressed \(destinationURL.lastPathComponent) in place."
        } else if keepOriginals {
            baseMessage = "Converted to \(destinationURL.lastPathComponent) and kept the original."
        } else {
            baseMessage = "Converted to \(destinationURL.lastPathComponent) and moved the original to Trash."
        }

        if metadataWasPreserved {
            return baseMessage
        }

        return "\(baseMessage) Some Finder metadata could not be preserved."
    }
}

struct ConversionWritePlan {
    private static let maxPreferredFilenameBytes = 180

    let destinationURL: URL
    let writeURL: URL
    let destinationExists: Bool

    init(sourceURL: URL, format: OutputFormat, fileSystem: FileSystemServing) {
        var destinationURL = Self.destinationURL(for: sourceURL, format: format)
        // Finder always hides dotfiles. Avoid overwriting a visible sibling.
        if destinationURL.lastPathComponent.hasPrefix(".") {
            let name = String(destinationURL.lastPathComponent.drop(while: { $0 == "." }))
            let folder = destinationURL.deletingLastPathComponent()
            destinationURL = folder.appendingPathComponent(name)
            if fileSystem.fileExists(atPath: destinationURL.path) {
                destinationURL = folder.appendingPathComponent("\(UUID().uuidString)-\(name)")
            }
        }
        let destinationExists = fileSystem.fileExists(atPath: destinationURL.path)

        self.destinationURL = destinationURL
        self.destinationExists = destinationExists
        self.writeURL = destinationExists
            ? Self.temporaryDestinationURL(for: destinationURL)
            : destinationURL
    }

    private static func temporaryDestinationURL(for destinationURL: URL) -> URL {
        let temporaryFileName = ConversionFilenamePlanner.temporaryFilename(forExtension: destinationURL.pathExtension)

        return destinationURL
            .deletingLastPathComponent()
            .appendingPathComponent(temporaryFileName)
    }

    static func destinationURL(for sourceURL: URL, format: OutputFormat) -> URL {
        let preferredDestinationURL = sourceURL.deletingPathExtension().appendingPathExtension(format.fileExtension)

        if preferredDestinationURL.lastPathComponent.lengthOfBytes(using: .utf8) <= maxPreferredFilenameBytes {
            return preferredDestinationURL
        }

        let shortenedFilename = ConversionFilenamePlanner.shortenedFilename(
            for: sourceURL.deletingPathExtension().lastPathComponent,
            fileExtension: format.fileExtension,
            maxPreferredFilenameBytes: maxPreferredFilenameBytes
        )

        return sourceURL
            .deletingLastPathComponent()
            .appendingPathComponent(shortenedFilename)
    }
}

private enum ConversionFilenamePlanner {
    static func temporaryFilename(forExtension fileExtension: String) -> String {
        ".imgchanger-\(UUID().uuidString).\(fileExtension)"
    }

    static func shortenedFilename(for stem: String, fileExtension: String, maxPreferredFilenameBytes: Int) -> String {
        let suffix = "-\(stableHash(for: stem)).\(fileExtension)"
        let maxStemBytes = max(16, maxPreferredFilenameBytes - suffix.lengthOfBytes(using: .utf8))
        let truncatedStem = truncateUTF8(stem, toAtMost: maxStemBytes)
        return "\(truncatedStem)\(suffix)"
    }

    private static func stableHash(for value: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(value.utf8))
        return digest.prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    private static func truncateUTF8(_ value: String, toAtMost maxBytes: Int) -> String {
        var result = ""

        for character in value {
            let candidate = result + String(character)
            if candidate.lengthOfBytes(using: .utf8) > maxBytes {
                break
            }

            result = candidate
        }

        return result.isEmpty ? "image" : result
    }
}
