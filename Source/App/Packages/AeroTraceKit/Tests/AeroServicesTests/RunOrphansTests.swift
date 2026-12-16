import AeroModel
import Darwin
import Foundation
import Testing
@testable import AeroServices

// SU2 left by an earlier session (app-solving.md, section 3.6): found by its owner and its job.json, moved or refused.

private let deadOwner = RunRecord.Owner(pid: 999_999, processStart: 1)

private func runFolder(_ engines: URL, _ id: String, outcome: RunRecord.Outcome, owner: RunRecord.Owner) throws -> URL {
    let folder = engines.appendingPathComponent("runs/\(id)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var record = RunRecord(runID: id, caseID: "c1", caseName: "Case 1", project: "/p", meshID: "mesh-1",
                           engine: .init(executable: "/tmp/SU2_CFD"), owner: owner, meshPreset: "draft", physics: "inviscid")
    record.outcome = outcome
    try record.write(into: folder)
    return folder
}

@Test func orphansAreFoundByTheirOwnerAndTheirJob() throws {
    let root = try TemporaryDirectory()
    defer { root.cleanUp() }
    let engines = root.url.appendingPathComponent("engines", isDirectory: true)
    let ids = (1...7).map { RunID.make(random: UInt16($0)) }
    let me = RunRecord.Owner(pid: getpid(), processStart: ProcessStartTime.of(getpid()))
    _ = try runFolder(engines, ids[0], outcome: .running, owner: deadOwner)      // interrupted
    _ = try runFolder(engines, ids[1], outcome: .finished, owner: deadOwner)     // ended, not moved
    _ = try runFolder(engines, ids[2], outcome: .running, owner: me)             // this app's own run between its steps
    _ = try runFolder(engines, ids[3], outcome: .running, owner: deadOwner)      // held by this process
    _ = try runFolder(engines, ids[6], outcome: .finished, owner: me)           // this app ended it, the move failed
    let bare = engines.appendingPathComponent("runs/\(ids[4])", isDirectory: true)  // never got a run.json
    try FileManager.default.createDirectory(at: bare, withIntermediateDirectories: true)
    let running = try runFolder(engines, ids[5], outcome: .running, owner: deadOwner)
    let sleeper = Process()
    sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
    sleeper.arguments = ["10"]
    try sleeper.run()
    defer { sleeper.terminate() }
    let job = EngineJob(tool: "su2", executable: "/bin/sleep", arguments: ["10"], workingDirectory: running,
                        log: running.appendingPathComponent("solver.log"))
    try EngineJobRecord(job: job, pid: sleeper.processIdentifier, project: "/p", caseID: "c1").write(into: running)
    let found = RunOrphans.scan(engines: engines, holding: [ids[3]])
    #expect(found.map(\.id) == [ids[0], ids[1], ids[5], ids[6]].sorted())
    #expect(found.first { $0.id == ids[6] }?.kind == .unmoved)  // offered again at once (review, P8)
    #expect(found.first { $0.id == ids[0] }?.kind == .interrupted && found.first { $0.id == ids[1] }?.kind == .unmoved)
    guard case .running(let live)? = found.first(where: { $0.id == ids[5] })?.kind else {
        Issue.record("the live SU2 was not found")
        return
    }
    #expect(live.pid == sleeper.processIdentifier)
    // While SU2 runs in it, the run is not moved.
    let caseDirectory = root.url.appendingPathComponent("P/cases/c1", isDirectory: true)
    let orphan = try #require(found.first { $0.id == ids[5] })
    #expect(throws: SolvingError.self) {
        try RunOrphans.recover(orphan, caseDirectory: caseDirectory, core: FakeSolverCore(script: ""))
    }
}

