import AeroModel
import AeroServices
import Darwin
import Foundation

// The app model's Run (`Documentation/reports/app-solving.md`, sections 3.1-3.5; P8 step d): one action with two stages
// that holds the app's one engine slot from its start to its end: the Mesh action's path for the case's current inputs
// (a kept mesh reused, or Gmsh), then `CaseSolver` on that mesh. The state is stored in `AppModel`; the logic is here.

/// How the app model runs SU2; tests pass a stub stage and short intervals.
public struct SolvingSetup: Sendable {
    /// SU2's runner: SIGTERM, then SIGKILL after 30 s, not Gmsh's 5 s: SU2 writes its result files after SIGTERM
    /// (section 3.3, step 8).
    public var runner: EngineRunner
    public var pollInterval: TimeInterval
    public var enginesDirectory: URL
    /// Stages SU2 for a run (`SolverTools.stage`).
    public var stage: @Sendable (_ workspace: URL?, _ engines: URL) throws -> SolverTools
    /// Why SU2 cannot run from `workspace`, or nil (the Run button's blocker; staging happens at Run).
    public var missing: @Sendable (_ workspace: URL?) -> String?

    public static let killGrace: TimeInterval = 30
    /// Between SIGTERM and SIGKILL when SU2 of an earlier session is stopped.
    public var orphanKillGrace: TimeInterval = SolvingSetup.killGrace

    public init(runner: EngineRunner = ProcessEngineRunner(killGrace: SolvingSetup.killGrace), pollInterval: TimeInterval = 0.5,
                enginesDirectory: URL = SolverTools.enginesDirectory,
                stage: @escaping @Sendable (_ workspace: URL?, _ engines: URL) throws -> SolverTools = { workspace, engines in
                    try SolverTools.stage(workspace: workspace, engines: engines)
                },
                missing: @escaping @Sendable (_ workspace: URL?) -> String? = { workspace in
                    guard let workspace else { return SolverToolsError.noWorkspace.errorDescription }
                    let su2 = workspace.appendingPathComponent(SolverTools.sourcePath)
                    return FileManager.default.fileExists(atPath: su2.path)
                        ? nil : SolverToolsError.su2Missing(su2.path).errorDescription
                }) {
        self.runner = runner
        self.pollInterval = pollInterval
        self.enginesDirectory = enginesDirectory
        self.stage = stage
        self.missing = missing
    }
}

public enum RunStage: Equatable, Sendable {
    case meshing
    case solving
}

/// The Run that holds the engine slot; it belongs to the app, not to the open project, and is freed only when its task
/// has returned.
public struct RunJob: Equatable, Sendable {
    public var projectURL: URL
    public var caseID: String
    public var caseName: String
    public var stage: RunStage
    /// The solve while it runs (stage 2).
    public var solving: SolvingStatus?
    public var cancelling = false
    /// The iteration limit and residual target of the bytes the run started with (the case may be edited meanwhile).
    public var iterationLimit: Int?
    public var residualTarget: Double?
    let token: Int
}

/// One run folder of a case, as its files say (section 3.5).
public struct RunEntry: Identifiable, Equatable, Sendable {
    /// The folder's name, the run ID for runs of this app.
    public var id: String
    public var record: RunRecord?
    public var status: SolverStatus?
    public var forces: SolverForces?
    public var labels: RunLabels?
    /// Why the folder is not read as a run of this app.
    public var failure: String?

    /// Reads `run.json` and the core's files beside it; a missing or unreadable one leaves its part nil.
    public static func load(_ folder: URL) -> RunEntry {
        let id = folder.lastPathComponent
        let record: RunRecord
        do {
            record = try RunRecord.read(in: folder)
        } catch {
            return RunEntry(id: id, failure: "Not a run of this app: its run.json could not be read.")
        }
        func data(_ name: String) -> Data? { try? Data(contentsOf: folder.appendingPathComponent(name)) }
        let status = data(RunRecord.statusFile).flatMap { try? SolverStatus.parse($0) }
        let forces = data(RunRecord.forcesFile).flatMap { try? SolverForces.parse($0) }
        let validation = data(RunRecord.validationFile).flatMap { try? CoreIssue.parse(validation: $0) } ?? []
        return RunEntry(id: id, record: record, status: status, forces: forces,
                        labels: RunLabels.make(record: record, status: status, forces: forces, validation: validation))
    }
}

