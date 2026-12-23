import SwiftUI

struct ProjectButton: View {
    let model: Dashboard
    var project: Project?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button {
            guard model.draft == nil else { return }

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
        .disabled(model.preferences == nil || model.draft != nil)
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

            VStack(alignment: .leading, spacing: 8) {
                Picker("Report", selection: $project.reportID) {
                    Text("None").tag(String?.none)

                    ForEach(Maintenance.targets, id: \.self) { id in Text(id).tag(id) }
                }

                Text("This link only changes what you see in Upkeep. It doesn’t change the files or the schedule.")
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
                    .disabled((adding || project.reportID == nil) && project.path == nil)
            }
        }
        .padding(20)
        .frame(width: 420)
        .navigationTitle(adding ? "Add Project" : "Edit Project")
        .alert("Remove this project from Upkeep?", isPresented: $confirmingRemoval) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { commit { try model.remove(project) } }
        } message: {
            Text("This only removes the dashboard entry. Your files, reports and schedule stay the same.")
        }
        .onChange(of: active, initial: true) {
            if active && adding && !prompted && project.path == nil { chooseFolder() }
        }
    }

    private func chooseFolder() {
        guard let window = NSApp.keyWindow, window.canBecomeMain else { return }

        prompted = true
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.prompt = "Choose Folder"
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
        do {
            try action()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
