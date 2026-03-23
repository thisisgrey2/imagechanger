import Foundation
import UniformTypeIdentifiers

enum DroppedItemDisposition: Sendable {
    case directory
    case supportedImage
    case ignoredVideo
    case unsupported
}

enum InputFileClassifier {
    static let supportedImageExtensions: Set<String> = [
        "avif", "bmp", "gif", "heic", "heif", "jpeg", "jpg", "png", "psd", "tif", "tiff", "webp",
    ]

    static func disposition(for url: URL) -> DroppedItemDisposition {
        let resourceValues = try? url.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey])
        let pathExtension = url.pathExtension.lowercased()

        if resourceValues?.isDirectory == true {
            return .directory
        }

        if let contentType = resourceValues?.contentType, isVideoType(contentType) {
            return .ignoredVideo
        }

        if let fallbackType = UTType(filenameExtension: pathExtension), isVideoType(fallbackType) {
            return .ignoredVideo
        }

        guard supportedImageExtensions.contains(pathExtension) else {
            return .unsupported
        }

        return .supportedImage
    }

    private static func isVideoType(_ contentType: UTType) -> Bool {
        contentType.conforms(to: .movie) ||
            contentType.conforms(to: .video) ||
            contentType.conforms(to: .audiovisualContent)
    }
}

enum OutputFormat: String, CaseIterable, Identifiable, Sendable {
    case heic
    case png
    case jpg

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .png:
            return "PNG"
        case .heic:
            return "HEIC"
        case .jpg:
            return "JPG"
        }
    }

    var fileExtension: String {
        rawValue
    }

    var utType: UTType {
        switch self {
        case .png:
            return .png
        case .heic:
            return .heic
        case .jpg:
            return .jpeg
        }
    }

    var supportsQuality: Bool {
        self != .png
    }

    func matches(pathExtension: String) -> Bool {
        let value = pathExtension.lowercased()

        switch self {
        case .png:
            return value == "png"
        case .heic:
            return value == "heic" || value == "heif"
        case .jpg:
            return value == "jpg" || value == "jpeg"
        }
    }
}

enum ConversionStatus: String, Sendable {
    case converted
    case skipped
    case failed
}

struct ConversionResult: Identifiable, Sendable {
    let id = UUID()
    let sourceURL: URL
    let destinationURL: URL?
    let status: ConversionStatus
    let message: String
    let originalSizeBytes: Int64
    let resultingSizeBytes: Int64
}

struct ConversionSummary: Equatable, Sendable {
    var converted = 0
    var skipped = 0
    var failed = 0

    var totalProcessed: Int {
        converted + skipped + failed
    }
}

struct SavedSpaceSummary: Equatable, Sendable {
    let originalMegabytesText: String
    let convertedMegabytesText: String
    let savingsPercentText: String
}

struct QueueStateSnapshot: Equatable, Sendable {
    var isProcessing = false
    var totalImages = 0
    var processedImages = 0
    var originalBatchSizeBytes: Int64 = 0
    var currentBatchSizeBytes: Int64 = 0
    var summary = ConversionSummary()
}
