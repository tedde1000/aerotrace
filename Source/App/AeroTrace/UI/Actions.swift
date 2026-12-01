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
        guard panel.runModal() == .OK, let url = panel.url, confirmUnsaved(model, action: "Close"),
              confirmStopMeshing(model, action: "Close") else { return }
        let name = url.deletingPathExtension().lastPathComponent
        // Opening the new project stops Gmsh and waits for it first (AppModel.openProject).
        Task { await model.newProject(named: name, in: url.deletingLastPathComponent()) }
    }

    /// Opens a project from a list, a menu or Finder, after settling unsaved changes and a running Gmsh.
    static func open(_ url: URL, _ model: AppModel) {
        guard confirmUnsaved(model, action: "Close"), confirmStopMeshing(model, action: "Close") else { return }
        Task { await model.openProject(url) }
    }

    static func closeProject(_ model: AppModel) {
        guard confirmUnsaved(model, action: "Close"), confirmStopMeshing(model, action: "Close") else { return }
        Task {
            await model.stopMeshingAndWait()
            model.closeProject()
        }
    }

    /// Asks before a running engine job, Gmsh or a Run's SU2, is stopped by closing the project or quitting
    /// (app-meshing.md, section 4.4; app-solving.md, section 3.7); true when that may go ahead.
    static func confirmStopMeshing(_ model: AppModel, action: String) -> Bool {
        let message: String, detail: String
        if let run = model.runJob, run.stage == .solving {
            message = "SU2 is solving \(run.caseName)"
            detail = "SU2 is stopped; the run is kept in the project as cancelled, with what SU2 had written."
        } else if let run = model.runJob {
            message = "\(run.caseName) is being meshed for a run"
            detail = "Gmsh is stopped and the run does not start; a mesh it has not finished is not kept."
        } else if let job = model.meshingJob {
            message = "Gmsh is meshing \(job.caseName)"
            detail = "Gmsh is stopped and a mesh it has not finished is not kept; Mesh can run again later."
        } else {
            return true
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "\(message). Stop it and \(action.lowercased())?"
        alert.informativeText = detail
        alert.addButton(withTitle: "Stop and \(action)")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func showInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Asks what to do with changes that could not be written; true when closing or quitting may go ahead.
    static func confirmUnsaved(_ model: AppModel, action: String) -> Bool {
        guard model.hasUnsavedChanges, let project = model.project else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "“\(project.manifest.name)” has changes that could not be saved."
        alert.informativeText = (model.saveFailure.map { $0 + "\n\n" } ?? "")
            + "If you \(action.lowercased()) without saving, these changes are lost."
        alert.addButton(withTitle: "Save Again")
        alert.addButton(withTitle: "\(action) Without Saving")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return model.resolveUnsavedChanges(.saveAgain)
        case .alertSecondButtonReturn: return model.resolveUnsavedChanges(.discard)
        default: return model.resolveUnsavedChanges(.cancel)
        }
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
        open(url, model)
    }

    /// File ▸ Import Geometry…: one file of a format the core reads (app-geometry.md, section 3).
    static func importGeometry(_ model: AppModel) {
        guard model.project != nil, model.geometryFormatsAvailable else { return }
        let panel = NSOpenPanel()
        panel.title = "Import Geometry"
        panel.prompt = "Import"
        panel.message = "AeroTrace reads \(model.geometryFormatNames) files. The file is copied into the project."
        panel.allowedContentTypes = model.geometryFormats.compactMap { UTType(filenameExtension: $0.fileExtension) }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.selection = .geometry
        Task { await model.importGeometry(from: url) }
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
