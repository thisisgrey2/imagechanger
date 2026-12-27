import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ImageRenamerApp

struct ImageConversionServiceTests {
    @Test(arguments: ["image.jpg", ".image.jpg"])
    func conversionMakesHiddenOutputVisible(filename: String) throws {
        let folder = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        var source = folder.appendingPathComponent(filename)
        try writeTestImage(to: source, type: UTType.jpeg.identifier as CFString,
                           metadata: makeTestMetadata(), properties: [:])
        var values = URLResourceValues()
        values.tagNames = ["Client"]
        values.isHidden = true
        values.contentModificationDate = Date(timeIntervalSince1970: 1700000000)
        try source.setResourceValues(values)
        let pipeline = SingleImageConversionPipeline(
            fileSystem: DefaultFileSystemService(), finderMetadataService: DefaultFinderMetadataService(),
            imageEncoder: DefaultImageEncoder(), keepOriginals: true
        )
        let result = pipeline.convertSingle(url: source, format: .jpg, quality: 0.8, recompressIfSameFormat: true)
        #expect(result.status == .converted)
        let output = folder.appendingPathComponent("image.jpg")
        let info = try output.resourceValues(forKeys: [.isHiddenKey, .tagNamesKey, .contentModificationDateKey])
        #expect(info.isHidden == false)
        #expect(info.tagNames == ["Client"])
        #expect(info.contentModificationDate == values.contentModificationDate)
    }

    @Test
    func outputFormatMappingsAreCorrect() {
        #expect(OutputFormat.png.fileExtension == "png")
        #expect(OutputFormat.heic.fileExtension == "heic")
        #expect(OutputFormat.webp.fileExtension == "webp")
        #expect(OutputFormat.jpg.fileExtension == "jpg")
        #expect(OutputFormat.png.supportsQuality == false)
        #expect(OutputFormat.heic.supportsQuality)
        #expect(OutputFormat.webp.supportsQuality)
        #expect(OutputFormat.jpg.supportsQuality)
        #expect(OutputFormat.jpg.matches(pathExtension: "jpeg"))
        #expect(OutputFormat.heic.matches(pathExtension: "heif"))
        #expect(OutputFormat.webp.matches(pathExtension: "webp"))
    }

    @Test
    func recursiveDiscoveryCollectsSupportedImagesOnly() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let nested = root.appendingPathComponent("nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)

        let topImage = root.appendingPathComponent("top.jpg")
        let nestedImage = nested.appendingPathComponent("inner.png")
        let avifImage = nested.appendingPathComponent("cover.avif")
        let psdImage = nested.appendingPathComponent("layout.psd")
        let video = nested.appendingPathComponent("movie.mp4")
        let ignored = nested.appendingPathComponent("notes.txt")

        FileManager.default.createFile(atPath: topImage.path, contents: Data())
        FileManager.default.createFile(atPath: nestedImage.path, contents: Data())
        FileManager.default.createFile(atPath: avifImage.path, contents: Data())
        FileManager.default.createFile(atPath: psdImage.path, contents: Data())
        FileManager.default.createFile(atPath: video.path, contents: Data())
        FileManager.default.createFile(atPath: ignored.path, contents: Data())

        let service = ImageConversionService()
        let discovered = service.expandDroppedItems([root]).map(\.standardizedFileURL)

        #expect(discovered.count == 4)
        #expect(discovered.contains(topImage.standardizedFileURL))
        #expect(discovered.contains(nestedImage.standardizedFileURL))
        #expect(discovered.contains(avifImage.standardizedFileURL))
        #expect(discovered.contains(psdImage.standardizedFileURL))
    }

    @Test
    func existingDestinationIsOverwrittenAndOriginalIsTrashed() throws {
        let source = URL(fileURLWithPath: "/tmp/example.png")
        let destination = URL(fileURLWithPath: "/tmp/example.jpg")
        let fileSystem = MockFileSystem(existingPaths: [destination.path])
        let finderMetadataService = MockFinderMetadataService()
        let encoder = MockImageEncoder()
        let service = ImageConversionService(
            fileSystem: fileSystem,
            finderMetadataService: finderMetadataService,
            imageEncoder: encoder
        )

        let result = service.convertSingle(url: source, format: .jpg, quality: 0.8)

        #expect(result.status == .converted)
        #expect(encoder.convertedInputs.count == 1)
        #expect(encoder.convertedInputs.first?.0 == source)
        #expect(encoder.convertedInputs.first?.1 != destination)
        #expect(encoder.convertedInputs.first?.1.lastPathComponent.hasPrefix(".imgchanger-") == true)
        #expect(encoder.convertedInputs.first?.1.pathExtension == "jpg")
        #expect(fileSystem.replacedItems == [destination])
        #expect(fileSystem.trashedItems == [source])
    }

