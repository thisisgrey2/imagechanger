import Foundation

@MainActor
protocol ConversionQueueControlling: AnyObject {
    var state: QueueStateSnapshot { get }
    var onStateChange: ((QueueStateSnapshot) -> Void)? { get set }

    func enqueue(droppedURLs: [URL], format: OutputFormat, quality: Double, recompressIfSameFormat: Bool) async
    func cancel()
}

@MainActor
final class ConversionQueueController: ConversionQueueControlling {
    private static let defaultPublishThrottleNanoseconds: UInt64 = 75_000_000

    var onStateChange: ((QueueStateSnapshot) -> Void)?

    private(set) var state = QueueStateSnapshot() {
        didSet {
            guard state != oldValue else { return }
            onStateChange?(state)
        }
    }

    private let conversionService: ImageConversionServing
    private let publishThrottleNanoseconds: UInt64
    private var internalState = QueueStateSnapshot()
    private var currentConversionTask: Task<Void, Never>?
    private var discoveryTasks: [UUID: Task<Void, Never>] = [:]
    private var pendingBatches: [PendingBatch] = []
    private var nextBatchContinuation: CheckedContinuation<PendingBatch?, Never>?
    private var publishTask: Task<Void, Never>?
    private var hasPendingPublish = false
    private var isCancellationRequested = false

    init(
        conversionService: ImageConversionServing = ImageConversionService(),
        publishThrottleNanoseconds: UInt64 = defaultPublishThrottleNanoseconds
    ) {
        self.conversionService = conversionService
        self.publishThrottleNanoseconds = publishThrottleNanoseconds
    }

    func enqueue(droppedURLs: [URL], format: OutputFormat, quality: Double, recompressIfSameFormat: Bool) async {
        let candidateURLs = InputFileClassifier.acceptedDropURLs(from: droppedURLs)

        guard !candidateURLs.isEmpty else {
            if !state.isProcessing && pendingBatches.isEmpty && discoveryTasks.isEmpty {
                replaceInternalState(with: QueueStateSnapshot(), publishImmediately: true)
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
                await progressSink.enqueueDiscovered(
                    urls: urls,
                    format: format,
                    quality: quality,
                    recompressIfSameFormat: recompressIfSameFormat
                )
            }
        }
        discoveryTasks[discoveryID] = discoveryTask

        if shouldAwaitQueueCompletion, let conversionTask = currentConversionTask {
            await conversionTask.value
        }
    }

    func cancel() {
        isCancellationRequested = true
        pendingBatches.removeAll()
        discoveryTasks.values.forEach { $0.cancel() }
        discoveryTasks.removeAll()
        currentConversionTask?.cancel()
        internalState.isProcessing = false
        publishIfNeededImmediately()
        resolveNextBatchIfPossible()
    }

    fileprivate func apply(result: ConversionResult) {
        guard !isCancellationRequested else {
            return
        }

        internalState.processedImages += 1
        internalState.originalBatchSizeBytes += result.originalSizeBytes
        internalState.currentBatchSizeBytes += result.resultingSizeBytes

        switch result.status {
        case .converted:
            internalState.summary.converted += 1
        case .skipped:
            internalState.summary.skipped += 1
        case .failed:
            internalState.summary.failed += 1
        }

        schedulePublishIfNeeded()
    }

    fileprivate func enqueueDiscovered(urls: [URL], format: OutputFormat, quality: Double, recompressIfSameFormat: Bool) {
        guard !urls.isEmpty else {
            return
        }

        pendingBatches.append(PendingBatch(
            urls: urls,
            format: format,
            quality: quality,
            recompressIfSameFormat: recompressIfSameFormat
        ))
        internalState.totalImages += urls.count
        schedulePublishIfNeeded()
        resolveNextBatchIfPossible()
    }

    fileprivate func discoveryDidFinish(id: UUID) {
        discoveryTasks.removeValue(forKey: id)
        if discoveryTasks.isEmpty && pendingBatches.isEmpty {
            publishIfNeededImmediately()
        }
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
        isCancellationRequested = false
        internalState.isProcessing = false
        publishIfNeededImmediately()
    }

    private func startProcessingIfNeeded() {
        guard currentConversionTask == nil else {
            return
        }

        isCancellationRequested = false
        replaceInternalState(with: QueueStateSnapshot(isProcessing: true), publishImmediately: true)

        let service = conversionService
        let progressSink = QueueProgressSink(controller: self)
        let conversionTask = Task.detached(priority: .userInitiated) {
            while !Task.isCancelled {
                let nextBatch = await progressSink.nextBatch()
                guard let nextBatch else { break }

                _ = await service.convert(
                    urls: nextBatch.urls,
                    format: nextBatch.format,
                    quality: nextBatch.quality,
                    recompressIfSameFormat: nextBatch.recompressIfSameFormat
                ) { result in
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

    private func replaceInternalState(with newState: QueueStateSnapshot, publishImmediately: Bool) {
        internalState = newState
        if publishImmediately {
            publishIfNeededImmediately()
        } else {
            schedulePublishIfNeeded()
        }
    }

    private func schedulePublishIfNeeded() {
        hasPendingPublish = true

        guard publishTask == nil else {
            return
        }

        let throttle = publishThrottleNanoseconds
        publishTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: throttle)
            await MainActor.run {
                self?.flushPendingPublish()
            }
        }
    }

    private func flushPendingPublish() {
        publishTask = nil
        guard hasPendingPublish else {
            return
        }

        hasPendingPublish = false
        state = internalState
    }

    private func publishIfNeededImmediately() {
        publishTask?.cancel()
        publishTask = nil
        hasPendingPublish = false
        state = internalState
    }
}

private struct PendingBatch: Sendable {
    let urls: [URL]
    let format: OutputFormat
    let quality: Double
    let recompressIfSameFormat: Bool
}

private final class QueueProgressSink: @unchecked Sendable {
    weak var controller: ConversionQueueController?

    init(controller: ConversionQueueController) {
        self.controller = controller
    }

    func send(_ result: ConversionResult) async {
        await controller?.apply(result: result)
    }

    func enqueueDiscovered(urls: [URL], format: OutputFormat, quality: Double, recompressIfSameFormat: Bool) async {
        await controller?.enqueueDiscovered(
            urls: urls,
            format: format,
            quality: quality,
            recompressIfSameFormat: recompressIfSameFormat
        )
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
