import Foundation
import ImageIO
import UniformTypeIdentifiers

enum OutputFormat: String, CaseIterable, Identifiable, Sendable {
    case heic
    case webp
    case png
    case jpg

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .png:
            return "PNG"
        case .heic:
            return "HEIC"
        case .webp:
            return "WEBP"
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
        case .webp:
            return UTType("org.webmproject.webp") ?? UTType(filenameExtension: "webp") ?? .data
        case .jpg:
            return .jpeg
        }
    }

    var supportsQuality: Bool {
        self != .png
    }

    var isWritable: Bool {
        if self == .webp {
            return WebPEncoderTool.executableURL() != nil
        }

        let writableIdentifiers = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        let destinationType = utType

        return writableIdentifiers.contains { identifier in
            guard let writableType = UTType(identifier) else {
                return identifier == destinationType.identifier
            }

            return writableType.conforms(to: destinationType) || destinationType.conforms(to: writableType)
        }
    }

    static var availableCases: [OutputFormat] {
        allCases.filter(\.isWritable)
    }

    func matches(pathExtension: String) -> Bool {
        let value = pathExtension.lowercased()

        switch self {
        case .png:
            return value == "png"
        case .heic:
            return value == "heic" || value == "heif"
        case .webp:
            return value == "webp"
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

struct ConversionResult: Identifiable, Equatable, Sendable {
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
    let originalSizeText: String
    let convertedSizeText: String
    let savingsPercentText: String
    let savingsSizeText: String
}

struct QueueStateSnapshot: Equatable, Sendable {
    var isProcessing = false
    var totalImages = 0
    var processedImages = 0
    var originalBatchSizeBytes: Int64 = 0
    var currentBatchSizeBytes: Int64 = 0
    var summary = ConversionSummary()
    var activityLog: [ConversionResult] = []
}
