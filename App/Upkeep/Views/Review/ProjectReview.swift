import SwiftUI

struct ProjectReview: View {
    let model: Dashboard
    let project: Project
    @Binding var path: [Page]

    var body: some View {
        if let preset = project.preset, preset != .local {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(preset.title).font(.headline)
                    Spacer()
                    Button("Preview Updates…") { path.append(.check(project)) }
                        .disabled(!model.canStart || model.target(for: project) == nil)
                }

                if let repository = project.repository {
                    Text("\(repository) · main").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                } else {
                    Text("Edit this project to add a GitHub repository.").foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .card()
        }

        if let report = model.automation.latest(for: project) {
            MaintenanceRow(report: report) { path.append(.maintenance(report)) }
        }

        if let folder = project.path {
            VStack(alignment: .leading, spacing: 8) {
                Label("Local folder", systemImage: "folder").font(.headline)
                Text(folder).lineLimit(2).truncationMode(.middle).help(folder)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .card()
        }

        HStack {
            if project.path == nil {
                Text("Edit to link a folder.").font(.callout).foregroundStyle(.secondary)
            }

            Spacer()
            ProjectButton(model: model, project: project)

            if project.path != nil {
                if model.choosingEditor { ActivityIndicator("Opening project") }

                Button("Open in Editor", systemImage: "arrow.up.right.square") {
                    Task { await model.openInEditor(project) }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("o")
                .disabled(model.choosingEditor)
                .help("Open the local folder, not the proposed changes")
            }
        }

        if let error = model.editorError { Text(error).font(.callout).foregroundStyle(.red) }
    }
}
