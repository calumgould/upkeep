import SwiftUI

struct RunHistoryView: View {
    let model: Dashboard
    @Binding var path: [Page]
    var project: Project?
    @State private var projectReports: [ReportSummary]?
    @State private var projectError: String?

    var body: some View {
        let reports = project == nil ? model.reports : projectReports ?? []
        let issue = project == nil ? model.statusIssue : projectError

        PanelHeader(path: $path) {
            if project == nil, let directory = model.profile?.reports {
                OpenFolderButton(title: "Open Reports Folder", folder: directory, model: model)
                    .panelIcon("Open Reports Folder")
            }

            RefreshReportsButton(model: model)
        }
        .task(id: model.refreshing) {
            guard let project, let profile = model.profile, !model.refreshing else { return }

            do {
                let loaded = try await model.service.reports(in: profile, project: project.id)
                guard !Task.isCancelled else { return }

                projectReports = loaded
                projectError = nil
            } catch {
                if !Task.isCancelled { projectError = (error as? ServiceError ?? .response).localizedDescription }
            }
        }

        if let project {
            Text(project.name).font(Typography.heading).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        if let issue {
            Label(issue, systemImage: "exclamationmark.triangle")
                .fixedSize(horizontal: false, vertical: true)
        }

        if reports.isEmpty {
            if issue == nil {
                let loading = model.refreshing || (project != nil && projectReports == nil)
                Text(loading ? "Refreshing reports…" : "No reports yet")
                    .foregroundStyle(.secondary).panelStatus()
            }
        } else {
            let rows = RowList(items: reports) { report in
                MaintenanceRow(report: report, stage: model.publishingStage(for: report)) {
                    path.append(.maintenance(report))
                }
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
    var stage: String?
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack {
                VStack(alignment: .leading, spacing: Dimens.Spacing.compact) {
                    HStack {
                        Text(stage ?? report.title).font(Typography.heading)
                        Spacer()
                        Text(report.timestamp.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text(verbatim: "\(report.owner)/\(report.repo)").lineLimit(1).truncationMode(.middle)
                        if report.outcome != .archived {
                            Spacer()
                            Text(report.effectiveRunMode.title).foregroundStyle(.secondary).fixedSize()
                        }
                    }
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
        .help(stage ?? report.displaySummary)
    }
}
