import SwiftUI

struct ProjectReview: View {
    let model: Dashboard
    let project: Project
    @Binding var path: [Page]

    var body: some View {
        PanelHeader(path: $path) {
            ProjectButton(model: model, project: project)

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

        if let report = model.latest(for: project), !report.hasProposedChanges {
            MaintenanceRow(report: report) { path.append(.maintenance(report)) }
        }

        if let review = model.changesToReview.first(where: { $0.project == project.id }) {
            ReviewQueue(model: model, reports: [review], path: $path)
        }

        if model.target(for: project) != nil {
            Button("New Preview…") { path.append(.preview(project)) }
                .buttonStyle(.glassProminent)
                .disabled(!model.canStart)
        } else if let preset = project.preset, preset != .local {
            Text("Add a GitHub repository to preview updates.")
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

        if let error = model.editorError { Text(error).font(Typography.detail).foregroundStyle(.red) }
    }
}
