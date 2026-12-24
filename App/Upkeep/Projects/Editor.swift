import AppKit
import UniformTypeIdentifiers

struct Editor: Codable, Equatable {
    let path: String
    let bundleID: String

    var name: String { URL(filePath: path, directoryHint: .isDirectory).deletingPathExtension().lastPathComponent }

    static func application(at url: URL) -> Self? {
        guard url.isFileURL, url.pathExtension.lowercased() == "app", (try? LocalFile.directory(url)) != nil,
            let values = try? url.resourceValues(forKeys: [.isApplicationKey, .volumeIsLocalKey]),
            values.isApplication == true, values.volumeIsLocal == true,
            let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
            let executable = bundle.executableURL, FileManager.default.isExecutableFile(atPath: executable.path),
            !["com.apple.finder", "com.apple.terminal", "com.apple.scripteditor2"].contains(id.lowercased()),
            id != Bundle.main.bundleIdentifier
        else { return nil }

        return Editor(path: url.resolvingSymlinksInPath().path, bundleID: id)
    }

    static func representativeFile(in folder: URL) -> URL? {
        let candidates = [
            "src/main.tsx", "App.tsx", "src/App.tsx", "src/index.tsx",
            "app/page.tsx", "src/app/page.tsx", "src/main.ts", "src/index.ts", "index.ts", "main.swift",
            "Package.swift", "src/main.jsx", "src/index.js", "index.js", "main.py", "Cargo.toml", "package.json",
        ]

        for candidate in candidates {
            let file = folder.appending(path: candidate, directoryHint: .notDirectory)

            if LocalFile.isRegular(file) {
                return file
            }
        }

        return nil
    }

    @concurrent static func preferred(for folder: URL, override: Editor?) async -> Editor? {
        if let override { return override }

        guard let file = representativeFile(in: folder),
            let app = NSWorkspace.shared.urlForApplication(toOpen: file), let editor = application(at: app),
            NSWorkspace.shared.urlsForApplications(toOpen: folder).contains(where: {
                $0.resolvingSymlinksInPath().path == editor.path
            })
        else { return nil }

        return editor
    }

    @MainActor func open(_ folder: URL) async -> Bool {
        guard !path.hasPrefix(folder.path + "/"), Project.directory(at: folder.path) != nil else { return false }

        return await openItems([folder])
    }

    @MainActor fileprivate func openItems(_ items: [URL]) async -> Bool {
        let app = URL(filePath: path, directoryHint: .isDirectory)

        guard Self.application(at: app) == self else { return false }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.promptsUserIfNeeded = false
        configuration.allowsRunningApplicationSubstitution = false

        do {
            try await NSWorkspace.shared.open(items, withApplicationAt: app, configuration: configuration)
            return true
        } catch {
            return false
        }
    }
}

extension Dashboard {
    func openInEditor(_ project: Project) async {
        guard canStart, projects.contains(project) else { return }

        choosingEditor = true
        editorError = nil
        defer { choosingEditor = false }

        guard let path = project.path, let folder = Project.directory(at: path) else {
            editorError = "Upkeep can’t find this folder. Choose Edit Project to link it again."
            return
        }

        guard confirmEditor() else { return }

        let preferred = await Editor.preferred(for: folder, override: preferences?.editor)

        guard projects.contains(project) else { return }

        if let preferred, await preferred.open(folder) { return }

        guard let editor = await pickEditor(), projects.contains(project) else { return }

        guard await editor.open(folder) else {
            editorError = "Upkeep couldn’t open this folder. Choose another editor in Settings."
            return
        }

        remember(editor)
    }

    func openInEditor(_ details: ReportDetails) async -> String? {
        guard canStart, let profile else { return "Upkeep can’t open the report right now." }

        choosingEditor = true
        editorError = nil
        defer { choosingEditor = false }

        guard confirmEditor() else { return editorError }

        guard let files = details.filesForEditor(in: profile) else {
            return "A saved file is unavailable."
        }

        if let editor = preferences?.editor {
            guard await editor.openItems(files) else {
                return "Upkeep couldn’t open the report. Choose another editor in Settings."
            }
        } else {
            for file in files {
                guard NSWorkspace.shared.open(file) else {
                    return "Upkeep couldn’t open \(file.lastPathComponent). Choose an editor in Settings."
                }
            }
        }

        return nil
    }

    private func confirmEditor() -> Bool {
        guard let editor = preferences?.editor, needsEditorApproval else { return true }

        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Use this editor for projects and reports?"
        alert.informativeText = editor.path
        alert.addButton(withTitle: "Use Editor")
        alert.addButton(withTitle: "Cancel")

        guard alert.runModal() == .alertFirstButtonReturn else { return false }

        remember(editor)
        return !needsEditorApproval
    }

    func chooseEditor() async {
        guard canStart else { return }

        choosingEditor = true
        editorError = nil
        defer { choosingEditor = false }

        if let editor = await pickEditor() { remember(editor) }
    }

    private func pickEditor() async -> Editor? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.canCreateDirectories = false
        panel.directoryURL = .applicationDirectory
        panel.prompt = "Choose Editor"
        NSApp.activate()

        guard await panel.begin() == .OK, let url = panel.url else { return nil }

        guard let editor = Editor.application(at: url) else {
            editorError = "Choose an editor app on this Mac."
            return nil
        }

        return editor
    }

    func remember(_ editor: Editor?) {
        do {
            try setEditor(editor)
        } catch {
            editorError = error.localizedDescription
        }
    }
}
