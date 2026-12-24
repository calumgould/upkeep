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
            MaintenanceRow(report: report) { path.append(.maintenance(report)) }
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
}
