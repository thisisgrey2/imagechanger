import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Image Changer")
                .font(.system(size: 26, weight: .semibold))

            controlPanel
            DropZoneView(viewModel: viewModel)
            summaryPanel
        }
        .padding(20)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var controlPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Convert to", selection: $viewModel.selectedFormat) {
                ForEach(OutputFormat.allCases) { format in
                    Text(format.displayName).tag(format)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 320)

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
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Saved space")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                savedSpaceLine
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var summaryPanel: some View {
        HStack(spacing: 14) {
            SummaryBadge(
                title: "Converted",
                count: viewModel.summary.converted,
                backgroundColor: Color.green.opacity(0.12),
                labelColor: Color.green.opacity(0.95),
                valueColor: .green
            )
            SummaryBadge(
                title: "Skipped",
                count: viewModel.summary.skipped,
                backgroundColor: neutralBadgeBackground,
                labelColor: neutralBadgeForeground,
                valueColor: neutralBadgeForeground
            )
            SummaryBadge(
                title: "Failed",
                count: viewModel.summary.failed,
                backgroundColor: viewModel.shouldHighlightFailedSummary ? Color.red.opacity(0.08) : neutralBadgeBackground,
                labelColor: viewModel.shouldHighlightFailedSummary ? Color.red.opacity(0.95) : neutralBadgeForeground,
                valueColor: viewModel.shouldHighlightFailedSummary ? .red : neutralBadgeForeground
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var savedSpaceLine: Text {
        guard let savedSpaceSummary = viewModel.savedSpaceSummary else {
            return Text("0").font(.callout)
        }

        return Text("Original size ").font(.callout) +
            Text(savedSpaceSummary.originalSizeText).font(.callout).monospacedDigit() +
            Text(", Converted size ").font(.callout) +
            Text(savedSpaceSummary.convertedSizeText).font(.callout).monospacedDigit() +
            Text(". Total savings ").font(.callout) +
            Text(savedSpaceSummary.savingsPercentText).font(.callout).monospacedDigit() +
            Text("%").font(.callout) +
            Text(" (").font(.callout) +
            Text(savedSpaceSummary.savingsSizeText).font(.callout).monospacedDigit() +
            Text(")").font(.callout)
    }

    private var neutralBadgeBackground: Color {
        Color.secondary.opacity(0.08)
    }

    private var neutralBadgeForeground: Color {
        Color.secondary.opacity(0.9)
    }
}

private struct SummaryBadge: View {
    let title: String
    let count: Int
    let backgroundColor: Color
    let labelColor: Color
    let valueColor: Color

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(labelColor)

            Text("\(count)")
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(valueColor)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(
            Capsule(style: .continuous)
                .fill(backgroundColor)
        )
    }
}
