import SwiftUI

struct RunHistoryView: View {
    let model: Dashboard
    @Binding var path: [Page]

    var body: some View {
        PanelHeader(path: $path) {
            if let directory = model.profile?.reports {
                OpenFolderButton(title: "Open Reports Folder", folder: directory, model: model)
                    .panelIcon("Open Reports Folder")
                RefreshReportsButton(model: model)
            }
        }

        if let issue = model.statusIssue {
            Label(issue, systemImage: "exclamationmark.triangle")
                .fixedSize(horizontal: false, vertical: true)
        }

        if model.reports.isEmpty {
            if model.statusIssue == nil {
                Text(model.refreshing ? "Refreshing reports…" : "No reports yet")
                    .foregroundStyle(.secondary).panelStatus()
            }
        } else {
            let rows = RowList(items: model.reports) { report in
                MaintenanceRow(report: report) { path.append(.maintenance(report)) }
            }

            ViewThatFits(in: .vertical) {
                rows.fixedSize(horizontal: false, vertical: true)
                ScrollView { rows }
            }
            .frame(maxHeight: Dimens.Layout.historyMaxHeight)
        }
    }
}

struct ValidationLabel: View {
    let report: ReportSummary

    private var color: Color {
        switch report.validationStatus ?? .notValidated {
        case .passed: .green
        case .failed: .red
        case .notValidated: .secondary
        }
    }

    var body: some View {
        Text(report.validationTitle).font(Typography.detail).foregroundStyle(color)
    }
}

struct MaintenanceRow: View {
    let report: ReportSummary
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack {
                VStack(alignment: .leading, spacing: Dimens.Spacing.compact) {
                    HStack {
                        Text(report.title).font(Typography.heading)
                        Spacer()
                        Text(report.timestamp.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(.secondary)
                    }
                    Text(verbatim: "\(report.owner)/\(report.repo)").lineLimit(1).truncationMode(.middle)
                    if report.hasProposedChanges {
                        ValidationLabel(report: report)
                    } else if report.title == report.outcome.title {
                        Text(verbatim: report.summary).lineLimit(1).foregroundStyle(.secondary)
                    }
                }
                .font(Typography.detail)
                Image(systemName: "chevron.right").font(Typography.disclosure).foregroundStyle(.tertiary)
            }
            .padding(Dimens.Spacing.row)
        }
        .buttonStyle(HoverStyle())
        .help(report.summary)
    }
}
