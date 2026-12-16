import AeroModel
import AeroServices
import Foundation
import Observation
import simd

/// The application's state: lifecycle, navigation, the open project, recents, storage and errors
/// (`Documentation/reports/app-shell.md`, sections 4-9). Views only read it and call its methods; everything here is
/// tested hostless with a fake core (D-021).
/// What to do with changes that could not be written, before the project closes or the app quits.
public enum UnsavedChanges: Sendable { case saveAgain, discard, cancel }

/// What a model's check was made from: the file's size and date and the JSON of the cases using it.
struct CheckKey: Equatable {
    var relativePath: String
    var bytes: Int64?
    var modified: Date?
    var cases: [CaseJSON]

    init(file: ModelFile, cases: [CaseJSON]) {
        relativePath = file.relativePath
        bytes = file.bytes
        modified = file.modified
        self.cases = cases
    }
}

extension CheckKey {
    func sameFile(as other: CheckKey) -> Bool {
        relativePath == other.relativePath && bytes == other.bytes && modified == other.modified
    }
}

struct CachedCheck {
    var key: CheckKey
    var item: ModelItem
}

@MainActor
@Observable
public final class AppModel {
    public let registry: SettingsRegistry
    public let settings: SettingsStore
    public let log: AppLog
    public let appVersion: String

    @ObservationIgnored let core: CoreAccess
    @ObservationIgnored private let recentStore: RecentProjects
    @ObservationIgnored private let projectStore: ProjectStore
    @ObservationIgnored let monitor: StorageMonitor
    @ObservationIgnored private var refreshGeneration = 0

    public var selection: AppSection = .home
    public var alert: AppAlert?
    public private(set) var project: Project?
    public private(set) var openIssues: [ProjectIssue] = []
    public private(set) var cases: [CaseSummary] = []
    /// The models in `geometry/` with the core's check (app-geometry.md, section 4).
    public private(set) var models: [ModelItem] = []
    /// Everything else in `geometry/`: listed, not checked.
    public private(set) var otherGeometryFiles: [FileItem] = []
    /// The model shown in the Geometry section (its project-relative path).
    public var selectedModel: String?
    /// "Importing wing.stl…" while a copy runs.
    public private(set) var geometryActivity: String?
    /// What the last import did ("Imported wing.stl. Case 1 now uses it.").
    public private(set) var geometryNotice: String?
    /// The formats the core reads (`aero_capabilities_json`), or why they could not be had.
    public private(set) var geometryFormats: [GeometryFormat] = []
    public private(set) var geometryFormatsFailure: String?
    @ObservationIgnored private var checkCache: [String: CachedCheck] = [:]
    /// The last case edit; the next one waits for it (review, session 13).
    @ObservationIgnored var caseEdits: Task<Void, Never>?
    /// What the 3D view shows for the selected model (app-viewport.md, section 3).
    public private(set) var viewMeshes: ViewMeshState = .placeholder("No model selected.")
    @ObservationIgnored private var viewMeshesKey: ViewMeshKey?
    /// The case the view places the model with, as picked; nil or a case not using the model: the first that does.
    public private(set) var viewCaseID: String?
    /// The last pick and the placement it was made with.
    private var lastPick: (result: PickResult, placement: ViewPlacement)?
    /// The case the Simulation section edits (app-domain.md, section 4); nil or unknown: the first case.
    public private(set) var simulationCaseID: String?
    /// Why the last edit of a group was refused, by case ID and group; cleared by the next accepted edit.
    public private(set) var caseEditFailures: [String: String] = [:]
    public private(set) var runs: [RunItem] = []
    public private(set) var workspaceStatus: StorageStatus
    public private(set) var projectStatus: StorageStatus?
    public private(set) var recents: [RecentEntry] = []
    public private(set) var workspaceProjects: [URL] = []
    /// Set when writing the project failed; "Save Again" is offered only then (section 4, rule 4).
    public private(set) var saveFailure: String?
    /// Bumped after every settings change so views re-read values.
    public private(set) var settingsGeneration = 0

    // MARK: meshing state (app-meshing.md, section 4; the logic is in AppMeshing.swift)

