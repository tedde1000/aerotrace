import AeroModel
import Darwin
import Foundation

/// What `CaseSolver` needs from libAeroCore (`Documentation/reports/app-solving.md`, sections 3.3 and 4). The app's
/// `CoreAccess` refines it; tests use a fake. Every member may be called off the main actor.
public protocol SolverCore: Sendable {
    /// `aero_solver_prepare`: writes `config.cfg`, `case.snapshot.json`, `run-inputs.json` and the `mesh.su2` link into
    /// `runDirectory` and returns the job spec, unparsed. D-025 checks auto reference values against `mesh-inputs.json`
    /// beside `meshFile`.
    func solverPrepare(caseJSON: Data, meshFile: URL, runDirectory: URL, toolsJSON: String) throws -> Data
    /// `aero_solver_history_json` from `fromRow` on, unparsed.
    func solverHistory(runDirectory: URL, fromRow: Int) throws -> Data
    /// `aero_solver_status_json`, unparsed.
    func solverStatus(caseJSON: Data, runDirectory: URL) throws -> Data
    /// `aero_solver_forces_json`, unparsed.
    func solverForces(caseJSON: Data, runDirectory: URL) throws -> Data
    /// `aero_case_validate_json`, unparsed.
    func validateCaseJSON(_ caseJSON: Data) throws -> Data
}

public enum SolverToolsError: Error, Equatable, LocalizedError, Sendable {
    case noWorkspace
    case su2Missing(String)
    case stagingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noWorkspace: return "No workspace is set, so SU2 cannot be found."
        case .su2Missing(let path): return "SU2 not found at \(path)."
        case .stagingFailed(let detail): return "SU2 could not be copied to the temporary folder: \(detail)"
        }
    }
}

/// SU2 as the app runs it (D-018, D-026): a copy of the workspace's build in the temp folder, which DeepGuard does
/// not watch (section 3.2).
public struct SolverTools: Equatable, Sendable {
    public static let sourcePath = "Solvers/su2/bin/SU2_CFD"

    /// `<temp>/aerotrace-app-engines`: the staged SU2 and the run folders while SU2 runs.
    public static var enginesDirectory: URL {
        URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("aerotrace-app-engines", isDirectory: true)
    }

    /// The staged executable.
    public var su2: URL

    public init(su2: URL) { self.su2 = su2 }

