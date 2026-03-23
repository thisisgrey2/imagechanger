import Foundation
import UniformTypeIdentifiers

@MainActor
final class AppViewModel: ObservableObject {
    @Published var selectedFormat: OutputFormat = .heic
    @Published var quality: Double = 0.85
    @Published var isTargeted = false
    @Published var isProcessing = false
    @Published var totalImages = 0
    @Published var processedImages = 0
    @Published var statusText = "Drop images or folders to convert them in place."
    @Published var originalBatchSizeBytes: Int64 = 0
    @Published var currentBatchSizeBytes: Int64 = 0
    @Published var summary = ConversionSummary()

    private let conversionService: ImageConversionServing
    private var currentConversionTask: Task<Void, Never>?
    private var pendingBatches: [PendingBatch] = []

    init(conversionService: ImageConversionServing = ImageConversionService()) {
        self.conversionService = conversionService
    }

    var dropTypes: [UTType] {
        [.fileURL]
    }

    var progressValue: Double {
        guard totalImages > 0 else { return 0 }
        return Double(processedImages) / Double(totalImages)
    }

    var savedSpaceText: String {
        guard originalBatchSizeBytes > 0 else {
            return "0"
        }

        return "Original size \(formattedOriginalSizeValue) MB, Converted size \(formattedConvertedSizeValue) MB. Total savings \(formattedSavingsPercentageValue)%"
    }

    var hasSavedSpaceData: Bool {
        originalBatchSizeBytes > 0
    }

    var formattedOriginalSizeValue: String {
        formatMegabyteValue(originalBatchSizeBytes)
    }

    var formattedConvertedSizeValue: String {
        formatMegabyteValue(currentBatchSizeBytes)
    }

    var formattedSavingsPercentageValue: String {
        String(Int((savingsRatio * 100).rounded()))
    }

    var shouldHighlightFailedSummary: Bool {
        summary.failed > 0
    }

    func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else {
            return false
        }

        loadURLs(from: providers) { [weak self] urls in
            Task { @MainActor in
                await self?.startConversion(for: urls)
            }
        }

        return true
    }

    private func loadURLs(from providers: [NSItemProvider], completion: @escaping @Sendable ([URL]) -> Void) {
        let group = DispatchGroup()
        let accumulator = URLAccumulator()

        for provider in providers {
            group.enter()
            Self.loadURL(from: provider) { url in
                if let url {
                    accumulator.append(url)
                }
                group.leave()
            }
        }

        group.notify(queue: .main) {
            completion(accumulator.values)
        }
    }

    nonisolated private static func loadURL(from provider: NSItemProvider, completion: @escaping @Sendable (URL?) -> Void) {
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            if let data = item as? Data,
               let url = URL(dataRepresentation: data, relativeTo: nil) {
                completion(url)
                return
            }

            if let url = item as? URL {
                completion(url)
                return
            }

            completion(nil)
        }
    }

    func startConversion(for droppedURLs: [URL]) async {
        let candidateURLs = droppedURLs.filter { !Self.isIgnoredVideoFile(at: $0) }
        let images = conversionService.expandDroppedItems(candidateURLs)

        guard !images.isEmpty else {
            if !isProcessing && pendingBatches.isEmpty {
                statusText = "No supported images were found in the dropped items."
                totalImages = 0
                processedImages = 0
                originalBatchSizeBytes = 0
                currentBatchSizeBytes = 0
                summary = ConversionSummary()
            }
            return
        }

        let batch = PendingBatch(urls: images, format: selectedFormat, quality: quality)

        if isProcessing {
            pendingBatches.append(batch)
            totalImages += images.count
            return
        }

        isProcessing = true
        totalImages = images.count
        processedImages = 0
        originalBatchSizeBytes = 0
        currentBatchSizeBytes = 0
        statusText = "Processing images..."
        summary = ConversionSummary()
        pendingBatches = [batch]

        let service = conversionService
        let progressSink = ProgressSink(viewModel: self)
        let conversionTask = Task.detached(priority: .userInitiated) {
            while !Task.isCancelled {
                let nextBatch = await progressSink.nextBatch()
                guard let nextBatch else { break }

                _ = await service.convert(urls: nextBatch.urls, format: nextBatch.format, quality: nextBatch.quality) { result in
                    await progressSink.send(result)
                }
            }
        }
        currentConversionTask = conversionTask

        await conversionTask.value
        let wasCancelled = conversionTask.isCancelled

        currentConversionTask = nil
        isProcessing = false
        pendingBatches.removeAll()

        if wasCancelled {
            statusText = "Cancelled after \(processedImages) of \(totalImages) image\(totalImages == 1 ? "" : "s")."
        } else {
            statusText = "Finished \(summary.totalProcessed) image\(summary.totalProcessed == 1 ? "" : "s")."
        }
    }

    func cancelConversion() {
        pendingBatches.removeAll()
        currentConversionTask?.cancel()
    }

    nonisolated private static func isIgnoredVideoFile(at url: URL) -> Bool {
        let resourceValues = try? url.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey])

        if resourceValues?.isDirectory == true {
            return false
        }

        if let contentType = resourceValues?.contentType {
            return contentType.conforms(to: .movie) ||
                contentType.conforms(to: .video) ||
                contentType.conforms(to: .audiovisualContent)
        }

        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else {
            return false
        }

        return type.conforms(to: .movie) ||
            type.conforms(to: .video) ||
            type.conforms(to: .audiovisualContent)
    }

    fileprivate func apply(result: ConversionResult) {
        processedImages += 1
        originalBatchSizeBytes += result.originalSizeBytes
        currentBatchSizeBytes += result.resultingSizeBytes

        switch result.status {
        case .converted:
            summary.converted += 1
        case .skipped:
            summary.skipped += 1
        case .failed:
            summary.failed += 1
        }
    }

    private var savingsRatio: Double {
        guard originalBatchSizeBytes > 0 else { return 0 }
        return Double(originalBatchSizeBytes - currentBatchSizeBytes) / Double(originalBatchSizeBytes)
    }

    private func formatMegabyteValue(_ bytes: Int64) -> String {
        let megabytes = Double(bytes) / 1_000_000
        return String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), megabytes)
    }

    fileprivate func dequeueNextBatch() -> PendingBatch? {
        guard !pendingBatches.isEmpty else { return nil }
        return pendingBatches.removeFirst()
    }
}

private final class ProgressSink: @unchecked Sendable {
    weak var viewModel: AppViewModel?

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    func send(_ result: ConversionResult) async {
        await viewModel?.apply(result: result)
    }

    func nextBatch() async -> PendingBatch? {
        await viewModel?.dequeueNextBatch()
    }
}

private struct PendingBatch: Sendable {
    let urls: [URL]
    let format: OutputFormat
    let quality: Double
}

private final class URLAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    var values: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return urls
    }

    func append(_ url: URL) {
        lock.lock()
        urls.append(url)
        lock.unlock()
    }
}