    @ObservationIgnored let meshingSetup: MeshingSetup
    /// What the core offers for meshing (`aero_capabilities_json`), or why it could not be read.
    public internal(set) var meshCapabilities: MeshCapabilities?
    public internal(set) var meshCapabilitiesFailure: String?
    /// The core's physics models, time modes and limiters (app-flow-solver.md, section 3.3), or why they are missing.
    public internal(set) var solverCapabilities: SolverCapabilities?
    public internal(set) var solverCapabilitiesFailure: String?
    /// Gmsh as this launch found it.
    public internal(set) var meshingTools: MeshingToolsState = .unknown
    @ObservationIgnored var meshingToolsKey: String?
    @ObservationIgnored var meshingToolsTask: Task<Void, Never>?
    @ObservationIgnored var meshingToolsGeneration = 0
    /// The Mesh action that runs, in whichever project; freed only when its run has returned.
    public internal(set) var meshingJob: MeshingJob?
    @ObservationIgnored var activeMesher: CaseMesher?
    @ObservationIgnored var meshingTask: Task<Void, Never>?
    @ObservationIgnored var meshingTokens = 0
    /// How the last Mesh action of each case of the open project ended.
    public internal(set) var meshingResults: [String: MeshingStatus] = [:]
    /// Gmsh left running by an earlier session, by case ID.
    public internal(set) var meshingOrphans: [String: MeshingOrphan] = [:]
    @ObservationIgnored var orphanWatch: Task<Void, Never>?
    /// A stop in progress per case folder, so a second caller (Remove Case) waits for it.
    @ObservationIgnored var orphanStops: [String: Task<Void, Never>] = [:]
    /// The kept mesh chosen per case (none chosen: the newest).
    public internal(set) var selectedMeshIDs: [String: String] = [:]
    /// Kept meshes' reports and walls, by "caseID/meshID".
    public internal(set) var keptMeshReports: [String: KeptMeshReportState] = [:]
    public internal(set) var meshWalls: [String: MeshWallState] = [:]
    /// Whether the 3D view shows the selected kept mesh's wall.
    public var showsMeshWall = false

    // MARK: solving state (app-solving.md, section 3; the logic is in AppSolving.swift)

    @ObservationIgnored let solvingSetup: SolvingSetup
    /// The Run that holds the engine slot from its start to its end, in whichever project (section 3.1).
    public internal(set) var runJob: RunJob?
    @ObservationIgnored var activeSolver: CaseSolver?
    @ObservationIgnored var runTask: Task<Void, Never>?
    @ObservationIgnored var runTokens = 0
    /// How the last Run of each case of the open project ended.
    public internal(set) var runResults: [String: SolvingStatus] = [:]
    /// Run folders in the temp folder that no live app owns (section 3.6), and the ones being stopped or moved.
    public internal(set) var solverOrphans: [SolverOrphan] = []
    public internal(set) var solverOrphanWork: Set<String> = []
    @ObservationIgnored var loggedSolverOrphans: Set<String> = []
    /// While SU2 of an earlier session runs, the run folders are looked at again every second (review, P8).
    @ObservationIgnored var solverOrphanWatch: Task<Void, Never>?

    // MARK: results state (app-results.md, section 3; the logic is in AppResults.swift)

    /// The run the Results section shows, or is opening. Opened only by the Results section or an explicit call, never
    /// by a refresh (advisor, P9).
    public internal(set) var results: ResultsState = .none
    @ObservationIgnored var resultsToken = 0
    /// The field the wall is coloured by; kept when another run has it.
    public internal(set) var resultsFieldID: String?
    public var resultsMap: ColorMap = .coolToWarm
    /// Off by default: lighting changes the colours' lightness, which Viridis and Grey encode (section 3.1).
    public var resultsShading = false
    /// Manual ranges by field id, kept while the app runs (so two runs compare on one range).
    public internal(set) var resultsManualRanges: [String: ColorRange] = [:]
    /// The slice of the shown run (P10, app-results.md section 12.2, item 3).
    public internal(set) var resultsSlice: SliceState = .off
    @ObservationIgnored var sliceToken = 0
    /// The point probe of the shown run (section 12.2, item 5).
    public internal(set) var resultsProbe: ProbeState = .none
    @ObservationIgnored var probeToken = 0
    /// The streamlines of the shown run (section 12.2, item 6).
    public internal(set) var resultsStreamlines: StreamlineState = .off
    @ObservationIgnored var streamlineToken = 0
    /// The run the Analysis section shows (P11, app-results.md section 13; the logic is in AppAnalysis.swift).
    public internal(set) var analysis: AnalysisState = .none
    @ObservationIgnored var analysisToken = 0

