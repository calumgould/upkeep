import SwiftUI

struct ProjectReview: View {
    private enum Tab {
        case checks
        case updates
        case security
    }

    let model: Dashboard
    let project: Project
    let batch: Batch?
    let check: () -> Void
    @State private var tab = Tab.checks

    private var row: ResultRow? { batch?.row(for: project) }
    private var tracked: Bool { model.projects.contains(project) }

    private var missingReport: String {
        if let row { return row.summary }

        return model.history.unavailable ? "Upkeep can’t read the reports folder." : "No results yet."
    }

    var body: some View {
        if tracked, let preset = project.preset, preset != .local {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(preset.title).font(.headline)
                    Spacer()
                    Button("Check project…", action: check)
                        .disabled(!model.canRun || model.request(for: project) == nil)
                }

                if let reason = model.dryRunUnavailable {
                    Text(reason).foregroundStyle(.secondary)
                } else if let repository = project.repository, let owner = model.integration?.info.owner {
                    Text("\(owner)/\(repository) · main").lineLimit(1).truncationMode(.middle).foregroundStyle(
                        .secondary
                    )
                } else {
                    Text("Edit this project to add a GitHub repository.").foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .card()
        }

        if let batch { RunLabel(batch: batch) }

        if let row, let report = row.report {
            HStack {
                StatusChip(status: row.status)
                Text(decision(for: row, report: report)).font(.callout.weight(.medium))
                Spacer()
            }

            Picker("Report section", selection: $tab) {
                Text("Checks").tag(Tab.checks)
                Text("Updates").tag(Tab.updates)
                Text("Security\(count(report.auditFindings))").tag(Tab.security)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    switch tab {
                    case .checks: ChecksView(report: report)
                    case .updates: UpdatesView(report: report)
                    case .security: SecurityView(report: report)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            .frame(height: 262)
            .id(tab)
        } else if row == nil, project.reportID == nil, let path = project.path {
            VStack(alignment: .leading, spacing: 8) {
                Label("Local folder", systemImage: "folder").font(.headline)
                Text(path).lineLimit(2).truncationMode(.middle).help(path)
                Text("No report linked. Adding this folder doesn’t schedule maintenance.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .card()
        } else {
            ContentUnavailableView(
                row?.status.rawValue ?? "No report",
                systemImage: "doc.text.magnifyingglass",
                description: Text(missingReport)
            )
            .frame(height: 165)
        }

        VStack(spacing: 10) {
            if tracked || row != nil {
                HStack {
                    if let row {
                        let kind = row.report?.preset?.title ?? "Report"
                        Text("\(kind) · \(row.id)").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }

                    Spacer()
                    if tracked { ProjectButton(model: model, project: project) }
                }
            }

            HStack {
                if tracked && project.path != nil {
                    Button {
                        Task { await model.openInEditor(project) }
                    } label: {
                        Label("Open in Editor", systemImage: "arrow.up.right.square")
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("o")
                    .disabled(model.choosingEditor)
                    .help("Open the local folder, not the proposed changes")
                } else if tracked {
                    Text("Edit to link a folder.").font(.callout).foregroundStyle(.secondary)
                }

                Spacer()

                if let file = row?.file {
                    Button {
                        if LocalFile.isRegular(file) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                    } label: {
                        Label("Show report", systemImage: "folder")
                    }
                    .help("Reveal the JSON report in Finder")
                }
            }
            .controlSize(.large)

            if let error = model.editorError { Text(error).font(.callout).foregroundStyle(.red) }
        }
    }

    private func count<T>(_ items: [T]?) -> String {
        items.map { " (\($0.count))" } ?? ""
    }

    private func decision(for row: ResultRow, report: Report) -> String {
        switch row.status {
        case .stale, .unknown, .invalid, .deploying, .deployment: return row.summary
        case .failed where report.single:
            return report.updated?.checks.hasFailures == true ? "Proposal checks failed" : "Baseline checks failed"
        case .failed where report.live && report.pullRequestURL == nil: return "Check the live run on GitHub"
        case .failed where report.outcome == "would push": return "The checks don’t support a push"
        case .blocked: return "The runner stopped this project"
        default: return report.decision
        }
    }
}
