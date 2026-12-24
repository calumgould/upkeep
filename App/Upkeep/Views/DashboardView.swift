import SwiftUI

struct DashboardView: View {
    let model: Dashboard
    @Binding var path: [Page]

    var body: some View {
        PanelHeader(path: $path) {
            ProjectButton(model: model)
            RefreshReportsButton(model: model)
            IconButton(title: "History", symbol: "clock") { path.append(.history) }
            IconButton(title: "Settings", symbol: "gearshape") { path.append(.settings) }
                .disabled(!model.canStart)
        }

        if let issue = model.statusIssue {
            Label(issue, systemImage: "exclamationmark.triangle")
                .font(Typography.detail).fixedSize(horizontal: false, vertical: true)
        } else if let report = model.latestPreview {
            if report.hasProposedChanges {
                proposalCard(report)
            } else {
                MaintenanceRow(report: report) { path.append(.maintenance(report)) }
            }
        }

        if model.projects.isEmpty {
            Text("No projects yet").foregroundStyle(.secondary).panelStatus()
        } else {
            VStack(alignment: .leading, spacing: Dimens.Spacing.small) {
                SectionLabel("Projects").padding(.leading, Dimens.Spacing.compact)
                ProjectList(model: model, path: $path)
            }
        }
    }

    private func proposalCard(_ report: ReportSummary) -> some View {
        let shape = RoundedRectangle(cornerRadius: Dimens.Radius.row)
        return Button {
            path.append(.maintenance(report))
        } label: {
            HStack(spacing: Dimens.Spacing.row) {
                Image(systemName: "plusminus.circle.fill")
                    .font(Typography.appTitle).foregroundStyle(.tint).accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Dimens.Spacing.compact) {
                    HStack {
                        Text("Changes to review").font(Typography.heading)
                        Spacer(minLength: 0)
                        Text(report.timestamp.formatted(date: .abbreviated, time: .shortened))
                            .font(Typography.detail).foregroundStyle(.secondary)
                    }
                    Text(verbatim: "\(report.owner)/\(report.repo)")
                        .font(Typography.detail).lineLimit(1).truncationMode(.middle)
                }

                Image(systemName: "chevron.right").font(Typography.disclosure).foregroundStyle(.tint)
            }
            .padding(Dimens.Spacing.medium)
            .background(.tint.opacity(0.1), in: shape)
            .overlay(shape.strokeBorder(.tint.opacity(0.3)))
        }
        .buttonStyle(HoverStyle())
    }
}