    public init(core: CoreAccess, registry: SettingsRegistry, backend: KeyValueBackend,
                projectStore: ProjectStore = ProjectStore(), monitor: StorageMonitor = StorageMonitor(),
                log: AppLog = AppLog(), appVersion: String, meshing: MeshingSetup = MeshingSetup(),
                solving: SolvingSetup = SolvingSetup()) {
        self.core = core
        self.meshingSetup = meshing
        self.solvingSetup = solving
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
        await ensureGeometryFormats()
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

    func lowSpaceBytes(project: ProjectManifest?) -> Int64 {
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
        case SettingKey.workspaceRoot:
            refreshStorage(checkAccess: true)
            forgetMeshingTools()  // Gmsh's wrapper lives in the workspace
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
            // Gmsh of the project being closed is stopped, and waited for, before the switch (advisor, session 20).
            await stopMeshingAndWait()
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
        // Callers stop Gmsh and wait first (stopMeshingAndWait); this cancel only catches one that did not. The job's
        // slot stays until its run has returned (advisor, session 20).
        if meshingJob?.projectURL == closing.url { cancelMeshing() }
        if runJob?.projectURL == closing.url { cancelRun() }
        runResults = [:]
        meshingResults = [:]
        meshingOrphans = [:]
        orphanWatch?.cancel()
        orphanWatch = nil
        solverOrphanWatch?.cancel()
        solverOrphanWatch = nil
        solverOrphans = []
        selectedMeshIDs = [:]
        keptMeshReports = [:]
        meshWalls = [:]
        resultsToken += 1
        results = .none
        sliceToken += 1
        resultsSlice = .off
        probeToken += 1
        resultsProbe = .none
        streamlineToken += 1
        resultsStreamlines = .off
        analysisToken += 1
        analysis = .none
        project = nil
        openIssues = []
        cases = []
        models = []
        otherGeometryFiles = []
        selectedModel = nil
        geometryNotice = nil
        checkCache = [:]
        viewMeshes = .placeholder("No model selected.")
        viewMeshesKey = nil
        viewCaseID = nil
        lastPick = nil
        simulationCaseID = nil
        caseEditFailures = [:]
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
        // An edit of this case still queued finishes first, so it never writes into a removed case (review, session 20).
        await caseEdits?.value
        // Gmsh working in the case's folder is stopped first: the folder goes to the Trash (advisor, session 20). A
        // project keeps at least one case, and then nothing is stopped.
        if (project?.manifest.cases.count ?? 0) > 1 {
            if isMeshing(id) || isRunning(id) { await stopMeshingAndWait() }
            refreshOrphans()
            if meshingOrphans[id] != nil { await stopOrphan(id) }
            // One that survives (or a stop still running) keeps the case: its job.json would go to the Trash with it.
            if let orphan = meshingOrphans[id] {
                alert = AppAlert(title: "The case was not removed",
                                 message: "Gmsh (PID \(orphan.record.pid)) still runs in its folder and could not be stopped.")
                return
            }
            // SU2 left by an earlier session in this case (review, P8): stopped, and its runs moved into the case so they
            // go to the Trash with it; one that cannot be stopped or moved keeps the case.
            refreshSolverOrphans()
            for orphan in orphanRuns(id) {
                if case .running = orphan.kind { await stopSolverOrphan(orphan.id) }
            }
            refreshSolverOrphans()
            for orphan in orphanRuns(id) where orphan.kind == .interrupted || orphan.kind == .unmoved {
                await moveOrphanRun(orphan.id)
            }
            if let left = orphanRuns(id).first {
                alert = AppAlert(title: "The case was not removed",
                                 message: "Its run \(left.id) is still in \(left.folder.path) and could not be "
                                    + "stopped or moved into the case.")
                return
            }
        }
        mutateProject("The case was not removed") { store, project in try store.removeCase(id, from: &project) }
        if project?.manifest.cases.contains(where: { $0.id == id }) == false { forgetCaseMeshState(id) }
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

    /// Re-reads cases (core validation, kept meshes, runs), geometry files and runs from disk; then writes the core's
    /// derived reference values into cases in auto mode that do not hold them (D-025) and reads once more. A second
    /// write, if any were needed, waits for the next refresh, so this never loops (app-domain.md, section 4).
    public func refreshProjectContent() async {
        await readProjectContent()
        if await writeAutoReferenceValues() { await readProjectContent() }
    }

    func readProjectContent() async {
        guard let project else { return }
        refreshGeneration += 1
        let generation = refreshGeneration
        let core = self.core
        var summaries: [CaseSummary] = []
        var allRuns: [RunItem] = []
        var caseJSONs: [String: Data] = [:]
        for entry in project.manifest.cases {
            let file = project.caseFile(entry.id)
            let exists = FileManager.default.fileExists(atPath: file.path)
            var data: Data?
            var readError: String?
            if exists {
                do { data = try Data(contentsOf: file) } catch { readError = error.localizedDescription }
            }
            var validation: CaseValidation?
            var geometry: CaseGeometry?
            var geometryFailure: String?
            var placement: [Double]?
            var placementFailure: String?
            var domain: CaseDomain?
            var reference: CaseReference?
            var mesh: CaseMeshSettings?
            var settings: CaseSettings?
            var conditions: FlowConditions?
            var conditionsFailure: String?
            if let data {
                caseJSONs[entry.id] = data
                do {
                    let result = try await Task.detached { try core.validateCaseJSON(data) }.value
                    validation = CaseValidation.parse(result)
                } catch {
                    validation = CaseValidation(ok: false, errors: 0, warnings: 0, issues: [],
                                                failure: Self.describe(error))
                }
                do {
                    let normalized = try await Task.detached { try core.normalizeCaseJSON(data) }.value
                    geometry = try CaseGeometry.parse(normalizedCase: normalized)
                    domain = try? CaseDomain.parse(normalizedCase: normalized)
                    reference = try? CaseReference.parse(normalizedCase: normalized)
                    mesh = try? CaseMeshSettings.parse(normalizedCase: normalized)
                    settings = try? CaseSettings.parse(normalizedCase: normalized)
                } catch {
                    geometryFailure = Self.describe(error)
                }
                do {
                    placement = try await Task.detached { try core.placementMatrix(caseJSON: data) }.value
                } catch {
                    placementFailure = Self.describe(error)
                }
                do {
                    conditions = try FlowConditions.parse(try await Task.detached { try core.derivedCaseJSON(data) }.value)
                } catch {
                    conditionsFailure = Self.describe(error)
                }
            }
            let caseDirectory = project.caseDirectory(entry.id)
            let runNames = ((try? FileManager.default.contentsOfDirectory(
                atPath: caseDirectory.appendingPathComponent("runs").path)) ?? [])
                .filter { !$0.hasPrefix(".") }.sorted()
            allRuns += runNames.map { RunItem(caseName: entry.name, caseID: entry.id, runID: $0) }
            // Newest first: run IDs begin with their UTC start time (app-solving.md, section 3.5).
            let runEntries = runNames.reversed().map { RunEntry.load(caseDirectory.appendingPathComponent("runs/\($0)")) }
            // D-032: W for each kept mesh, with the case as it is now; the cached walls stay in the mesh frame.
            let meshStore = CaseMeshStore(caseDirectory: caseDirectory)
            let keptMeshes = meshStore.keptMeshes()
            var meshToWind: [String: [Double]] = [:]
            if let data {
                for kept in keptMeshes {
                    let directory = meshStore.meshDirectory(kept.id)
                    if let w = try? await Task.detached(operation: {
                        try core.meshToWindMatrix(caseJSON: data, meshDirectory: directory)
                    }).value {
                        meshToWind[kept.id] = w
                    }
                }
            }
            summaries.append(CaseSummary(entry: entry, missing: !exists, readError: readError, validation: validation,
                                         meshes: keptMeshes, runs: runNames,
                                         geometry: geometry, geometryFailure: geometryFailure, placement: placement,
                                         placementFailure: placementFailure, domain: domain, reference: reference,
                                         mesh: mesh, settings: settings, conditions: conditions,
                                         conditionsFailure: conditionsFailure, runEntries: runEntries,
                                         meshToWind: meshToWind))
        }
        // Closed, replaced or refreshed again meanwhile: a later refresh has the newer state.
        guard generation == refreshGeneration, self.project?.url == project.url else { return }
        cases = summaries
        runs = allRuns
        reconcileResults()
        reconcileAnalysis()
        loadKeptMeshReports(project, summaries)
        refreshOrphans()
        refreshSolverOrphans()
        await ensureGeometryFormats()
        guard generation == refreshGeneration, self.project?.url == project.url else { return }
        let listing = GeometryImporter.list(geometryDirectory: project.geometryDirectory,
                                            extensions: Set(geometryFormats.map(\.fileExtension)))
        otherGeometryFiles = listing.others.map { FileItem(name: $0.name, bytes: $0.bytes) }
        await checkModels(listing.models, summaries: summaries, caseJSONs: caseJSONs, generation: generation,
                          projectURL: project.url)
    }

    /// Checks the models whose file or using cases changed since their last check, one after another off the main
    /// actor; the others keep their check (app-geometry.md, section 4, rules 2 and 5).
    private func checkModels(_ files: [ModelFile], summaries: [CaseSummary], caseJSONs: [String: Data], generation: Int,
                             projectURL: URL) async {
        func using(_ file: ModelFile) -> [CaseJSON] {
            summaries.compactMap { summary in
                guard summary.geometry?.file == file.relativePath, let json = caseJSONs[summary.id] else { return nil }
                return CaseJSON(id: summary.id, json: json)
            }
        }
        var items: [ModelItem] = []
        var stale: [Int] = []
        for file in files {
            let key = CheckKey(file: file, cases: using(file))
            let cached = checkCache[file.relativePath]
            if let cached, cached.key == key {
                items.append(cached.item)
                continue
            }
            // Same file, other cases: its report still holds while the placed bounds are redone (review, session 13).
            let kept = cached.flatMap { $0.key.sameFile(as: key) ? $0.item.state : nil }
            items.append(ModelItem(file: file, state: kept ?? .checking, placed: [:]))
            stale.append(items.count - 1)
        }
        models = items
        if selectedModel.map({ id in !items.contains { $0.id == id } }) ?? true { selectedModel = items.first?.id }
        let core = self.core
        for index in stale {
            let file = items[index].file
            let cases = using(file)
            let item = await Task.detached { () -> ModelItem in
                do {
                    let output = try core.checkGeometry(file: file.url, cases: cases)
                    let check = try GeometryCheck.parse(info: output.info, validation: output.validation)
                    return ModelItem(file: file, state: .checked(check), placed: output.placed,
                                     domains: output.domains.mapValues(CaseDomainState.init))
                } catch let error as CoreReportError {
                    return ModelItem(file: file, state: .failed(Self.describe(error)), placed: [:])
                } catch {
                    return ModelItem(file: file, state: .failed("The core could not read this file: " + Self.describe(error)),
                                     placed: [:])
                }
            }.value
            guard generation == refreshGeneration, project?.url == projectURL else { return }
            checkCache[file.relativePath] = CachedCheck(key: CheckKey(file: file, cases: cases), item: item)
            items[index] = item
            models = items
            if case .failed(let why) = item.state { log.log(.warning, "geometry", "\(file.relativePath): \(why)") }
        }
    }

    // MARK: geometry

    /// Reads the core's geometry formats once; a failure is kept and shown in the Geometry section.
    @discardableResult
    public func ensureGeometryFormats() async -> Bool {
        if !geometryFormats.isEmpty { return true }
        let core = self.core
        do {
            let data = try await Task.detached { try core.capabilitiesJSON() }.value
            geometryFormats = try GeometryFormat.parse(capabilities: data)
            geometryFormatsFailure = nil
            // The mesh presets come with the same capabilities (app-meshing.md, section 4.1).
            do {
                meshCapabilities = try MeshCapabilities.parse(capabilities: data)
                meshCapabilitiesFailure = nil
            } catch {
                meshCapabilitiesFailure = Self.describe(error)
                log.log(.error, "mesh", "presets: \(meshCapabilitiesFailure ?? "")")
            }
            // And the Solver group's options (app-flow-solver.md, section 3.3).
            do {
                solverCapabilities = try SolverCapabilities.parse(capabilities: data)
                solverCapabilitiesFailure = nil
            } catch {
                solverCapabilitiesFailure = Self.describe(error)
                log.log(.error, "cases", "solver options: \(solverCapabilitiesFailure ?? "")")
            }
            return true
        } catch {
            geometryFormatsFailure = Self.describe(error)
            meshCapabilitiesFailure = geometryFormatsFailure
            solverCapabilitiesFailure = geometryFormatsFailure
            log.log(.error, "geometry", "formats: \(geometryFormatsFailure ?? "")")
            return false
        }
    }

    public var geometryFormatsAvailable: Bool { !geometryFormats.isEmpty }

    /// "STL, Wavefront OBJ, PLY, glTF and glTF binary".
    public var geometryFormatNames: String {
        let names = geometryFormats.map(\.name)
        guard names.count > 1 else { return names.first ?? "no" }
        return names.dropLast().joined(separator: ", ") + " and " + names.last!
    }

    /// Copies a model into the open project, checks it, and lets every case without geometry use it (section 3).
    @discardableResult
    public func importGeometry(from source: URL) async -> Bool {
        let title = "The geometry was not imported"
        guard let project else {
            alert = AppAlert(title: title, message: "Open or create a project first.")
            return false
        }
        guard await ensureGeometryFormats() else {
            alert = AppAlert(title: title, message: geometryFormatsFailure ?? "The core's formats could not be read.")
            return false
        }
        let importer = GeometryImporter(extensions: Set(geometryFormats.map(\.fileExtension)),
                                        formatNames: geometryFormatNames)
        let geometryDirectory = project.geometryDirectory
        do {
            let plan = try importer.plan(source: source, geometryDirectory: geometryDirectory)
            let low = lowSpaceBytes(project: project.manifest)
            let status = monitor.check(path: project.url.path, lowSpaceBytes: low, checkAccess: false)
            if case .refused(let why) = monitor.preflight(status, requiredBytes: plan.bytes + 1_000_000, lowSpaceBytes: low) {
                alert = AppAlert(title: title, message: "\(project.url.path): \(why)")
                return false
            }
            geometryActivity = "Importing \(source.lastPathComponent)…"
            defer { geometryActivity = nil }
            let relative = try await Task.detached { try importer.perform(plan, geometryDirectory: geometryDirectory) }.value
            log.log(.info, "geometry", "imported \(source.path) as \(relative)")
            guard self.project?.url == project.url else { return false }
            selectedModel = relative
            var assigned: [String] = []
            for summary in cases where summary.geometry?.file == "" {
                let change = CaseGeometryChange(file: relative)
                if await applyCaseChange(summary.id, in: project.url,
                                         CaseEdit(what: "geometry changed: \(change)", pathPrefix: "case.geometry",
                                                  group: nil, apply: change.apply)) {
                    assigned.append(summary.entry.name)
                }
            }
            geometryNotice = "Imported \(plan.destinationName)."
                + (assigned.isEmpty ? "" : " \(assigned.joined(separator: ", ")) now use\(assigned.count == 1 ? "s" : "") it.")
            await refreshProjectContent()
            return true
        } catch {
            show(title, error)
            return false
        }
    }

    /// Changes a case's geometry section, judged by the core first (section 5, rule 7).
    public func changeCaseGeometry(_ caseID: String, _ change: CaseGeometryChange) async {
        guard let url = project?.url else { return }
        await applyCaseChange(caseID, in: url, CaseEdit(what: "geometry changed: \(change)", pathPrefix: "case.geometry",
                                                        group: nil, apply: change.apply))
        await refreshProjectContent()
    }

    /// Changes a case's domain distances, judged by the core first (app-domain.md, section 4).
    public func changeCaseDomain(_ caseID: String, _ change: CaseDomainChange) async {
        guard let url = project?.url else { return }
        await applyCaseChange(caseID, in: url, CaseEdit(what: "domain changed: \(change)", pathPrefix: "case.domain",
                                                        group: .domain, apply: change.apply))
        await refreshProjectContent()
    }

    /// Changes a case's reference values or their mode, judged by the core first (app-domain.md, section 4).
    public func changeCaseReference(_ caseID: String, _ change: CaseReferenceChange) async {
        guard let url = project?.url else { return }
        await applyCaseChange(caseID, in: url, CaseEdit(what: "reference changed: \(change)", pathPrefix: "case.reference",
                                                        group: .reference, apply: change.apply))
        await refreshProjectContent()
    }

    /// Changes Flow, Fluid or Solver keys of a case (one group per change), judged by the core first
    /// (app-flow-solver.md, section 3.3). Flow and fluid edits are refused by errors at either path: the core reports
    /// the Mach limit at `case.flow.speed`, whatever crossed it.
    public func changeCaseSettings(_ caseID: String, _ change: CaseSettingsChange) async {
        guard let url = project?.url, change.groups.count == 1, let group = change.groups.first,
              let editGroup = CaseEditGroup(rawValue: group.rawValue) else { return }
        let prefix = "case." + group.rawValue
        let coupled = group == .solver ? [] : ["case.flow", "case.fluid"].filter { $0 != prefix }
        await applyCaseChange(caseID, in: url, CaseEdit(what: "\(group.rawValue) changed: \(change)", pathPrefix: prefix,
                                                        group: editGroup, alsoRefusedAt: coupled, apply: change.apply))
        await refreshProjectContent()
    }

    /// Sets a case's fluid mode. Manual takes the values in effect from the stored bytes through the core inside the
    /// edit, so no condition changes (app-flow-solver.md, section 3.1); the view writes typed values first.
    public func setFluidMode(_ caseID: String, _ mode: FluidMode) async {
        guard let url = project?.url else { return }
        let core = self.core
        let apply: @Sendable (Data) throws -> Data
        if mode == .manual {
            apply = { stored in try FlowConditions.parse(try core.derivedCaseJSON(stored)).manualFluid.apply(to: stored) }
        } else {
            apply = CaseSettingsChange(.fluidMode, choice: mode.rawValue).apply
        }
        await applyCaseChange(caseID, in: url, CaseEdit(what: "fluid mode \(mode.rawValue)"
                                                            + (mode == .manual ? " (the values in effect written)" : ""),
                                                        pathPrefix: "case.fluid", group: .fluid,
                                                        alsoRefusedAt: ["case.flow"], apply: apply))
        await refreshProjectContent()
    }

    /// Why the last edit of `group` in a case was refused, if it was.
    public func caseEditFailure(_ caseID: String, _ group: CaseEditGroup) -> String? {
        caseEditFailures[caseID + "/" + group.rawValue]
    }

    /// One edit of a stored case. `group` nil: a refusal is an alert (Geometry section); otherwise it is kept for the
    /// group. `expected`: the edit applies only to these exact bytes (the auto write-back; skipped when stale).
    struct CaseEdit {
        var what: String
        var pathPrefix: String
        var group: CaseEditGroup?
        var expected: Data? = nil
        /// More paths whose errors refuse the edit: a fluid edit can cross the Mach limit, which the core reports at
        /// `case.flow.speed` (app-flow-solver.md, section 2, fact 2).
        var alsoRefusedAt: [String] = []
        /// Runs off the main actor: it may call the core (a mesh number edit normalises the stored case).
        var apply: @Sendable (Data) throws -> Data
    }

    /// Case edits run one after another, so an edit never starts from a file another edit is replacing; an edit meant
    /// for a project that is no longer open does nothing (review, session 13).
    @discardableResult
    func applyCaseChange(_ caseID: String, in projectURL: URL, _ edit: CaseEdit) async -> Bool {
        let previous = caseEdits
        let task = Task { @MainActor () -> Bool in
            await previous?.value
            return await self.applyCaseChangeNow(caseID, in: projectURL, edit)
        }
        caseEdits = Task { _ = await task.value }
        return await task.value
    }

    private func applyCaseChangeNow(_ caseID: String, in projectURL: URL, _ edit: CaseEdit) async -> Bool {
        guard let project, project.url == projectURL,
              let entry = project.manifest.cases.first(where: { $0.id == caseID }) else { return false }
        let core = self.core
        let key = edit.group.map { caseID + "/" + $0.rawValue }
        do {
            let stored = try Data(contentsOf: project.caseFile(caseID))
            if let expected = edit.expected, stored != expected { return false }  // changed meanwhile: stale
            let apply = edit.apply
            let edited = try await Task.detached { try apply(stored) }.value
            let validation = CaseValidation.parse(try await Task.detached { try core.validateCaseJSON(edited) }.value)
            if let failure = validation.failure { throw CaseEditError(detail: failure) }
            let errors = ([edit.pathPrefix] + edit.alsoRefusedAt).flatMap { validation.errors(at: $0) }
            if !errors.isEmpty { throw CaseEditError(detail: errors.joined(separator: " ")) }
            // The project as it is now, not as it was before the awaits: a case removed meanwhile is not written
            // (review, session 20).
            guard let current = self.project, current.url == projectURL,
                  current.manifest.cases.contains(where: { $0.id == caseID }) else { return false }
            try projectStore.writeCaseFile(caseID, json: edited, in: current)
        } catch {
            if let key {
                let why = Self.describe(error)
                if caseEditFailures[key] != why { log.log(.warning, "cases", "\(entry.name) (\(caseID)): \(edit.what): \(why)") }
                caseEditFailures[key] = why
            } else {
                show("\(entry.name) was not changed", error)
            }
            return false
        }
        if let key { caseEditFailures[key] = nil }
        log.log(.info, "cases", "\(entry.name) (\(caseID)): \(edit.what)")
        // case.json is written; a failed manifest write offers Save Again (app-shell.md section 4, rule 4).
        mutateProject("The project was not saved") { store, project in try store.touchCase(caseID, in: &project) }
        return true
    }

    /// The case.json bytes the last check of the case's model was made with: its summary, validation and domain
    /// belong to these bytes (app-meshing.md, section 9: Mesh compares them with the file).
    func checkedCaseJSON(_ caseID: String) -> Data? {
        guard let file = cases.first(where: { $0.id == caseID })?.geometry?.file, !file.isEmpty else { return nil }
        return checkCache[file]?.key.cases.first { $0.id == caseID }?.json
    }

    /// Writes the core's derived reference values into every case in auto mode whose model's domain the core reported
    /// and which does not hold them yet (D-025). Each write applies only to the case bytes the domain was computed
    /// from; a refusal is kept for the Reference group and logged, never an alert. Returns whether anything was written.
    func writeAutoReferenceValues() async -> Bool {
        guard let projectURL = project?.url else { return false }
        var wrote = false
        for summary in cases {
            guard let reference = summary.reference, reference.referenceMode == .auto,
                  let file = summary.geometry?.file, !file.isEmpty,
                  let item = models.first(where: { $0.id == file }),
                  let report = item.domains[summary.id]?.report,
                  let change = CaseReferenceChange.autoValues(report: report, current: reference),
                  let used = checkCache[file]?.key.cases.first(where: { $0.id == summary.id })?.json else { continue }
            let edit = CaseEdit(what: "reference values from the core written (auto): \(change)",
                                pathPrefix: "case.reference", group: .reference, expected: used, apply: change.apply)
            if await applyCaseChange(summary.id, in: projectURL, edit) { wrote = true }
        }
        return wrote
    }

    // MARK: Simulation section

    /// The case the Simulation section shows: the chosen one while it exists, else the first.
    public var simulationCase: CaseSummary? {
        cases.first { $0.id == simulationCaseID } ?? cases.first
    }

    /// Shows a case in the Simulation section and points the 3D view at it: its model, placed by it.
    public func showSimulationCase(_ id: String?) {
        simulationCaseID = id
        guard let summary = simulationCase else { return }
        if let file = summary.geometry?.file, models.contains(where: { $0.id == file }) { selectedModel = file }
        viewCaseID = summary.id
    }

    /// The core's domain for a case, from its model's check; nil while there is no model or no check yet.
    public func domainState(_ caseID: String) -> CaseDomainState? {
        guard let summary = cases.first(where: { $0.id == caseID }), let file = summary.geometry?.file, !file.isEmpty,
              let item = models.first(where: { $0.id == file }) else { return nil }
        return item.domains[caseID]
    }

    /// The domain box's edges for the 3D view when the view shows the case's model placed by the case.
    public func domainPreview(_ caseID: String) -> RenderMeshData? {
        guard case .byCase(let id, _, _) = viewPlacement, id == caseID else { return nil }
        return domainState(caseID)?.box
    }

    // MARK: 3D view

    public var selectedModelItem: ModelItem? { models.first { $0.id == selectedModel } }

    /// The selected model's file when the view can show it (checked, with triangles); the view loads on a change.
    public var viewMeshRequest: ViewMeshKey? {
        guard let item = selectedModelItem, case .checked(let check) = item.state, check.triangles > 0 else { return nil }
        return ViewMeshKey(file: item.file)
    }

    /// Loads the selected model's render meshes off the main actor, once per file: a units or axes edit changes only
    /// the placement (advisor, slice 2). A load overtaken by another selection is dropped.
    public func loadViewMeshes() async {
        guard let item = selectedModelItem else {
            viewMeshesKey = nil
            viewMeshes = .placeholder(models.isEmpty ? "No model in this project." : "No model selected.")
            return
        }
        switch item.state {
        case .checking:
            viewMeshesKey = nil
            viewMeshes = .placeholder("Checking…")
            return
        case .failed:
            viewMeshesKey = nil
            viewMeshes = .placeholder("The core could not read this model, so there is nothing to show.")
            return
        case .checked(let check) where check.triangles == 0:
            viewMeshesKey = nil
            viewMeshes = .placeholder("The model has no triangles.")
            return
        case .checked:
            break
        }
        let key = ViewMeshKey(file: item.file)
        if viewMeshesKey == key {
            switch viewMeshes {
            case .loaded, .loading: return
            default: break
            }
        }
        viewMeshesKey = key
        viewMeshes = .loading
        lastPick = nil
        let core = self.core
        let url = item.file.url
        let result: ViewMeshState
        do {
            result = .loaded(try await Task.detached { try core.viewMeshes(file: url) }.value)
        } catch {
            result = .failed("The core could not load the model for the view: " + Self.describe(error))
        }
        guard viewMeshesKey == key, viewMeshRequest == key else { return }
        viewMeshes = result
        if case .failed(let why) = result { log.log(.warning, "geometry", "\(item.file.relativePath): \(why)") }
    }

    /// The cases using the selected model, in manifest order.
    public var viewCases: [CaseSummary] {
        guard let selectedModel else { return [] }
        return cases.filter { $0.geometry?.file == selectedModel }
    }

    public func setViewCase(_ id: String?) {
        viewCaseID = id
    }

    /// The placement the view uses: the picked case's matrix while it uses the model, else the first such case's,
    /// else file coordinates (section 3, rule 2).
    public var viewPlacement: ViewPlacement {
        let using = viewCases
        guard let summary = using.first(where: { $0.id == viewCaseID }) ?? using.first else { return .fileCoordinates }
        if let numbers = summary.placement, let placement = Placement(columnMajor: numbers) {
            return .byCase(id: summary.id, name: summary.entry.name, placement)
        }
        return .unavailable(caseName: summary.entry.name,
                            reason: summary.placementFailure ?? "The core gave no placement matrix.")
    }

    /// The last pick while the placement it was made with still holds.
    public var pickResult: PickResult? {
        guard let lastPick, lastPick.placement == viewPlacement else { return nil }
        return lastPick.result
    }

    /// Casts a ray given in the view's axes at the model through the core (section 5): the origin and direction
    /// are taken into file coordinates, the core's hit is placed back.
    public func pick(origin: SIMD3<Double>, direction: SIMD3<Double>) async {
        guard case .loaded(let meshes) = viewMeshes, let raycaster = meshes.raycaster else { return }
        let placementUsed = viewPlacement
        guard let placement = placementUsed.placement, placement.isInvertible else { return }
        let fileOrigin = placement.unplace(origin)
        let stretched = placement.unplaceDirection(direction)
        let length = simd_length(stretched)
        guard length > 0, length.isFinite else { return }
        let fileDirection = stretched / length
        let key = viewMeshesKey
        let result: PickResult
        do {
            let distance = try await Task.detached {
                try raycaster.raycast(origin: fileOrigin, direction: fileDirection)
            }.value
            result = distance.map { .hit(placement.place(fileOrigin + fileDirection * $0)) } ?? .miss
        } catch {
            result = .failed(Self.describe(error))
        }
        guard key == viewMeshesKey else { return }
        lastPick = (result, placementUsed)
    }

    nonisolated static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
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
