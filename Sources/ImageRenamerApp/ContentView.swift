import AppKit
import SwiftUI

struct ContentView: View {
    @State private var isActivityLogExpanded = false
    @StateObject private var viewModel = AppViewModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            controlPanel
            DropZoneView(viewModel: viewModel)
            summaryPanel
            activityLog
        }
        .padding(20)
        .dismissalConfirmationDialog("Stop conversion and close this window?", shouldPresent: viewModel.isProcessing) {
            Button("Stop and Close", role: .destructive) { viewModel.cancelConversion() }
            Button("Keep Converting", role: .cancel) {}
        } message: {
            Text("Completed conversions will be kept. Other windows will continue working.")
        }
        .alert("Files already in use", isPresented: $viewModel.showConflict) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("This drop overlaps an active folder, input or output. Nothing was added. Try again when the other conversion finishes.")
        }
    }

    private var controlPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Convert to", selection: $viewModel.selectedFormat) {
                ForEach(OutputFormat.availableCases) { format in
                    Text(format.displayName).tag(format)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 380)

            HStack(spacing: 12) {
                Text("Quality")
                    .foregroundStyle(.secondary)

                Slider(value: $viewModel.quality, in: 0.4 ... 1.0, step: 0.05)
                    .disabled(!viewModel.selectedFormat.supportsQuality || viewModel.isProcessing)

                Text("\(Int(viewModel.quality * 100))%")
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
                    .foregroundStyle(viewModel.selectedFormat.supportsQuality ? .primary : .secondary)
            }

            Toggle("Recompress files", isOn: $viewModel.recompressFiles)
                .toggleStyle(.checkbox)
                .disabled(viewModel.isProcessing)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    ProgressView(value: viewModel.progressValue)
                        .progressViewStyle(.linear)
                        .frame(maxWidth: .infinity)

                    Button("Cancel") {
                        viewModel.cancelConversion()
                    }
                    .buttonStyle(.bordered)
                    .disabled(!viewModel.isProcessing)
                }

                Text("\(viewModel.processedImages) / \(viewModel.totalImages)")
                    .font(.caption.monospaced())
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Saved space")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)

                savedSpaceLine
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var summaryPanel: some View {
        HStack(spacing: 8) {
            SummaryBadge(title: "Converted", count: viewModel.summary.converted, style: convertedBadgeStyle)
            SummaryBadge(title: "Queued", count: viewModel.queuedImages, style: neutralBadgeStyle)
            SummaryBadge(title: "Skipped", count: viewModel.summary.skipped, style: neutralBadgeStyle)
            SummaryBadge(title: "Failed", count: viewModel.summary.failed, style: failedBadgeStyle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var activityLog: some View {
        DisclosureGroup(isExpanded: $isActivityLogExpanded) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if viewModel.activityLog.isEmpty {
                        Text("No files processed yet.")
                    }

                    ForEach(viewModel.activityLog.reversed()) { result in
                        Text(verbatim: "[\(result.status.rawValue.uppercased())]  \(result.sourceURL.lastPathComponent)  \(result.sourceURL.deletingLastPathComponent().path)  \(result.message)")
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 10)
                .padding(.vertical, 6)
            }
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .frame(height: 160)
        } label: {
            Text("Activity log")
                .font(.body.bold().monospaced())
        }
    }

    private var savedSpaceLine: Text {
        guard let savedSpaceSummary = viewModel.savedSpaceSummary else {
            return Text("0").font(.callout.monospaced())
        }

        return Text("Original size \(valueText(savedSpaceSummary.originalSizeText)), Converted size \(valueText(savedSpaceSummary.convertedSizeText)). Total savings \(valueText(savedSpaceSummary.savingsPercentText))% (\(valueText(savedSpaceSummary.savingsSizeText)))")
            .font(.callout.monospaced())
    }

    private var neutralBadgeBackground: Color {
        Color(nsColor: .secondaryLabelColor).opacity(0.10)
    }

    private var neutralBadgeForeground: Color {
        Color(nsColor: .secondaryLabelColor)
    }

    private var neutralBadgeStyle: SummaryBadgeStyle {
        SummaryBadgeStyle(
            backgroundColor: neutralBadgeBackground,
            foregroundColor: neutralBadgeForeground
        )
    }

    private var convertedBadgeStyle: SummaryBadgeStyle {
        SummaryBadgeStyle(
            backgroundColor: Color(nsColor: .systemGreen).opacity(0.14),
            foregroundColor: Color(nsColor: .systemGreen)
        )
    }

    private var failedBadgeStyle: SummaryBadgeStyle {
        guard viewModel.shouldHighlightFailedSummary else {
            return neutralBadgeStyle
        }

        return SummaryBadgeStyle(
            backgroundColor: Color(nsColor: .systemRed).opacity(0.12),
            foregroundColor: Color(nsColor: .systemRed)
        )
    }

    private func valueText(_ value: String) -> Text {
        Text(value).monospacedDigit()
    }
}

private struct SummaryBadge: View {
    let title: String
    let count: Int
    let style: SummaryBadgeStyle

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.body.weight(.semibold).monospaced())
                .foregroundStyle(style.foregroundColor)

            Text("\(count)")
                .font(.body.weight(.semibold).monospaced())
                .monospacedDigit()
                .foregroundStyle(style.foregroundColor)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            Capsule(style: .continuous)
                .fill(style.backgroundColor)
        )
    }
}

private struct SummaryBadgeStyle {
    let backgroundColor: Color
    let foregroundColor: Color
}
