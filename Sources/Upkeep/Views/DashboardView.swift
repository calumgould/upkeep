import SwiftUI

struct DashboardView: View {
    let model: Dashboard
    @Binding var path: [Page]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.busy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(model.running ? "Dry run in progress…" : "Maintenance in progress…")
                }
            }

            if let notice = model.notice {
                HStack {
                    Text(notice).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    IconButton(title: "Dismiss dry run notice", symbol: "xmark") { model.notice = nil }
                }
            }

            if let live = model.history.liveAlert {
                Button {
                    path.append(.batch(live.id))
                } label: {
                    Label(
                        "Live run \(live.id) · \(live.summary)",
                        systemImage: live.isRunning ? "clock" : "exclamationmark.triangle"
                    )
                }
                .buttonStyle(.link)
            }

            if let batch = model.history.batchAlert {
                Button {
                    path.append(.batch(batch.id))
                } label: {
                    Label("Batch dry run · \(batch.summary)", systemImage: "exclamationmark.triangle")
                }
                .buttonStyle(.link)
            }

            if model.history.unavailable {
                Label("Upkeep can’t read the reports folder.", systemImage: "exclamationmark.triangle")
            }

            if let batch = model.history.latest {
                Button {
                    path.append(.batch(batch.id))
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(batch.title)
                                .font(.headline).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                        }

                        HStack(spacing: 10) {
                            SectionLabel("Last run")
                            RunLabel(batch: batch)
                        }
                    }
                    .padding(.horizontal, 4)
                }
                .buttonStyle(HoverStyle())
                .help("View all reports for this run")
            } else if !model.projects.isEmpty && !model.history.unavailable {
                Text(model.refreshing ? "Loading…" : "No reports yet").foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)

        VStack(spacing: 8) {
            HStack {
                SectionLabel("Projects")
                Spacer()
                ProjectButton(model: model)
            }
            .padding(.leading, 4)

            if model.preferences == nil {
                Text(ProjectError.invalid.rawValue).fixedSize(horizontal: false, vertical: true)
            } else if model.projects.isEmpty {
                ContentUnavailableView(
                    "No projects",
                    systemImage: "folder",
                    description: Text(
                        "Add a project to this profile. Choose a reports folder in Settings if you have one."
                    )
                )
                .frame(height: 156)
            } else {
                ProjectList(projects: model.projects, history: model.history, path: $path)
            }
        }

        if model.integration != nil { ScheduleCard(model: model) }

        HStack(spacing: 10) {
            if model.integration != nil {
                Button {
                    path.append(.confirm)
                } label: {
                    Label("Batch dry run…", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .disabled(!model.canRun)
                .help(model.dryRunUnavailable ?? "Check the runner’s projects without publishing")
            }

            Button {
                path.append(.history)
            } label: {
                Label("Run history", systemImage: "clock.arrow.circlepath")
            }
            .keyboardShortcut("y")

            if model.integration == nil { Spacer() }

            IconButton(title: "Quit Upkeep", symbol: "power") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .controlSize(.large)
    }
}
