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
    private var currentConversionTask: Task<ConversionSummary, Never>?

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
        currentConversionTask?.cancel()

        let images = conversionService.expandDroppedItems(droppedURLs)

        guard !images.isEmpty else {
            statusText = "No supported images were found in the dropped items."
            totalImages = 0
            processedImages = 0
            originalBatchSizeBytes = 0
            currentBatchSizeBytes = 0
            summary = ConversionSummary()
            return
        }

        isProcessing = true
        totalImages = images.count
        processedImages = 0
        originalBatchSizeBytes = 0
        currentBatchSizeBytes = 0
        statusText = "Processing images..."
        summary = ConversionSummary()

        let currentFormat = selectedFormat
        let currentQuality = quality
        let service = conversionService
        let total = images.count
        let progressSink = ProgressSink(viewModel: self)

        let conversionTask = Task.detached(priority: .userInitiated) {
            await service.convert(urls: images, format: currentFormat, quality: currentQuality) { result in
                await progressSink.send(result)
            }
        }
        currentConversionTask = conversionTask

        let finalSummary = await conversionTask.value
        let wasCancelled = conversionTask.isCancelled

        self.summary = finalSummary
        currentConversionTask = nil
        isProcessing = false

        if wasCancelled {
            statusText = "Cancelled after \(processedImages) of \(totalImages) image\(totalImages == 1 ? "" : "s")."
        } else {
            processedImages = total
            statusText = "Finished \(finalSummary.totalProcessed) image\(finalSummary.totalProcessed == 1 ? "" : "s")."
        }
    }

    func cancelConversion() {
        currentConversionTask?.cancel()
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
        return max(0, Double(originalBatchSizeBytes - currentBatchSizeBytes) / Double(originalBatchSizeBytes))
    }

    private func formatMegabyteValue(_ bytes: Int64) -> String {
        let megabytes = Double(bytes) / 1_000_000
        return String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), megabytes)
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
