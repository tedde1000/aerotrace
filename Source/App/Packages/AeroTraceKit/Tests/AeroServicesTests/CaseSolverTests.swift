import AeroModel
import Darwin
import Foundation
import Testing
@testable import AeroServices

// P8's solve (`Documentation/reports/app-solving.md`, sections 3.2, 3.3 and 5): real `/bin/sh` jobs through the real
// `ProcessEngineRunner`, a fake core that writes and reads what they leave, as `CaseMesher`'s tests do.

/// The core's solver calls for `CaseSolver` tests. Prepare writes the snapshot and a link to the mesh as the core does;
/// the jobs append "iteration,cl" lines to `history.txt`; `done` or `stopped` marks the end SU2 would write.
struct FakeSolverCore: SolverCore {
    var script: String
    var executable = "/bin/sh"
    var prepareFailure: String? = nil
    /// Where prepare's link points; nil: the mesh it was given.
    var linkTarget: URL? = nil
    /// A folder named job.json in the run folder, so the record cannot be written.
    var blockJobRecord = false

    func solverPrepare(caseJSON: Data, meshFile: URL, runDirectory: URL, toolsJSON: String) throws -> Data {
        if let prepareFailure { throw FakeCoreError(message: prepareFailure) }
        try caseJSON.write(to: runDirectory.appendingPathComponent("case.snapshot.json"))
        try Data("MESH_FILENAME= mesh.su2\n".utf8).write(to: runDirectory.appendingPathComponent("config.cfg"))
        try FileManager.default.createSymbolicLink(atPath: runDirectory.appendingPathComponent("mesh.su2").path,
                                                   withDestinationPath: (linkTarget ?? meshFile).path)
        if blockJobRecord {
            try FileManager.default.createDirectory(at: runDirectory.appendingPathComponent("job.json"),
                                                    withIntermediateDirectories: false)
        }
        let spec: [String: Any] = ["tool": "su2", "executable": executable, "arguments": ["-c", script],
                                   "workingDirectory": runDirectory.path, "environment": ["OMP_NUM_THREADS": "1"],
                                   "log": "solver.log", "outputs": ["history": "history.csv"]]
        return try JSONSerialization.data(withJSONObject: spec)
    }

    /// Complete lines of history.txt only, as the core skips a line SU2 is still writing.
    static func rows(_ runDirectory: URL) -> [(Double, Double)] {
        let text = (try? String(contentsOf: runDirectory.appendingPathComponent("history.txt"), encoding: .utf8)) ?? ""
        return text.split(separator: "\n", omittingEmptySubsequences: false).dropLast().compactMap { line in
            let parts = line.split(separator: ",")
            guard parts.count == 2, let i = Double(parts[0]), let cl = Double(parts[1]) else { return nil }
            return (i, cl)
        }
    }

