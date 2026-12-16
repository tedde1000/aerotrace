import AeroModel
import AeroServices
import Foundation
import Testing
@testable import AeroApp

// The app model's Run (app-solving.md, sections 3.1 and 5; P8 step d): the mesh stage through Mesh's path, the solve
// through `CaseSolver`, one engine slot. The fake core's jobs are `/bin/sh -c` scripts run by the real
// `ProcessEngineRunner`; neither Gmsh nor SU2 runs here.

private let stubTools = MeshingToolsLocator { _ in
    MeshingTools(python: "/bin/sh", wrapper: URL(fileURLWithPath: "/w/MeshingTools/gmsh-run.py"), gmshVersion: "4.15.2")
}

/// A project whose first case uses the fake cube, with SU2 "staged" as `/bin/sh` and the run folders in the sandbox.
@MainActor
private func runProject(_ box: Sandbox, core: FakeCore = FakeCore(), su2Missing: String? = nil) async throws
    -> (AppModel, String, URL) {
    let engines = try box.folder("engines")
    let solving = SolvingSetup(runner: ProcessEngineRunner(killGrace: 1), pollInterval: 0.02, enginesDirectory: engines,
                               stage: { _, _ in SolverTools(su2: URL(fileURLWithPath: "/bin/sh")) },
                               missing: { _ in su2Missing })
    let model = AppModel(core: core, registry: .standard(environment: [:]), backend: MemoryBackend(),
                         projectStore: ProjectStore(trash: { try FileManager.default.removeItem(at: $0) }), appVersion: "test",
                         meshing: MeshingSetup(tools: stubTools, runner: ProcessEngineRunner(killGrace: 1), pollInterval: 0.05,
                                               orphanKillGrace: 1),
                         solving: solving)
    #expect(await model.newProject(named: "Run", in: try box.folder("projects")))
    let source = try box.folder("sources").appendingPathComponent("cube.stl")
    try Data("solid closed".utf8).write(to: source)
    #expect(await model.importGeometry(from: source))
    let id = try #require(model.cases.first).id
    let file = try #require(model.project).caseFile(id)
    guard case .object(var root) = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: file)) else {
        throw FakeCoreError(message: "not an object")
    }
    root["mesh"] = .object([:])
    root["reference"] = .object(["mode": .string("auto")])
    try JSONEncoder().encode(JSONValue.object(root)).write(to: file)
    await model.refreshProjectContent()
    return (model, id, engines)
}

@MainActor
private func waitFor(_ seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return condition()
}

@Test @MainActor func aRunReusesTheKeptMeshThenSolvesAndKeepsTheRun() async throws {
    let box = try Sandbox()
    defer { box.cleanUp() }
    let (model, id, engines) = try await runProject(box)
    await model.meshCase(id)
    guard case .kept(let kept, false)? = model.meshingResults[id]?.phase else {
        Issue.record("no mesh kept: \(String(describing: model.meshingResults[id]?.phase))")
        return
    }
    await model.runCase(id)
    let final = try #require(model.runResults[id])
    guard case .ended(let result) = final.phase else { Issue.record("not ended: \(final.phase)"); return }
    #expect(result.moved && result.record.outcome == .finished && result.record.meshID == kept.id)
    #expect(result.record.engine.version == "8.6.0" && result.record.caseID == id)
    // The mesh stage reused the kept mesh (no second Gmsh), and the slot is free again.
    guard case .kept(let used, true)? = model.meshingResults[id]?.phase else {
        Issue.record("the mesh stage did not reuse: \(String(describing: model.meshingResults[id]?.phase))")
        return
    }
    #expect(used.id == kept.id && model.runJob == nil && model.meshingJob == nil && !model.engineJobRunning)
    let entries = try #require(model.cases.first { $0.id == id }).runEntries
    #expect(entries.map(\.id) == [result.record.runID])
    #expect(entries.first?.record?.outcome == .finished && entries.first?.status?.isConverged == true)
    #expect(entries.first?.forces?.total("cl") == 0.3 && entries.first?.labels != nil)
    let temp = (try? FileManager.default.contentsOfDirectory(atPath: engines.appendingPathComponent("runs").path)) ?? []
    #expect(temp.isEmpty)
}

