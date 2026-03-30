import Foundation
import ImageIO
import UniformTypeIdentifiers

enum DroppedItemDisposition: Equatable, Sendable {
    case directory
    case supportedImage
    case ignoredVideo
    case unsupportedImage
    case unsupported

    var isSupportedImage: Bool {
        self == .supportedImage
    }

    var shouldIgnoreWhenDropped: Bool {
        self == .ignoredVideo
    }
}

enum InputImageFormat: String, CaseIterable, Sendable {
    case avif
    case bmp
    case gif
    case heic
    case jpeg
    case jpeg2000
    case png
    case psd
    case tiff
    case webp

    var fileExtensions: Set<String> {
        switch self {
        case .avif:
            return ["avif"]
        case .bmp:
            return ["bmp"]
        case .gif:
            return ["gif"]
        case .heic:
            return ["heic", "heif"]
        case .jpeg:
            return ["jpg", "jpeg"]
        case .jpeg2000:
            return ["jp2", "j2k", "jpf", "jpx", "jpm", "mj2"]
        case .png:
            return ["png"]
        case .psd:
            return ["psd"]
        case .tiff:
            return ["tif", "tiff"]
        case .webp:
            return ["webp"]
        }
    }

    var typeIdentifiers: Set<String> {
        switch self {
        case .avif:
            return ["public.avif"]
        case .bmp:
            return ["com.microsoft.bmp", "public.bmp"]
        case .gif:
            return ["com.compuserve.gif", "public.gif"]
        case .heic:
            return ["public.heic", "public.heif"]
        case .jpeg:
            return ["public.jpeg"]
        case .jpeg2000:
            return [
                "public.jpeg-2000",
                "public.jpeg-2000-container",
                "com.apple.private.auto-loop-gif-to-live-photo.jpeg-2000"
            ]
        case .png:
            return ["public.png"]
        case .psd:
            return ["com.adobe.photoshop-image"]
        case .tiff:
            return ["public.tiff"]
        case .webp:
            return ["org.webmproject.webp", "public.webp"]
        }
    }

    init?(pathExtension: String) {
        let normalizedExtension = pathExtension.lowercased()

        guard !normalizedExtension.isEmpty else {
            return nil
        }

        for format in Self.allCases where format.fileExtensions.contains(normalizedExtension) {
            self = format
            return
        }

        return nil
    }
}

struct ImageDecodingCapabilities: Equatable, Sendable {
    let supportedTypeIdentifiers: Set<String>

    static let current = Self(
        supportedTypeIdentifiers: Set(
            ((CGImageSourceCopyTypeIdentifiers() as? [String]) ?? []).map { $0.lowercased() }
        )
    )

    func supports(_ format: InputImageFormat) -> Bool {
        for candidateIdentifier in format.typeIdentifiers {
            let normalizedCandidate = candidateIdentifier.lowercased()

            if supportedTypeIdentifiers.contains(normalizedCandidate) {
                return true
            }

            guard let candidateType = UTType(candidateIdentifier) else {
                continue
            }

            if supportedTypeIdentifiers.contains(where: { supportedIdentifier in
                guard let supportedType = UTType(supportedIdentifier) else {
                    return supportedIdentifier == normalizedCandidate
                }

                return supportedType.conforms(to: candidateType) || candidateType.conforms(to: supportedType)
            }) {
                return true
            }
        }

        return false
    }
}

enum InputFileClassifier {
    static func disposition(
        for url: URL,
        capabilities: ImageDecodingCapabilities = .current
    ) -> DroppedItemDisposition {
        if isDirectory(url) {
            return .directory
        }

        if isIgnoredVideo(url) {
            return .ignoredVideo
        }

        guard let format = InputImageFormat(pathExtension: url.pathExtension) else {
            return .unsupported
        }

        return capabilities.supports(format) ? .supportedImage : .unsupportedImage
    }

    static func acceptedDropURLs(
        from urls: [URL],
        capabilities: ImageDecodingCapabilities = .current
    ) -> [URL] {
        urls.filter { !disposition(for: $0, capabilities: capabilities).shouldIgnoreWhenDropped }
    }

    static func isSupportedImage(
        at url: URL,
        capabilities: ImageDecodingCapabilities = .current
    ) -> Bool {
        disposition(for: url, capabilities: capabilities).isSupportedImage
    }

    static func imageFormat(for url: URL) -> InputImageFormat? {
        InputImageFormat(pathExtension: url.pathExtension)
    }

    private static func isDirectory(_ url: URL) -> Bool {
        if url.hasDirectoryPath {
            return true
        }

        let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
        return values?.isDirectory == true
    }

    private static func isIgnoredVideo(_ url: URL) -> Bool {
        let normalizedExtension = url.pathExtension.lowercased()

        guard !normalizedExtension.isEmpty,
              let type = UTType(filenameExtension: normalizedExtension) else {
            return false
        }

        return type.conforms(to: .movie) || type.conforms(to: .video) || type.conforms(to: .audiovisualContent)
    }
}
