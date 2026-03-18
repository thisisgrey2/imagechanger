import Foundation
import Testing
@testable import ImageRenamerApp

@MainActor
struct AppViewModelTests {
    @Test
    func progressUpdatesCountsDuringProcessing() async throws {
        let gate = ResultGate()
        let results: [ConversionResult] = [
            .init(sourceURL: testURL("one.png"), destinationURL: testURL("one.heic"), status: .converted, message: "ok", originalSizeBytes: 10_000_000, resultingSizeBytes: 8_000_000),
            .init(sourceURL: testURL("two.png"), destinationURL: nil, status: .skipped, message: "skip", originalSizeBytes: 5_000_000, resultingSizeBytes: 5_000_000),
            .init(sourceURL: testURL("three.png"), destinationURL: nil, status: .failed, message: "fail", originalSizeBytes: 5_000_000, resultingSizeBytes: 5_000_000),
        ]
        let service = MockConversionService(results: results, gate: gate)
        let viewModel = AppViewModel(conversionService: service)

        let task = Task {
            await viewModel.startConversion(for: [testURL("batch")])
        }

        await waitUntil { viewModel.processedImages == 1 }
        #expect(viewModel.summary.converted == 1)
        #expect(viewModel.summary.skipped == 0)
        #expect(viewModel.summary.failed == 0)
        #expect(viewModel.isProcessing)
        #expect(viewModel.statusText == "Processing images...")
        #expect(viewModel.originalBatchSizeBytes == 10_000_000)
        #expect(viewModel.currentBatchSizeBytes == 8_000_000)

        await gate.releaseOne()
        await waitUntil { viewModel.processedImages == 2 }
        #expect(viewModel.summary.converted == 1)
        #expect(viewModel.summary.skipped == 1)
        #expect(viewModel.summary.failed == 0)

        await gate.releaseOne()
        await task.value

        #expect(viewModel.summary.converted == 1)
        #expect(viewModel.summary.skipped == 1)
        #expect(viewModel.summary.failed == 1)
        #expect(viewModel.processedImages == 3)
        #expect(viewModel.totalImages == 3)
    }

    @Test
    func progressResetsBetweenBatches() async throws {
        let firstService = MockConversionService(results: [
            .init(sourceURL: testURL("first.png"), destinationURL: testURL("first.heic"), status: .converted, message: "ok", originalSizeBytes: 10_000_000, resultingSizeBytes: 8_000_000),
            .init(sourceURL: testURL("second.png"), destinationURL: nil, status: .skipped, message: "skip", originalSizeBytes: 5_000_000, resultingSizeBytes: 5_000_000),
        ])
        let viewModel = AppViewModel(conversionService: firstService)

        await viewModel.startConversion(for: [testURL("batch-one")])

        #expect(viewModel.summary.converted == 1)
        #expect(viewModel.summary.skipped == 1)
        #expect(viewModel.processedImages == 2)
        #expect(viewModel.totalImages == 2)

        let secondService = MockConversionService(results: [
            .init(sourceURL: testURL("third.png"), destinationURL: nil, status: .failed, message: "fail", originalSizeBytes: 4_000_000, resultingSizeBytes: 4_000_000),
        ])
        let secondViewModel = AppViewModel(conversionService: secondService)

        await secondViewModel.startConversion(for: [testURL("batch-two")])

        #expect(secondViewModel.summary.converted == 0)
        #expect(secondViewModel.summary.skipped == 0)
        #expect(secondViewModel.summary.failed == 1)
        #expect(secondViewModel.processedImages == 1)
        #expect(secondViewModel.totalImages == 1)
        #expect(secondViewModel.progressValue == 1)
    }

    @Test
    func finalStateMatchesCompletedSummary() async throws {
        let results: [ConversionResult] = [
            .init(sourceURL: testURL("a.png"), destinationURL: testURL("a.heic"), status: .converted, message: "ok", originalSizeBytes: 10_000_000, resultingSizeBytes: 8_000_000),
            .init(sourceURL: testURL("b.png"), destinationURL: nil, status: .skipped, message: "skip", originalSizeBytes: 5_000_000, resultingSizeBytes: 5_000_000),
            .init(sourceURL: testURL("c.png"), destinationURL: nil, status: .failed, message: "fail", originalSizeBytes: 5_000_000, resultingSizeBytes: 5_000_000),
        ]
        let viewModel = AppViewModel(conversionService: MockConversionService(results: results))

        await viewModel.startConversion(for: [testURL("batch")])

        #expect(viewModel.isProcessing == false)
        #expect(viewModel.processedImages == viewModel.totalImages)
        #expect(viewModel.summary.converted == 1)
        #expect(viewModel.summary.skipped == 1)
        #expect(viewModel.summary.failed == 1)
        #expect(viewModel.statusText == "Finished 3 images.")
        #expect(viewModel.savedSpaceText == "Original size 20.00 MB, Converted size 18.00 MB. Total savings 10%")
    }

