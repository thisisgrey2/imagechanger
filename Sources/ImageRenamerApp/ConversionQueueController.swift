import Foundation

@MainActor
protocol ConversionQueueControlling: AnyObject {
    var state: QueueStateSnapshot { get }
    var onStateChange: ((QueueStateSnapshot) -> Void)? { get set }

    func enqueue(droppedURLs: [URL], format: OutputFormat, quality: Double) async
    func cancel()
}

@MainActor
final class ConversionQueueController: ConversionQueueControlling {
    var onStateChange: ((QueueStateSnapshot) -> Void)?

    private(set) var state = QueueStateSnapshot() {
        didSet {
            guard state != oldValue else { return }
            onStateChange?(state)
        }
    }

    private let conversionService: ImageConversionServing
    private var currentConversionTask: Task<Void, Never>?
    private var pendingBatches: [PendingBatch] = []

    init(conversionService: ImageConversionServing = ImageConversionService()) {
        self.conversionService = conversionService
    }

    func enqueue(droppedURLs: [URL], format: OutputFormat, quality: Double) async {
        let candidateURLs = droppedURLs.filter { InputFileClassifier.disposition(for: $0) != .ignoredVideo }
        let images = conversionService.expandDroppedItems(candidateURLs)

        guard !images.isEmpty else {
            if !state.isProcessing && pendingBatches.isEmpty {
                state = QueueStateSnapshot()
            }
            return
        }

        let batch = PendingBatch(urls: images, format: format, quality: quality)

        if state.isProcessing {
            pendingBatches.append(batch)
            state.totalImages += images.count
            return
        }

        state = QueueStateSnapshot(isProcessing: true, totalImages: images.count)
        pendingBatches = [batch]

        let service = conversionService
        let progressSink = QueueProgressSink(controller: self)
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

        currentConversionTask = nil
        state.isProcessing = false
        pendingBatches.removeAll()
    }

    func cancel() {
        pendingBatches.removeAll()
        currentConversionTask?.cancel()
    }

    fileprivate func apply(result: ConversionResult) {
        state.processedImages += 1
        state.originalBatchSizeBytes += result.originalSizeBytes
        state.currentBatchSizeBytes += result.resultingSizeBytes

        switch result.status {
        case .converted:
            state.summary.converted += 1
        case .skipped:
            state.summary.skipped += 1
        case .failed:
            state.summary.failed += 1
        }
    }

    fileprivate func dequeueNextBatch() -> PendingBatch? {
        guard !pendingBatches.isEmpty else { return nil }
        return pendingBatches.removeFirst()
    }
}

private struct PendingBatch: Sendable {
    let urls: [URL]
    let format: OutputFormat
    let quality: Double
}

private final class QueueProgressSink: @unchecked Sendable {
    weak var controller: ConversionQueueController?

    init(controller: ConversionQueueController) {
        self.controller = controller
    }

    func send(_ result: ConversionResult) async {
        await controller?.apply(result: result)
    }

    func nextBatch() async -> PendingBatch? {
        await controller?.dequeueNextBatch()
    }
}
