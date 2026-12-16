import AeroModel
import AeroServices
import Darwin
import Foundation

// The app model's meshing (`Documentation/reports/app-meshing.md`, sections 4.1-4.5; P6 step d2): Gmsh as this launch
// found it, the Mesh action through `CaseMesher` (one engine job at a time in the app, the user's P6 decision 4),
// cancel and stop, Gmsh left running by an earlier session, mesh edits, kept meshes with their reports and the wall
// preview. The state is stored in `AppModel`; the logic is here.

/// Finds Gmsh for the app; injectable, so tests never start Python.
public struct MeshingToolsLocator: Sendable {
    public var locate: @Sendable (_ workspace: URL?) async throws -> MeshingTools

    public init(locate: @escaping @Sendable (_ workspace: URL?) async throws -> MeshingTools) {
        self.locate = locate
    }

    /// Gmsh as the app runs it (D-026): Apple's Python and the workspace's `MeshingTools/gmsh-run.py`, the version
    /// printed by `gmsh-run.py -version` (section 4.4, step 6).
    public static let gmsh = MeshingToolsLocator { workspace in
        let found = try MeshingTools.locate(workspace: workspace)
        let version = try await MeshingTools.readVersion(
            command: MeshingTools.versionCommand(python: found.python, wrapper: found.wrapper))
        return MeshingTools(python: found.python, wrapper: found.wrapper, gmshVersion: version)
    }
}

/// How the app model runs engines; tests pass a stub locator and short intervals.
public struct MeshingSetup: Sendable {
    public var tools: MeshingToolsLocator
    public var runner: EngineRunner
    /// How often the capture log is read while Gmsh runs.
    public var pollInterval: TimeInterval
    /// Between SIGTERM and SIGKILL when Gmsh of an earlier session is stopped.
    public var orphanKillGrace: TimeInterval

    public init(tools: MeshingToolsLocator = .gmsh, runner: EngineRunner = ProcessEngineRunner(),
                pollInterval: TimeInterval = 0.5, orphanKillGrace: TimeInterval = 5) {
        self.tools = tools
        self.runner = runner
        self.pollInterval = pollInterval
        self.orphanKillGrace = orphanKillGrace
    }
}

/// Gmsh as this launch found it, looked for once per workspace (section 4.4, steps 1 and 6).
public enum MeshingToolsState: Equatable, Sendable {
    case unknown
    case checking
    case ready(MeshingTools)
    case unavailable(String)
}

/// The Mesh action that runs; one at a time in the app. It belongs to the app, not to the open project: its slot is
/// freed only when its run has returned (advisor, session 20).
public struct MeshingJob: Equatable, Sendable {
    public var projectURL: URL
    public var caseID: String
    public var caseName: String
    public var status: MeshingStatus
    /// Cancel was asked for: Gmsh gets SIGTERM, then SIGKILL after the runner's grace period.
    public var cancelling = false
    /// The mesh stage of a Run (app-solving.md, section 3.1): every reader of `meshingJob` sees its Gmsh as Mesh's.
    public var forRun = false
    let token: Int
}

/// Gmsh from an earlier session that still runs in a case's staging folder, named by its `job.json` (section 4.3).
public struct MeshingOrphan: Equatable, Sendable {
    public var record: EngineJobRecord
    public var stopping = false
}

/// A kept mesh's `mesh-report.json`, read once: kept meshes never change (D-022).
public enum KeptMeshReportState: Equatable, Sendable {
    case report(MeshReport)
    case failed(String)
}

/// A kept mesh's wall for the 3D view, as line segments (each triangle edge once), in wind axes.
public enum MeshWallState: Equatable, Sendable {
    case loading
    case loaded(RenderMeshData)
    case failed(String)
}

extension AppModel {
    // MARK: Gmsh

