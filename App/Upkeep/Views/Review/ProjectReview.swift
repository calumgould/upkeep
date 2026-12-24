import SwiftUI

struct ProjectReview: View {
    let model: Dashboard
    let project: Project
    @Binding var path: [Page]

    var body: some View {
        PanelHeader(path: $path) {
            ProjectButton(model: model, project: project)

            IconButton(title: "Project History", symbol: "clock") { path.append(.projectHistory(project)) }

            if project.path != nil {
                IconButton(
                    title: "Open Local Folder in Editor",
                    symbol: "arrow.up.right.square",
                    progress: model.choosingEditor ? "Opening project" : nil
                ) {
                    Task { await model.openInEditor(project) }
                }
                .keyboardShortcut("o")
                .disabled(!model.canStart)
            }
        }

        if let report = model.latest(for: project),
            !report.hasProposedChanges || report.delivery?.completed == true
        {
            MaintenanceRow(report: report) { path.append(.maintenance(report)) }
        }

        if let review = model.changesToReview.first(where: { $0.project == project.id }) {
            ReportSection(title: "Changes to review", model: model, reports: [review], path: $path)
        }

        if model.runningProjects.contains(project.id) {
            HStack {
                ActivityIndicator("Running").accessibilityHidden(true)
                Text("Running…")
            }
            .frame(minHeight: Dimens.Control.minimumHeight)
        } else if model.target(for: project) != nil {
            Button("New Run…") { path.append(.preview(project)) }
                .buttonStyle(.glassProminent)
                .disabled(!model.canRun(project))

            if model.runLimitReached {
                Text("Two projects are running. Wait for one to finish.")
                    .font(Typography.detail).foregroundStyle(.secondary)
            }
        } else if let preset = project.preset, preset != .local {
            Text("Add a GitHub repository to start a run.")
                .font(Typography.detail).foregroundStyle(.secondary)
        }

        if let folder = project.path {
            OpenFolderButton(
                title: (folder as NSString).abbreviatingWithTildeInPath,
                folder: URL(filePath: folder, directoryHint: .isDirectory),
                model: model
            )
            .buttonStyle(HoverStyle())
            .font(Typography.detail).foregroundStyle(.secondary)
            .lineLimit(1).truncationMode(.middle)
            .accessibilityLabel("Open local folder in Finder: \(folder)")
            .help("Open in Finder: \(folder)")
        }

        if let error = model.runErrors[project.id] { Text(error).font(Typography.detail).foregroundStyle(.red) }

        if let error = model.editorError { Text(error).font(Typography.detail).foregroundStyle(.red) }
    }
}
