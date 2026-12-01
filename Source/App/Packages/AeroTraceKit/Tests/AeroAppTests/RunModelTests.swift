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
