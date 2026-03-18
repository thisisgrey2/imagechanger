import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("ImageChanger")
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
            SummaryBadge(title: "Converted", count: viewModel.summary.converted, tint: .green)
            SummaryBadge(title: "Skipped", count: viewModel.summary.skipped, tint: .orange)
            SummaryBadge(title: "Failed", count: viewModel.summary.failed, tint: .red)
        }
    }

    private var savedSpaceLine: Text {
        guard viewModel.hasSavedSpaceData else {
            return Text("0").font(.callout)
        }

        return Text("Original size ").font(.callout) +
            Text(viewModel.formattedOriginalSizeValue).font(.monoCallout) +
            Text(" MB, Converted size ").font(.callout) +
            Text(viewModel.formattedConvertedSizeValue).font(.monoCallout) +
            Text(" MB. Total savings ").font(.callout) +
            Text(viewModel.formattedSavingsPercentageValue).font(.monoCallout) +
            Text("%").font(.callout)
    }
}

private extension Font {
    static var monoCallout: Font {
        let size = NSFont.preferredFont(forTextStyle: .callout).pointSize
        let monoFont = NSFont(name: "Menlo", size: size) ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        return Font(monoFont)
    }
}

private struct SummaryBadge: View {
    let title: String
    let count: Int
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("\(count)")
                .font(.title3.weight(.semibold))
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(tint.opacity(0.08))
        )
    }
}
