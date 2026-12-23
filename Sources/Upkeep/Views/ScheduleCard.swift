import SwiftUI

struct ScheduleCard: View {
    let model: Dashboard

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: model.schedule.isLoaded ? "calendar.badge.clock" : "info.circle")

            if model.schedule.isLoaded {
                Text("Next run")
                Spacer()
                Text(model.nextRun?.formatted(date: .abbreviated, time: .shortened) ?? "Date unavailable")
                    .fontWeight(.medium).foregroundStyle(.primary)
            } else {
                Text(model.schedule.message ?? "Checking the schedule…")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
        .help(model.schedule.message ?? "1 January, 1 April, 1 July and 1 October at 18:00 local time")
    }
}
