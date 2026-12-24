import SwiftUI

struct DashboardView: View {
    let model: Dashboard
    @Binding var path: [Page]

    var body: some View {
        if let issue = model.statusIssue {
            Label(issue, systemImage: "exclamationmark.triangle")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
        } else if let report = model.latestPreview {
            MaintenanceRow(report: report) { path.append(.maintenance(report)) }
        }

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

                ProjectList(model: model, path: $path)
            }
        }
    }
}