@Test @MainActor func aRunHoldsTheOneEngineSlotUntilStopped() async throws {
    let box = try Sandbox()
    defer { box.cleanUp() }
    var core = FakeCore()
    core.solveScript = FakeSolving.untilStopped
    let (model, id, _) = try await runProject(box, core: core)
    let run = Task { await model.runCase(id) }
    #expect(await waitFor { model.runJob?.stage == .solving && (model.runJob?.solving?.history.rows ?? 0) >= 2 })
    #expect(model.isRunning(id) && model.engineJobRunning && model.meshingJob == nil)
    #expect(model.meshBlocker(id) == "A run of this case is in progress." && model.runBlocker(id) != nil)
    // Mesh is refused while the Run holds the slot: nothing starts.
    await model.meshCase(id)
    #expect(model.meshingJob == nil && model.runJob != nil)
    // Stop and wait (close, quit) ends the Run: SU2 answers SIGTERM and the run is kept as cancelled.
    await model.stopMeshingAndWait()
    await run.value
    let final = try #require(model.runResults[id])
    guard case .ended(let result) = final.phase else { Issue.record("not ended: \(final.phase)"); return }
    #expect(result.moved && result.record.outcome == .cancelled && model.runJob == nil && !model.engineJobRunning)
    #expect(model.cases.first { $0.id == id }?.runEntries.first?.labels?.lines.first?.text.hasPrefix("Cancelled after") == true)
}

@Test @MainActor func anInterruptedRunOfTheOpenProjectIsShownAndMoved() async throws {
    let box = try Sandbox()
    defer { box.cleanUp() }
    let (model, id, engines) = try await runProject(box)
    let project = try #require(model.project)
    let runID = RunID.make(random: 9)
    let folder = engines.appendingPathComponent("runs/\(runID)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let record = RunRecord(runID: runID, caseID: id, caseName: "Case 1", project: project.url.path, meshID: "mesh-1",
                           engine: .init(executable: "/bin/sh"), owner: .init(pid: 999_999, processStart: 1),
                           meshPreset: "draft", physics: "inviscid")
    try record.write(into: folder)
    try Data(#"{"schema":1}"#.utf8).write(to: folder.appendingPathComponent(RunRecord.snapshotFile))
    try Data().write(to: folder.appendingPathComponent("stopped"))
    await model.refreshProjectContent()
    #expect(model.orphanRuns(id).map(\.id) == [runID] && model.orphanRuns(id).first?.kind == .interrupted)
    await model.ensureMeshingTools()
    #expect(model.runBlocker(id) == nil)  // an interrupted run does not block a new one
    await model.moveOrphanRun(runID)
    #expect(model.orphanRuns(id).isEmpty && model.alert == nil)
    let entry = try #require(model.cases.first { $0.id == id }?.runEntries.first)
    #expect(entry.id == runID && entry.record?.outcome == .interrupted)
    #expect(entry.labels?.lines.first?.text.hasPrefix("Interrupted:") == true)
}

@Test @MainActor func runIsRefusedWithoutSU2() async throws {
    let box = try Sandbox()
    defer { box.cleanUp() }
    let (model, id, engines) = try await runProject(box, su2Missing: "SU2 not found at /w/Solvers/su2/bin/SU2_CFD.")
    await model.ensureMeshingTools()  // as runCase does: until Gmsh is found, that is the blocker
    #expect(model.runBlocker(id) == "SU2 not found at /w/Solvers/su2/bin/SU2_CFD.")
    await model.runCase(id)
    #expect(model.runJob == nil && model.runResults[id] == nil && model.meshingResults[id] == nil)
    #expect(((try? FileManager.default.contentsOfDirectory(atPath: engines.path)) ?? []).isEmpty)
}

@Test @MainActor func aRunThatCouldNotBeMovedIsOfferedAgainAtOnce() async throws {
    let box = try Sandbox()
    defer { box.cleanUp() }
    let (model, id, _) = try await runProject(box)
    let runs = try #require(model.project).caseDirectory(id).appendingPathComponent("runs", isDirectory: true)
    try FileManager.default.createDirectory(at: runs, withIntermediateDirectories: true)
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: runs.path)
    await model.runCase(id)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runs.path)
    guard case .ended(let result)? = model.runResults[id]?.phase else {
        Issue.record("not ended: \(String(describing: model.runResults[id]?.phase))")
        return
    }
    #expect(!result.moved && result.moveFailure != nil)
    #expect(model.orphanRuns(id).map(\.id) == [result.record.runID] && model.orphanRuns(id).first?.kind == .unmoved)
    await model.moveOrphanRun(result.record.runID)
    #expect(model.orphanRuns(id).isEmpty && model.alert == nil)
    #expect(model.cases.first { $0.id == id }?.runEntries.first?.record?.outcome == .finished)
}

