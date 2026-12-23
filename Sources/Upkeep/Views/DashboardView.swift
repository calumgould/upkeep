import SwiftUI

struct DashboardView: View {
    let model: Dashboard
    @Binding var path: [Page]

    var body: some View {
        VStack(spacing: 10) {
            ScheduleCard(model: model)

            if model.busy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(model.running ? "Dry run in progress…" : "Maintenance in progress…")
                    Spacer()
                }
                .font(.callout)
            } else if let message = model.schedule.message {
                Label(message, systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let notice = model.notice {
                HStack {
                    Text(notice).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    IconButton(title: "Dismiss", symbol: "xmark") { model.notice = nil }
                }
            }

            if let live = model.history.liveAlert {
                Button {
                    path.append(.batch(live.id))
                } label: {
                    Label("Live run needs attention · \(live.id)", systemImage: "exclamationmark.triangle")
                }
                .buttonStyle(.link)
            }
        }

        VStack(spacing: 8) {
            HStack(spacing: 10) {
                SectionLabel("Last run")

                if let batch = model.history.latest {
                    RunLabel(batch: batch)
                } else {
                    Text(
                        model.history.unavailable
                            ? "Reports unavailable" : model.refreshing ? "Loading…" : "No reports yet"
                    )
                    .foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .padding(.horizontal, 4)

            ProjectList(batch: model.history.latest, path: $path)
        }

        HStack(spacing: 10) {
            Button {
                path.append(.confirm)
            } label: {
                Label("Start dry run…", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.canRun)
            .help(model.schedule.message ?? "Check the four maintained projects without publishing")

            Button {
                path.append(.history)
            } label: {
                Label("History", systemImage: "clock.arrow.circlepath")
            }
            .keyboardShortcut("y")

            IconButton(title: "Quit Upkeep", symbol: "power") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .controlSize(.large)
    }
}
