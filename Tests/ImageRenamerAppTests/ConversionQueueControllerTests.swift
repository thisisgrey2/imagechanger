import Foundation
import Testing
@testable import ImageRenamerApp

@MainActor
struct ConversionQueueControllerTests {
    @Test
    func cancellingOneWindowKeepsReservationsUntilItsWorkerStops() async {
        let reservations = DropReservations()
        let firstGate = ResultGate()
        let secondGate = ResultGate()
        func window(_ name: String, gate: ResultGate) -> AppViewModel {
            let service = MockConversionService(results: (1...2).map { index in
                .init(sourceURL: testURL("\(name)/\(index).png"), destinationURL: nil,
                      status: .converted, message: "ok", originalSizeBytes: 10, resultingSizeBytes: 8)
            }, gate: gate)
            return AppViewModel(queueController: ConversionQueueController(
                reservations: reservations, conversionService: service
            ))
        }
        let first = window("a", gate: firstGate)
        let second = window("b", gate: secondGate)
        let firstJob = Task { await first.startConversion(for: [testURL("a")]) }
        await waitUntil { first.processedImages == 1 }
        #expect(!second.isProcessing && second.totalImages == 0)
        let secondJob = Task { await second.startConversion(for: [testURL("b")]) }
        await waitUntil { second.processedImages == 1 }
        first.cancelConversion()
        #expect(second.isProcessing)
        await second.startConversion(for: [testURL("a/1.png")])
        #expect(second.showConflict)
        await firstGate.releaseOne()
        await firstJob.value
        #expect(reservations.reserve([testURL("a")], format: .jpg, owner: UUID()))
        await secondGate.releaseOne()
        await secondJob.value
        #expect(first.activityLog.map(\.sourceURL) == [testURL("a/1.png")])
        #expect(second.activityLog.map(\.sourceURL) == [testURL("b/1.png"), testURL("b/2.png")])
        #expect(second.summary.converted == 2)
        #expect(first.summary.converted == 1)
    }

    @Test
    func firstEnqueueStartsProcessingAndUpdatesProgress() async {
        let gate = ResultGate()
        let results: [ConversionResult] = [
            .init(sourceURL: testURL("one.png"), destinationURL: testURL("one.heic"), status: .converted, message: "ok", originalSizeBytes: 10_000_000, resultingSizeBytes: 8_000_000),
            .init(sourceURL: testURL("two.png"), destinationURL: nil, status: .skipped, message: "skip", originalSizeBytes: 5_000_000, resultingSizeBytes: 5_000_000),
        ]
        let service = MockConversionService(results: results, gate: gate)
        let controller = ConversionQueueController(conversionService: service)

        let task = Task {
            await controller.enqueue(droppedURLs: [testURL("batch")], format: .heic, quality: 0.85, recompressIfSameFormat: false)
        }

        await waitUntil { controller.state.processedImages == 1 }
        #expect(controller.state.isProcessing)
        #expect(controller.state.activityLog == [results[0]])
        #expect(controller.state.totalImages == 2)
        #expect(controller.state.summary == ConversionSummary(converted: 1, skipped: 0, failed: 0))

        await gate.releaseOne()
        await task.value

        #expect(controller.state.isProcessing == false)
        #expect(controller.state.activityLog == results)
        #expect(controller.state.processedImages == 2)
        #expect(controller.state.summary == ConversionSummary(converted: 1, skipped: 1, failed: 0))
    }

