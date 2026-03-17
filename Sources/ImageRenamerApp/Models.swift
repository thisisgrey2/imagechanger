import Foundation
import UniformTypeIdentifiers

enum OutputFormat: String, CaseIterable, Identifiable, Sendable {
    case png
    case heic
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

struct ConversionSummary: Sendable {
    var converted = 0
    var skipped = 0
    var failed = 0

    var totalProcessed: Int {
        converted + skipped + failed
    }
}
