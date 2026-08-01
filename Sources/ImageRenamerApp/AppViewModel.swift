import Foundation
import UniformTypeIdentifiers

@MainActor
final class AppViewModel: ObservableObject {
    @Published var selectedFormat: OutputFormat = .heic
    @Published var quality: Double = 0.85
    @Published var recompressFiles = false
    @Published var isTargeted = false
    @Published var isProcessing = false
    @Published var totalImages = 0
    @Published var processedImages = 0
    @Published var originalBatchSizeBytes: Int64 = 0
    @Published var currentBatchSizeBytes: Int64 = 0
    @Published var summary = ConversionSummary()

    private let queueController: ConversionQueueControlling

    init(queueController: ConversionQueueControlling = ConversionQueueController()) {
        self.queueController = queueController
        apply(queueState: queueController.state)
        queueController.onStateChange = { [weak self] state in
            self?.apply(queueState: state)
        }
    }

    var dropTypes: [UTType] {
        [.fileURL]
    }

    var progressValue: Double {
        guard totalImages > 0 else { return 0 }
        return Double(processedImages) / Double(totalImages)
    }

    var queuedImages: Int {
        max(totalImages - processedImages, 0)
    }

    var savedSpaceSummary: SavedSpaceSummary? {
        guard originalBatchSizeBytes > 0 else {
            return nil
        }

        return SavedSpaceSummary(
            originalSizeText: DataSizeFormatter.string(for: originalBatchSizeBytes),
            convertedSizeText: DataSizeFormatter.string(for: currentBatchSizeBytes),
            savingsPercentText: String(Int((savingsRatio * 100).rounded())),
            savingsSizeText: DataSizeFormatter.string(for: originalBatchSizeBytes - currentBatchSizeBytes)
        )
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
        await queueController.enqueue(
            droppedURLs: droppedURLs,
            format: selectedFormat,
            quality: quality,
            recompressIfSameFormat: recompressFiles
        )
    }

    func cancelConversion() {
        queueController.cancel()
    }

    private var savingsRatio: Double {
        guard originalBatchSizeBytes > 0 else { return 0 }
        return Double(originalBatchSizeBytes - currentBatchSizeBytes) / Double(originalBatchSizeBytes)
    }

    private func apply(queueState: QueueStateSnapshot) {
        isProcessing = queueState.isProcessing
        totalImages = queueState.totalImages
        processedImages = queueState.processedImages
        originalBatchSizeBytes = queueState.originalBatchSizeBytes
        currentBatchSizeBytes = queueState.currentBatchSizeBytes
        summary = queueState.summary
    }
}

private enum DataSizeFormatter {
    private static let locale = Locale(identifier: "en_US_POSIX")
    private static let bytesPerMegabyte = 1_000_000.0
    private static let bytesPerGigabyte = 1_000_000_000.0
    private static let wholeMegabyteThreshold: Int64 = 200_000_000
    private static let gigabyteThreshold: Int64 = 1_000_000_000

    static func string(for bytes: Int64) -> String {
        let absoluteBytes = abs(bytes)

        if absoluteBytes >= gigabyteThreshold {
            return String(format: "%.2f GB", locale: locale, Double(bytes) / bytesPerGigabyte)
        }

        let megabytes = Double(bytes) / bytesPerMegabyte
        let format = absoluteBytes >= wholeMegabyteThreshold ? "%.0f MB" : "%.2f MB"
        return String(format: format, locale: locale, megabytes)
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
