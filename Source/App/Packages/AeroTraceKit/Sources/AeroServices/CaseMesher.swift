import AeroModel
import Foundation

/// Where one Mesh action stands (`Documentation/reports/app-meshing.md`, section 4.4).
public enum MeshingPhase: Equatable, Sendable {
    case preparing
    case meshing
    case reporting
    /// The mesh the case now uses; `reused` when this action kept no new mesh: one with the same key was kept before,
    /// or another process kept one while this Gmsh ran (the first is used, D-022).
    case kept(KeptMesh, reused: Bool)
    case failed(String)
    case cancelled

    public var isFinished: Bool {
        switch self {
        case .kept, .failed, .cancelled: return true
        case .preparing, .meshing, .reporting: return false
        }
    }
}

/// Everything the Mesh group shows about one Mesh action.
public struct MeshingStatus: Equatable, Sendable {
    public var phase: MeshingPhase
    /// The ID of the staged inputs' key, once the core has prepared them.
    public var meshID: String?
    public var progress = MeshingProgress()
    /// The last lines of `gmsh-output.log`.
    public var logTail: [String] = []
    /// Gmsh's process while it runs.
    public var pid: Int32?
    public var exit: EngineExit?
    /// What the app noticed on the way: a `job.json` not written, output the core could not read.
    public var notes: [String] = []

    public init(phase: MeshingPhase) { self.phase = phase }
}

/// One Mesh action for one case (`app-meshing.md`, section 4.4). The core prepares the inputs in the case's
/// `meshes/.staging`; a kept mesh with the same key is reused; otherwise Gmsh runs there through the engine runner,
/// its capture log is read as it grows, and a finished mesh the core does not call unusable is committed with its
/// `mesh-inputs.json` (D-022, D-025, D-027). A failure or a cancel keeps nothing and leaves staging for its log; the
/// next prepare empties it. `run` is called once; `cancel` may come from any thread at any time.
public final class CaseMesher: @unchecked Sendable {
    public struct Request: Sendable {
        public var modelFile: URL
        public var caseJSON: Data
        public var caseID: String
        /// The project's folder, recorded in `job.json`.
        public var project: URL
        public var tools: MeshingTools

        public init(modelFile: URL, caseJSON: Data, caseID: String, project: URL, tools: MeshingTools) {
            self.modelFile = modelFile
            self.caseJSON = caseJSON
            self.caseID = caseID
            self.project = project
            self.tools = tools
        }
    }

    public static let logTailLines = 200

    private let core: MeshingCore
    private let runner: EngineRunner
    private let store: CaseMeshStore
    private let request: Request
    private let pollInterval: TimeInterval
    private let lock = NSLock()
    private var cancelRequested = false
    private var engine: RunningEngine?

    public init(core: MeshingCore, runner: EngineRunner = ProcessEngineRunner(), store: CaseMeshStore,
                request: Request, pollInterval: TimeInterval = 0.5) {
        self.core = core
        self.runner = runner
        self.store = store
        self.request = request
        self.pollInterval = pollInterval
    }

    /// Before Gmsh starts it never starts; while it runs it gets SIGTERM, then SIGKILL after the runner's grace;
    /// after it ended nothing is kept. Too late once the commit has begun.
    public func cancel() {
        let running: RunningEngine? = lock.withLock {
            cancelRequested = true
            return engine
        }
        running?.cancel()
    }

    private var isCancelled: Bool { lock.withLock { cancelRequested } }

    /// Runs the action and returns its final status; `update` gets every change, off the main actor.
    public func run(update: @escaping @Sendable (MeshingStatus) -> Void = { _ in }) async -> MeshingStatus {
        var status = MeshingStatus(phase: .preparing)
        update(status)
        func end(_ phase: MeshingPhase) -> MeshingStatus {
            status.phase = phase
            status.pid = nil
            update(status)
            return status
        }
        let staging = store.stagingDirectory
        // One action per case in this process: a second would empty the staging folder the first prepares or runs in.
        let claim = store.caseDirectory.resolvingSymlinksInPath().path
        guard Self.busy.claim(claim) else { return end(.failed("Another Mesh action of this case is still running.")) }
        defer { Self.busy.release(claim) }
        // Never a second Gmsh in a folder an earlier one still writes into (prepareStaging would delete it).
        if let record = EngineJobRecord.read(in: staging), record.isAlive {
            return end(.failed("Gmsh from an earlier session (PID \(record.pid)) still runs in this case's staging "
                               + "folder; stop it before meshing again."))
        }
        if isCancelled { return end(.cancelled) }
        do {
            try store.prepareStaging()
        } catch {
            return end(.failed("The staging folder could not be emptied: \(Self.describe(error))"))
        }
        let spec: Data
        do {
            spec = try core.meshingPrepare(file: request.modelFile, caseJSON: request.caseJSON, workDirectory: staging,
                                           toolsJSON: request.tools.toolsJSON)
        } catch {
            return end(.failed("The core could not prepare the mesh: \(Self.describe(error))"))
        }
        let job: EngineJob
        do { job = try EngineJob.parse(spec) } catch { return end(.failed(Self.describe(error))) }
        guard job.workingDirectory.resolvingSymlinksInPath().path == staging.resolvingSymlinksInPath().path else {
            return end(.failed("The core's mesh job runs in \(job.workingDirectory.path), not in the staging folder."))
        }
        let decision: MeshDecision
        do {
            decision = try store.decide(mesher: request.tools.mesher)
        } catch {
            return end(.failed("The staged inputs could not be keyed: \(Self.describe(error))"))
        }
        // A cancel during prepare or decide: nothing starts and the case does not switch meshes (review, session 19).
        if isCancelled { return end(.cancelled) }
        switch decision {
        case .reuse(let id):
            status.meshID = id
            guard let kept = store.keptMesh(id) else { return end(.failed("The kept mesh \(id) could not be read.")) }
            do {
                try store.discardStaging()
            } catch {
                status.notes.append("The staging folder could not be removed (the next Mesh empties it): "
                                    + Self.describe(error))
            }
            return end(.kept(kept, reused: true))
        case .mesh(let id, _):
            status.meshID = id
        }
        // Started under the lock that `cancel` takes, so a cancel is never lost between the check and the start.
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
        case nil: return end(.cancelled)
        case .failure(let error)?: return end(.failed(Self.describe(error)))
        case .success(let value)?: running = value
        }
        do {
            try EngineJobRecord(job: job, pid: running.pid, project: request.project.path, caseID: request.caseID)
                .write(into: job.workingDirectory)
        } catch {
            status.notes.append("job.json could not be written, so a crash of the app would leave Gmsh unseen: "
                                + Self.describe(error))
        }
        status.phase = .meshing
        status.pid = running.pid
        update(status)

