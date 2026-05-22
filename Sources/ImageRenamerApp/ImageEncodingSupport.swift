import Foundation
import ImageIO

protocol ImageEncoding: Sendable {
    func isAnimatedGIF(at sourceURL: URL) throws -> Bool
    func convertImage(at sourceURL: URL, to destinationURL: URL, format: OutputFormat, quality: Double) throws
}

enum ImageConversionError: LocalizedError {
    case unreadableSource
    case unwritableDestination
    case finalizeFailed
    case metadataPreservationFailed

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
}
