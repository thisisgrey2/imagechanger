import AppKit
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

protocol ImageConversionServing: Sendable {
    func expandDroppedItems(_ urls: [URL]) -> [URL]
    func fileSizes(for urls: [URL]) -> [String: Int64]
    func totalFileSize(of urls: [URL]) -> Int64
    func convert(
        urls: [URL],
        format: OutputFormat,
        quality: Double,
        onEachResult: @escaping @Sendable (ConversionResult) async -> Void
    ) async -> ConversionSummary
}

protocol FileSystemServing: Sendable {
    func fileExists(atPath path: String) -> Bool
    func materializeItemIfNeeded(at url: URL) throws
    func fileSize(at url: URL) -> Int64
    func enumerator(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?) -> FileManager.DirectoryEnumerator?
    func removeItem(at url: URL) throws
    func replaceItem(at originalURL: URL, with newURL: URL) throws
    func trashItem(at url: URL) throws
}

protocol FinderMetadataServing: Sendable {
    func metadata(for url: URL) throws -> FileMetadata
    func applyMetadata(_ metadata: FileMetadata, to url: URL) throws
}

protocol ImageEncoding: Sendable {
    func convertImage(at sourceURL: URL, to destinationURL: URL, format: OutputFormat, quality: Double) throws
}

struct FileMetadata: Sendable {
    var tagNames: [String]
    var labelNumber: Int?
    var creationDate: Date?
    var contentModificationDate: Date?
    var userTagsData: Data?
    var finderInfoData: Data?
    var finderCommentData: Data?

    var isEmpty: Bool {
        tagNames.isEmpty &&
            labelNumber == nil &&
            creationDate == nil &&
            contentModificationDate == nil &&
            userTagsData == nil &&
            finderInfoData == nil &&
            finderCommentData == nil
    }
}

struct DefaultFileSystemService: FileSystemServing {
    func fileExists(atPath path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    func materializeItemIfNeeded(at url: URL) throws {
        let keys: Set<URLResourceKey> = [
            .isUbiquitousItemKey,
            .ubiquitousItemDownloadingStatusKey,
        ]
        let initialValues = try url.resourceValues(forKeys: keys)

        guard initialValues.isUbiquitousItem == true else {
            return
        }

        if initialValues.ubiquitousItemDownloadingStatus == URLUbiquitousItemDownloadingStatus.current {
            return
        }

        try FileManager.default.startDownloadingUbiquitousItem(at: url)

        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            let refreshedValues = try url.resourceValues(forKeys: keys)
            if refreshedValues.ubiquitousItemDownloadingStatus == URLUbiquitousItemDownloadingStatus.current {
                return
            }

            Thread.sleep(forTimeInterval: 0.2)
        }

        throw CocoaError(.fileReadTooLarge)
    }

    func fileSize(at url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey])

        if let fileSize = values?.fileSize {
            return Int64(fileSize)
        }

        if let totalAllocated = values?.totalFileAllocatedSize {
            return Int64(totalAllocated)
        }

        if let allocated = values?.fileAllocatedSize {
            return Int64(allocated)
        }

        if let fileAttributes = try? FileManager.default.attributesOfItem(atPath: url.path),
           let fileSize = fileAttributes[.size] as? NSNumber {
            return fileSize.int64Value
        }

        return 0
    }

    func enumerator(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?) -> FileManager.DirectoryEnumerator? {
        FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        )
    }

    func removeItem(at url: URL) throws {
        try FileManager.default.removeItem(at: url)
    }

    func replaceItem(at originalURL: URL, with newURL: URL) throws {
        _ = try FileManager.default.replaceItemAt(originalURL, withItemAt: newURL, backupItemName: nil, options: [])
    }

    func trashItem(at url: URL) throws {
        var resultingURL: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
    }
}

struct DefaultFinderMetadataService: FinderMetadataServing {
    private static let userTagsXattrName = "com.apple.metadata:_kMDItemUserTags"
    private static let finderInfoXattrName = "com.apple.FinderInfo"
    private static let finderCommentXattrName = "com.apple.metadata:kMDItemFinderComment"

