import AeroModel
import Darwin
import Foundation

/// A run folder in the temp folder that no live app owns (`Documentation/reports/app-solving.md`, section 3.6).
public struct SolverOrphan: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        /// SU2 still runs in it, named by its `job.json`.
        case running(EngineJobRecord)
        /// Neither SU2 nor the app that started it runs, and the run never ended: the app or the Mac stopped.
        case interrupted
        /// The run ended but was not moved into its project (the move failed, or the app stopped during it).
        case unmoved
    }

    public var folder: URL
    public var record: RunRecord
    public var kind: Kind
    public var id: String { record.runID }
}

extension RunRecord.Owner {
    /// Whether the app that started the run still runs: its PID alive with the recorded start time.
    public var isAlive: Bool {
        guard let processStart, let now = ProcessStartTime.of(pid) else { return false }
        return abs(now - processStart) < 1e-6
    }
}

public enum RunOrphans {
    /// The run folders of `engines/runs/` that no live app owns, skipping `holding` (this process's run). A folder is an
    /// orphan only when SU2 runs in it (a live `job.json`) or when neither SU2 nor its owner runs (review): the app's own
    /// run between its steps has no `job.json` but a live owner. A folder without a readable `run.json` never got as far
    /// as SU2 and is left alone.
    public static func scan(engines: URL, holding: Set<String> = []) -> [SolverOrphan] {
        let runs = engines.appendingPathComponent("runs", isDirectory: true)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: runs.path)) ?? []).sorted()
        var found: [SolverOrphan] = []
        for name in names where RunID.isValid(name) && !holding.contains(name) {
            let folder = runs.appendingPathComponent(name, isDirectory: true)
            guard let record = try? RunRecord.read(in: folder) else { continue }
            if let job = EngineJobRecord.read(in: folder), job.isAlive {
                found.append(SolverOrphan(folder: folder, record: record, kind: .running(job)))
                continue
            }
            if record.owner.isAlive { continue }
            found.append(SolverOrphan(folder: folder, record: record,
                                      kind: record.outcome == .running ? .interrupted : .unmoved))
        }
        return found
    }

    /// Moves an orphan into its case's `runs/`. An interrupted run gets the core's files from what SU2 wrote and the
    /// outcome `interrupted`; one whose move had completed only loses its temporary copy. Refused while SU2 runs in it.
    @discardableResult
    public static func recover(_ orphan: SolverOrphan, caseDirectory: URL, core: SolverCore) throws -> RunRecord {
        if case .running(let job) = orphan.kind {
            throw SolvingError("SU2 (PID \(job.pid)) still runs in \(orphan.folder.path); stop it first.")
        }
        let fm = FileManager.default
        let destination = caseDirectory.appendingPathComponent("runs/\(orphan.record.runID)", isDirectory: true)
        if fm.fileExists(atPath: destination.appendingPathComponent(RunRecord.fileName).path) {
            // The move had completed; only the temporary copy was left.
            let kept = try RunRecord.read(in: destination)
            try fm.removeItem(at: orphan.folder)
            return kept
        }
        var record = orphan.record
        EngineJobRecord.remove(in: orphan.folder)
        if case .interrupted = orphan.kind {
            record.outcome = .interrupted
            record.outcomeDetail = "AeroTrace or the Mac stopped before the run was finished; it holds what SU2 had written."
            if let snapshot = try? Data(contentsOf: orphan.folder.appendingPathComponent(RunRecord.snapshotFile)) {
                let calls: [(String, () throws -> Data)] = [
                    (RunRecord.statusFile, { try core.solverStatus(caseJSON: snapshot, runDirectory: orphan.folder) }),
                    (RunRecord.forcesFile, { try core.solverForces(caseJSON: snapshot, runDirectory: orphan.folder) }),
                    (RunRecord.validationFile, { try core.validateCaseJSON(snapshot) }),
                ]
                for (file, call) in calls {
                    do {
                        try call().write(to: orphan.folder.appendingPathComponent(file), options: .atomic)
                    } catch {
                        record.notes.append("\(file) was not written: \(CaseSolver.describe(error))")
                    }
                }
            }
        }
        try record.write(into: orphan.folder)
        try RunMover.move(orphan.folder, to: destination)
        return record
    }
}
