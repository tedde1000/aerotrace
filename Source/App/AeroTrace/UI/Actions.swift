import AeroApp
import AeroModel
import AppKit
import UniformTypeIdentifiers

/// Open and save panels shared by Home, Projects, Settings and the menus.
@MainActor
enum Actions {
    static let projectType = UTType(exportedAs: "local.aerotrace.project", conformingTo: .package)

    static func newProject(_ model: AppModel) {
        let panel = NSSavePanel()
        panel.title = "New Project"
        panel.prompt = "Create"
        panel.nameFieldStringValue = "Untitled"
        panel.allowedContentTypes = [projectType]
        panel.canCreateDirectories = true
        if let folder = model.defaultProjectFolder() { panel.directoryURL = folder }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let name = url.deletingPathExtension().lastPathComponent
        Task { await model.newProject(named: name, in: url.deletingLastPathComponent()) }
    }

    static func openProject(_ model: AppModel) {
        let panel = NSOpenPanel()
        panel.title = "Open Project"
        panel.allowedContentTypes = [projectType, .folder]
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.treatsFilePackagesAsDirectories = false
        if let folder = model.defaultProjectFolder() { panel.directoryURL = folder }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await model.openProject(url) }
    }

    static func chooseWorkspace(_ model: AppModel) {
        let panel = NSOpenPanel()
        panel.title = "Choose Workspace Folder"
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.setSetting(SettingKey.workspaceRoot, to: .string(url.path))
    }
}