    func metadata(for url: URL) throws -> FileMetadata {
        let resourceValues = try url.resourceValues(forKeys: [
            .tagNamesKey,
            .labelNumberKey,
            .creationDateKey,
            .contentModificationDateKey,
        ])

        return FileMetadata(
            tagNames: resourceValues.tagNames ?? [],
            labelNumber: resourceValues.labelNumber,
            creationDate: resourceValues.creationDate,
            contentModificationDate: resourceValues.contentModificationDate,
            userTagsData: try extendedAttribute(named: Self.userTagsXattrName, for: url),
            finderInfoData: try extendedAttribute(named: Self.finderInfoXattrName, for: url),
            finderCommentData: try extendedAttribute(named: Self.finderCommentXattrName, for: url)
        )
    }

    func applyMetadata(_ metadata: FileMetadata, to url: URL) throws {
        var values = URLResourceValues()
        values.labelNumber = metadata.labelNumber
        var mutableURL = url

        if #available(macOS 26.0, *) {
            values.tagNames = metadata.tagNames
        }

        try mutableURL.setResourceValues(values)

        try setExtendedAttribute(named: Self.userTagsXattrName, data: metadata.userTagsData, for: url)
        try setExtendedAttribute(named: Self.finderInfoXattrName, data: metadata.finderInfoData, for: url)
        try setExtendedAttribute(named: Self.finderCommentXattrName, data: metadata.finderCommentData, for: url)

        var dateValues = URLResourceValues()
        dateValues.creationDate = metadata.creationDate
        dateValues.contentModificationDate = metadata.contentModificationDate
        try mutableURL.setResourceValues(dateValues)
    }

    private func extendedAttribute(named name: String, for url: URL) throws -> Data? {
        let path = url.path
        let size = getxattr(path, name, nil, 0, 0, 0)

        if size == -1 {
            if errno == ENOATTR {
                return nil
            }
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }

        var data = Data(count: size)
        let result = data.withUnsafeMutableBytes { rawBuffer in
            getxattr(path, name, rawBuffer.baseAddress, size, 0, 0)
        }

        if result == -1 {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }

        return data
    }

    private func setExtendedAttribute(named name: String, data: Data?, for url: URL) throws {
        let path = url.path

        guard let data else {
            let result = removexattr(path, name, 0)
            if result == -1 && errno != ENOATTR {
                throw POSIXError(.init(rawValue: errno) ?? .EIO)
            }
            return
        }

        let result = data.withUnsafeBytes { rawBuffer in
            setxattr(path, name, rawBuffer.baseAddress, data.count, 0, 0)
        }

        if result == -1 {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
    }
}

struct DefaultImageEncoder: ImageEncoding {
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

struct ImageConversionService: ImageConversionServing, Sendable {
    static let supportedExtensions: Set<String> = [
        "avif", "bmp", "gif", "heic", "heif", "jpeg", "jpg", "png", "psd", "tif", "tiff", "webp",
    ]

    private let fileSystem: FileSystemServing
    private let finderMetadataService: FinderMetadataServing
    private let imageEncoder: ImageEncoding

    init(
        fileSystem: FileSystemServing = DefaultFileSystemService(),
        finderMetadataService: FinderMetadataServing = DefaultFinderMetadataService(),
        imageEncoder: ImageEncoding = DefaultImageEncoder()
    ) {
        self.fileSystem = fileSystem
        self.finderMetadataService = finderMetadataService
        self.imageEncoder = imageEncoder
    }

    func expandDroppedItems(_ urls: [URL]) -> [URL] {
        var discovered: [URL] = []
        var seen = Set<String>()

        for url in urls {
            if let values = try? url.resourceValues(forKeys: [.isDirectoryKey]), values.isDirectory == true {
                guard let enumerator = fileSystem.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey]) else {
                    continue
                }

                for case let nestedURL as URL in enumerator {
                    guard isSupportedImage(at: nestedURL) else {
                        continue
                    }

                    if seen.insert(nestedURL.standardizedFileURL.path).inserted {
                        discovered.append(nestedURL)
                    }
                }
            } else if isSupportedImage(at: url), seen.insert(url.standardizedFileURL.path).inserted {
                discovered.append(url)
            }
        }

        return discovered.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    func totalFileSize(of urls: [URL]) -> Int64 {
        fileSizes(for: urls).values.reduce(0, +)
    }