    @Test
    func overwriteTemporaryFilenameStaysShortForVeryLongDestinationNames() {
        let longBaseName = String(repeating: "a", count: 170)
        let source = URL(fileURLWithPath: "/tmp/\(longBaseName).png")
        let destination = URL(fileURLWithPath: "/tmp/\(longBaseName).jpg")
        let fileSystem = MockFileSystem(existingPaths: [destination.path])
        let service = ImageConversionService(
            fileSystem: fileSystem,
            finderMetadataService: MockFinderMetadataService(),
            imageEncoder: MockImageEncoder()
        )

        let result = service.convertSingle(url: source, format: .jpg, quality: 0.8)

        #expect(result.status == .converted)

        let replacedWriteURL = fileSystem.lastReplacementWriteURL
        #expect(replacedWriteURL != nil)
        #expect(replacedWriteURL?.lastPathComponent.hasPrefix(".imgchanger-") == true)
        #expect(replacedWriteURL?.pathExtension == "jpg")
        #expect((replacedWriteURL?.lastPathComponent.count ?? 0) < 80)
    }

    @Test
    func veryLongSourceNamesUseShortenedFinalDestinationNames() {
        let longBaseName = String(repeating: "poster-", count: 40)
        let source = URL(fileURLWithPath: "/tmp/\(longBaseName).webp")
        let service = ImageConversionService(
            fileSystem: MockFileSystem(),
            finderMetadataService: MockFinderMetadataService(),
            imageEncoder: MockImageEncoder()
        )

        let result = service.convertSingle(url: source, format: .heic, quality: 0.8)

        #expect(result.status == .converted)
        #expect(result.destinationURL != nil)
        #expect(result.destinationURL?.pathExtension == "heic")
        #expect((result.destinationURL?.lastPathComponent.lengthOfBytes(using: .utf8) ?? 0) <= 180)
        #expect(result.destinationURL?.lastPathComponent != "\(longBaseName).heic")
        #expect(result.destinationURL?.lastPathComponent.contains("-") == true)
    }

    @Test
    func originalIsTrashedOnlyAfterSuccessfulWrite() {
        let source = URL(fileURLWithPath: "/tmp/photo.png")
        let destination = URL(fileURLWithPath: "/tmp/photo.heic")
        let fileSystem = MockFileSystem()
        let finderMetadataService = MockFinderMetadataService(
            storedMetadata: [
                source: FileMetadata(
                    tagNames: ["Client"],
                    labelNumber: 6,
                    creationDate: Date(timeIntervalSince1970: 10),
                    contentModificationDate: Date(timeIntervalSince1970: 20),
                    userTagsData: Data([0x01]),
                    finderInfoData: Data([0x02]),
                    finderCommentData: Data([0x03])
                ),
            ]
        )
        let encoder = MockImageEncoder()
        let service = ImageConversionService(
            fileSystem: fileSystem,
            finderMetadataService: finderMetadataService,
            imageEncoder: encoder
        )

        let result = service.convertSingle(url: source, format: .heic, quality: 0.75)

        #expect(result.status == .converted)
        #expect(encoder.convertedInputs.count == 1)
        #expect(encoder.convertedInputs.first?.0 == source)
        #expect(encoder.convertedInputs.first?.1 == destination)
        #expect(encoder.convertedInputs.first?.2 == .heic)
        #expect(finderMetadataService.appliedMetadata[destination]?.tagNames == ["Client"])
        #expect(finderMetadataService.appliedMetadata[destination]?.labelNumber == 6)
        #expect(finderMetadataService.appliedMetadata[destination]?.creationDate == Date(timeIntervalSince1970: 10))
        #expect(finderMetadataService.appliedMetadata[destination]?.contentModificationDate == Date(timeIntervalSince1970: 20))
        #expect(finderMetadataService.appliedMetadata[destination]?.finderCommentData == Data([0x03]))
        #expect(fileSystem.trashedItems == [source])
    }

