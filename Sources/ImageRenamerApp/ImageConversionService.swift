import Foundation

protocol ImageConversionServing: Sendable {
    func expandDroppedItems(_ urls: [URL]) -> [URL]
    func discoverDroppedItems(
        _ urls: [URL],
        onChunk: @escaping @Sendable ([URL]) async -> Void
    ) async
    func fileSizes(for urls: [URL]) -> [String: Int64]
    func convert(
        urls: [URL],
        format: OutputFormat,
        quality: Double,
        recompressIfSameFormat: Bool,
        onEachResult: @escaping @Sendable (ConversionResult) async -> Void
    ) async -> ConversionSummary
}

struct ImageConversionService: ImageConversionServing, Sendable {
    private let fileSystem: FileSystemServing
    private let discovery: ImageFileDiscovery
    private let singleImageConverter: SingleImageConversionPipeline

    init(
        fileSystem: FileSystemServing = DefaultFileSystemService(),
        finderMetadataService: FinderMetadataServing = DefaultFinderMetadataService(),
        imageEncoder: ImageEncoding = DefaultImageEncoder(),
        keepOriginals: Bool = false
    ) {
        self.fileSystem = fileSystem
        self.discovery = ImageFileDiscovery(fileSystem: fileSystem)
        self.singleImageConverter = SingleImageConversionPipeline(
            fileSystem: fileSystem,
            finderMetadataService: finderMetadataService,
            imageEncoder: imageEncoder,
            keepOriginals: keepOriginals
        )
    }

    func expandDroppedItems(_ urls: [URL]) -> [URL] {
        discovery.expandDroppedItems(urls)
    }

    func discoverDroppedItems(
        _ urls: [URL],
        onChunk: @escaping @Sendable ([URL]) async -> Void
    ) async {
        _ = await WorkLimiter.discovery.run {
            await discovery.discoverDroppedItems(urls, onChunk: onChunk)
        }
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
        recompressIfSameFormat: Bool,
        onEachResult: @escaping @Sendable (ConversionResult) async -> Void
    ) async -> ConversionSummary {
        var summary = ConversionSummary()

        for url in urls {
            if Task.isCancelled {
                break
            }

            guard let result = await WorkLimiter.conversions.run({
                autoreleasepool {
                    convertSingle(
                        url: url,
                        format: format,
                        quality: quality,
                        recompressIfSameFormat: recompressIfSameFormat
                    )
                }
            }) else { break }

            if Task.isCancelled {
                break
            }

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

    func convertSingle(
        url: URL,
        format: OutputFormat,
        quality: Double,
        recompressIfSameFormat: Bool = false
    ) -> ConversionResult {
        singleImageConverter.convertSingle(
            url: url,
            format: format,
            quality: quality,
            recompressIfSameFormat: recompressIfSameFormat
        )
    }
}

extension ImageConversionServing {
    func discoverDroppedItems(
        _ urls: [URL],
        onChunk: @escaping @Sendable ([URL]) async -> Void
    ) async {
        let images = expandDroppedItems(urls)
        guard !images.isEmpty else { return }
        await onChunk(images)
    }
}