    /// Looks for Gmsh once per workspace: the wrapper, Python and the version. The answer is kept until the workspace
    /// changes or `recheckMeshingTools` is called.
    public func ensureMeshingTools() async {
        let key = workspaceRoot ?? ""
        if meshingToolsKey == key {
            if let pending = meshingToolsTask { await pending.value }
            return
        }
        meshingToolsKey = key
        meshingToolsGeneration += 1
        let generation = meshingToolsGeneration
        meshingTools = .checking
        let locator = meshingSetup.tools
        let workspace = workspaceRoot.map { URL(fileURLWithPath: $0, isDirectory: true) }
        let task = Task { @MainActor in
            let state: MeshingToolsState
            do {
                state = .ready(try await locator.locate(workspace))
            } catch {
                state = .unavailable(Self.describe(error))
            }
            guard self.meshingToolsGeneration == generation else { return }
            self.meshingTools = state
            self.meshingToolsTask = nil
            switch state {
            case .ready(let tools): self.log.log(.info, "mesh", "Gmsh found: \(tools.mesher)")
            case .unavailable(let why): self.log.log(.warning, "mesh", "Gmsh unavailable: \(why)")
            case .unknown, .checking: break
            }
        }
        meshingToolsTask = task
        await task.value
    }

    /// Forgets the answer and looks for Gmsh again.
    public func recheckMeshingTools() async {
        meshingToolsKey = nil
        meshingToolsTask = nil
        await ensureMeshingTools()
    }

    /// After a change of the workspace: the next `ensureMeshingTools` looks again.
    func forgetMeshingTools() {
        meshingToolsKey = nil
        meshingToolsTask = nil
        meshingToolsGeneration += 1
        meshingTools = .unknown
    }

    // MARK: Mesh

    /// Whether this case's Mesh action runs now, in the open project.
    public func isMeshing(_ caseID: String) -> Bool {
        guard let job = meshingJob, let project else { return false }
        return job.caseID == caseID && job.projectURL == project.url
    }

    /// Why a case's Mesh button is disabled, or nil when it may run (section 4.4, step 1).
    public func meshBlocker(_ caseID: String) -> String? {
        guard let project else { return "No project is open." }
        guard let summary = cases.first(where: { $0.id == caseID }) else { return "The case is not in this project." }
        // A Run holds the one engine slot from its start to its end (app-solving.md, section 3.1).
        if let run = runJob {
            if run.caseID == caseID && run.projectURL == project.url { return "A run of this case is in progress." }
            return "A run of \(run.caseName) is in progress; one engine job runs at a time."
        }
        if let job = meshingJob {
            if job.caseID == caseID && job.projectURL == project.url { return "Gmsh is meshing this case." }
            return "Gmsh is meshing \(job.caseName); one engine job runs at a time."
        }
        if let orphan = meshingOrphans[caseID] {
            return "Gmsh from an earlier session (PID \(orphan.record.pid)) still runs in this case's staging folder; "
                + "stop it before meshing again."
        }
        if summary.missing { return "This case's case.json is missing." }
        if let error = summary.readError { return "This case's case.json could not be read: \(error)" }
        guard let file = summary.geometry?.file, !file.isEmpty else {
            return "The case uses no model: choose one in the Geometry section."
        }
        guard let item = models.first(where: { $0.id == file }) else {
            return "The case's model \(file) is not in this project's geometry folder."
        }
        switch item.state {
        case .checking: return "The core is checking the model…"
        case .failed(let why): return "The core could not read the model: \(why)"
        case .checked(let check) where !check.meshable:
            let why = check.issues.first { $0.severity == "error" }?.message
            return "The core's check says the model cannot be meshed" + (why.map { ": \($0)" } ?? ".")
        case .checked: break
        }
        if let validation = summary.validation {
            if let failure = validation.failure { return "The core could not validate the case: \(failure)" }
            if let error = validation.pathIssues.first(where: { $0.severity == "error" }) {
                return "The case has an error at \(error.path): \(error.message)"
            }
        }
        if let failure = domainState(caseID)?.failure { return "The core could not build the domain: \(failure)" }
        switch meshingTools {
        case .unknown, .checking: return "Looking for Gmsh…"
        case .unavailable(let why): return why
        case .ready: return nil
        }
    }