    @Test
    func enqueueDuringActiveProcessingAppendsAndIncreasesQueueSize() async {
        let gate = ResultGate()
        let service = QueueingMockConversionService(
            queuedResults: [
                [testURL("first.png"), testURL("second.png")]: [
                    .init(sourceURL: testURL("first.png"), destinationURL: testURL("first.heic"), status: .converted, message: "ok", originalSizeBytes: 10_000_000, resultingSizeBytes: 8_000_000),
                    .init(sourceURL: testURL("second.png"), destinationURL: nil, status: .skipped, message: "skip", originalSizeBytes: 5_000_000, resultingSizeBytes: 5_000_000),
                ],
                [testURL("third.png")]: [
                    .init(sourceURL: testURL("third.png"), destinationURL: testURL("third.heic"), status: .converted, message: "ok", originalSizeBytes: 4_000_000, resultingSizeBytes: 3_000_000),
                ],
            ],
            gate: gate
        )
        let controller = ConversionQueueController(conversionService: service)

        let task = Task {
            await controller.enqueue(droppedURLs: [testURL("first.png"), testURL("second.png")], format: .heic, quality: 0.85, recompressIfSameFormat: false)
        }

        await waitUntil { controller.state.processedImages == 1 }
        await controller.enqueue(droppedURLs: [testURL("third.png")], format: .png, quality: 0.4, recompressIfSameFormat: false)

        await waitUntil { controller.state.totalImages == 3 }
        #expect(controller.state.totalImages == 3)
        #expect(controller.state.processedImages == 1)

        await gate.releaseOne()
        await task.value

        #expect(controller.state.isProcessing == false)
        #expect(controller.state.processedImages == 3)
        #expect(controller.state.summary == ConversionSummary(converted: 2, skipped: 1, failed: 0))
    }