    @Test
    func sourceIsMaterializedBeforeConversionStarts() {
        let source = URL(fileURLWithPath: "/tmp/photo.png")
        let fileSystem = MockFileSystem()
        let finderMetadataService = MockFinderMetadataService()
        let encoder = MockImageEncoder()
        let service = ImageConversionService(
            fileSystem: fileSystem,
            finderMetadataService: finderMetadataService,
            imageEncoder: encoder
        )

        let result = service.convertSingle(url: source, format: .heic, quality: 0.75)

        #expect(result.status == .converted)
        #expect(fileSystem.materializedItems == [source])
    }

    @Test
    func failedConversionKeepsOriginalFile() {
        let source = URL(fileURLWithPath: "/tmp/bad.png")
        let fileSystem = MockFileSystem()
        let finderMetadataService = MockFinderMetadataService()
        let encoder = MockImageEncoder(shouldThrow: true)
        let service = ImageConversionService(
            fileSystem: fileSystem,
            finderMetadataService: finderMetadataService,
            imageEncoder: encoder
        )

        let result = service.convertSingle(url: source, format: .jpg, quality: 0.8)

        #expect(result.status == .failed)
        #expect(fileSystem.trashedItems.isEmpty)
        #expect(finderMetadataService.appliedMetadata.isEmpty)
    }

    @Test
    func failedTrashRetainsOriginalAndRemovesNewConvertedFile() {
        let source = URL(fileURLWithPath: "/tmp/trash-failure.png")
        let destination = source.deletingPathExtension().appendingPathExtension("heic")
        let fileSystem = MockFileSystem(existingPaths: [source.path])
        fileSystem.trashError = TrashOperationError(underlying: NSError(
            domain: NSCocoaErrorDomain,
            code: CocoaError.fileWriteNoPermission.rawValue,
            userInfo: [NSUnderlyingErrorKey: POSIXError(.EACCES)]
        ))
        let service = ImageConversionService(
            fileSystem: fileSystem,
            finderMetadataService: MockFinderMetadataService(),
            imageEncoder: MockImageEncoder()
        )

        let result = service.convertSingle(url: source, format: .heic, quality: 0.85)

        #expect(result.status == .failed)
        #expect(result.message.contains("NSCocoaErrorDomain 513"))
        #expect(result.message.contains("NSPOSIXErrorDomain 13"))
        #expect(fileSystem.fileExists(atPath: source.path))
        #expect(fileSystem.removedItems == [destination])
    }

    @Test
    func keepOriginalsConvertsWithoutRequestingTrashAccess() {
        let source = URL(fileURLWithPath: "/tmp/keep-original.png")
        let fileSystem = MockFileSystem(existingPaths: [source.path])
        fileSystem.trashError = CocoaError(.fileWriteNoPermission)
        let encoder = MockImageEncoder()
        let service = ImageConversionService(
            fileSystem: fileSystem,
            finderMetadataService: MockFinderMetadataService(),
            imageEncoder: encoder,
            keepOriginals: true
        )

        let result = service.convertSingle(url: source, format: .heic, quality: 0.85)

        #expect(result.status == .converted)
        #expect(result.destinationURL?.pathExtension == "heic")
        #expect(result.message.contains("kept the original"))
        #expect(encoder.convertedInputs.count == 1)
        #expect(fileSystem.fileExists(atPath: source.path))
        #expect(fileSystem.trashedItems.isEmpty)
        #expect(fileSystem.removedItems.isEmpty)
    }

    @Test
    func animatedGifsAreSkippedAndLeftUnchanged() {
        let source = URL(fileURLWithPath: "/tmp/loop.gif")
        let fileSystem = MockFileSystem(fileSizes: [source: 1_500_000])
        let encoder = MockImageEncoder(animatedGIFURLs: [source])
        let service = ImageConversionService(
            fileSystem: fileSystem,
            finderMetadataService: MockFinderMetadataService(),
            imageEncoder: encoder
        )

        let result = service.convertSingle(url: source, format: .heic, quality: 0.8)

        #expect(result.status == .skipped)
        #expect(result.message == "Animated GIFs are left unchanged.")
        #expect(result.destinationURL == nil)
        #expect(result.originalSizeBytes == 1_500_000)
        #expect(result.resultingSizeBytes == 1_500_000)
        #expect(encoder.convertedInputs.isEmpty)
        #expect(fileSystem.trashedItems.isEmpty)
    }