    @Test
    func cancellationStopsBatchAndLeavesPartialCounts() async throws {
        let results: [ConversionResult] = [
            .init(sourceURL: testURL("one.png"), destinationURL: testURL("one.heic"), status: .converted, message: "ok", originalSizeBytes: 10_000_000, resultingSizeBytes: 8_000_000),
            .init(sourceURL: testURL("two.png"), destinationURL: nil, status: .skipped, message: "skip", originalSizeBytes: 5_000_000, resultingSizeBytes: 5_000_000),
            .init(sourceURL: testURL("three.png"), destinationURL: nil, status: .failed, message: "fail", originalSizeBytes: 5_000_000, resultingSizeBytes: 5_000_000),
        ]
        let viewModel = AppViewModel(
            conversionService: MockConversionService(results: results, delayBetweenResultsNanoseconds: 1_000_000_000)
        )

        let task = Task {
            await viewModel.startConversion(for: [testURL("cancel-batch")])
        }

        await waitUntil { viewModel.processedImages == 1 }
        viewModel.cancelConversion()
        await task.value

        #expect(viewModel.isProcessing == false)
        #expect(viewModel.processedImages == 1)
        #expect(viewModel.totalImages == 3)
        #expect(viewModel.summary.converted == 1)
        #expect(viewModel.summary.skipped == 0)
        #expect(viewModel.summary.failed == 0)
        #expect(viewModel.statusText == "Cancelled after 1 of 3 images.")
        #expect(viewModel.savedSpaceText == "Original size 10.00 MB, Converted size 8.00 MB. Total savings 20%")
    }

    @Test
    func idleProgressStartsEmpty() {
        let viewModel = AppViewModel(conversionService: MockConversionService(results: []))

        #expect(viewModel.processedImages == 0)
        #expect(viewModel.totalImages == 0)
        #expect(viewModel.progressValue == 0)
        #expect(viewModel.savedSpaceText == "0")
    }

    @Test
    func savedSpaceRecalculatesPerCompletedImage() async throws {
        let gate = ResultGate()
        let results: [ConversionResult] = [
            .init(sourceURL: testURL("first.png"), destinationURL: testURL("first.heic"), status: .converted, message: "ok", originalSizeBytes: 10_000_000, resultingSizeBytes: 8_000_000),
            .init(sourceURL: testURL("second.png"), destinationURL: testURL("second.heic"), status: .converted, message: "ok", originalSizeBytes: 10_000_000, resultingSizeBytes: 6_000_000),
        ]
        let viewModel = AppViewModel(conversionService: MockConversionService(results: results, gate: gate))

        let task = Task {
            await viewModel.startConversion(for: [testURL("batch")])
        }

        await waitUntil { viewModel.processedImages == 1 }
        #expect(viewModel.savedSpaceText == "Original size 10.00 MB, Converted size 8.00 MB. Total savings 20%")

        await gate.releaseOne()
        await task.value

        #expect(viewModel.savedSpaceText == "Original size 20.00 MB, Converted size 14.00 MB. Total savings 30%")
    }

    @Test
    func savedSpaceCorrectsZeroEstimatedSizesFromPreflight() async throws {
        let results: [ConversionResult] = [
            .init(sourceURL: testURL("icloud.png"), destinationURL: testURL("icloud.heic"), status: .converted, message: "ok", originalSizeBytes: 10_000_000, resultingSizeBytes: 8_000_000),
        ]
        let preflightSizes: [String: Int64] = [testURL("icloud.png").standardizedFileURL.path: 0]
        let viewModel = AppViewModel(conversionService: MockConversionService(results: results, preflightSizes: preflightSizes))

        await viewModel.startConversion(for: [testURL("icloud.png")])

        #expect(viewModel.originalBatchSizeBytes == 10_000_000)
        #expect(viewModel.currentBatchSizeBytes == 8_000_000)
        #expect(viewModel.savedSpaceText == "Original size 10.00 MB, Converted size 8.00 MB. Total savings 20%")
    }
}

private func testURL(_ name: String) -> URL {
    URL(fileURLWithPath: "/tmp/\(name)")
}

private func waitUntil(
    timeoutNanoseconds: UInt64 = 2_000_000_000,
    condition: @escaping @MainActor () -> Bool
) async {
    let start = ContinuousClock.now
    while await !condition() {
        if start.duration(to: ContinuousClock.now) > .nanoseconds(Int64(timeoutNanoseconds)) {
            Issue.record("Timed out waiting for condition.")
            return
        }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
}

private actor ResultGate {
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func releaseOne() {
        guard !waiters.isEmpty else { return }
        let continuation = waiters.removeFirst()
        continuation.resume()
    }
}

private struct MockConversionService: ImageConversionServing {
    let results: [ConversionResult]
    var gate: ResultGate?
    var delayBetweenResultsNanoseconds: UInt64?
    var preflightSizes: [String: Int64]?

    func expandDroppedItems(_ urls: [URL]) -> [URL] {
        Array(results.map(\.sourceURL))
    }

    func totalFileSize(of urls: [URL]) -> Int64 {
        fileSizes(for: urls).values.reduce(0, +)
    }

    func fileSizes(for urls: [URL]) -> [String: Int64] {
        if let preflightSizes {
            return preflightSizes
        }

        return results.reduce(into: [String: Int64]()) { sizes, result in
            sizes[result.sourceURL.standardizedFileURL.path] = result.originalSizeBytes
        }
    }

    func convert(
        urls: [URL],
        format: OutputFormat,
        quality: Double,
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
