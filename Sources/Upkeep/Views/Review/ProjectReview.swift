import SwiftUI

struct ProjectReview: View {
    private enum Tab {
        case checks
        case updates
        case security
    }

    let project: Project
    let batch: Batch?
    @State private var tab = Tab.checks
    @State private var openError: String?

    private var row: ResultRow? { batch?.rows.first { $0.id == project.id } }

    var body: some View {
        if let batch {
            RunLabel(batch: batch)
        }

        if let row, let report = row.report {
            HStack {
                StatusChip(status: row.status)
                Text(decision(for: row, report: report)).font(.callout.weight(.medium))
                Spacer()
            }

            Picker("Report section", selection: $tab) {
                Text("Checks").tag(Tab.checks)
                Text("Updates\(count(report.changes))").tag(Tab.updates)
                Text("Security\(count(report.unresolved))").tag(Tab.security)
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
            .frame(height: 294)
            .id(tab)
        } else {
            ContentUnavailableView(
                row?.status.rawValue ?? "No report",
                systemImage: "doc.text.magnifyingglass",
                description: Text(row?.summary ?? "Reports appear here after the project’s first check.")
            )
            .frame(height: 165)
        }

        VStack(spacing: 7) {
            HStack {
                Button {
                    Task { await openProject() }
                } label: {
                    Label("Open in Zed", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("o")

                Spacer()

                if let file = row?.file {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([file])
                    } label: {
                        Label("Show report", systemImage: "folder")
                    }
                    .help("Reveal the JSON report in Finder")
                }
            }
            .controlSize(.large)

            Text(openError ?? "Zed opens the local project, not the proposed changes.")
                .font(.caption)
                .foregroundStyle(openError == nil ? Color.secondary : .red)
        }
    }

    private func count<T>(_ items: [T]?) -> String {
        items.map { " (\($0.count))" } ?? ""
    }

    private func decision(for row: ResultRow, report: Report) -> String {
        switch row.status {
        case .stale, .unknown, .invalid, .deployment: return row.summary
        default: break
        }

        switch report.outcome {
        case "would open PR": return "Would open a pull request"
        case "would push": return "Would push to main"
        case "opened PR": return "Opened a pull request"
        case "waiting for prerequisites": return "Waiting for the required tools or services"
        default: return report.outcome.prefix(1).uppercased() + report.outcome.dropFirst()
        }
    }

    private func openProject() async {
        openError = nil

        guard let directory = await project.existingDirectory() else {
            openError = "Upkeep can’t find the project folder. Check the path and folder permissions."
            return
        }

        do {
            try await NSWorkspace.shared.open(
                [directory],
                withApplicationAt: URL(filePath: "/Applications/Zed.app"),
                configuration: NSWorkspace.OpenConfiguration()
            )
        } catch {
            openError = "Upkeep couldn’t open this project in Zed."
        }
    }
}
