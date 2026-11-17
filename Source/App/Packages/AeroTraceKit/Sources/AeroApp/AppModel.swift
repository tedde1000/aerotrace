import AeroModel
import AeroServices
import Foundation
import Observation

/// The application's state: lifecycle, navigation, the open project, recents, storage and errors
/// (`Documentation/reports/app-shell.md`, sections 4-9). Views only read it and call its methods; everything here is
/// tested hostless with a fake core (D-021).
/// What to do with changes that could not be written, before the project closes or the app quits.
public enum UnsavedChanges: Sendable { case saveAgain, discard, cancel }

@MainActor
@Observable
public final class AppModel {
    public let registry: SettingsRegistry
    public let settings: SettingsStore
    public let log: AppLog
    public let appVersion: String

    @ObservationIgnored private let core: CoreAccess
    @ObservationIgnored private let recentStore: RecentProjects
    @ObservationIgnored private let projectStore: ProjectStore
    @ObservationIgnored private let monitor: StorageMonitor
    @ObservationIgnored private var refreshGeneration = 0

    public var selection: AppSection = .home
    public var alert: AppAlert?
    public private(set) var project: Project?
    public private(set) var openIssues: [ProjectIssue] = []
    public private(set) var cases: [CaseSummary] = []
    public private(set) var geometryFiles: [FileItem] = []
    public private(set) var runs: [RunItem] = []
    public private(set) var workspaceStatus: StorageStatus
    public private(set) var projectStatus: StorageStatus?
    public private(set) var recents: [RecentEntry] = []
    public private(set) var workspaceProjects: [URL] = []
    /// Set when writing the project failed; "Save Again" is offered only then (section 4, rule 4).
    public private(set) var saveFailure: String?
    /// Bumped after every settings change so views re-read values.
    public private(set) var settingsGeneration = 0

    public init(core: CoreAccess, registry: SettingsRegistry, backend: KeyValueBackend,
                projectStore: ProjectStore = ProjectStore(), monitor: StorageMonitor = StorageMonitor(),
                log: AppLog = AppLog(), appVersion: String) {
        self.core = core
        self.registry = registry
        self.log = log
        self.settings = SettingsStore(registry: registry, backend: backend, onInvalidValue: { key, why in
            log.log(.warning, "settings", "\(key): \(why)")
        })
        self.recentStore = RecentProjects(backend: backend)
        self.projectStore = projectStore
        self.monitor = monitor
        self.appVersion = appVersion
        self.workspaceStatus = monitor.check(path: nil, lowSpaceBytes: 0, checkAccess: false)
    }

    // MARK: lifecycle

    /// At launch: storage with the access check, the log file, recents, workspace projects, and the last project
    /// when `projects.reopenLast` is on.
    public func launch() async {
        refreshStorage(checkAccess: true)
        refreshRecents()
        log.log(.info, "app", "AeroTrace \(appVersion), core \(core.version()); workspace: \(workspaceStatus.summary)")
        if settings.bool(SettingKey.reopenLast) == true, let last = recentStore.lastOpen,
           FileManager.default.fileExists(atPath: last.path) {
            await openProject(last)
        }
    }

    public var availableSections: [AppSection] {
        AppSection.allCases.filter { !$0.needsProject || project != nil }
    }

    public var createdBy: String { "AeroTrace \(appVersion) (core \(core.version()))" }

    // MARK: storage and log

    public var workspaceRoot: String? { settings.string(SettingKey.workspaceRoot) }

    private func lowSpaceBytes(project: ProjectManifest?) -> Int64 {
        Int64(settings.integer(SettingKey.lowSpaceWarningGB, project: project) ?? 10) * 1_000_000_000
    }

    /// The suggested folder for new projects: `<root>/Projects` when the workspace is usable, created if needed.
    public func defaultProjectFolder() -> URL? {
        guard workspaceStatus.isUsable, let root = workspaceRoot else { return nil }
        let folder = URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent("Projects", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        } catch {
            log.log(.warning, "storage", "cannot create \(folder.path): \(error.localizedDescription)")
            return nil
        }
    }

    /// Re-checks the workspace and the open project's folder; `checkAccess` also reads and writes (launch, a changed
    /// root, mounted drives), never on the timer (section 6).
    public func refreshStorage(checkAccess: Bool) {
        workspaceStatus = monitor.check(path: workspaceRoot, lowSpaceBytes: lowSpaceBytes(project: nil),
                                        checkAccess: checkAccess)
        if let project {
            projectStatus = monitor.check(path: project.url.path, lowSpaceBytes: lowSpaceBytes(project: project.manifest),
                                          checkAccess: checkAccess)
        } else {
            projectStatus = nil
        }
        configureLogFile()
        scanWorkspaceProjects()
    }

    /// The timer's check: presence and free space only.
    public func timerTick() {
        workspaceStatus = monitor.recheck(workspaceStatus, lowSpaceBytes: lowSpaceBytes(project: nil))
        if let project, let previous = projectStatus {
            projectStatus = monitor.recheck(previous, lowSpaceBytes: lowSpaceBytes(project: project.manifest))
        }
    }