    @Test
    func eachBatchUsesFormatAndQualityCapturedAtEnqueueTime() async {
        let gate = ResultGate()
        let service = QueueingMockConversionService(
            queuedResults: [
                [testURL("first.png")]: [
                    .init(sourceURL: testURL("first.png"), destinationURL: testURL("first.heic"), status: .converted, message: "ok", originalSizeBytes: 10, resultingSizeBytes: 8),
                ],
                [testURL("second.png")]: [
                    .init(sourceURL: testURL("second.png"), destinationURL: testURL("second.jpg"), status: .converted, message: "ok", originalSizeBytes: 10, resultingSizeBytes: 9),
                ],
            ],
            gate: gate
        )
        let controller = ConversionQueueController(conversionService: service)

        let task = Task {
            await controller.enqueue(droppedURLs: [testURL("first.png")], format: .heic, quality: 0.85, recompressIfSameFormat: false)
        }

        await waitUntil { controller.state.processedImages == 1 }
        await controller.enqueue(droppedURLs: [testURL("second.png")], format: .jpg, quality: 0.45, recompressIfSameFormat: true)
        await task.value

        #expect(service.convertInvocations == [
            .init(urls: [testURL("first.png")], format: .heic, quality: 0.85, recompressIfSameFormat: false),
            .init(urls: [testURL("second.png")], format: .jpg, quality: 0.45, recompressIfSameFormat: true),
        ])
    }

    @Test
    func cancelStopsActiveTaskAndDropsPendingBatches() async {
        let gate = ResultGate()
        let controller = ConversionQueueController(
            conversionService: QueueingMockConversionService(
                queuedResults: [
                    [testURL("one.png"), testURL("two.png"), testURL("three.png")]: [
                        .init(sourceURL: testURL("one.png"), destinationURL: testURL("one.heic"), status: .converted, message: "ok", originalSizeBytes: 10_000_000, resultingSizeBytes: 8_000_000),
                        .init(sourceURL: testURL("two.png"), destinationURL: nil, status: .skipped, message: "skip", originalSizeBytes: 5_000_000, resultingSizeBytes: 5_000_000),
                        .init(sourceURL: testURL("three.png"), destinationURL: nil, status: .failed, message: "fail", originalSizeBytes: 5_000_000, resultingSizeBytes: 5_000_000),
                    ],
                    [testURL("pending.png")]: [
                        .init(sourceURL: testURL("pending.png"), destinationURL: testURL("pending.heic"), status: .converted, message: "ok", originalSizeBytes: 2_000_000, resultingSizeBytes: 1_000_000),
                    ],
                ],
                gate: gate
            )
        )

        let task = Task {
            await controller.enqueue(droppedURLs: [testURL("one.png"), testURL("two.png"), testURL("three.png")], format: .heic, quality: 0.85, recompressIfSameFormat: false)
        }

        await waitUntil { controller.state.processedImages == 1 }
        await controller.enqueue(droppedURLs: [testURL("pending.png")], format: .png, quality: 0.4, recompressIfSameFormat: false)
        await waitUntil { controller.state.totalImages == 4 }
        controller.cancel()
        await gate.releaseOne()
        await task.value

        #expect(controller.state.isProcessing == false)
        #expect(controller.state.processedImages == 1)
        #expect(controller.state.totalImages == 4)
        #expect(controller.state.summary == ConversionSummary(converted: 1, skipped: 0, failed: 0))
    }

    @Test
    func finalSummaryMatchesEmittedResults() async {
        let results: [ConversionResult] = [
            .init(sourceURL: testURL("a.png"), destinationURL: testURL("a.heic"), status: .converted, message: "ok", originalSizeBytes: 10_000_000, resultingSizeBytes: 8_000_000),
            .init(sourceURL: testURL("b.png"), destinationURL: nil, status: .skipped, message: "skip", originalSizeBytes: 5_000_000, resultingSizeBytes: 5_000_000),
            .init(sourceURL: testURL("c.png"), destinationURL: nil, status: .failed, message: "fail", originalSizeBytes: 5_000_000, resultingSizeBytes: 5_000_000),
        ]
        let controller = ConversionQueueController(conversionService: MockConversionService(results: results))

        await controller.enqueue(droppedURLs: [testURL("batch")], format: .heic, quality: 0.85, recompressIfSameFormat: false)

        #expect(controller.state.isProcessing == false)
        #expect(controller.state.processedImages == controller.state.totalImages)
        #expect(controller.state.summary == ConversionSummary(converted: 1, skipped: 1, failed: 1))
        #expect(controller.state.originalBatchSizeBytes == 20_000_000)
        #expect(controller.state.currentBatchSizeBytes == 18_000_000)
    }

    @Test
    func firstChunkCanProcessBeforeDiscoveryFinishes() async {
        let discoveryGate = ResultGate()
        let service = StreamingDiscoveryMockConversionService(
            firstChunk: [testURL("first.png")],
            secondChunk: [testURL("second.png")],
            discoveryGate: discoveryGate
        )
        let controller = ConversionQueueController(conversionService: service)

        let task = Task {
            await controller.enqueue(droppedURLs: [testURL("folder")], format: .heic, quality: 0.85, recompressIfSameFormat: false)
        }

        await waitUntil { controller.state.processedImages == 1 }
        #expect(controller.state.totalImages == 1)
        #expect(controller.state.summary == ConversionSummary(converted: 1, skipped: 0, failed: 0))

        await discoveryGate.releaseOne()
        await waitUntil { controller.state.totalImages == 2 }
        await task.value

        #expect(controller.state.isProcessing == false)
        #expect(controller.state.processedImages == 2)
        #expect(controller.state.summary == ConversionSummary(converted: 2, skipped: 0, failed: 0))
    }

    @Test
    func rapidPerFileResultsAreCoalescedIntoFewerPublishedUpdates() async {
        let results = (1 ... 6).map { index in
            ConversionResult(
                sourceURL: testURL("image-\(index).png"),
                destinationURL: testURL("image-\(index).heic"),
                status: .converted,
                message: "ok",
                originalSizeBytes: 10,
                resultingSizeBytes: 8
            )
        }
        let service = MockConversionService(results: results)
        let controller = ConversionQueueController(
            conversionService: service,
            publishThrottleNanoseconds: 200_000_000
        )
        let observer = StateObserver()
        controller.onStateChange = { state in
            observer.record(state)
        }

        await controller.enqueue(droppedURLs: [testURL("batch")], format: .heic, quality: 0.85, recompressIfSameFormat: false)

        let snapshots = observer.snapshots
        #expect(snapshots.count < results.count)
        #expect(snapshots.last == controller.state)
        #expect(controller.state.processedImages == results.count)
    }

    @Test
    func rapidDiscoveryChunksAreCoalescedIntoFewerPublishedUpdates() async {
        let chunks = [
            [testURL("one.png")],
            [testURL("two.png")],
            [testURL("three.png")],
            [testURL("four.png")],
        ]
        let service = MultiChunkDiscoveryMockConversionService(chunks: chunks)
        let controller = ConversionQueueController(
            conversionService: service,
            publishThrottleNanoseconds: 200_000_000
        )
        let observer = StateObserver()
        controller.onStateChange = { state in
            observer.record(state)
        }

        await controller.enqueue(droppedURLs: [testURL("folder")], format: .heic, quality: 0.85, recompressIfSameFormat: false)

        let snapshots = observer.snapshots
        let publishedTotals = Set(snapshots.map(\.totalImages))
        #expect(publishedTotals.count < chunks.count + 1)
        #expect(controller.state.totalImages == 4)
        #expect(controller.state.processedImages == 4)
    }

    @Test
    func cancelFlushesLatestVisibleStateWithoutWaitingForThrottleWindow() async {
        let results: [ConversionResult] = [
            .init(sourceURL: testURL("one.png"), destinationURL: testURL("one.heic"), status: .converted, message: "ok", originalSizeBytes: 10, resultingSizeBytes: 8),
            .init(sourceURL: testURL("two.png"), destinationURL: testURL("two.heic"), status: .converted, message: "ok", originalSizeBytes: 10, resultingSizeBytes: 8),
        ]
        let service = MockConversionService(
            results: results,
            delayBetweenResultsNanoseconds: 5_000_000_000
        )
        let controller = ConversionQueueController(
            conversionService: service,
            publishThrottleNanoseconds: 5_000_000_000
        )

        let task = Task {
            await controller.enqueue(droppedURLs: [testURL("batch")], format: .heic, quality: 0.85, recompressIfSameFormat: false)
        }

        await waitUntil { controller.state.isProcessing }
        try? await Task.sleep(nanoseconds: 50_000_000)
        controller.cancel()

        #expect(controller.state.isProcessing == false)
        await waitUntil(timeoutNanoseconds: 500_000_000) { controller.state.processedImages == 1 }
        #expect(controller.state.processedImages == 1)

        await task.value
        #expect(controller.state.isProcessing == false)
    }

    @Test
    func videoDropsAreIgnoredBeforeTheyReachConversionService() async {
        let service = RecordingConversionService()
        let controller = ConversionQueueController(conversionService: service)

        await controller.enqueue(droppedURLs: [testURL("clip.mp4")], format: .heic, quality: 0.85, recompressIfSameFormat: false)

        #expect(service.expandedURLs.isEmpty)
        #expect(controller.state == QueueStateSnapshot())
    }
}

