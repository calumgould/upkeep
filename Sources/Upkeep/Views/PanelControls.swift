import SwiftUI

extension View {
    func card() -> some View {
        background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.primary.opacity(0.09)))
    }
}

struct HoverStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .background(
                .primary.opacity(configuration.isPressed ? 0.13 : hovering ? 0.07 : 0),
                in: RoundedRectangle(cornerRadius: 11)
            )
            .onHover { hovering = $0 }
    }
}

struct IconButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
        }
        .buttonStyle(HoverStyle())
        .help(title)
        .accessibilityLabel(title)
    }
}

struct SectionLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .bold))
            .tracking(0.7)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}