    @Test
    func metadataCopyFailureKeepsConversionSuccessful() {
        let source = URL(fileURLWithPath: "/tmp/tagged.png")
        let fileSystem = MockFileSystem()
        let finderMetadataService = MockFinderMetadataService(
            storedMetadata: [
                source: FileMetadata(tagNames: ["Keep"], labelNumber: 2, creationDate: nil, contentModificationDate: nil, userTagsData: nil, finderInfoData: nil, finderCommentData: nil),
            ],
            applyShouldThrow: true
        )
        let encoder = MockImageEncoder()
        let service = ImageConversionService(
            fileSystem: fileSystem,
            finderMetadataService: finderMetadataService,
            imageEncoder: encoder
        )

        let result = service.convertSingle(url: source, format: .jpg, quality: 0.8)

        #expect(result.status == .converted)
        #expect(fileSystem.trashedItems == [source])
        #expect(result.destinationURL?.lastPathComponent == "tagged.jpg")
        #expect(result.message.contains("Some Finder metadata could not be preserved."))
    }

    @Test
    func metadataReadFailureKeepsConversionSuccessfulAndOriginalIsTrashed() {
        let source = URL(fileURLWithPath: "/tmp/tagged.png")
        let fileSystem = MockFileSystem()
        let finderMetadataService = MockFinderMetadataService(
            metadataShouldThrow: true
        )
        let encoder = MockImageEncoder()
        let service = ImageConversionService(
            fileSystem: fileSystem,
            finderMetadataService: finderMetadataService,
            imageEncoder: encoder
        )

        let result = service.convertSingle(url: source, format: .jpg, quality: 0.8)

        #expect(result.status == .converted)
        #expect(fileSystem.trashedItems == [source])
        #expect(result.destinationURL?.lastPathComponent == "tagged.jpg")
        #expect(result.message.contains("Some Finder metadata could not be preserved."))
    }

    @Test
    func sameFormatFilesAreSkippedByDefault() {
        let source = URL(fileURLWithPath: "/tmp/photo.heic")
        let fileSystem = MockFileSystem(fileSizes: [source: 1_500_000])
        let encoder = MockImageEncoder()
        let service = ImageConversionService(
            fileSystem: fileSystem,
            finderMetadataService: MockFinderMetadataService(),
            imageEncoder: encoder
        )

        let result = service.convertSingle(url: source, format: .heic, quality: 0.75)

        #expect(result.status == .skipped)
        #expect(result.message == "Already in HEIC format.")
        #expect(encoder.convertedInputs.isEmpty)
        #expect(fileSystem.replacedItems.isEmpty)
        #expect(fileSystem.trashedItems.isEmpty)
    }

    @Test
    func sameFormatFilesCanBeRecompressedInPlaceWhenRequested() {
        let source = URL(fileURLWithPath: "/tmp/photo.heic")
        let fileSystem = MockFileSystem(existingPaths: [source.path], fileSizes: [source: 1_500_000])
        let encoder = MockImageEncoder()
        let service = ImageConversionService(
            fileSystem: fileSystem,
            finderMetadataService: MockFinderMetadataService(),
            imageEncoder: encoder
        )

        let result = service.convertSingle(
            url: source,
            format: .heic,
            quality: 0.55,
            recompressIfSameFormat: true
        )

        #expect(result.status == .converted)
        #expect(result.destinationURL == source)
        #expect(result.message == "Recompressed photo.heic in place.")
        #expect(encoder.convertedInputs.count == 1)
        #expect(encoder.convertedInputs.first?.0 == source)
        #expect(encoder.convertedInputs.first?.1 != source)
        #expect(encoder.convertedInputs.first?.1.lastPathComponent.hasPrefix(".imgchanger-") == true)
        #expect(fileSystem.replacedItems == [source])
        #expect(fileSystem.trashedItems.isEmpty)
    }

    @Test
    func defaultImageEncoderPreservesEmbeddedMetadata() throws {
        let source = try makeTemporaryDirectory().appendingPathComponent("source.jpg")
        let destination = source.deletingLastPathComponent().appendingPathComponent("output.heic")
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }

        try writeTestImage(
            to: source,
            type: UTType.jpeg.identifier as CFString,
            metadata: makeTestMetadata(),
            properties: [
                kCGImagePropertyTIFFDictionary: [
                    kCGImagePropertyTIFFSoftware: "ImageReformatterTests",
                ],
                kCGImagePropertyDPIWidth: 144,
                kCGImagePropertyDPIHeight: 144,
            ]
        )

        try DefaultImageEncoder().convertImage(at: source, to: destination, format: .heic, quality: 0.8)