@MainActor
private final class StateObserver {
    private(set) var snapshots: [QueueStateSnapshot] = []

    func record(_ state: QueueStateSnapshot) {
        snapshots.append(state)
    }
}

private final class RecordingConversionService: ImageConversionServing, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var expandedURLs: [URL] = []

    func expandDroppedItems(_ urls: [URL]) -> [URL] {
        lock.lock()
        expandedURLs = urls
        lock.unlock()
        return []
    }

    func fileSizes(for urls: [URL]) -> [String: Int64] {
        [:]
    }

    func convert(
        urls: [URL],
        format: OutputFormat,
        quality: Double,
        recompressIfSameFormat: Bool,
        onEachResult: @escaping @Sendable (ConversionResult) async -> Void
    ) async -> ConversionSummary {
        ConversionSummary()
    }
}

private final class StreamingDiscoveryMockConversionService: ImageConversionServing, @unchecked Sendable {
    let firstChunk: [URL]
    let secondChunk: [URL]
    let discoveryGate: ResultGate

    init(firstChunk: [URL], secondChunk: [URL], discoveryGate: ResultGate) {
        self.firstChunk = firstChunk
        self.secondChunk = secondChunk
        self.discoveryGate = discoveryGate
    }

    func expandDroppedItems(_ urls: [URL]) -> [URL] {
        firstChunk + secondChunk
    }

    func discoverDroppedItems(
        _ urls: [URL],
        onChunk: @escaping @Sendable ([URL]) async -> Void
    ) async {
        await onChunk(firstChunk)
        await discoveryGate.wait()
        await onChunk(secondChunk)
    }

