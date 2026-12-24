import SwiftUI

struct RunHistoryView: View {
    let model: Dashboard
    @Binding var path: [Page]

    var body: some View {
        if let issue = model.statusIssue {
            Label(issue, systemImage: "exclamationmark.triangle")
                .fixedSize(horizontal: false, vertical: true)
        }

        if model.reports.isEmpty {
            if !model.refreshing && model.statusIssue == nil {
                Text("No reports yet").foregroundStyle(.secondary).padding(.vertical, 12)
            }
        } else {
            let rows = RowList(items: model.reports) { report in
                MaintenanceRow(report: report) { path.append(.maintenance(report)) }
            }

            ViewThatFits(in: .vertical) {
                rows.fixedSize(horizontal: false, vertical: true)
                ScrollView { rows }
            }
            .frame(maxHeight: 390)
        }

        if let directory = model.profile?.reports {
            Button("Show Reports in Finder", systemImage: "folder") {
                if Project.directory(at: directory.path) != nil {
                    NSWorkspace.shared.activateFileViewerSelecting([directory])
                } else {
                    model.actionError = "Upkeep can’t find the reports folder in this profile."
                }
            }
        }
    }
}

struct MaintenanceRow: View {
    let report: ReportSummary
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(report.title).font(.headline)
                        Spacer()
                        Text(report.timestamp.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(.secondary)
                    }
                    Text(verbatim: "\(report.owner)/\(report.repo)").lineLimit(1).truncationMode(.middle)
                    if report.title == report.outcome.title {
                        Text(verbatim: report.summary).lineLimit(1).foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }
            .padding(10)
        }
        .buttonStyle(HoverStyle())
        .help(report.summary)
    }
}