    /// `tools_json` for `aero_solver_prepare`.
    public var toolsJSON: String {
        let data = try? JSONSerialization.data(withJSONObject: ["su2": su2.path], options: [.sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// Copies the workspace's SU2 to `engines/su2/SU2_CFD` when the copy is missing or its size or modification date
    /// differ from the source's: to a hidden name, mode 755, then one rename (a running SU2 keeps its file).
    @discardableResult
    public static func stage(workspace: URL?, engines: URL = enginesDirectory) throws -> SolverTools {
        guard let workspace else { throw SolverToolsError.noWorkspace }
        let fm = FileManager.default
        let source = workspace.appendingPathComponent(sourcePath)
        guard fm.fileExists(atPath: source.path) else { throw SolverToolsError.su2Missing(source.path) }
        let folder = engines.appendingPathComponent("su2", isDirectory: true)
        let staged = folder.appendingPathComponent("SU2_CFD")
        let partial = folder.appendingPathComponent(".SU2_CFD-\(UUID().uuidString)")
        do {
            let attributes = try fm.attributesOfItem(atPath: source.path)
            let size = (attributes[.size] as? NSNumber)?.int64Value
            let date = attributes[.modificationDate] as? Date
            // The date set on the copy keeps less precision than the source's: equal within a second.
            if let current = try? fm.attributesOfItem(atPath: staged.path),
               (current[.size] as? NSNumber)?.int64Value == size, let date,
               let stagedDate = current[.modificationDate] as? Date, abs(stagedDate.timeIntervalSince(date)) < 1,
               fm.isExecutableFile(atPath: staged.path) {
                return SolverTools(su2: staged)
            }
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: partial) }
            try fm.copyItem(at: source, to: partial)
            var set: [FileAttributeKey: Any] = [.posixPermissions: 0o755]
            if let date { set[.modificationDate] = date }
            try fm.setAttributes(set, ofItemAtPath: partial.path)
            guard rename(partial.path, staged.path) == 0 else {
                throw SolverToolsError.stagingFailed(String(cString: strerror(errno)))
            }
            return SolverTools(su2: staged)
        } catch let error as SolverToolsError {
            throw error
        } catch {
            throw SolverToolsError.stagingFailed((error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
    }
}

/// Why a solve could not start, or a step on the way failed.
public struct SolvingError: Error, Equatable, LocalizedError, Sendable {
    public var detail: String
    public init(_ detail: String) { self.detail = detail }
    public var errorDescription: String? { detail }
}

/// Where one solve stands (section 3.3).
public enum SolvingPhase: Equatable, Sendable {
    case preparing
    case solving
    /// SU2 has ended: the last reads and the core's verdict files.
    case finishing
    /// Into the project; a cancel is too late from here on.
    case moving
    /// The run is kept: in the project, or still in the temp folder when the move failed (`RunResult.moved`).
    case ended(RunResult)
    /// Nothing ran and nothing is kept.
    case failed(String)
    /// Cancelled before SU2 started: nothing is kept.
    case cancelled

    public var isFinished: Bool {
        switch self {
        case .ended, .failed, .cancelled: return true
        case .preparing, .solving, .finishing, .moving: return false
        }
    }
}

/// A run that SU2 started: its record and where its folder is.
public struct RunResult: Equatable, Sendable {
    public var record: RunRecord
    public var folder: URL
    public var moved: Bool
    /// Why the move failed; the temp folder then holds the only copy.
    public var moveFailure: String?
}

/// Everything the Run group shows about one solve.
public struct SolvingStatus: Equatable, Sendable {
    public var phase: SolvingPhase
    public var runID: String?
    public var history = SolverHistory()
    public var status: SolverStatus?
    /// The last lines of `solver.log`.
    public var logTail: [String] = []
    /// SU2's process while it runs.
    public var pid: Int32?
    public var started: Date?
    public var exit: EngineExit?
    /// What the app noticed on the way: a call that failed, a file not written.
    public var notes: [String] = []

    public init(phase: SolvingPhase) { self.phase = phase }
}

/// One solve of one case on a kept mesh (section 3.3): the core prepares a run folder in the temp folder, the mesh
/// link becomes a copy, SU2 runs there through the engine runner while its history, the core's status and its log are
/// read, and the folder is moved into the case's `runs/`. `run` is called once; `cancel` may come from any thread.
public final class CaseSolver: @unchecked Sendable {
    public struct Request: Sendable {
        /// The stored bytes the run starts with.
        public var caseJSON: Data
        public var caseID: String
        public var caseName: String
        /// The project's folder, recorded in `run.json` and `job.json`.
        public var project: URL
        /// The case's folder in the project; the run moves into its `runs/`.
        public var caseDirectory: URL
        public var meshID: String
        /// The kept mesh's `mesh.su2`, beside its `mesh-inputs.json` (D-025).
        public var meshFile: URL
        public var tools: SolverTools
        public var enginesDirectory: URL

        public init(caseJSON: Data, caseID: String, caseName: String, project: URL, caseDirectory: URL, meshID: String,
                    meshFile: URL, tools: SolverTools, enginesDirectory: URL = SolverTools.enginesDirectory) {
            self.caseJSON = caseJSON
            self.caseID = caseID
            self.caseName = caseName
            self.project = project
            self.caseDirectory = caseDirectory
            self.meshID = meshID
            self.meshFile = meshFile
            self.tools = tools
            self.enginesDirectory = enginesDirectory
        }
    }

    public static let logTailLines = 200

    private let core: SolverCore
    private let runner: EngineRunner
    private let request: Request
    private let pollInterval: TimeInterval
    private let lock = NSLock()
    private var cancelRequested = false
    private var moving = false
    private var engine: RunningEngine?

    public init(core: SolverCore, runner: EngineRunner, request: Request, pollInterval: TimeInterval = 0.5) {
        self.core = core
        self.runner = runner
        self.request = request
        self.pollInterval = pollInterval
    }

    /// Before SU2 starts it never starts; while it runs it gets SIGTERM, then SIGKILL after the runner's grace; once the
    /// move has begun it is too late.
    public func cancel() {
        let running: RunningEngine? = lock.withLock {
            guard !moving else { return nil }
            cancelRequested = true
            return engine
        }
        running?.cancel()
    }

    private var isCancelled: Bool { lock.withLock { cancelRequested } }

    /// Runs the solve and returns its final status; `update` gets every change, off the main actor.
    public func run(update: @escaping @Sendable (SolvingStatus) -> Void = { _ in }) async -> SolvingStatus {
        var status = SolvingStatus(phase: .preparing)
        let runID = RunID.make()
        status.runID = runID
        update(status)
        func end(_ phase: SolvingPhase) -> SolvingStatus {
            status.phase = phase
            status.pid = nil
            update(status)
            return status
        }
        let fm = FileManager.default
        let runDirectory = request.enginesDirectory.appendingPathComponent("runs/\(runID)", isDirectory: true)
        // Before SU2 starts, a failure or a cancel keeps nothing (section 3.3, step 8).
        func discard(_ phase: SolvingPhase) -> SolvingStatus {
            try? fm.removeItem(at: runDirectory)
            return end(phase)
        }
        if isCancelled { return end(.cancelled) }
        guard !fm.fileExists(atPath: runDirectory.path) else {
            return end(.failed("The run folder \(runDirectory.path) exists already."))
        }
        do {
            try fm.createDirectory(at: runDirectory, withIntermediateDirectories: true)
        } catch {
            return end(.failed("The run folder could not be made: \(Self.describe(error))"))
        }
        let spec: Data
        do {
            spec = try core.solverPrepare(caseJSON: request.caseJSON, meshFile: request.meshFile,
                                          runDirectory: runDirectory, toolsJSON: request.tools.toolsJSON)
        } catch {
            return discard(.failed("The core could not prepare the run: \(Self.describe(error))"))
        }
        let job: EngineJob
        do { job = try EngineJob.parse(spec) } catch { return discard(.failed(Self.describe(error))) }
        guard job.workingDirectory.resolvingSymlinksInPath().path == runDirectory.resolvingSymlinksInPath().path else {
            return discard(.failed("The core's SU2 job runs in \(job.workingDirectory.path), not in the run folder."))
        }
        let snapshot: Data
        do {
            try Self.copyMesh(in: runDirectory, from: request.meshFile)
            snapshot = try Data(contentsOf: runDirectory.appendingPathComponent(RunRecord.snapshotFile))
        } catch {
            return discard(.failed(Self.describe(error)))
        }
        let (preset, physics) = Self.presetAndPhysics(snapshot)
        let me = getpid()
        var record = RunRecord(runID: runID, caseID: request.caseID, caseName: request.caseName,
                               project: request.project.path, meshID: request.meshID,
                               engine: .init(executable: job.executable),
                               owner: .init(pid: me, processStart: ProcessStartTime.of(me)), meshPreset: preset,
                               physics: physics)
        record.snapshotSHA256 = RunRecord.sha256(snapshot)
        do {
            try record.write(into: runDirectory)
        } catch {
            return discard(.failed("run.json could not be written: \(Self.describe(error))"))
        }
        // Started under the lock `cancel` takes, so a cancel is never lost between the check and the start.
        let started: Result<RunningEngine, Error>? = lock.withLock {
            guard !cancelRequested else { return nil }
            do {
                let running = try runner.start(job)
                engine = running
                return .success(running)
            } catch {
                return .failure(error)
            }
        }
        let running: RunningEngine
        switch started {
        case nil: return discard(.cancelled)
        case .failure(let error)?: return discard(.failed(Self.describe(error)))
        case .success(let value)?: running = value
        }
        // Without job.json a crash of the app would leave SU2 unseen and its folder movable under it: SU2 is stopped
        // and the run fails (review, P8).
        var jobRecordFailure: String?
        do {
            try EngineJobRecord(job: job, pid: running.pid, project: request.project.path, caseID: request.caseID)
                .write(into: runDirectory)
        } catch {
            jobRecordFailure = "job.json could not be written, so SU2 was stopped (a crash of the app would have left it "
                + "unseen): " + Self.describe(error)
            running.cancel()
        }
        status.phase = .solving
        status.pid = running.pid
        status.started = record.started
        update(status)

        let ended = EndSignal()
        Task.detached {
            _ = await running.wait()
            ended.end()
        }
        var log = GrowingFile(job.log)
        var lines = LogLines(tailLimit: Self.logTailLines)
        func note(_ text: String) { if !status.notes.contains(text) { status.notes.append(text) } }
        func read() {
            if !lines.append(log.readNew()).isEmpty { status.logTail = lines.tail }
            do {
                try status.history.append(core.solverHistory(runDirectory: runDirectory, fromRow: status.history.rows))
            } catch {
                note("The core could not read SU2's history: \(Self.describe(error))")
            }
            do {
                status.status = try SolverStatus.parse(core.solverStatus(caseJSON: snapshot, runDirectory: runDirectory))
            } catch {
                note("The core could not judge the run: \(Self.describe(error))")
            }
        }
        while !ended.hasEnded {
            await ended.pause(pollInterval)
            read()
            update(status)
        }
        let exit = await running.wait()
        read()
        if !lines.finish().isEmpty { status.logTail = lines.tail }
        EngineJobRecord.remove(in: runDirectory)
        status.exit = exit
        status.pid = nil
        status.phase = .finishing
        update(status)

        // The core's verdict, forces and validation beside run.json, verbatim (section 3.3, step 6).
        let calls: [(String, () throws -> Data)] = [
            (RunRecord.statusFile, { try self.core.solverStatus(caseJSON: snapshot, runDirectory: runDirectory) }),
            (RunRecord.forcesFile, { try self.core.solverForces(caseJSON: snapshot, runDirectory: runDirectory) }),
            (RunRecord.validationFile, { try self.core.validateCaseJSON(snapshot) }),
        ]
        for (file, call) in calls {
            do {
                try call().write(to: runDirectory.appendingPathComponent(file), options: .atomic)
            } catch {
                record.notes.append("\(file) was not written: \(Self.describe(error))")
            }
        }
        record.ended = Date()
        record.exit = .init(code: exit.exitCode, signalled: exit.signalled, cancelled: exit.cancelled)
        record.engine.version = RunRecord.su2Version(log: Self.head(of: job.log))
        if let jobRecordFailure {
            record.outcome = .failed
            record.outcomeDetail = jobRecordFailure
        } else if exit.cancelled {
            record.outcome = .cancelled
        } else if exit.signalled {
            record.outcome = .failed
            record.outcomeDetail = "SU2 was stopped by signal \(exit.exitCode)."
        } else if exit.exitCode != 0 {
            record.outcome = .failed
            let error = status.logTail.last { $0.range(of: "error", options: .caseInsensitive) != nil }
            record.outcomeDetail = "SU2 ended with exit code \(exit.exitCode)" + (error.map { ": \($0)" } ?? ".")
        } else {
            record.outcome = .finished
        }
        record.notes += status.notes

        // Into the project (section 3.3, step 7): too late for a cancel from here on. The temp folder gets the final
        // record first, so a failed move leaves a complete run there.
        lock.withLock { moving = true }
        status.phase = .moving
        update(status)
        let destination = request.caseDirectory.appendingPathComponent("runs/\(runID)", isDirectory: true)
        do {
            try record.write(into: runDirectory)
            let notes = try RunMover.move(runDirectory, to: destination)
            status.notes += notes
            return end(.ended(RunResult(record: record, folder: destination, moved: true, moveFailure: nil)))
        } catch {
            return end(.ended(RunResult(record: record, folder: runDirectory, moved: false,
                                        moveFailure: Self.describe(error))))
        }
    }

    /// Replaces the core's `mesh.su2` link by a copy of the kept mesh (D-026; `app-simulation.md`, probe C): SU2 in the
    /// temp folder may not read the T7. The link must point at the kept mesh.
    static func copyMesh(in runDirectory: URL, from mesh: URL) throws {
        let fm = FileManager.default
        let link = runDirectory.appendingPathComponent(CaseMeshStore.meshFile)
        let target: String
        do {
            target = try fm.destinationOfSymbolicLink(atPath: link.path)
        } catch {
            throw SolvingError("The core left no link to the kept mesh in the run folder: \(describe(error))")
        }
        let pointed = URL(fileURLWithPath: target, relativeTo: runDirectory).standardizedFileURL
        guard pointed.resolvingSymlinksInPath().path == mesh.resolvingSymlinksInPath().path else {
            throw SolvingError("The run folder's mesh.su2 points at \(target), not at the kept mesh \(mesh.path).")
        }
        do {
            try fm.removeItem(at: link)
            try fm.copyItem(at: mesh, to: link)
        } catch {
            throw SolvingError("The kept mesh could not be copied into the run folder: \(describe(error))")
        }
        guard RunMover.size(link) == RunMover.size(mesh) else {
            throw SolvingError("The copy of the kept mesh in the run folder is incomplete.")
        }
    }

    /// The snapshot's mesh preset and physics, for the labels.
    static func presetAndPhysics(_ snapshot: Data) -> (String, String) {
        guard case .object(let root)? = try? JSONDecoder().decode(JSONValue.self, from: snapshot) else {
            return ("unknown", "unknown")
        }
        var preset = "unknown", physics = "unknown"
        if case .object(let mesh)? = root["mesh"], case .string(let p)? = mesh["preset"] { preset = p }
        if case .object(let solver)? = root["solver"], case .string(let p)? = solver["physics"] { physics = p }
        return (preset, physics)
    }

    /// The first 8 KB of a log, where SU2 prints its banner.
    static func head(of log: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: log) else { return "" }
        defer { try? handle.close() }
        return String(decoding: (try? handle.read(upToCount: 8192)) ?? Data(), as: UTF8.self)
    }

    static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "\(error)"
    }
}

/// Moves a finished run folder from the temp folder into a case's `runs/` (section 3.3, step 7): every file except the
/// mesh copy and `job.json` into `runs/.incoming-<id>/`, each compared by size, then one rename to `runs/<id>/`, then
/// the temp folder is removed. Until the rename nothing in the project looks like a run; any failure before it leaves
/// the temp folder whole.
public enum RunMover {
    static let notMoved: Set<String> = [CaseMeshStore.meshFile, EngineJobRecord.fileName]

    /// Returns notes (the temp folder could not be removed after a complete move).
    @discardableResult
    public static func move(_ source: URL, to destination: URL) throws -> [String] {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: destination.path) else {
            throw SolvingError("\(destination.path) exists already; the run stays in \(source.path).")
        }
        let runs = destination.deletingLastPathComponent()
        let incoming = runs.appendingPathComponent(".incoming-" + destination.lastPathComponent, isDirectory: true)
        do {
            try fm.createDirectory(at: runs, withIntermediateDirectories: true)
            if fm.fileExists(atPath: incoming.path) { try fm.removeItem(at: incoming) }
            try fm.createDirectory(at: incoming, withIntermediateDirectories: false)
            for name in try fm.contentsOfDirectory(atPath: source.path).sorted() where !notMoved.contains(name) {
                let from = source.appendingPathComponent(name), to = incoming.appendingPathComponent(name)
                try fm.copyItem(at: from, to: to)
                guard size(from) == size(to) else { throw SolvingError("\(name) was not copied whole.") }
            }
            try fm.moveItem(at: incoming, to: destination)
        } catch {
            try? fm.removeItem(at: incoming)
            throw SolvingError("The run could not be moved into the project: \(CaseSolver.describe(error))")
        }
        do {
            try fm.removeItem(at: source)
            return []
        } catch {
            return ["The run is in the project, but its temporary copy \(source.path) could not be removed: "
                    + CaseSolver.describe(error)]
        }
    }

    /// A file's size, or a folder's total, following no links.
    static func size(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard let attributes = try? fm.attributesOfItem(atPath: url.path) else { return -1 }
        if (attributes[.type] as? FileAttributeType) == .typeDirectory {
            let names = (try? fm.contentsOfDirectory(atPath: url.path)) ?? []
            return names.reduce(0) { $0 + max(0, size(url.appendingPathComponent($1))) }
        }
        return (attributes[.size] as? NSNumber)?.int64Value ?? -1
    }
}