    public var checkIntervalSeconds: Int { settings.integer(SettingKey.checkIntervalSeconds) ?? 30 }

    private func configureLogFile() {
        let level = LogLevel(rawValue: settings.string(SettingKey.loggingLevel) ?? "info") ?? .info
        if workspaceStatus.isUsable, let root = workspaceRoot {
            log.setFile(URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent("Logs/app", isDirectory: true),
                        minimum: level)
        } else {
            log.setFile(nil, minimum: level, offReason: "workspace: \(workspaceStatus.summary)")
        }
    }

    private func scanWorkspaceProjects() {
        guard workspaceStatus.isUsable, let root = workspaceRoot else {
            workspaceProjects = []
            return
        }
        let folder = URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent("Projects", isDirectory: true)
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        workspaceProjects = items.filter { $0.pathExtension == ProjectStore.fileExtension }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    // MARK: settings

    public func setSetting(_ key: String, to value: SettingValue) {
        do {
            try settings.set(key, to: value)
            settingsChanged(key)
        } catch {
            show("The setting was not changed", error)
        }
    }

    public func resetSetting(_ key: String) {
        settings.reset(key)
        settingsChanged(key)
    }

    /// Sets or clears (with `nil`) this project's value of a setting that allows one.
    public func setProjectOverride(_ key: String, to value: SettingValue?) {
        mutateProject("The project setting was not changed") { store, project in
            try store.setOverride(key, to: value, registry: self.registry, in: &project)
        }
        settingsChanged(key)
    }

    private func settingsChanged(_ key: String) {
        settingsGeneration += 1
        log.log(.info, "settings", "\(key) is now \(settings.value(key, project: project?.manifest).map { "\($0)" } ?? "unset")")
        switch key {
        case SettingKey.workspaceRoot: refreshStorage(checkAccess: true)
        case SettingKey.lowSpaceWarningGB: timerTick()
        case SettingKey.loggingLevel: configureLogFile()
        case SettingKey.recentLimit: refreshRecents()
        default: break
        }
    }

    // MARK: projects

    /// Creates `<parent>/<name>.aerotrace` with the core's default case and opens it. Refuses a parent the storage
    /// monitor does not report usable; there is no fallback location (section 4, rule 3).
    @discardableResult
    public func newProject(named name: String, in parent: URL) async -> Bool {
        let status = monitor.check(path: parent.path, lowSpaceBytes: lowSpaceBytes(project: nil), checkAccess: true)
        if case .refused(let why) = monitor.preflight(status, requiredBytes: 1_000_000,
                                                      lowSpaceBytes: lowSpaceBytes(project: nil)) {
            alert = AppAlert(title: "The project was not created", message: "\(parent.path): \(why)")
            return false
        }
        let core = self.core
        do {
            let caseJSON = try await Task.detached { try core.defaultCaseJSON() }.value
            let created = try projectStore.create(name: name, in: parent, createdBy: createdBy, firstCaseJSON: caseJSON)
            log.log(.info, "projects", "created \(created.url.path)")
            await openProject(created.url)
            return project?.url == created.url
        } catch {
            show("The project was not created", error)
            return false
        }
    }

    public func openProject(_ url: URL) async {
        do {
            let (opened, issues) = try projectStore.open(url)
            closeProject()
            project = opened
            openIssues = issues
            saveFailure = nil
            recentStore.add(opened.url, limit: settings.integer(SettingKey.recentLimit) ?? 10)
            recentStore.lastOpen = opened.url
            refreshRecents()
            refreshStorage(checkAccess: true)
            log.log(.info, "projects", "opened \(opened.url.path); \(issues.count) issue(s)")
            for issue in issues { log.log(.warning, "projects", issue.description) }
            await refreshProjectContent()
        } catch {
            refreshRecents()
            show("The project could not be opened", error, path: url.path)
        }
    }

    public func closeProject() {
        guard let closing = project else { return }
        log.log(.info, "projects", "closed \(closing.url.path)")
        project = nil
        openIssues = []
        cases = []
        geometryFiles = []
        runs = []
        projectStatus = nil
        saveFailure = nil
        recentStore.lastOpen = nil
        if selection.needsProject { selection = .home }
    }

    public func renameProject(to name: String) {
        mutateProject("The project was not renamed") { store, project in try store.rename(&project, to: name) }
    }

    public func addCase(named name: String) async {
        let core = self.core
        let target = project?.url
        do {
            let caseJSON = try await Task.detached { try core.defaultCaseJSON() }.value
            guard target != nil, project?.url == target else { return }  // another project was opened meanwhile
            mutateProject("The case was not added") { store, project in
                try store.addCase(named: name, caseJSON: caseJSON, to: &project)
            }
        } catch {
            show("The case was not added", error)
        }
        await refreshProjectContent()
    }

    /// The next free "Case N" name.
    public func suggestedCaseName() -> String {
        let names = Set(project?.manifest.cases.map(\.name) ?? [])
        var number = (project?.manifest.cases.count ?? 0) + 1
        while names.contains("Case \(number)") { number += 1 }
        return "Case \(number)"
    }

    public func renameCase(_ id: String, to name: String) async {
        mutateProject("The case was not renamed") { store, project in try store.renameCase(id, to: name, in: &project) }
        await refreshProjectContent()
    }

    public func removeCase(_ id: String) async {
        mutateProject("The case was not removed") { store, project in try store.removeCase(id, from: &project) }
        await refreshProjectContent()
    }

    /// Whether the open project holds changes that are not on disk (a failed write).
    public var hasUnsavedChanges: Bool { project != nil && saveFailure != nil }

    /// Settles unsaved changes before the project closes or the app quits; true when that may go ahead.
    public func resolveUnsavedChanges(_ choice: UnsavedChanges) -> Bool {
        guard hasUnsavedChanges else { return true }
        switch choice {
        case .saveAgain:
            saveAgain()
            return saveFailure == nil
        case .discard:
            log.log(.warning, "project", "closed without saving: \(saveFailure ?? "")")
            saveFailure = nil
            return true
        case .cancel:
            return false
        }
    }

    /// `appearance.theme`: "system", "light" or "dark".
    public var theme: String {
        _ = settingsGeneration
        return settings.string(SettingKey.appearanceTheme) ?? "system"
    }

    /// Writes the manifest again after a failed write.
    public func saveAgain() {
        mutateProject("The project was not saved") { store, project in try store.save(&project) }
    }

    /// Applies a change to the open project. The change stays in memory when writing fails (section 4, rule 4).
    private func mutateProject(_ failureTitle: String, _ change: (ProjectStore, inout Project) throws -> Void) {
        guard var working = project else { return }
        let before = working
        do {
            try change(projectStore, &working)
            project = working
            saveFailure = nil
        } catch {
            if working.manifest != before.manifest {
                // Changed in memory, not on disk.
                project = working
                saveFailure = error.localizedDescription
            }
            show(failureTitle, error)
        }
    }

    // MARK: project content

    /// Re-reads cases (core validation, kept meshes, runs), geometry files and runs from disk.
    public func refreshProjectContent() async {
        guard let project else { return }
        refreshGeneration += 1
        let generation = refreshGeneration
        let core = self.core
        var summaries: [CaseSummary] = []
        var allRuns: [RunItem] = []
        for entry in project.manifest.cases {
            let file = project.caseFile(entry.id)
            let exists = FileManager.default.fileExists(atPath: file.path)
            var data: Data?
            var readError: String?
            if exists {
                do { data = try Data(contentsOf: file) } catch { readError = error.localizedDescription }
            }
            var validation: CaseValidation?
            if let data {
                do {
                    let result = try await Task.detached { try core.validateCaseJSON(data) }.value
                    validation = CaseValidation.parse(result)
                } catch {
                    validation = CaseValidation(ok: false, errors: 0, warnings: 0, issues: [],
                                                failure: error.localizedDescription)
                }
            }
            let caseDirectory = project.caseDirectory(entry.id)
            let runNames = ((try? FileManager.default.contentsOfDirectory(
                atPath: caseDirectory.appendingPathComponent("runs").path)) ?? [])
                .filter { !$0.hasPrefix(".") }.sorted()
            allRuns += runNames.map { RunItem(caseName: entry.name, caseID: entry.id, runID: $0) }
            summaries.append(CaseSummary(entry: entry, missing: !exists, readError: readError, validation: validation,
                                         meshes: CaseMeshStore(caseDirectory: caseDirectory).keptMeshes(), runs: runNames))
        }
        // Closed, replaced or refreshed again meanwhile: a later refresh has the newer state.
        guard generation == refreshGeneration, self.project?.url == project.url else { return }
        cases = summaries
        runs = allRuns
        let items = (try? FileManager.default.contentsOfDirectory(
            at: project.geometryDirectory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])) ?? []
        geometryFiles = items.filter { !$0.lastPathComponent.hasPrefix(".") }
            .map { FileItem(name: $0.lastPathComponent,
                            bytes: (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 }.map(Int64.init)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: recents and errors

    public func refreshRecents() {
        recents = recentStore.list(limit: settings.integer(SettingKey.recentLimit) ?? 10).map {
            RecentEntry(url: $0, exists: FileManager.default.fileExists(atPath: $0.path))
        }
    }

    public func forgetRecent(_ url: URL) {
        recentStore.remove(url)
        refreshRecents()
    }

    private func show(_ title: String, _ error: Error, path: String? = nil) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        alert = AppAlert(title: title, message: path.map { "\($0): \(message)" } ?? message)
        log.log(.error, "app", "\(title): \(alert!.message)")
    }
}