        guard let imageSource = CGImageSourceCreateWithURL(destination as CFURL, nil) else {
            Issue.record("Could not read converted image.")
            return
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any]
        let metadata = CGImageSourceCopyMetadataAtIndex(imageSource, 0, nil)
        let software = ((properties?[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFSoftware] as? String)

        #expect(software == "ImageReformatterTests")
        #expect((properties?[kCGImagePropertyDPIWidth] as? Double) == 144)
        #expect(metadata != nil)
    }

    @Test
    func defaultImageEncoderWritesWebPWithBundledEncoder() throws {
        let root = try makeTemporaryDirectory()
        let source = root.appendingPathComponent("source.png")
        let destination = root.appendingPathComponent("output.webp")
        defer { try? FileManager.default.removeItem(at: root) }

        try writeTestImage(
            to: source,
            type: UTType.png.identifier as CFString,
            metadata: makeTestMetadata(),
            properties: [:]
        )

        try DefaultImageEncoder().convertImage(at: source, to: destination, format: .webp, quality: 0.8)

        #expect(FileManager.default.fileExists(atPath: destination.path))
        #expect(CGImageSourceCreateWithURL(destination as CFURL, nil) != nil)
    }

    @Test
    func realServiceConvertsPngToHeicAndRemovesOriginalFromFolder() throws {
        let root = try makeTemporaryDirectory()
        let source = root.appendingPathComponent("source.png")
        let destination = root.appendingPathComponent("source.heic")
        defer { try? FileManager.default.removeItem(at: root) }

        try writeTestImage(
            to: source,
            type: UTType.png.identifier as CFString,
            metadata: makeTestMetadata(),
            properties: [:]
        )

        let result = ImageConversionService().convertSingle(url: source, format: .heic, quality: 0.8)

        #expect(result.status == .converted)
        #expect(FileManager.default.fileExists(atPath: destination.path))
        #expect(FileManager.default.fileExists(atPath: source.path) == false)
    }

    @Test
    func workspaceFallbackTrashesOriginalAfterFileManagerPermissionFailure() throws {
        let root = try makeTemporaryDirectory()
        let source = root.appendingPathComponent("source-\(UUID().uuidString).png")
        let destination = source.deletingPathExtension().appendingPathExtension("heic")
        defer { try? FileManager.default.removeItem(at: root) }
        try writeTestImage(to: source, type: UTType.png.identifier as CFString,
                           metadata: makeTestMetadata(), properties: [:])
        let fileSystem = DefaultFileSystemService(primaryTrash: { _ in
            throw CocoaError(.fileWriteNoPermission)
        })

        let result = ImageConversionService(fileSystem: fileSystem)
            .convertSingle(url: source, format: .heic, quality: 0.85)

        #expect(result.status == .converted)
        #expect(CGImageSourceCreateWithURL(destination as CFURL, nil) != nil)
        #expect(!FileManager.default.fileExists(atPath: source.path))
    }
}

private func makeTemporaryDirectory() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

private final class MockFileSystem: FileSystemServing, @unchecked Sendable {
    var existingPaths: Set<String>
    var materializedItems: [URL] = []
    var removedItems: [URL] = []
    var replacedItems: [URL] = []
    var lastReplacementWriteURL: URL?
    var trashedItems: [URL] = []
    var trashError: Error?
    var fileSizes: [URL: Int64]

    init(existingPaths: Set<String> = [], fileSizes: [URL: Int64] = [:]) {
        self.existingPaths = existingPaths
        self.fileSizes = fileSizes
    }

    func fileExists(atPath path: String) -> Bool {
        existingPaths.contains(path)
    }

    func materializeItemIfNeeded(at url: URL) throws {
        materializedItems.append(url)
    }

    func fileSize(at url: URL) -> Int64 {
        fileSizes[url] ?? 0
    }

    func enumerator(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?) -> FileManager.DirectoryEnumerator? {
        FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys)
    }

    func removeItem(at url: URL) throws {
        removedItems.append(url)
        existingPaths.remove(url.path)
        fileSizes[url] = nil
    }

    func ensureVisible(at url: URL) throws {}

    func replaceItem(at originalURL: URL, with newURL: URL) throws {
        replacedItems.append(originalURL)
        lastReplacementWriteURL = newURL
        existingPaths.insert(originalURL.path)
        existingPaths.remove(newURL.path)

        if let size = fileSizes[newURL] {
            fileSizes[originalURL] = size
            fileSizes[newURL] = nil
        }
    }

    func trashItem(at url: URL) throws {
        if let trashError { throw trashError }
        trashedItems.append(url)
    }
}