    func solverHistory(runDirectory: URL, fromRow: Int) throws -> Data {
        let rows = Self.rows(runDirectory)
        guard rows.count > fromRow else {
            return Data(#"{"rows":\#(rows.count),"from":\#(fromRow),"columns":[],"series":{}}"#.utf8)
        }
        let part = rows[fromRow...]
        let series: [String: [Double]] = [
            "iteration": part.map(\.0), "rmsPressure": part.map { -0.5 * $0.0 }, "relRmsPressure": part.map { -0.4 * $0.0 },
            "cl": part.map(\.1), "cd": part.map { _ in 0.01 }, "cmy": part.map { _ in -0.02 },
            "averageIterationTime": part.map { _ in 0.05 },
        ]
        let value: [String: Any] = ["rows": rows.count, "from": fromRow,
                                    "columns": ["iteration", "rmsPressure", "relRmsPressure", "cl", "cd", "cmy",
                                                "averageIterationTime"],
                                    "series": series]
        return try JSONSerialization.data(withJSONObject: value)
    }

    func solverStatus(caseJSON: Data, runDirectory: URL) throws -> Data {
        let rows = Self.rows(runDirectory)
        let done = FileManager.default.fileExists(atPath: runDirectory.appendingPathComponent("done").path)
        let stopped = FileManager.default.fileExists(atPath: runDirectory.appendingPathComponent("stopped").path)
        let state = done ? "converged" : stopped ? "maxIterations" : rows.isEmpty ? "notStarted" : "running"
        let value: [String: Any] = ["state": state, "iterations": rows.count, "residualDrop": rows.isEmpty ? NSNull() : 2.0,
                                    "coefficients": ["cl": rows.last.map { $0.1 as Any } ?? NSNull()],
                                    "finished": done || stopped,
                                    "message": "\(state) after \(rows.count) iterations"]
        return try JSONSerialization.data(withJSONObject: value)
    }

    func solverForces(caseJSON: Data, runDirectory: URL) throws -> Data {
        let fm = FileManager.default
        guard fm.fileExists(atPath: runDirectory.appendingPathComponent("done").path)
            || fm.fileExists(atPath: runDirectory.appendingPathComponent("stopped").path) else {
            throw FakeCoreError(message: "io error: no forces_breakdown.dat")
        }
        return Data(#"{"coefficients":{"cl":{"total":0.3,"pressure":0.3,"friction":0.0,"momentum":0.0}},"forces":{"lift":1.0,"drag":0.1,"side":0.0},"liftToDrag":10.0,"reference":{"area":1.0,"length":1.0,"momentOrigin":[0,0,0],"dynamicPressure":551.25},"source":"solver","notes":[]}"#.utf8)
    }

    func validateCaseJSON(_ caseJSON: Data) throws -> Data {
        Data(#"{"ok":true,"errors":0,"warnings":0,"issues":[]}"#.utf8)
    }
}

enum SolverScript {
    /// Checks that mesh.su2 is a copy (not the core's link), prints the banner, five iterations, the end.
    static let success = #"""
        if [ ! -f mesh.su2 ] || [ -L mesh.su2 ]; then echo 'Error: mesh.su2 is not a copy'; exit 3; fi
        echo '|   / __| | | |_  )   Release 8.6.0 "Harrier"   |'
        i=0; while [ $i -lt 5 ]; do echo "$i,0.3$i" >> history.txt; i=$((i+1)); sleep 0.05; done
        printf vtu > flow.vtu; touch done; echo 'Exit Success (SU2_CFD)'
        """#
    /// Runs until SIGTERM, then writes its files and exits 0, as SU2 does (section 2, fact 2).
    static let untilStopped = #"""
        trap 'printf vtu > flow.vtu; touch stopped; echo "stopped by SIGTERM"; exit 0' TERM
        i=0; while true; do echo "$i,0.3" >> history.txt; i=$((i+1)); sleep 0.05; done
        """#
    /// Ignores SIGTERM: needs SIGKILL after the grace.
    static let stubborn = #"""
        trap '' TERM
        i=0; while true; do echo "$i,0.3" >> history.txt; i=$((i+1)); sleep 0.05; done
        """#
    static let failing = #"""
        echo 'Error in "config.cfg": unknown option FOO'
        exit 2
        """#
}

final class SolvingLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [SolvingStatus] = []
    func add(_ status: SolvingStatus) { lock.withLock { items.append(status) } }
    var last: SolvingStatus? { lock.withLock { items.last } }
}

/// A project's case with one kept mesh, and an engines folder, in a temporary directory.
struct SolverFixture {
    let root: TemporaryDirectory
    let project: URL
    let caseDirectory: URL
    let meshFile: URL
    let engines: URL
    let caseJSON = Data(#"{"schema":1,"mesh":{"preset":"draft"},"solver":{"physics":"inviscid"}}"#.utf8)

    init() throws {
        root = try TemporaryDirectory()
        project = root.url.appendingPathComponent("P.aerotrace", isDirectory: true)
        caseDirectory = project.appendingPathComponent("cases/c1", isDirectory: true)
        meshFile = try root.file("P.aerotrace/cases/c1/meshes/mesh-1/mesh.su2", "NDIME= 3\nNELEM= 0\n")
        engines = root.url.appendingPathComponent("engines", isDirectory: true)
    }

    func solver(_ core: FakeSolverCore, grace: TimeInterval = 2) -> CaseSolver {
        CaseSolver(core: core, runner: ProcessEngineRunner(killGrace: grace),
                   request: .init(caseJSON: caseJSON, caseID: "c1", caseName: "Case 1", project: project,
                                  caseDirectory: caseDirectory, meshID: "mesh-1", meshFile: meshFile,
                                  tools: SolverTools(su2: URL(fileURLWithPath: "/bin/sh")), enginesDirectory: engines),
                   pollInterval: 0.02)
    }

    func tempRuns() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: engines.appendingPathComponent("runs").path)) ?? []
    }

    func projectRuns() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: caseDirectory.appendingPathComponent("runs").path)) ?? []
    }
}

func waitUntil(_ seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return condition()
}

private func result(_ status: SolvingStatus) -> RunResult? {
    if case .ended(let result) = status.phase { return result }
    return nil
}

@Test func aRunIsMovedIntoTheProjectWithTheCoresFiles() async throws {
    let f = try SolverFixture()
    defer { f.root.cleanUp() }
    let final = await f.solver(FakeSolverCore(script: SolverScript.success)).run()
    let run = try #require(result(final))
    #expect(run.moved && run.moveFailure == nil && run.record.outcome == .finished)
    #expect(run.folder.lastPathComponent == run.record.runID && RunID.isValid(run.record.runID))
    #expect(f.projectRuns() == [run.record.runID] && f.tempRuns().isEmpty)
    let files = Set(try FileManager.default.contentsOfDirectory(atPath: run.folder.path))
    #expect(files.isSuperset(of: ["run.json", "status.json", "forces.json", "validation.json", "case.snapshot.json",
                                  "config.cfg", "solver.log", "history.txt", "flow.vtu"]))
    #expect(!files.contains("mesh.su2") && !files.contains("job.json"))
    let stored = try RunRecord.read(in: run.folder)
    #expect(stored == run.record && stored.engine.version == "8.6.0" && stored.exit?.code == 0)
    #expect(stored.snapshotSHA256 == RunRecord.sha256(f.caseJSON) && stored.meshPreset == "draft" && stored.physics == "inviscid")
    #expect(stored.owner.pid == getpid() && stored.owner.processStart != nil && stored.ended != nil)
    #expect(final.history.rows == 5 && final.history.values("cl").last == 0.34 && final.status?.state == "converged")
    #expect(final.logTail.contains("Exit Success (SU2_CFD)") && final.notes.isEmpty)
    #expect(try SolverStatus.parse(Data(contentsOf: run.folder.appendingPathComponent("status.json"))).isConverged)
}

@Test func cancelWhileSU2RunsMovesTheRunAsCancelled() async throws {
    let f = try SolverFixture()
    defer { f.root.cleanUp() }
    let solver = f.solver(FakeSolverCore(script: SolverScript.untilStopped))
    let log = SolvingLog()
    let task = Task { await solver.run { log.add($0) } }
    #expect(await waitUntil { (log.last?.history.rows ?? 0) >= 3 })
    // job.json names SU2 while it runs.
    let runID = try #require(log.last?.runID)
    let running = f.engines.appendingPathComponent("runs/\(runID)")
    let job = try #require(EngineJobRecord.read(in: running))
    #expect(job.pid == log.last?.pid && job.isAlive && job.caseID == "c1")
    solver.cancel()
    let final = await task.value
    let run = try #require(result(final))
    #expect(run.moved && run.record.outcome == .cancelled && run.record.exit?.cancelled == true)
    #expect(run.record.exit?.signalled == false)  // it answered SIGTERM and wrote its files
    #expect(FileManager.default.fileExists(atPath: run.folder.appendingPathComponent("flow.vtu").path))
    #expect(!job.isAlive && f.tempRuns().isEmpty)
    #expect(try SolverStatus.parse(Data(contentsOf: run.folder.appendingPathComponent("status.json"))).state == "maxIterations")
    let labels = RunLabels.make(record: run.record, status: final.status, forces: nil, validation: [])
    #expect(labels.lines.first?.text.hasPrefix("Cancelled after") == true)
}

@Test func anEngineThatIgnoresSIGTERMIsKilledAfterTheGrace() async throws {
    let f = try SolverFixture()
    defer { f.root.cleanUp() }
    let solver = f.solver(FakeSolverCore(script: SolverScript.stubborn), grace: 0.3)
    let log = SolvingLog()
    let task = Task { await solver.run { log.add($0) } }
    #expect(await waitUntil { (log.last?.history.rows ?? 0) >= 2 })
    solver.cancel()
    let run = try #require(result(await task.value))
    #expect(run.moved && run.record.outcome == .cancelled && run.record.exit?.signalled == true && run.record.exit?.code == SIGKILL)
}

@Test func cancelBeforeTheStartKeepsNothing() async throws {
    let f = try SolverFixture()
    defer { f.root.cleanUp() }
    let solver = f.solver(FakeSolverCore(script: SolverScript.success))
    solver.cancel()
    let final = await solver.run()
    #expect(final.phase == .cancelled && f.tempRuns().isEmpty && f.projectRuns().isEmpty)
}

@Test func aFailingSU2IsMovedAsFailedWithItsLog() async throws {
    let f = try SolverFixture()
    defer { f.root.cleanUp() }
    let final = await f.solver(FakeSolverCore(script: SolverScript.failing)).run()
    let run = try #require(result(final))
    #expect(run.moved && run.record.outcome == .failed)
    #expect(run.record.outcomeDetail == #"SU2 ended with exit code 2: Error in "config.cfg": unknown option FOO"#)
    #expect(FileManager.default.fileExists(atPath: run.folder.appendingPathComponent("solver.log").path))
    // No forces_breakdown.dat: forces.json is missing and the record says why.
    #expect(!FileManager.default.fileExists(atPath: run.folder.appendingPathComponent("forces.json").path))
    #expect(run.record.notes.contains { $0.hasPrefix("forces.json was not written") })
}

@Test func failuresBeforeTheStartKeepNothing() async throws {
    let f = try SolverFixture()
    defer { f.root.cleanUp() }
    let refused = await f.solver(FakeSolverCore(script: SolverScript.success,
                                                prepareFailure: "invalid case: the reference length differs")).run()
    #expect(refused.phase == .failed("The core could not prepare the run: invalid case: the reference length differs"))
    #expect(f.tempRuns().isEmpty && f.projectRuns().isEmpty)
    // A link that does not point at the kept mesh is refused before SU2 starts.
    let other = try f.root.file("other.su2", "NDIME= 3\n")
    let wrong = await f.solver(FakeSolverCore(script: SolverScript.success, linkTarget: other)).run()
    guard case .failed(let why) = wrong.phase else { Issue.record("not refused: \(wrong.phase)"); return }
    #expect(why.contains("not at the kept mesh") && f.tempRuns().isEmpty)
    // A start failure (no such executable).
    let missing = await f.solver(FakeSolverCore(script: "", executable: "/nonexistent/SU2_CFD")).run()
    guard case .failed = missing.phase else { Issue.record("not failed: \(missing.phase)"); return }
    #expect(f.tempRuns().isEmpty && f.projectRuns().isEmpty)
}

@Test func aMoveThatCannotWriteKeepsTheTempFolderWhole() async throws {
    let f = try SolverFixture()
    defer { f.root.cleanUp() }
    let runs = f.caseDirectory.appendingPathComponent("runs", isDirectory: true)
    try FileManager.default.createDirectory(at: runs, withIntermediateDirectories: true)
    try setMode(0o555, runs)
    let final = await f.solver(FakeSolverCore(script: SolverScript.success)).run()
    try setMode(0o755, runs)
    let run = try #require(result(final))
    #expect(!run.moved && run.moveFailure != nil && f.projectRuns().isEmpty)
    #expect(f.tempRuns() == [run.record.runID] && run.folder.lastPathComponent == run.record.runID)
    // The temp folder holds the final record and the core's files, so the move can be done later.
    #expect(try RunRecord.read(in: run.folder).outcome == .finished)
    #expect(FileManager.default.fileExists(atPath: run.folder.appendingPathComponent("status.json").path))
    // The later move works and leaves no temp copy.
    let destination = runs.appendingPathComponent(run.record.runID)
    #expect(try RunMover.move(run.folder, to: destination).isEmpty)
    #expect(f.projectRuns() == [run.record.runID] && f.tempRuns().isEmpty)
    #expect(throws: SolvingError.self) { try RunMover.move(run.folder, to: destination) }
}

@Test func su2IsStagedOnceAndAgainWhenItChanges() throws {
    let root = try TemporaryDirectory()
    defer { root.cleanUp() }
    let workspace = root.url.appendingPathComponent("ws", isDirectory: true)
    let engines = root.url.appendingPathComponent("engines", isDirectory: true)
    #expect(throws: SolverToolsError.noWorkspace) { try SolverTools.stage(workspace: nil, engines: engines) }
    #expect(throws: SolverToolsError.su2Missing(workspace.appendingPathComponent(SolverTools.sourcePath).path)) {
        try SolverTools.stage(workspace: workspace, engines: engines)
    }
    let source = try root.file("ws/" + SolverTools.sourcePath, "#!/bin/sh\necho one\n")
    let tools = try SolverTools.stage(workspace: workspace, engines: engines)
    #expect(tools.su2 == engines.appendingPathComponent("su2/SU2_CFD"))
    #expect(FileManager.default.isExecutableFile(atPath: tools.su2.path))
    #expect(tools.toolsJSON == #"{"su2":"\#(tools.su2.path)"}"#)
    let first = try FileManager.default.attributesOfItem(atPath: tools.su2.path)[.systemFileNumber] as? Int
    try SolverTools.stage(workspace: workspace, engines: engines)
    #expect(try FileManager.default.attributesOfItem(atPath: tools.su2.path)[.systemFileNumber] as? Int == first)
    try Data("#!/bin/sh\necho two, longer\n".utf8).write(to: source)
    try SolverTools.stage(workspace: workspace, engines: engines)
    #expect(try String(contentsOf: tools.su2, encoding: .utf8).contains("two, longer"))
    let hidden = try FileManager.default.contentsOfDirectory(atPath: engines.appendingPathComponent("su2").path)
    #expect(hidden == ["SU2_CFD"])
}

@Test func su2IsStoppedWhenItsJobRecordCannotBeWritten() async throws {
    // Without job.json a crash would leave SU2 unseen and its folder movable under it (review, P8).
    let f = try SolverFixture()
    defer { f.root.cleanUp() }
    let final = await f.solver(FakeSolverCore(script: SolverScript.untilStopped, blockJobRecord: true)).run()
    let run = try #require(result(final))
    #expect(run.moved && run.record.outcome == .failed && run.record.exit?.cancelled == true)
    #expect(run.record.outcomeDetail?.hasPrefix("job.json could not be written, so SU2 was stopped") == true)
}
