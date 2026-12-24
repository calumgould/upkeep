import SwiftUI

struct RunHistoryView: View {
    let model: Dashboard
    @Binding var path: [Page]

    private var reports: [ReportSummary] { model.automation.reports }

    var body: some View {
        if model.statusIssue != nil {
            HStack {
                Label(
                    reports.isEmpty ? "Can’t load reports." : "Reports may be out of date.",
                    systemImage: "exclamationmark.triangle"
                )
                .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Try Again") { Task { await model.refresh() } }
                    .disabled(model.refreshing)
            }
        }

        if reports.isEmpty {
            if !model.loadingStatus && model.statusIssue == nil {
                Text("No reports yet").foregroundStyle(.secondary).padding(.vertical, 12)
            }
        } else {
            let rows = RowList(items: reports) { report in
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
                        Text(report.outcome.title).font(.headline)
                        Spacer()
                        Text(report.timestamp.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(.secondary)
                    }
                    Text(verbatim: "\(report.owner)/\(report.repo)").lineLimit(1).truncationMode(.middle)
                    Text(verbatim: report.summary).lineLimit(1).foregroundStyle(.secondary)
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