extension AppModel {
    /// Whether this case's Run holds the engine slot now, in the open project.
    public func isRunning(_ caseID: String) -> Bool {
        guard let job = runJob, let project else { return false }
        return job.caseID == caseID && job.projectURL == project.url
    }

    /// Whether any engine job runs (quit, close).
    public var engineJobRunning: Bool { meshingJob != nil || runJob != nil }

    /// Why a case's Run button is disabled, or nil when it may run: Mesh's reasons (the one slot, the model, the case's
    /// errors, Gmsh) and SU2's.
    public func runBlocker(_ caseID: String) -> String? {
        if let blocker = meshBlocker(caseID) { return blocker }
        for orphan in orphanRuns(caseID) {
            if case .running(let job) = orphan.kind {
                return "SU2 from an earlier session (PID \(job.pid)) still runs this case; stop it before running again."
            }
        }
        return solvingSetup.missing(workspaceRoot.map { URL(fileURLWithPath: $0, isDirectory: true) })
    }

    // MARK: SU2 left by an earlier session (section 3.6)

    /// Reads the temp folder's run folders that no live app owns; one of another project goes to the log once.
    func refreshSolverOrphans() {
        let holding = Set([runJob?.solving?.runID].compactMap { $0 })
        let found = RunOrphans.scan(engines: solvingSetup.enginesDirectory, holding: holding)
        for orphan in found where !loggedSolverOrphans.contains(orphan.id) {
            loggedSolverOrphans.insert(orphan.id)
            log.log(.warning, "run", "run \(orphan.id) of \(orphan.record.caseName) (\(orphan.record.project)) was left in "
                    + "\(orphan.folder.path): \(orphan.kind)")
        }
        if found != solverOrphans { solverOrphans = found }
        // While one runs, look again every second, so Run follows when it ends by itself (review, P8; Gmsh's watch).
        let running = found.contains { if case .running = $0.kind { return true } else { return false } }
        if !running {
            solverOrphanWatch?.cancel()
            solverOrphanWatch = nil
        } else if solverOrphanWatch == nil {
            solverOrphanWatch = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard let self, !Task.isCancelled else { return }
                    self.refreshSolverOrphans()
                }
            }
        }
    }

    /// The orphaned runs of a case of the open project.
    public func orphanRuns(_ caseID: String) -> [SolverOrphan] {
        guard let project else { return [] }
        let path = project.url.standardizedFileURL.path
        return solverOrphans.filter {
            $0.record.caseID == caseID && URL(fileURLWithPath: $0.record.project).standardizedFileURL.path == path
        }
    }

    /// Moves an orphaned run into its case's runs folder (an interrupted one gets the core's files first).
    public func moveOrphanRun(_ runID: String) async {
        guard let project, let orphan = solverOrphans.first(where: { $0.id == runID }),
              !solverOrphanWork.contains(runID) else { return }
        solverOrphanWork.insert(runID)
        let core = self.core
        let caseDirectory = project.caseDirectory(orphan.record.caseID)
        do {
            let record = try await Task.detached {
                try RunOrphans.recover(orphan, caseDirectory: caseDirectory, core: core)
            }.value
            log.log(.info, "run", "run \(runID) moved into the project (\(record.outcome.rawValue))")
        } catch {
            alert = AppAlert(title: "The run was not moved", message: Self.describe(error))
        }
        solverOrphanWork.remove(runID)
        await refreshProjectContent()
    }

    /// Stops SU2 of an earlier session: SIGTERM, then SIGKILL after the grace, each only while its PID still has the
    /// recorded start time. The run is then an interrupted one, to be moved.
    public func stopSolverOrphan(_ runID: String) async {
        guard let orphan = solverOrphans.first(where: { $0.id == runID }), case .running(let job) = orphan.kind,
              !solverOrphanWork.contains(runID) else { return }
        solverOrphanWork.insert(runID)
        let grace = solvingSetup.orphanKillGrace
        log.log(.info, "run", "stopping SU2 of an earlier session (PID \(job.pid)) in run \(runID)")
        let ended = await Task.detached { () -> Bool in
            guard job.send(SIGTERM) else { return true }
            let deadline = Date().addingTimeInterval(grace)
            while Date() < deadline {
                if !job.isAlive { return true }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            job.send(SIGKILL)
            for _ in 0..<40 {
                if !job.isAlive { return true }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            return !job.isAlive
        }.value
        if !ended { log.log(.warning, "run", "SU2 (PID \(job.pid)) still runs after SIGKILL") }
        solverOrphanWork.remove(runID)
        refreshSolverOrphans()
    }

    /// Runs a case (section 3.1): waits for pending edits, reads case.json from disk (the bytes its model was checked
    /// with, as Mesh does), then the two stages in one task that holds the slot. Returns when the Run has ended.
    public func runCase(_ caseID: String) async {
        await ensureMeshingTools()
        await caseEdits?.value
        if let project, let stored = try? Data(contentsOf: project.caseFile(caseID)), stored != checkedCaseJSON(caseID) {
            await refreshProjectContent()
        }
        if let blocker = runBlocker(caseID) {
            log.log(.warning, "run", "\(caseID): Run not started: \(blocker)")
            return
        }
        guard let project, let summary = cases.first(where: { $0.id == caseID }),
              let file = summary.geometry?.file, let item = models.first(where: { $0.id == file }),
              case .ready(let tools) = meshingTools else { return }
        let caseJSON: Data
        do {
            caseJSON = try Data(contentsOf: project.caseFile(caseID))
        } catch {
            runResults[caseID] = SolvingStatus(phase: .failed("case.json could not be read: \(Self.describe(error))"))
            return
        }
        guard caseJSON == checkedCaseJSON(caseID) else {
            runResults[caseID] = SolvingStatus(phase: .failed(
                "The case changed while Run was starting and has not been checked again yet: press Run again."))
            return
        }
        runTokens += 1
        let token = runTokens
        // The summary's settings are the normalised values of these same bytes (checked just above).
        runJob = RunJob(projectURL: project.url, caseID: caseID, caseName: summary.entry.name, stage: .meshing,
                        iterationLimit: summary.settings.map { Int($0.number(.iterations)) },
                        residualTarget: summary.settings?.number(.residualReduction), token: token)
        runResults[caseID] = nil
        log.log(.info, "run", "\(summary.entry.name) (\(caseID)): Run started")
        let task = Task { @MainActor in
            await self.performRun(token: token, project: project, caseID: caseID, caseName: summary.entry.name,
                                  caseJSON: caseJSON, modelFile: item.file.url, tools: tools)
        }
        runTask = task
        await task.value
    }

    private func performRun(token: Int, project: Project, caseID: String, caseName: String, caseJSON: Data,
                            modelFile: URL, tools: MeshingTools) async {
        let name = "\(caseName) (\(caseID))"
        func finish(_ final: SolvingStatus) async {
            guard runJob?.token == token else { return }
            runJob = nil
            activeSolver = nil
            runTask = nil
            switch final.phase {
            case .ended(let result):
                let where_ = result.moved ? "kept in the project" : "left in \(result.folder.path): \(result.moveFailure ?? "")"
                log.log(result.moved ? .info : .warning, "run",
                        "\(name): run \(result.record.runID) \(result.record.outcome.rawValue), \(where_)")
            case .failed(let why): log.log(.warning, "run", "\(name): Run failed: \(why)")
            case .cancelled: log.log(.info, "run", "\(name): Run cancelled before SU2 started; nothing was kept")
            case .preparing, .solving, .finishing, .moving: break
            }
            for note in final.notes { log.log(.warning, "run", "\(name): \(note)") }
            // A result belongs to its project: after a switch it is in the log and on disk, not on screen.
            guard self.project?.url == project.url else { return }
            runResults[caseID] = final
            await refreshProjectContent()
        }

        // Stage 1: the mesh for the case's current inputs, through Mesh's path and slot readers (section 3.1).
        let store = CaseMeshStore(caseDirectory: project.caseDirectory(caseID))
        let mesher = CaseMesher(core: core, runner: meshingSetup.runner, store: store,
                                request: .init(modelFile: modelFile, caseJSON: caseJSON, caseID: caseID,
                                               project: project.url, tools: tools),
                                pollInterval: meshingSetup.pollInterval)
        meshingTokens += 1
        let meshToken = meshingTokens
        meshingJob = MeshingJob(projectURL: project.url, caseID: caseID, caseName: caseName,
                                status: MeshingStatus(phase: .preparing), forRun: true, token: meshToken)
        activeMesher = mesher
        meshingResults[caseID] = nil
        if runJob?.cancelling == true { cancelMeshing() }
        let meshTask = Task { @MainActor in await self.runMeshing(mesher, token: meshToken) }
        meshingTask = meshTask
        await meshTask.value
        guard runJob?.token == token else { return }
        guard case .kept(let kept, _)? = meshingResults[caseID]?.phase else {
            switch meshingResults[caseID]?.phase {
            case .cancelled?: await finish(SolvingStatus(phase: .cancelled))
            case .failed(let why)?: await finish(SolvingStatus(phase: .failed("The mesh stage failed: \(why)")))
            default: await finish(SolvingStatus(phase: .failed("The mesh stage ended without a mesh.")))
            }
            return
        }
        if runJob?.cancelling == true { return await finish(SolvingStatus(phase: .cancelled)) }

        // Free space between the stages, once the mesh's size is known (section 3.1).
        let low = lowSpaceBytes(project: project.manifest)
        for (path, factor) in [(NSTemporaryDirectory(), Int64(3)), (project.url.path, Int64(2))] {
            let status = monitor.check(path: path, lowSpaceBytes: low, checkAccess: false)
            if case .refused(let why) = monitor.preflight(status, requiredBytes: factor * kept.meshBytes, lowSpaceBytes: low) {
                return await finish(SolvingStatus(phase: .failed("Not enough free space for the run at \(path): \(why)")))
            }
        }
        // SU2, staged in the temp folder (section 3.2).
        let setup = solvingSetup
        let workspace = workspaceRoot.map { URL(fileURLWithPath: $0, isDirectory: true) }
        let su2: SolverTools
        do {
            su2 = try await Task.detached { try setup.stage(workspace, setup.enginesDirectory) }.value
        } catch {
            return await finish(SolvingStatus(phase: .failed(Self.describe(error))))
        }
        guard runJob?.token == token else { return }
        if runJob?.cancelling == true { return await finish(SolvingStatus(phase: .cancelled)) }

        // Stage 2: SU2 on the kept mesh (section 3.3).
        let solver = CaseSolver(core: core, runner: setup.runner,
                                request: .init(caseJSON: caseJSON, caseID: caseID, caseName: caseName, project: project.url,
                                               caseDirectory: project.caseDirectory(caseID), meshID: kept.id,
                                               meshFile: store.meshDirectory(kept.id).appendingPathComponent(CaseMeshStore.meshFile),
                                               tools: su2, enginesDirectory: setup.enginesDirectory),
                                pollInterval: setup.pollInterval)
        activeSolver = solver
        runJob?.stage = .solving
        log.log(.info, "run", "\(name): SU2 on \(kept.id) (\(su2.su2.path))")
        let (stream, continuation) = AsyncStream<SolvingStatus>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let run = Task.detached { () -> SolvingStatus in
            let final = await solver.run { continuation.yield($0) }
            continuation.finish()
            return final
        }
        for await status in stream where runJob?.token == token {
            runJob?.solving = status
        }
        await finish(await run.value)
    }

    /// Asks the Run to stop: in its mesh stage Gmsh is cancelled; before SU2 starts it never starts; SU2 gets SIGTERM,
    /// then SIGKILL after the solver's grace; once the move has begun it is too late (section 3.3).
    public func cancelRun() {
        guard let job = runJob else { return }
        if !job.cancelling { log.log(.info, "run", "\(job.caseName) (\(job.caseID)): Cancel asked for") }
        runJob?.cancelling = true
        if job.stage == .meshing, meshingJob?.forRun == true { cancelMeshing() }
        activeSolver?.cancel()
    }
}