@Test func anInterruptedRunIsMovedWithTheCoresFiles() throws {
    let root = try TemporaryDirectory()
    defer { root.cleanUp() }
    let engines = root.url.appendingPathComponent("engines", isDirectory: true)
    let caseDirectory = root.url.appendingPathComponent("P/cases/c1", isDirectory: true)
    let id = RunID.make(random: 7)
    let folder = try runFolder(engines, id, outcome: .running, owner: deadOwner)
    try Data(#"{"schema":1}"#.utf8).write(to: folder.appendingPathComponent(RunRecord.snapshotFile))
    try Data("0,0.3\n1,0.31\n".utf8).write(to: folder.appendingPathComponent("history.txt"))
    try Data().write(to: folder.appendingPathComponent("stopped"))  // SU2 wrote its files at SIGTERM
    try Data("NDIME= 3\n".utf8).write(to: folder.appendingPathComponent("mesh.su2"))
    let orphan = try #require(RunOrphans.scan(engines: engines).first)
    // A log written in the last 30 s: SU2 may still run, so nothing is moved (review, P8).
    let log = folder.appendingPathComponent("solver.log")
    try Data("iteration 2\n".utf8).write(to: log)
    #expect(throws: SolvingError.self) {
        try RunOrphans.recover(orphan, caseDirectory: caseDirectory, core: FakeSolverCore(script: ""))
    }
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-60)], ofItemAtPath: log.path)
    let record = try RunOrphans.recover(orphan, caseDirectory: caseDirectory, core: FakeSolverCore(script: ""))
    #expect(record.outcome == .interrupted && record.outcomeDetail?.contains("how far SU2 got") == true)
    let moved = caseDirectory.appendingPathComponent("runs/\(id)")
    let names = Set(try FileManager.default.contentsOfDirectory(atPath: moved.path))
    #expect(names.isSuperset(of: ["run.json", "status.json", "forces.json", "validation.json", "history.txt"]))
    #expect(!names.contains("mesh.su2") && !FileManager.default.fileExists(atPath: folder.path))
    #expect(try RunRecord.read(in: moved).outcome == .interrupted)
    #expect(try SolverStatus.parse(Data(contentsOf: moved.appendingPathComponent("status.json"))).state == "maxIterations")
    #expect(RunOrphans.scan(engines: engines).isEmpty)
}

@Test func aRunAlreadyInTheProjectOnlyLosesItsTemporaryCopy() throws {
    let root = try TemporaryDirectory()
    defer { root.cleanUp() }
    let engines = root.url.appendingPathComponent("engines", isDirectory: true)
    let caseDirectory = root.url.appendingPathComponent("P/cases/c1", isDirectory: true)
    let id = RunID.make(random: 8)
    let temp = try runFolder(engines, id, outcome: .finished, owner: deadOwner)
    let kept = caseDirectory.appendingPathComponent("runs/\(id)", isDirectory: true)
    try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
    var inProject = try RunRecord.read(in: temp)
    inProject.notes = ["the project's copy"]
    try inProject.write(into: kept)
    let orphan = try #require(RunOrphans.scan(engines: engines).first)
    #expect(orphan.kind == .unmoved)
    let record = try RunOrphans.recover(orphan, caseDirectory: caseDirectory, core: FakeSolverCore(script: ""))
    #expect(record.notes == ["the project's copy"] && !FileManager.default.fileExists(atPath: temp.path))
    #expect(try RunRecord.read(in: kept).notes == ["the project's copy"])
}

@Test func aRunJustStoppedMovesAtOnceDespiteItsFreshLog() throws {
    // Stop, then Move (or Remove Case): SU2 wrote its log at SIGTERM, but its dead job.json proves it ended (advisor, P8).
    let root = try TemporaryDirectory()
    defer { root.cleanUp() }
    let engines = root.url.appendingPathComponent("engines", isDirectory: true)
    let caseDirectory = root.url.appendingPathComponent("P/cases/c1", isDirectory: true)
    let id = RunID.make(random: 12)
    let folder = try runFolder(engines, id, outcome: .running, owner: deadOwner)
    try Data("stopped by SIGTERM\n".utf8).write(to: folder.appendingPathComponent("solver.log"))
    let ended = Process()
    ended.executableURL = URL(fileURLWithPath: "/usr/bin/true")
    try ended.run()
    ended.waitUntilExit()
    let job = EngineJob(tool: "su2", executable: "/usr/bin/true", arguments: [], workingDirectory: folder,
                        log: folder.appendingPathComponent("solver.log"))
    try EngineJobRecord(job: job, pid: ended.processIdentifier, project: "/p", caseID: "c1").write(into: folder)
    let orphan = try #require(RunOrphans.scan(engines: engines).first)
    #expect(orphan.kind == .interrupted)
    let record = try RunOrphans.recover(orphan, caseDirectory: caseDirectory, core: FakeSolverCore(script: ""))
    #expect(record.outcome == .interrupted && !FileManager.default.fileExists(atPath: folder.path))
}