        let ended = EndSignal()
        Task.detached {
            _ = await running.wait()
            ended.end()
        }
        var log = GrowingFile(job.log)
        var lines = LogLines(tailLimit: Self.logTailLines)
        func take(_ new: [String]) {
            guard !new.isEmpty else { return }
            status.logTail = lines.tail
            do {
                let events = try MeshingEvent.parse(core.meshingParseOutput(new.joined(separator: "\n") + "\n"))
                status.progress.apply(events)
            } catch {
                let note = "The core could not read Gmsh's output: \(Self.describe(error))"
                if !status.notes.contains(note) { status.notes.append(note) }
            }
            update(status)
        }
        while !ended.hasEnded {
            await ended.pause(pollInterval)
            take(lines.append(log.readNew()))
        }
        let exit = await running.wait()
        take(lines.append(log.readNew()))
        take(lines.finish())
        EngineJobRecord.remove(in: job.workingDirectory)
        status.exit = exit
        status.pid = nil

        if exit.cancelled || isCancelled { return end(.cancelled) }
        if exit.signalled { return end(.failed("Gmsh was stopped by signal \(exit.exitCode).")) }
        if exit.exitCode != 0 {
            let why = status.progress.errors.last.map { ": \($0)" } ?? "."
            return end(.failed("Gmsh ended with exit code \(exit.exitCode)\(why)"))
        }
        if let error = status.progress.errors.first { return end(.failed("Gmsh reported an error: \(error)")) }

        status.phase = .reporting
        update(status)
        let report: MeshReport
        do {
            let data = try core.meshingReport(workDirectory: job.workingDirectory)
            try data.write(to: staging.appendingPathComponent(CaseMeshStore.reportFile), options: .atomic)
            report = try MeshReport.parse(data)
        } catch {
            return end(.failed("The core could not report on the mesh: \(Self.describe(error))"))
        }
        if report.isUnusable {
            let errors = report.issues.filter { $0.severity == "error" }.map(\.message)
            return end(.failed("The core judged the mesh unusable" + (errors.isEmpty ? "." : ": " + errors.joined(separator: " "))))
        }
        if isCancelled { return end(.cancelled) }
        do {
            return end(.kept(try store.commit(mesher: request.tools.mesher), reused: false))
        } catch MeshStoreError.alreadyKept(let id) {
            // Kept meanwhile from the same inputs: that mesh is used and never replaced (D-022).
            try? store.discardStaging()
            if let kept = store.keptMesh(id) { return end(.kept(kept, reused: true)) }
            return end(.failed("Another process kept a mesh with these inputs (\(id)) meanwhile, but it cannot be read."))
        } catch {
            return end(.failed("The mesh could not be kept: \(Self.describe(error))"))
        }
    }

    static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "\(error)"
    }

    /// The case folders a `CaseMesher` of this process works in (review, session 19).
    private static let busy = BusyFolders()
}

final class BusyFolders: @unchecked Sendable {
    private let lock = NSLock()
    private var paths: Set<String> = []

    func claim(_ path: String) -> Bool { lock.withLock { paths.insert(path).inserted } }
    func release(_ path: String) { lock.withLock { _ = paths.remove(path) } }
}

/// A file read as it grows: each read returns the bytes added since the last one.
struct GrowingFile {
    let url: URL
    private(set) var offset: UInt64 = 0

    init(_ url: URL) { self.url = url }

    mutating func readNew() -> Data {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return Data() }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: offset)
            let data = try handle.readToEnd() ?? Data()
            offset += UInt64(data.count)
            return data
        } catch {
            return Data()
        }
    }
}

/// Lets a polling loop end as soon as the engine exits instead of at its next tick.
final class EndSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var ended = false
    private var waiter: (id: Int, continuation: CheckedContinuation<Void, Never>)?
    private var lastID = 0

    var hasEnded: Bool { lock.withLock { ended } }

    func end() {
        let pending: CheckedContinuation<Void, Never>? = lock.withLock {
            ended = true
            defer { waiter = nil }
            return waiter?.continuation
        }
        pending?.resume()
    }

    /// Returns after `seconds`, or at once when ended.
    func pause(_ seconds: TimeInterval) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let id: Int? = lock.withLock {
                guard !ended else { return nil }
                lastID += 1
                waiter = (lastID, continuation)
                return lastID
            }
            guard let id else {
                continuation.resume()
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [self] in
                let due: CheckedContinuation<Void, Never>? = lock.withLock {
                    guard let current = waiter, current.id == id else { return nil }
                    waiter = nil
                    return current.continuation
                }
                due?.resume()
            }
        }
    }
}