    /// Meshes a case (section 4.4): waits for pending case edits and reads case.json from disk, so the key's reference
    /// mode is the file's (D-027; advisor, session 20); the model file, its check and the validation must belong to
    /// those same bytes, so a case written but not yet read in is read in first (review, session 20). Then
    /// `CaseMesher` runs off the main actor and its statuses reach `meshingJob` as they come. Returns when the action
    /// has ended.
    public func meshCase(_ caseID: String) async {
        await ensureMeshingTools()
        await caseEdits?.value
        if let project, let stored = try? Data(contentsOf: project.caseFile(caseID)), stored != checkedCaseJSON(caseID) {
            await refreshProjectContent()
        }
        if let blocker = meshBlocker(caseID) {
            log.log(.warning, "mesh", "\(caseID): Mesh not started: \(blocker)")
            return
        }
        guard let project, let summary = cases.first(where: { $0.id == caseID }),
              let file = summary.geometry?.file, let item = models.first(where: { $0.id == file }),
              case .ready(let tools) = meshingTools else { return }
        let caseJSON: Data
        do {
            caseJSON = try Data(contentsOf: project.caseFile(caseID))
        } catch {
            meshingResults[caseID] = MeshingStatus(phase: .failed("case.json could not be read: \(Self.describe(error))"))
            return
        }
        guard caseJSON == checkedCaseJSON(caseID) else {
            meshingResults[caseID] = MeshingStatus(phase: .failed(
                "The case changed while Mesh was starting and has not been checked again yet: press Mesh again."))
            return
        }
        let mesher = CaseMesher(core: core, runner: meshingSetup.runner,
                                store: CaseMeshStore(caseDirectory: project.caseDirectory(caseID)),
                                request: .init(modelFile: item.file.url, caseJSON: caseJSON, caseID: caseID,
                                               project: project.url, tools: tools),
                                pollInterval: meshingSetup.pollInterval)
        meshingTokens += 1
        let token = meshingTokens
        meshingJob = MeshingJob(projectURL: project.url, caseID: caseID, caseName: summary.entry.name,
                                status: MeshingStatus(phase: .preparing), token: token)
        activeMesher = mesher
        meshingResults[caseID] = nil
        log.log(.info, "mesh", "\(summary.entry.name) (\(caseID)): Mesh started; \(tools.mesher)")
        let task = Task { @MainActor in await self.runMeshing(mesher, token: token) }
        meshingTask = task
        await task.value
    }

    /// Runs the mesher detached; one loop on the main actor takes its statuses in order (the newest when it falls
    /// behind); the final status settles the job.
    func runMeshing(_ mesher: CaseMesher, token: Int) async {
        let (stream, continuation) = AsyncStream<MeshingStatus>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let run = Task.detached { () -> MeshingStatus in
            let final = await mesher.run { continuation.yield($0) }
            continuation.finish()
            return final
        }
        for await status in stream where meshingJob?.token == token {
            meshingJob?.status = status
        }
        let final = await run.value
        guard let job = meshingJob, job.token == token else { return }
        meshingJob = nil
        activeMesher = nil
        meshingTask = nil
        let name = "\(job.caseName) (\(job.caseID))"
        switch final.phase {
        case .kept(let kept, let reused):
            log.log(.info, "mesh", "\(name): " + (reused ? "uses the kept mesh \(kept.id)"
                : "kept \(kept.id): \(kept.cells.map(String.init) ?? "?") cells, \(kept.verdict ?? "no verdict")"))
        case .failed(let why): log.log(.warning, "mesh", "\(name): Mesh failed: \(why)")
        case .cancelled: log.log(.info, "mesh", "\(name): Mesh cancelled; nothing was kept")
        case .preparing, .meshing, .reporting: break
        }
        for note in final.notes { log.log(.warning, "mesh", "\(name): \(note)") }
        // A result belongs to its project: after a switch it is in the log and on disk, not on screen.
        guard project?.url == job.projectURL else { return }
        meshingResults[job.caseID] = final
        if case .kept(let kept, _) = final.phase { selectedMeshIDs[job.caseID] = kept.id }
        await refreshProjectContent()
    }

    /// Asks the running Mesh action to stop: before Gmsh starts it never starts; Gmsh gets SIGTERM, then SIGKILL.
    public func cancelMeshing() {
        guard let job = meshingJob, let mesher = activeMesher else { return }
        if !job.cancelling { log.log(.info, "mesh", "\(job.caseName) (\(job.caseID)): Cancel asked for") }
        meshingJob?.cancelling = true
        mesher.cancel()
    }

    /// Cancels the running engine job, a Mesh action or a Run (either stage, the move included), and waits until it has
    /// ended (closing, opening another project, removing its case, quitting).
    public func stopMeshingAndWait() async {
        if runJob != nil {
            cancelRun()
            await runTask?.value
        }
        guard meshingJob != nil else { return }
        cancelMeshing()
        await meshingTask?.value
    }

    // MARK: Gmsh of an earlier session

