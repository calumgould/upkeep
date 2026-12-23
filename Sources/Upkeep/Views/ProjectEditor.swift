import SwiftUI
import UniformTypeIdentifiers

struct ProjectButton: View {
    let model: Dashboard
    var project: Project?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button {
            guard model.draft == nil, !model.choosingLocation else { return }

            model.draft = project ?? Project()

            NSApp.activate()
            openWindow(id: "project")
        } label: {
            if project == nil {
                Label("Add Project", systemImage: "plus")
            } else {
                Label("Edit Project", systemImage: "pencil")
            }
        }
        .keyboardShortcut(project == nil ? "n" : "e")
        .disabled(model.preferences == nil || model.draft != nil || model.choosingLocation || model.running)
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

                Text(project.path ?? "No folder linked")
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
            ProjectChecks(model: model, project: $project)

            VStack(alignment: .leading, spacing: 8) {
                Picker("Batch report", selection: $project.reportID) {
                    Text("None").tag(String?.none)

                    ForEach(reportIDs, id: \.self) { id in Text(id).tag(id) }
                }

                Text("Report links and presets don’t change the schedule or publishing permissions.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }

            Divider()

            HStack {
                if !adding {
                    Button("Remove…", role: .destructive) { confirmingRemoval = true }
                }

                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(adding ? "Add Project" : "Save") { commit { try model.save(project) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(
                        project.reportID == nil && project.path == nil && project.otherReports.isEmpty
                            && project.repository == nil
                    )
            }
        }
        .padding(20)
        .frame(width: 456)
        .navigationTitle(adding ? "Add Project" : "Edit Project")
        .alert("Remove this project from Upkeep?", isPresented: $confirmingRemoval) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { commit { try model.remove(project) } }
        } message: {
            Text("This removes the entry and its review notes. Your files, reports and schedule stay the same.")
        }
        .onChange(of: active, initial: true) {
            if active && adding && !prompted && project.path == nil { chooseFolder() }
        }
    }

    private var reportIDs: [String] {
        var ids = model.history.availableIDs

        if let id = project.reportID { ids.insert(id) }

        return ids.sorted()
    }

    private func chooseLogo() {
        guard let window = NSApp.keyWindow, window.canBecomeMain else { return }

        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .svg]
        panel.resolvesAliases = false
        panel.canCreateDirectories = false
        panel.prompt = "Choose Logo"
        panel.message = "Choose a local PNG, JPEG or simple SVG. Upkeep saves a small copy in this profile."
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
        panel.message = "Upkeep can suggest a preset from package.json. It won’t run your local code."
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
