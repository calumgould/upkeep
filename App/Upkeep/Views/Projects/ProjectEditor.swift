import SwiftUI
import UniformTypeIdentifiers

struct ProjectButton: View {
    let model: Dashboard
    var project: Project?

    var body: some View {
        IconButton(
            title: project == nil ? "Add Project…" : "Edit Project…",
            symbol: project == nil ? "plus" : "pencil"
        ) {
            guard model.canStart else { return }

            model.draft = project ?? Project()
        }
        .keyboardShortcut(project == nil ? "n" : "e")
        .disabled(!model.canStart)
    }
}

struct ProjectEditor: View {
    let model: Dashboard
    let adding: Bool
    @State var project: Project
    @State private var error: String?
    @State private var presetChosen = false
    @State private var folderToDetect: URL?
    @State private var choosingFolder = false
    @State private var choosingLogo = false
    @State private var confirmingRemoval = false
    @Environment(\.dismissWindow) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Dimens.Spacing.large) {
            VStack(alignment: .leading, spacing: Dimens.Spacing.small) {
                HStack {
                    Label("Project folder", systemImage: "folder").font(Typography.heading)
                    Spacer()
                    Button("Choose Folder…") { choosingFolder = true }
                        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
                            useSelection(result) {
                                folderToDetect = try project.chooseFolder(
                                    $0,
                                    adding: adding,
                                    presetChosen: presetChosen
                                )
                            }
                        }
                        .fileDialogImportsUnresolvedAliases(true)
                        .fileDialogConfirmationLabel("Choose Folder")
                }

                Text(project.path ?? "No folder selected")
                    .foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                    .help(project.path ?? "Choose a folder to open this project in your editor.")
            }

            ProjectChecks(
                model: model,
                project: $project,
                presetChosen: $presetChosen,
                folderToDetect: $folderToDetect,
                error: $error
            )

            HStack {
                ProjectIcon(project: project)
                Button(project.logo == nil ? "Choose Logo…" : "Replace Logo…") { choosingLogo = true }
                    .fileImporter(isPresented: $choosingLogo, allowedContentTypes: [.png, .jpeg, .svg]) { result in
                        useSelection(result) { project.logo = try Logo.load($0) }
                    }
                    .fileDialogImportsUnresolvedAliases(true)
                    .fileDialogConfirmationLabel("Choose Logo")
                    .fileDialogMessage("PNG, JPEG or static SVG, up to 4 MB")

                if project.logo != nil {
                    Button("Remove Logo") {
                        project.logo = nil
                        error = nil
                    }
                }
            }

            if let preset = project.preset, preset != .local {
                VStack(alignment: .leading, spacing: Dimens.Spacing.small) {
                    SectionLabel("Project notes")
                    PromptField(
                        text: Binding(
                            get: { project.notes ?? "" },
                            set: { project.notes = $0.isEmpty ? nil : $0 }
                        ),
                        label: "Project notes"
                    )
                    Text("Pi receives these notes with the prompt. Don’t include secrets.")
                        .foregroundStyle(.secondary)
                }
            }

            if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }

            Divider()

            HStack {
                if !adding {
                    Button("Remove Project…", role: .destructive) { confirmingRemoval = true }
                }

                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(adding ? "Add Project" : "Save") { commit { try model.save(project) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(
                        folderToDetect != nil || !project.hasSource
                            || project.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
            }
        }
        .padding(Dimens.Spacing.extraLarge)
        .frame(width: Dimens.Layout.editorWidth)
        .navigationTitle(adding ? "Add Project" : "Edit Project")
        .alert("Remove this project from Upkeep?", isPresented: $confirmingRemoval) {
            Button("Cancel", role: .cancel) {}
            Button("Remove Project", role: .destructive) { commit { try model.remove(project) } }
        } message: {
            Text("This also removes your notes. Your files and reports won’t change.")
        }
    }

    private func useSelection(_ result: Result<URL, Error>, apply: (URL) throws -> Void) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            try apply(url)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func commit(_ action: () throws -> Void) {
        guard model.draft?.id == project.id else { return }

        do {
            try action()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
