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

    var savedSpaceSummary: SavedSpaceSummary? {
        guard originalBatchSizeBytes > 0 else {
            return nil
        }

        return SavedSpaceSummary(
            originalSizeText: formatDataSizeValue(originalBatchSizeBytes),
            convertedSizeText: formatDataSizeValue(currentBatchSizeBytes),
            savingsPercentText: String(Int((savingsRatio * 100).rounded())),
            savingsSizeText: formatDataSizeValue(originalBatchSizeBytes - currentBatchSizeBytes)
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
        await queueController.enqueue(droppedURLs: droppedURLs, format: selectedFormat, quality: quality)
    }

    func cancelConversion() {
        queueController.cancel()
    }

    private var savingsRatio: Double {
        guard originalBatchSizeBytes > 0 else { return 0 }
        return Double(originalBatchSizeBytes - currentBatchSizeBytes) / Double(originalBatchSizeBytes)
    }

    private func formatDataSizeValue(_ bytes: Int64) -> String {
        let locale = Locale(identifier: "en_US_POSIX")
        let absoluteBytes = abs(bytes)

        if absoluteBytes >= 1_000_000_000 {
            let gigabytes = Double(bytes) / 1_000_000_000
            return String(format: "%.2f GB", locale: locale, gigabytes)
        }

        let megabytes = Double(bytes) / 1_000_000

        if absoluteBytes >= 200_000_000 {
            return String(format: "%.0f MB", locale: locale, megabytes)
        }

        return String(format: "%.2f MB", locale: locale, megabytes)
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
