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

        if let preset = project.preset, preset != .local {
            VStack(alignment: .leading, spacing: Dimens.Spacing.related) {
                HStack {
                    Text(preset.title).font(Typography.heading)
                    Spacer()
                    Button("Preview Updates…") { path.append(.preview(project)) }
                        .disabled(!model.canStart || model.target(for: project) == nil)
                }

                if let repository = project.repository {
                    Text("\(repository) · main").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                } else {
                    Text("Add a GitHub repository to preview updates.").foregroundStyle(.secondary)
                }
            }
            .font(Typography.detail)
            .fixedSize(horizontal: false, vertical: true)
            .padding(Dimens.Spacing.medium)
            .card()
        }

        if let report = model.latest(for: project) {
            MaintenanceRow(report: report) { path.append(.maintenance(report)) }
        }

        if let folder = project.path {
            VStack(alignment: .leading, spacing: Dimens.Spacing.small) {
                Label("Local folder", systemImage: "folder").font(Typography.heading)
                Text(folder).lineLimit(2).truncationMode(.middle).help(folder)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Dimens.Spacing.cardInset)
            .card()
        }

        if let error = model.editorError { Text(error).font(Typography.detail).foregroundStyle(.red) }
    }
}
