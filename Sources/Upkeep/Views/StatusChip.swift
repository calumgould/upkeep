import SwiftUI

struct Chip: View {
    let title: String
    let symbol: String
    let tint: Color
    var minimumWidth: CGFloat = 0
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .frame(minWidth: minimumWidth)
            .background(tint.opacity(scheme == .dark ? 0.17 : 0.10), in: Capsule())
            .fixedSize()
    }
}

struct StatusChip: View {
    let status: Status
    @Environment(\.colorScheme) private var scheme

    private var symbol: String {
        switch status {
        case .review: "eye.fill"
        case .failed, .blocked: "xmark.circle.fill"
        case .stale, .invalid, .unreadable, .unknown, .deployment: "exclamationmark.triangle.fill"
        case .pullRequest: "arrow.triangle.branch"
        case .running, .deploying: "arrow.triangle.2.circlepath"
        case .waiting, .deferred: "clock.fill"
        case .missing: "minus.circle"
        case .current, .pushed, .ready, .checked: "checkmark.circle.fill"
        }
    }

    private var color: Color {
        if status.isProblem {
            return scheme == .dark
                ? Color(red: 1, green: 0.46, blue: 0.45) : Color(red: 0.78, green: 0.12, blue: 0.16)
        }

        switch status {
        case .review, .waiting, .pullRequest:
            return scheme == .dark ? .orange : Color(red: 0.65, green: 0.35, blue: 0)
        case .deferred, .missing: return .secondary
        case .running, .deploying: return .blue
        default: return .green
        }
    }

    var body: some View { Chip(title: status.rawValue, symbol: symbol, tint: color, minimumWidth: 80) }
}