@Test @MainActor func runFollowsWhenSU2OfAnEarlierSessionEndsByItself() async throws {
    let box = try Sandbox()
    defer { box.cleanUp() }
    let (model, id, engines) = try await runProject(box)
    let project = try #require(model.project)
    let runID = RunID.make(random: 10)
    let folder = engines.appendingPathComponent("runs/\(runID)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try RunRecord(runID: runID, caseID: id, caseName: "Case 1", project: project.url.path, meshID: "mesh-1",
                  engine: .init(executable: "/bin/sleep"), owner: .init(pid: 999_999, processStart: 1),
                  meshPreset: "draft", physics: "inviscid").write(into: folder)
    let sleeper = Process()
    sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
    sleeper.arguments = ["30"]
    try sleeper.run()
    defer { if sleeper.isRunning { sleeper.terminate() } }
    let job = EngineJob(tool: "su2", executable: "/bin/sleep", arguments: ["30"], workingDirectory: folder,
                        log: folder.appendingPathComponent("solver.log"))
    try EngineJobRecord(job: job, pid: sleeper.processIdentifier, project: project.url.path, caseID: id).write(into: folder)
    await model.refreshProjectContent()
    await model.ensureMeshingTools()
    #expect(model.runBlocker(id)?.hasPrefix("SU2 from an earlier session") == true)
    sleeper.terminate()
    sleeper.waitUntilExit()
    // No refresh from anything else: the watch looks again every second (review, P8).
    #expect(await waitFor(5) { model.runBlocker(id) == nil })
    #expect(model.orphanRuns(id).first?.kind == .interrupted)
}

@Test @MainActor func removeCaseMovesTheCasesLeftRunsIntoItFirst() async throws {
    let box = try Sandbox()
    defer { box.cleanUp() }
    let (model, id, engines) = try await runProject(box)
    await model.addCase(named: "Case 2")
    let second = try #require(model.cases.first { $0.id != id }).id
    let project = try #require(model.project)
    let runID = RunID.make(random: 11)
    let folder = engines.appendingPathComponent("runs/\(runID)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try RunRecord(runID: runID, caseID: second, caseName: "Case 2", project: project.url.path, meshID: "mesh-1",
                  engine: .init(executable: "/bin/sh"), owner: .init(pid: 999_999, processStart: 1),
                  meshPreset: "draft", physics: "inviscid").write(into: folder)
    try Data(#"{"schema":1}"#.utf8).write(to: folder.appendingPathComponent(RunRecord.snapshotFile))
    try Data().write(to: folder.appendingPathComponent("stopped"))
    await model.refreshProjectContent()
    #expect(model.orphanRuns(second).count == 1)
    await model.removeCase(second)
    #expect(model.alert == nil && !model.cases.contains { $0.id == second } && model.solverOrphans.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: folder.path))
}

@Test @MainActor func removeCaseStopsSU2OfAnEarlierSessionAndRemovesTheCase() async throws {
    // Stop, then the move at once although SU2 has just written its log (advisor, P8).
    let box = try Sandbox()
    defer { box.cleanUp() }
    let (model, id, engines) = try await runProject(box)
    await model.addCase(named: "Case 2")
    let second = try #require(model.cases.first { $0.id != id }).id
    let project = try #require(model.project)
    let runID = RunID.make(random: 13)
    let folder = engines.appendingPathComponent("runs/\(runID)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try RunRecord(runID: runID, caseID: second, caseName: "Case 2", project: project.url.path, meshID: "mesh-1",
                  engine: .init(executable: "/bin/sleep"), owner: .init(pid: 999_999, processStart: 1),
                  meshPreset: "draft", physics: "inviscid").write(into: folder)
    try Data("iteration 5\n".utf8).write(to: folder.appendingPathComponent("solver.log"))
    let sleeper = Process()
    sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
    sleeper.arguments = ["30"]
    try sleeper.run()
    defer { if sleeper.isRunning { sleeper.terminate() } }
    let job = EngineJob(tool: "su2", executable: "/bin/sleep", arguments: ["30"], workingDirectory: folder,
                        log: folder.appendingPathComponent("solver.log"))
    try EngineJobRecord(job: job, pid: sleeper.processIdentifier, project: project.url.path, caseID: second)
        .write(into: folder)
    await model.refreshProjectContent()
    guard case .running? = model.orphanRuns(second).first?.kind else {
        Issue.record("the live SU2 was not found: \(model.orphanRuns(second))")
        return
    }
    await model.removeCase(second)
    #expect(model.alert == nil && !model.cases.contains { $0.id == second } && model.solverOrphans.isEmpty)
    #expect(!sleeper.isRunning && !FileManager.default.fileExists(atPath: folder.path))
}
