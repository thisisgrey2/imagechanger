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
    private var discoveryTasks: [UUID: Task<Void, Never>] = [:]
    private var pendingBatches: [PendingBatch] = []
    private var nextBatchContinuation: CheckedContinuation<PendingBatch?, Never>?

    init(conversionService: ImageConversionServing = ImageConversionService()) {
        self.conversionService = conversionService
    }

    func enqueue(droppedURLs: [URL], format: OutputFormat, quality: Double) async {
        let candidateURLs = InputFileClassifier.acceptedDropURLs(from: droppedURLs)

        guard !candidateURLs.isEmpty else {
            if !state.isProcessing && pendingBatches.isEmpty && discoveryTasks.isEmpty {
                state = QueueStateSnapshot()
            }
            return
        }

        let shouldAwaitQueueCompletion = currentConversionTask == nil
        startProcessingIfNeeded()

        let service = conversionService
        let progressSink = QueueProgressSink(controller: self)
        let discoveryID = UUID()
        let discoveryTask = Task.detached(priority: .userInitiated) {
            defer {
                Task {
                    await progressSink.finishDiscovery(id: discoveryID)
                }
            }

            await service.discoverDroppedItems(candidateURLs) { urls in
                guard !Task.isCancelled else { return }
                await progressSink.enqueueDiscovered(urls: urls, format: format, quality: quality)
            }
        }
        discoveryTasks[discoveryID] = discoveryTask

        if shouldAwaitQueueCompletion, let conversionTask = currentConversionTask {
            await conversionTask.value
        }
    }

    func cancel() {
        pendingBatches.removeAll()
        discoveryTasks.values.forEach { $0.cancel() }
        discoveryTasks.removeAll()
        currentConversionTask?.cancel()
        resolveNextBatchIfPossible()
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

    fileprivate func enqueueDiscovered(urls: [URL], format: OutputFormat, quality: Double) {
        guard !urls.isEmpty else {
            return
        }

        pendingBatches.append(PendingBatch(urls: urls, format: format, quality: quality))
        state.totalImages += urls.count
        resolveNextBatchIfPossible()
    }

    fileprivate func discoveryDidFinish(id: UUID) {
        discoveryTasks.removeValue(forKey: id)
        resolveNextBatchIfPossible()
    }

    fileprivate func nextBatch() async -> PendingBatch? {
        if let pendingBatch = dequeuePendingBatch() {
            return pendingBatch
        }

        if discoveryTasks.isEmpty {
            return nil
        }

        return await withCheckedContinuation { continuation in
            nextBatchContinuation = continuation
        }
    }

    fileprivate func processingDidFinish() {
        currentConversionTask = nil
        clearQueueState()
        state.isProcessing = false
    }

    private func startProcessingIfNeeded() {
        guard currentConversionTask == nil else {
            return
        }

        state = QueueStateSnapshot(isProcessing: true)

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

            await progressSink.finishProcessing()
        }

        currentConversionTask = conversionTask
    }

    private func resolveNextBatchIfPossible() {
        guard let continuation = nextBatchContinuation else {
            return
        }

        if let pendingBatch = dequeuePendingBatch() {
            nextBatchContinuation = nil
            continuation.resume(returning: pendingBatch)
            return
        }

        if discoveryTasks.isEmpty {
            nextBatchContinuation = nil
            continuation.resume(returning: nil)
        }
    }

    private func dequeuePendingBatch() -> PendingBatch? {
        guard !pendingBatches.isEmpty else {
            return nil
        }

        return pendingBatches.removeFirst()
    }

    private func clearQueueState() {
        pendingBatches.removeAll()
        discoveryTasks.removeAll()
        nextBatchContinuation = nil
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

    func enqueueDiscovered(urls: [URL], format: OutputFormat, quality: Double) async {
        await controller?.enqueueDiscovered(urls: urls, format: format, quality: quality)
    }

    func finishDiscovery(id: UUID) async {
        await controller?.discoveryDidFinish(id: id)
    }

    func nextBatch() async -> PendingBatch? {
        await controller?.nextBatch()
    }

    func finishProcessing() async {
        await controller?.processingDidFinish()
    }
}
