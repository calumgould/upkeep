import SwiftUI

extension View {
    func panelIcon(_ title: String) -> some View {
        labelStyle(.iconOnly)
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .controlSize(.large)
            .frame(width: Dimens.Control.iconButton, height: Dimens.Control.iconButton)
            .help(title)
    }

    func panelStatus() -> some View {
        multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: Dimens.Layout.statusHeight)
    }

    func card() -> some View {
        let shape = RoundedRectangle(cornerRadius: Dimens.Radius.card)
        return background(.background.opacity(0.6), in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.09)))
    }
}

struct HoverStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .background(
                .primary.opacity(configuration.isPressed ? 0.13 : hovering ? 0.07 : 0),
                in: RoundedRectangle(cornerRadius: Dimens.Radius.row)
            )
            .onHover { hovering = $0 }
    }
}

struct ActivityIndicator: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        ProgressView()
            .controlSize(.small)
            .accessibilityLabel(title)
            .help(title)
    }
}

struct OpenFolderButton: View {
    let title: String
    let folder: URL
    let model: Dashboard

    var body: some View {
        Button(title, systemImage: "folder") {
            guard let directory = Project.directory(at: folder.path), NSWorkspace.shared.open(directory) else {
                model.actionError = "Upkeep can’t open this folder. Check its location and permissions."
                return
            }

            model.actionError = nil
        }
    }
}

struct IconButton: View {
    let title: String
    let symbol: String
    var progress: String?
    let action: () -> Void

    var body: some View {
        if let progress {
            ActivityIndicator(progress)
                .frame(width: Dimens.Control.iconButton, height: Dimens.Control.iconButton)
                .glassEffect(.regular, in: .circle)
        } else {
            Button(title, systemImage: symbol, action: action)
                .panelIcon(title)
        }
    }
}

struct RefreshReportsButton: View {
    let model: Dashboard

    var body: some View {
        IconButton(
            title: "Refresh Reports",
            symbol: "arrow.clockwise",
            progress: model.refreshing ? "Refreshing reports" : nil
        ) {
            Task { await model.refresh() }
        }
        .disabled(!model.canStart)
    }
}

struct SectionLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(Typography.sectionLabel)
            .tracking(Typography.sectionTracking)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}