    func fileSizes(for urls: [URL]) -> [String: Int64] {
        [:]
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
            await onEachResult(.init(
                sourceURL: url,
                destinationURL: url.deletingPathExtension().appendingPathExtension(format.fileExtension),
                status: .converted,
                message: "ok",
                originalSizeBytes: 10,
                resultingSizeBytes: 8
            ))
            summary.converted += 1
        }

        return summary
    }
}

private final class MultiChunkDiscoveryMockConversionService: ImageConversionServing, @unchecked Sendable {
    let chunks: [[URL]]

    init(chunks: [[URL]]) {
        self.chunks = chunks
    }

    func expandDroppedItems(_ urls: [URL]) -> [URL] {
        chunks.flatMap { $0 }
    }

    func discoverDroppedItems(
        _ urls: [URL],
        onChunk: @escaping @Sendable ([URL]) async -> Void
    ) async {
        for chunk in chunks {
            await onChunk(chunk)
        }
    }

    func fileSizes(for urls: [URL]) -> [String: Int64] {
        [:]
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
            await onEachResult(.init(
                sourceURL: url,
                destinationURL: url.deletingPathExtension().appendingPathExtension(format.fileExtension),
                status: .converted,
                message: "ok",
                originalSizeBytes: 10,
                resultingSizeBytes: 8
            ))
            summary.converted += 1
        }

        return summary
    }
}

private final class QueueingMockConversionService: ImageConversionServing, @unchecked Sendable {
    private let queuedResults: [BatchKey: [ConversionResult]]
    private let gate: ResultGate?
    private(set) var convertInvocations: [ConvertInvocation] = []

    init(queuedResults: [[URL]: [ConversionResult]], gate: ResultGate? = nil) {
        self.queuedResults = Dictionary(uniqueKeysWithValues: queuedResults.map { (BatchKey(urls: $0.key), $0.value) })
        self.gate = gate
    }

    func expandDroppedItems(_ urls: [URL]) -> [URL] {
        urls
    }

    func fileSizes(for urls: [URL]) -> [String: Int64] {
        let key = BatchKey(urls: urls)
        let results = queuedResults[key] ?? []
        return results.reduce(into: [String: Int64]()) { sizes, result in
            sizes[result.sourceURL.standardizedFileURL.path] = result.originalSizeBytes
        }
    }

    func convert(
        urls: [URL],
        format: OutputFormat,
        quality: Double,
        recompressIfSameFormat: Bool,
        onEachResult: @escaping @Sendable (ConversionResult) async -> Void
    ) async -> ConversionSummary {
        convertInvocations.append(.init(
            urls: urls,
            format: format,
            quality: quality,
            recompressIfSameFormat: recompressIfSameFormat
        ))

        let key = BatchKey(urls: urls)
        let results = queuedResults[key] ?? []
        var summary = ConversionSummary()

        for (index, result) in results.enumerated() {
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

            if index < results.count - 1 {
                await gate?.wait()
            }
        }

        return summary
    }
}

private struct BatchKey: Hashable {
    let paths: [String]

    init(urls: [URL]) {
        self.paths = urls.map { $0.standardizedFileURL.path }
    }
}

private struct ConvertInvocation: Equatable {
    let urls: [URL]
    let format: OutputFormat
    let quality: Double
    let recompressIfSameFormat: Bool
}

private struct MockConversionService: ImageConversionServing {
    let results: [ConversionResult]
    var gate: ResultGate?
    var delayBetweenResultsNanoseconds: UInt64?

    func expandDroppedItems(_ urls: [URL]) -> [URL] {
        Array(results.map(\.sourceURL))
    }

    func fileSizes(for urls: [URL]) -> [String: Int64] {
        results.reduce(into: [String: Int64]()) { sizes, result in
            sizes[result.sourceURL.standardizedFileURL.path] = result.originalSizeBytes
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

        for (index, result) in results.enumerated() {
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

            if index < results.count - 1 {
                await gate?.wait()
                if let delayBetweenResultsNanoseconds {
                    try? await Task.sleep(nanoseconds: delayBetweenResultsNanoseconds)
                }
            }
        }

        return summary
    }
}
