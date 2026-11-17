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
            Task { await model.openProject(url) }
        } else {
            pending.append(url)
        }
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
                        Task { await model.openProject(entry.url) }
                    }
                    .disabled(!entry.exists)
                }
            }
            .disabled(model.recents.isEmpty)
            Divider()
            Button("Close Project") { model.closeProject() }
                .keyboardShortcut("w", modifiers: [.command, .shift])
                .disabled(model.project == nil)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save Again") { model.saveAgain() }
                .keyboardShortcut("s")
                .disabled(model.saveFailure == nil)
        }
    }
}