    func fileSizes(for urls: [URL]) -> [String: Int64] {
        urls.reduce(into: [String: Int64]()) { sizes, url in
            sizes[url.standardizedFileURL.path] = fileSystem.fileSize(at: url)
        }
    }

    func convert(
        urls: [URL],
        format: OutputFormat,
        quality: Double,
        onEachResult: @escaping @Sendable (ConversionResult) async -> Void
    ) async -> ConversionSummary {
        var summary = ConversionSummary()

        for url in urls {
            if Task.isCancelled {
                break
            }

            let result = convertSingle(url: url, format: format, quality: quality)
            await onEachResult(result)

            switch result.status {
            case .converted:
                summary.converted += 1
            case .skipped:
                summary.skipped += 1
            case .failed:
                summary.failed += 1
            }
        }

        return summary
    }

    func convertSingle(url: URL, format: OutputFormat, quality: Double) -> ConversionResult {
        do {
            try fileSystem.materializeItemIfNeeded(at: url)
        } catch {
            return ConversionResult(
                sourceURL: url,
                destinationURL: nil,
                status: .failed,
                message: "The file could not be downloaded from iCloud before conversion.",
                originalSizeBytes: 0,
                resultingSizeBytes: 0
            )
        }

        let originalSize = fileSystem.fileSize(at: url)

        guard isSupportedImage(at: url) else {
            return ConversionResult(
                sourceURL: url,
                destinationURL: nil,
                status: .skipped,
                message: "Unsupported file type.",
                originalSizeBytes: originalSize,
                resultingSizeBytes: originalSize
            )
        }

        if format.matches(pathExtension: url.pathExtension) {
            return ConversionResult(
                sourceURL: url,
                destinationURL: nil,
                status: .skipped,
                message: "Already in \(format.displayName) format.",
                originalSizeBytes: originalSize,
                resultingSizeBytes: originalSize
            )
        }

        let destinationURL = destinationURL(for: url, format: format)
        let destinationExists = fileSystem.fileExists(atPath: destinationURL.path)
        let writeURL = destinationExists ? temporaryDestinationURL(for: destinationURL) : destinationURL

        do {
            try imageEncoder.convertImage(at: url, to: writeURL, format: format, quality: quality)
            try copyFileMetadata(from: url, to: writeURL)

            if destinationExists {
                try fileSystem.replaceItem(at: destinationURL, with: writeURL)
            }

            let resolvedOriginalSize = fileSystem.fileSize(at: url)
            let resultingSize = fileSystem.fileSize(at: destinationURL)
            try fileSystem.trashItem(at: url)

            return ConversionResult(
                sourceURL: url,
                destinationURL: destinationURL,
                status: .converted,
                message: "Converted to \(destinationURL.lastPathComponent) and moved the original to Trash.",
                originalSizeBytes: resolvedOriginalSize > 0 ? resolvedOriginalSize : originalSize,
                resultingSizeBytes: resultingSize
            )
        } catch {
            try? fileSystem.removeItem(at: writeURL)

            return ConversionResult(
                sourceURL: url,
                destinationURL: nil,
                status: .failed,
                message: error.localizedDescription,
                originalSizeBytes: originalSize,
                resultingSizeBytes: originalSize
            )
        }
    }

    func destinationURL(for sourceURL: URL, format: OutputFormat) -> URL {
        sourceURL.deletingPathExtension().appendingPathExtension(format.fileExtension)
    }

    func temporaryDestinationURL(for destinationURL: URL) -> URL {
        destinationURL
            .deletingLastPathComponent()
            .appendingPathComponent(".\(destinationURL.lastPathComponent).\(UUID().uuidString).tmp")
    }

    func isSupportedImage(at url: URL) -> Bool {
        let pathExtension = url.pathExtension.lowercased()
        return Self.supportedExtensions.contains(pathExtension)
    }

    private func copyFileMetadata(from sourceURL: URL, to destinationURL: URL) throws {
        let metadata = try finderMetadataService.metadata(for: sourceURL)
        guard !metadata.isEmpty else {
            return
        }

        try finderMetadataService.applyMetadata(metadata, to: destinationURL)
    }
}
