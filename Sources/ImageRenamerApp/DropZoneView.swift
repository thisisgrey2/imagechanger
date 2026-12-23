import SwiftUI

struct DropZoneView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(viewModel.isTargeted ? Color.accentColor.opacity(0.16) : Color(nsColor: .controlBackgroundColor))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(
                        viewModel.isTargeted ? Color.accentColor : Color.secondary.opacity(0.35),
                        style: StrokeStyle(lineWidth: viewModel.isTargeted ? 2.5 : 1.5, dash: [10, 8])
                    )
            }
            .overlay {
                VStack(spacing: 10) {
                    Text("Drop folders or image files")
                        .font(.title3.weight(.semibold))

                    Text("Files are converted in place. Originals go to Trash only after a successful conversion.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
                .padding(24)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 170, idealHeight: 170, maxHeight: .infinity)
            .onDrop(of: viewModel.dropTypes, isTargeted: $viewModel.isTargeted) { providers in
                viewModel.handleDrop(providers: providers)
            }
    }
}
