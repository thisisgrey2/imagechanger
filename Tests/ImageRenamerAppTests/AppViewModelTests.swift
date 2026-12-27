import Foundation
import Testing
@testable import ImageRenamerApp

@MainActor
struct AppViewModelTests {
    @Test
    func startConversionForwardsCurrentFormatAndQualityToQueueController() async {
        let controller = MockQueueController()
        let viewModel = AppViewModel(queueController: controller)
        viewModel.selectedFormat = .jpg
        viewModel.quality = 0.65
        viewModel.recompressFiles = true

        await viewModel.startConversion(for: [testURL("one.png"), testURL("two.png")])

        #expect(controller.enqueuedDrops == [[testURL("one.png"), testURL("two.png")]])
        #expect(controller.enqueuedFormats == [.jpg])
        #expect(controller.enqueuedQualities == [0.65])
        #expect(controller.enqueuedRecompressFlags == [true])
    }

    @Test
    func viewModelMapsQueueStateUpdatesToPublishedState() {
        let controller = MockQueueController()
        let viewModel = AppViewModel(queueController: controller)
        let state = QueueStateSnapshot(
            isProcessing: true,
            totalImages: 4,
            processedImages: 2,
            originalBatchSizeBytes: 10_000_000,
            currentBatchSizeBytes: 8_000_000,
            summary: ConversionSummary(converted: 1, skipped: 1, failed: 0)
        )

        controller.push(state: state)

        #expect(viewModel.isProcessing == true)
        #expect(viewModel.totalImages == 4)
        #expect(viewModel.processedImages == 2)
        #expect(viewModel.queuedImages == 2)
        #expect(viewModel.summary == ConversionSummary(converted: 1, skipped: 1, failed: 0))
        #expect(viewModel.savedSpaceSummary == SavedSpaceSummary(
            originalSizeText: "10.00 MB",
            convertedSizeText: "8.00 MB",
            savingsPercentText: "20",
            savingsSizeText: "2.00 MB"
        ))
    }

    @Test
    func savedSpaceSummaryUsesWholeMegabytesBetweenTwoHundredMegabytesAndOneGigabyte() {
        let controller = MockQueueController()
        let viewModel = AppViewModel(queueController: controller)
        let state = QueueStateSnapshot(
            isProcessing: true,
            totalImages: 4,
            processedImages: 2,
            originalBatchSizeBytes: 700_000_000,
            currentBatchSizeBytes: 650_000_000,
            summary: ConversionSummary(converted: 1, skipped: 1, failed: 0)
        )

        controller.push(state: state)

        #expect(viewModel.savedSpaceSummary == SavedSpaceSummary(
            originalSizeText: "700 MB",
            convertedSizeText: "650 MB",
            savingsPercentText: "7",
            savingsSizeText: "50.00 MB"
        ))
    }

    @Test
    func savedSpaceSummaryUsesGigabytesAboveOneGigabyte() {
        let controller = MockQueueController()
        let viewModel = AppViewModel(queueController: controller)
        let state = QueueStateSnapshot(
            isProcessing: true,
            totalImages: 4,
            processedImages: 2,
            originalBatchSizeBytes: 1_500_000_000,
            currentBatchSizeBytes: 1_250_000_000,
            summary: ConversionSummary(converted: 1, skipped: 1, failed: 0)
        )

        controller.push(state: state)

        #expect(viewModel.savedSpaceSummary == SavedSpaceSummary(
            originalSizeText: "1.50 GB",
            convertedSizeText: "1.25 GB",
            savingsPercentText: "17",
            savingsSizeText: "250 MB"
        ))
    }

    @Test
    func cancelConversionCallsQueueController() {
        let controller = MockQueueController()
        let viewModel = AppViewModel(queueController: controller)

        viewModel.cancelConversion()

        #expect(controller.cancelCallCount == 1)
    }
}

@MainActor
private final class MockQueueController: ConversionQueueControlling {
    var onConflict: (() -> Void)?
    var state = QueueStateSnapshot()
    var onStateChange: ((QueueStateSnapshot) -> Void)?

    private(set) var enqueuedDrops: [[URL]] = []
    private(set) var enqueuedFormats: [OutputFormat] = []
    private(set) var enqueuedQualities: [Double] = []
    private(set) var enqueuedRecompressFlags: [Bool] = []
    private(set) var cancelCallCount = 0

    func enqueue(droppedURLs: [URL], format: OutputFormat, quality: Double, recompressIfSameFormat: Bool) async {
        enqueuedDrops.append(droppedURLs)
        enqueuedFormats.append(format)
        enqueuedQualities.append(quality)
        enqueuedRecompressFlags.append(recompressIfSameFormat)
    }

    func cancel() {
        cancelCallCount += 1
    }

    func push(state: QueueStateSnapshot) {
        self.state = state
        onStateChange?(state)
    }
}
