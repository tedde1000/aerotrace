import AeroApp
import AeroServices
import AppKit
import Combine
import SwiftUI

extension AppModel {
    /// The model the app runs with: the real core, the user's preferences.
    @MainActor
    static func live() -> AppModel {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        return AppModel(core: CoreBridge(), registry: .standard(), backend: UserDefaultsBackend(), appVersion: version)
    }
}

/// Owns the model; receives Finder opens of `.aerotrace` packages, also those that arrive before launch finished.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel.live()
    private var launched = false
    private var pending: [URL] = []

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.last else { return }
        if launched {
            Actions.open(url, model)  // asks about unsaved changes and a running Gmsh first
        } else {
            pending.append(url)
        }
    }

    /// Quitting with changes that could not be written, or while Gmsh meshes, asks first; Gmsh is then stopped and
    /// waited for, so it is not left running without the app (app-meshing.md, section 4.4).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Actions.confirmUnsaved(model, action: "Quit"), Actions.confirmStopMeshing(model, action: "Quit") else {
            return .terminateCancel
        }
        guard model.meshingJob != nil else { return .terminateNow }
        Task {
            await model.stopMeshingAndWait()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func start() async {
        guard !launched else { return }
        launched = true
        await model.launch()
        if let url = pending.last { await model.openProject(url) }
        pending = []
    }
}

struct AeroTraceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("AeroTrace", id: "main") {
            ContentView()
                .modifier(ThemeFollower())
                .environment(delegate.model)
                .task { await delegate.start() }
                .frame(minWidth: 820, minHeight: 520)
        }
        .commands { AppCommands(model: delegate.model) }

        Settings {
            SettingsView()
                .environment(delegate.model)
                .frame(minWidth: 560, minHeight: 420)
        }
    }
}

struct AppCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Project…") { Actions.newProject(model) }
                .keyboardShortcut("n")
            Button("Open Project…") { Actions.openProject(model) }
                .keyboardShortcut("o")
            Menu("Open Recent") {
                ForEach(model.recents) { entry in
                    Button(entry.url.deletingPathExtension().lastPathComponent + (entry.exists ? "" : " (missing)")) {
                        Actions.open(entry.url, model)
                    }
                    .disabled(!entry.exists)
                }
            }
            .disabled(model.recents.isEmpty)
            Divider()
            Button("Import Geometry…") { Actions.importGeometry(model) }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(model.project == nil || !model.geometryFormatsAvailable || model.geometryActivity != nil)
            Divider()
            Button("Close Project") { Actions.closeProject(model) }
                .keyboardShortcut("w", modifiers: [.command, .shift])
                .disabled(model.project == nil)
            Divider()
            Button("Show Project in Finder") { if let url = model.project?.url { Actions.showInFinder(url) } }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(model.project == nil)
            Button("Show Workspace in Finder") {
                if let root = model.workspaceRoot { Actions.showInFinder(URL(fileURLWithPath: root, isDirectory: true)) }
            }
            .disabled(!model.workspaceStatus.isUsable)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save Again") { model.saveAgain() }
                .keyboardShortcut("s")
                .disabled(model.saveFailure == nil)
        }
        CommandGroup(after: .sidebar) {
            Divider()
            ForEach(Array(AppSection.allCases.enumerated()), id: \.element) { index, section in
                Button(section.title) { model.selection = section }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
            }
        }
    }
}

/// Applies `appearance.theme` to every window of the app.
struct ThemeFollower: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.onChange(of: model.theme, initial: true) { _, theme in
            switch theme {
            case "light": NSApp.appearance = NSAppearance(named: .aqua)
            case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
            default: NSApp.appearance = nil
            }
        }
    }
}