    /// Reads each case's `meshes/.staging/job.json` and keeps those naming a live process; while one is known it is
    /// looked at again every second, so the Mesh button follows when it ends by itself.
    func refreshOrphans() {
        guard let project else {
            if !meshingOrphans.isEmpty { meshingOrphans = [:] }
            orphanWatch?.cancel()
            orphanWatch = nil
            return
        }
        var found: [String: MeshingOrphan] = [:]
        for entry in project.manifest.cases {
            // The running job writes job.json too: its case is never an orphan (advisor, session 20).
            if let job = meshingJob, job.projectURL == project.url, job.caseID == entry.id { continue }
            let staging = CaseMeshStore(caseDirectory: project.caseDirectory(entry.id)).stagingDirectory
            guard let record = EngineJobRecord.read(in: staging), record.isAlive else { continue }
            found[entry.id] = MeshingOrphan(record: record, stopping: meshingOrphans[entry.id]?.stopping ?? false)
        }
        if found != meshingOrphans { meshingOrphans = found }
        if found.isEmpty {
            orphanWatch?.cancel()
            orphanWatch = nil
        } else if orphanWatch == nil {
            orphanWatch = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard let self, !Task.isCancelled else { return }
                    self.refreshOrphans()
                    if self.meshingOrphans.isEmpty { return }
                }
            }
        }
    }

    /// Stops Gmsh of an earlier session in a case's staging folder: SIGTERM, then SIGKILL after the grace period, each
    /// only while its PID still has the recorded start time (section 4.3). A second call while a stop runs waits for
    /// it (Remove Case after Stop; review, session 20).
    public func stopOrphan(_ caseID: String) async {
        guard let project else { return }
        let key = project.caseDirectory(caseID).path
        if let running = orphanStops[key] {
            await running.value
            return
        }
        guard let orphan = meshingOrphans[caseID] else { return }
        let task = Task { @MainActor in
            await self.performOrphanStop(caseID, orphan.record, projectURL: project.url)
            self.orphanStops[key] = nil
        }
        orphanStops[key] = task
        await task.value
    }

    private func performOrphanStop(_ caseID: String, _ record: EngineJobRecord, projectURL: URL) async {
        meshingOrphans[caseID]?.stopping = true
        let grace = meshingSetup.orphanKillGrace
        log.log(.info, "mesh", "\(caseID): stopping Gmsh of an earlier session (PID \(record.pid))")
        let ended = await Task.detached { () -> Bool in
            guard record.send(SIGTERM) else { return true }
            let deadline = Date().addingTimeInterval(grace)
            while Date() < deadline {
                if !record.isAlive { return true }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            record.send(SIGKILL)
            for _ in 0..<40 {
                if !record.isAlive { return true }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            return !record.isAlive
        }.value
        if !ended { log.log(.warning, "mesh", "\(caseID): Gmsh (PID \(record.pid)) still runs after SIGKILL") }
        // A project closed or switched meanwhile: its state is gone, another project's must not be touched.
        guard project?.url == projectURL else { return }
        meshingOrphans[caseID]?.stopping = false
        refreshOrphans()
    }

    /// A removed case's results, selection, reports and walls go with it.
    func forgetCaseMeshState(_ caseID: String) {
        meshingResults[caseID] = nil
        selectedMeshIDs[caseID] = nil
        keptMeshReports = keptMeshReports.filter { !$0.key.hasPrefix(caseID + "/") }
        meshWalls = meshWalls.filter { !$0.key.hasPrefix(caseID + "/") }
    }

    // MARK: Mesh settings

    /// Picks a preset, or changes the wake or the flags, judged by the core first (section 4.1; D-024).
    public func changeCaseMesh(_ caseID: String, _ change: CaseMeshChange) async {
        guard let url = project?.url else { return }
        await applyCaseChange(caseID, in: url, CaseEdit(what: "mesh changed: \(change)", pathPrefix: "case.mesh",
                                                        group: .mesh, apply: change.apply))
        await refreshProjectContent()
    }

    /// Edits preset-fixed numbers: the case becomes `custom` with the values in effect taken from the stored case
    /// inside the serialised edit, so an edit still queued is never undone (advisor, session 20).
    public func changeCaseMeshNumbers(_ caseID: String, _ edits: [MeshNumber: Double]) async {
        guard let url = project?.url else { return }
        let core = self.core
        let what = edits.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.rawValue) \($0.value)" }
            .joined(separator: ", ")
        await applyCaseChange(caseID, in: url, CaseEdit(what: "mesh changed: \(what)", pathPrefix: "case.mesh",
                                                        group: .mesh, apply: { stored in
            let inEffect = try CaseMeshSettings.parse(normalizedCase: try core.normalizeCaseJSON(stored)).values
            return try CaseMeshChange.numbers(edits, inEffect: inEffect).apply(to: stored)
        }))
        await refreshProjectContent()
    }

    // MARK: Kept meshes

    /// The kept mesh shown for a case: the chosen one while it is kept, else the newest.
    public func selectedKeptMesh(_ caseID: String) -> KeptMesh? {
        guard let summary = cases.first(where: { $0.id == caseID }) else { return nil }
        return summary.meshes.first { $0.id == selectedMeshIDs[caseID] } ?? summary.meshes.first
    }

    public func selectKeptMesh(_ caseID: String, _ meshID: String) {
        selectedMeshIDs[caseID] = meshID
    }

    public func keptMeshReport(_ caseID: String, _ meshID: String) -> KeptMeshReportState? {
        keptMeshReports[caseID + "/" + meshID]
    }

    /// Reads the report of every kept mesh not read yet (kept meshes never change).
    func loadKeptMeshReports(_ project: Project, _ summaries: [CaseSummary]) {
        for summary in summaries {
            let store = CaseMeshStore(caseDirectory: project.caseDirectory(summary.id))
            for kept in summary.meshes where keptMeshReports[summary.id + "/" + kept.id] == nil {
                let file = store.meshDirectory(kept.id).appendingPathComponent(CaseMeshStore.reportFile)
                let state: KeptMeshReportState
                if !FileManager.default.fileExists(atPath: file.path) {
                    state = .failed("No mesh-report.json was kept with this mesh.")
                } else {
                    do {
                        state = .report(try MeshReport.parse(try Data(contentsOf: file)))
                    } catch {
                        state = .failed(Self.describe(error))
                    }
                }
                keptMeshReports[summary.id + "/" + kept.id] = state
            }
        }
    }

    /// The selected kept mesh's wall state, while the wall is shown.
    public func meshWallState(_ caseID: String) -> MeshWallState? {
        guard showsMeshWall, let kept = selectedKeptMesh(caseID) else { return nil }
        return meshWalls[caseID + "/" + kept.id]
    }

    /// Loads the selected kept mesh's wall once (the core's `wall` marker; edges built off the main actor). A load
    /// overtaken by another selection fills its own entry only.
    public func loadMeshWall(_ caseID: String) async {
        guard showsMeshWall, let project, let kept = selectedKeptMesh(caseID) else { return }
        let key = caseID + "/" + kept.id
        guard meshWalls[key] == nil else { return }
        meshWalls[key] = .loading
        let file = CaseMeshStore(caseDirectory: project.caseDirectory(caseID)).meshDirectory(kept.id)
            .appendingPathComponent(CaseMeshStore.meshFile)
        let core = self.core
        let state: MeshWallState
        do {
            state = .loaded(try await Task.detached { () -> RenderMeshData in
                let wall = try core.meshWall(meshFile: file)
                return RenderMeshData(positions: wall.positions, normals: [],
                                      indices: MeshEdges.unique(triangles: wall.indices), bounds: wall.bounds)
            }.value)
        } catch {
            state = .failed("The core could not read the mesh's wall: " + Self.describe(error))
        }
        guard self.project?.url == project.url else { return }
        meshWalls[key] = state
        if case .failed(let why) = state { log.log(.warning, "mesh", "\(caseID)/\(kept.id): \(why)") }
    }

    /// The wall's edges for the 3D view, when the view shows the case's model placed by the case. In the mesh frame:
    /// drawn with `meshWallMatrix`, and only when it is known (D-032).
    public func meshWallPreview(_ caseID: String) -> RenderMeshData? {
        guard case .byCase(let id, _, _) = viewPlacement, id == caseID,
              case .loaded(let wall)? = meshWallState(caseID), meshWallMatrix(caseID) != nil else { return nil }
        return wall
    }

    /// W for the selected kept mesh's wall: the mesh frame to wind axes, from the case's refresh (D-032).
    public func meshWallMatrix(_ caseID: String) -> Placement? {
        guard let kept = selectedKeptMesh(caseID),
              let numbers = cases.first(where: { $0.id == caseID })?.meshToWind[kept.id] else { return nil }
        return Placement(columnMajor: numbers)
    }
}