private final class MockFinderMetadataService: FinderMetadataServing, @unchecked Sendable {
    let storedMetadata: [URL: FileMetadata]
    var appliedMetadata: [URL: FileMetadata] = [:]
    let metadataShouldThrow: Bool
    let applyShouldThrow: Bool

    init(
        storedMetadata: [URL: FileMetadata] = [:],
        metadataShouldThrow: Bool = false,
        applyShouldThrow: Bool = false
    ) {
        self.storedMetadata = storedMetadata
        self.metadataShouldThrow = metadataShouldThrow
        self.applyShouldThrow = applyShouldThrow
    }

    func metadata(for url: URL) throws -> FileMetadata {
        if metadataShouldThrow {
            throw ImageConversionError.metadataPreservationFailed
        }

        return storedMetadata[url] ?? FileMetadata(
            tagNames: [],
            labelNumber: nil,
            creationDate: nil,
            contentModificationDate: nil,
            userTagsData: nil,
            finderInfoData: nil,
            finderCommentData: nil
        )
    }

    func applyMetadata(_ metadata: FileMetadata, to url: URL) throws {
        if applyShouldThrow {
            throw ImageConversionError.metadataPreservationFailed
        }

        appliedMetadata[url] = metadata
    }
}

private final class MockImageEncoder: ImageEncoding, @unchecked Sendable {
    var convertedInputs: [(URL, URL, OutputFormat)] = []
    private let shouldThrow: Bool
    private let animatedGIFURLs: Set<URL>

    init(shouldThrow: Bool = false, animatedGIFURLs: Set<URL> = []) {
        self.shouldThrow = shouldThrow
        self.animatedGIFURLs = animatedGIFURLs
    }

    func isAnimatedGIF(at sourceURL: URL) throws -> Bool {
        animatedGIFURLs.contains(sourceURL)
    }

    func convertImage(at sourceURL: URL, to destinationURL: URL, format: OutputFormat, quality: Double) throws {
        if shouldThrow {
            throw ImageConversionError.finalizeFailed
        }

        convertedInputs.append((sourceURL, destinationURL, format))
    }
}

private func makeTestMetadata() -> CGImageMetadata {
    let metadata = CGImageMetadataCreateMutable()
    CGImageMetadataSetValueMatchingImageProperty(
        metadata,
        kCGImagePropertyExifDictionary,
        kCGImagePropertyExifUserComment,
        "Preserve me" as CFString
    )
    return metadata
}

private func writeTestImage(
    to url: URL,
    type: CFString,
    metadata: CGImageMetadata,
    properties: [CFString: Any]
) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type, 1, nil) else {
        throw ImageConversionError.unwritableDestination
    }

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: nil,
        width: 2,
        height: 2,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ),
        let image = context.makeImage()
    else {
        throw ImageConversionError.unreadableSource
    }

    CGImageDestinationAddImageAndMetadata(destination, image, metadata, properties as CFDictionary)

    guard CGImageDestinationFinalize(destination) else {
        throw ImageConversionError.finalizeFailed
    }
}

extension ImageConversionServiceTests {
    @Test @MainActor
    func sixIndependentWindowsConvertDifferentFolders() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let windows = (0..<6).map { _ in
            AppViewModel(queueController: ConversionQueueController(
                reservations: .shared, conversionService: ImageConversionService(keepOriginals: true)
            ))
        }
        let folders = try windows.indices.map { index in
            let folder = root.appendingPathComponent("job-\(index)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            windows[index].selectedFormat = index.isMultiple(of: 2) ? .jpg : .heic
            for item in 0...index {
                try writeTestImage(to: folder.appendingPathComponent("\(item).png"),
                                   type: UTType.png.identifier as CFString,
                                   metadata: makeTestMetadata(), properties: [:])
            }
            return folder
        }
        let jobs = windows.indices.map { index in
            Task { await windows[index].startConversion(for: [folders[index]]) }
        }
        for job in jobs { await job.value }
        for (index, window) in windows.enumerated() {
            #expect(!window.isProcessing)
            #expect(!window.showConflict)
            #expect(window.summary.converted == index + 1)
            #expect(window.totalImages == index + 1)
            let output = folders[index].appendingPathComponent("0.\(window.selectedFormat.fileExtension)")
            #expect(FileManager.default.fileExists(atPath: output.path))
        }
    }
}
