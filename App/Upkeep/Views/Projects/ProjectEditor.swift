import SwiftUI
import UniformTypeIdentifiers

struct ProjectButton: View {
    let model: Dashboard
    var project: Project?

    var body: some View {
        Button {
            guard model.canStart else { return }

            model.draft = project ?? Project()
        } label: {
            if project == nil {
                Label("Add Project…", systemImage: "plus")
            } else {
                Label("Edit Project…", systemImage: "pencil")
            }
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
    @State private var confirmingRemoval = false
    @State private var prompted = false
    @Environment(\.appearsActive) private var active
    @Environment(\.dismissWindow) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Project folder", systemImage: "folder").font(.headline)
                    Spacer()
                    Button("Choose Folder…", action: chooseFolder)
                }

                Text(project.path ?? "No folder selected")
                    .foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                    .help(project.path ?? "Choose a folder to open this project in your editor.")
            }

            LabeledContent("Name") {
                TextField("Project name", text: $project.name).textFieldStyle(.roundedBorder)
            }

            HStack {
                ProjectIcon(project: project)
                Button(project.logo == nil ? "Choose Logo…" : "Replace Logo…", action: chooseLogo)

                if project.logo != nil {
                    Button("Remove Logo") {
                        project.logo = nil
                        error = nil
                    }
                }
            }

            Divider()
            ProjectChecks(model: model, project: $project, error: $error)

            if model.automation.grants.contains(where: { $0.project == project.id }) {
                Text(
                    "Disable automation before changing the project type or repository, or removing this project."
                )
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
                    .disabled(project.path == nil && project.repository == nil)
            }
        }
        .padding(20)
        .frame(width: 456)
        .navigationTitle(adding ? "Add Project" : "Edit Project")
        .alert("Remove this project from Upkeep?", isPresented: $confirmingRemoval) {
            Button("Cancel", role: .cancel) {}
            Button("Remove Project", role: .destructive) { commit { try model.remove(project) } }
        } message: {
            Text("This also removes your notes. Your files, reports and schedule won’t change.")
        }
        .onChange(of: active, initial: true) {
            if active && adding && !prompted && project.path == nil { chooseFolder() }
        }
    }

    private func chooseLogo() {
        guard let window = NSApp.keyWindow, window.canBecomeMain else { return }

        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .svg]
        panel.resolvesAliases = false
        panel.canCreateDirectories = false
        panel.prompt = "Choose Logo"
        panel.message = "Choose a PNG, JPEG or simple SVG. Upkeep saves a small copy in your profile."
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let file = panel.url else { return }

            do {
                project.logo = try Logo.load(file)
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func chooseFolder() {
        guard let window = NSApp.keyWindow, window.canBecomeMain else { return }

        prompted = true
        let panel = NSOpenPanel()
        panel.resolvesAliases = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.prompt = "Choose Folder"
        panel.message = "Upkeep reads package.json to detect the project type. It doesn’t run your code."
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let folder = panel.url else { return }

            do {
                try project.chooseFolder(folder, adding: adding)
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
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
