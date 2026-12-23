import SwiftUI

struct ScheduleCard: View {
    let model: Dashboard
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar.badge.clock")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(scheme == .dark ? Color(red: 0.65, green: 0.66, blue: 1) : .indigo)
                .frame(width: 36)

            VStack(alignment: .leading, spacing: 4) {
                SectionLabel(model.schedule.isLoaded ? "Next quarterly run" : "Quarterly due date")
                Text(model.nextRun?.formatted(date: .abbreviated, time: .shortened) ?? "Date unavailable")
                    .font(.system(size: 14, weight: .semibold))
            }

            Spacer(minLength: 0)

            let loaded = model.schedule.isLoaded
            Chip(
                title: model.schedule.rawValue,
                symbol: loaded ? "checkmark.circle.fill" : "info.circle",
                tint: loaded ? (scheme == .dark ? .mint : Color(red: 0, green: 0.46, blue: 0.32)) : .secondary
            )
        }
        .padding(14)
        .background(
            LinearGradient(
                colors: [.indigo.opacity(0.10), .teal.opacity(0.06)],
                startPoint: .leading,
                endPoint: .trailing
            ),
            in: RoundedRectangle(cornerRadius: 15)
        )
        .card()
        .help(model.schedule.message ?? "1 January, 1 April, 1 July and 1 October at 18:00 local time")
    }
}
