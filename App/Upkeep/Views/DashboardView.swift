import SwiftUI

struct DashboardView: View {
    let model: Dashboard
    @Binding var path: [Page]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.statusIssue != nil || model.automation.grants.contains(where: { $0.problem != nil }) {
                Button {
                    path.append(.automation)
                } label: {
                    Label(
                        model.statusIssue == nil ? "Check automation" : "Automation status unavailable",
                        systemImage: "exclamationmark.triangle"
                    )
                }
                .buttonStyle(.link)
            }

            if let pending = model.automation.pending.first(where: { $0 != model.latestMaintenance }) {
                Button {
                    path.append(.maintenance(pending))
                } label: {
                    Label("Review updates · \(pending.repo)", systemImage: "eye").lineLimit(1)
                }
                .buttonStyle(.link)
            }

            if let blocked = model.automation.blocked, blocked != model.latestMaintenance {
                Button {
                    path.append(.maintenance(blocked))
                } label: {
                    Label("Blocked · \(blocked.repo)", systemImage: "exclamationmark.triangle").lineLimit(1)
                }
                .buttonStyle(.link)
            }

            if let report = model.latestMaintenance {
                MaintenanceRow(report: report) { path.append(.maintenance(report)) }
            } else if !model.projects.isEmpty && !model.loadingStatus && model.statusIssue == nil {
                Text("No reports yet").foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)

        VStack(spacing: 8) {
            if model.projects.isEmpty {
                Text("No projects yet").font(.headline)
                ProjectButton(model: model).buttonStyle(.borderedProminent)
            } else {
                HStack {
                    SectionLabel("Projects")
                    Spacer()
                    ProjectButton(model: model)
                }
                .padding(.leading, 4)

                ProjectList(projects: model.projects, status: model.automation, path: $path)
            }
        }

        let automation = Button("Automation", systemImage: "calendar.badge.clock") {
            path.append(.automation)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)

        if !model.projects.isEmpty {
            automation.buttonStyle(.borderedProminent)
        } else if !model.automation.grants.isEmpty || model.statusIssue != nil {
            automation
        }
    }
}
