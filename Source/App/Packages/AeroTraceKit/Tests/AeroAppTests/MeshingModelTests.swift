import AeroModel
import AeroServices
import Darwin
import Foundation
import Testing
@testable import AeroApp

// The app model's meshing (app-meshing.md, section 4.4; P6 step d2). The fake core's jobs are `/bin/sh -c` scripts
// that the real `ProcessEngineRunner` runs in the case's staging folder; Gmsh itself never runs here.

/// Gmsh for the tests: found at once, never started.
private let stubTools = MeshingToolsLocator { _ in
    MeshingTools(python: "/bin/sh", wrapper: URL(fileURLWithPath: "/w/MeshingTools/gmsh-run.py"), gmshVersion: "4.15.2")
}

private func setup(_ tools: MeshingToolsLocator = stubTools) -> MeshingSetup {
    MeshingSetup(tools: tools, runner: ProcessEngineRunner(killGrace: 1), pollInterval: 0.05, orphanKillGrace: 1)
}

@MainActor
private func makeModel(_ core: FakeCore = FakeCore(), tools: MeshingToolsLocator = stubTools) -> AppModel {
    AppModel(core: core, registry: .standard(environment: [:]), backend: MemoryBackend(),
             projectStore: ProjectStore(trash: { try FileManager.default.removeItem(at: $0) }), appVersion: "test",
             meshing: setup(tools))
}

/// A project whose first case uses the fake cube and has mesh and reference sections (auto mode).
@MainActor
private func meshProject(_ box: Sandbox, core: FakeCore = FakeCore(),
                         tools: MeshingToolsLocator = stubTools) async throws -> (AppModel, String) {
    let model = makeModel(core, tools: tools)
    #expect(await model.newProject(named: "Mesh", in: try box.folder("projects")))
    let source = try box.folder("sources").appendingPathComponent("cube.stl")
    try Data("solid closed".utf8).write(to: source)
    #expect(await model.importGeometry(from: source))
    let id = model.cases[0].id
    try rewrite(model, id) { root in
        root["mesh"] = .object([:])
        root["reference"] = .object(["mode": .string("auto")])
    }
    await model.refreshProjectContent()
    return (model, id)
}

@MainActor
private func storedCase(_ model: AppModel, _ id: String) throws -> [String: JSONValue] {
    let data = try Data(contentsOf: try #require(model.project).caseFile(id))
    guard case .object(let root) = try JSONDecoder().decode(JSONValue.self, from: data) else {
        throw FakeCoreError(message: "not an object")
    }
    return root
}

/// Changes case.json behind the model's back, as another program would.
@MainActor
private func rewrite(_ model: AppModel, _ id: String, _ body: (inout [String: JSONValue]) -> Void) throws {
    var root = try storedCase(model, id)
    body(&root)
    try JSONEncoder().encode(JSONValue.object(root)).write(to: try #require(model.project).caseFile(id))
}

private func meshSection(_ root: [String: JSONValue]) -> [String: JSONValue] {
    if case .object(let mesh)? = root["mesh"] { return mesh }
    return [:]
}

private func lines(_ url: URL) -> Int {
    ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").count
}

/// Waits until `condition` holds, at most 10 s.
@MainActor
private func until(_ condition: @MainActor () -> Bool) async -> Bool {
    for _ in 0..<1000 {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
    return condition()
}

@MainActor @Test func meshesReusesAndMeshesAgainAfterAModeSwitch() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let counter = box.url.appendingPathComponent("runs.txt")
    var core = FakeCore()
    core.meshScript = FakeMeshing.counted(counter)
    let (model, id) = try await meshProject(box, core: core)
    #expect(model.meshBlocker(id) == "Looking for Gmsh…")
    await model.ensureMeshingTools()
    #expect(model.meshBlocker(id) == nil)

    await model.meshCase(id)
    guard case .kept(let kept, reused: false)? = model.meshingResults[id]?.phase else {
        Issue.record("not kept: \(String(describing: model.meshingResults[id]))"); return
    }
    #expect(model.meshingJob == nil && model.cases[0].meshes.map(\.id) == [kept.id])
    #expect(model.selectedKeptMesh(id)?.id == kept.id)
    #expect(kept.key.mesher == "Gmsh 4.15.2 (SDK through /bin/sh gmsh-run.py), 4 threads")
    guard case .report(let report)? = model.keptMeshReport(id, kept.id) else { Issue.record("no report"); return }
    #expect(report.cells == 371997 && report.verdict == "good")
    // The user's P6 decision 2: mesh-inputs.json stays beside the kept mesh.su2.
    let directory = CaseMeshStore(caseDirectory: try #require(model.project).caseDirectory(id)).meshDirectory(kept.id)
    #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("mesh-inputs.json").path))

    // The same inputs again: the kept mesh, no Gmsh run.
    await model.meshCase(id)
    #expect(model.meshingResults[id]?.phase == .kept(kept, reused: true))
    #expect(lines(counter) == 1)

    // Manual reference mode: other inputs (D-027), a second mesh, which is selected.
    await model.changeCaseReference(id, CaseReferenceChange(mode: .manual))
    await model.meshCase(id)
    guard case .kept(let manual, reused: false)? = model.meshingResults[id]?.phase else {
        Issue.record("not meshed anew: \(String(describing: model.meshingResults[id]))"); return
    }
    #expect(manual.id != kept.id && manual.key.referenceMode == "manual" && lines(counter) == 2)
    #expect(model.selectedKeptMesh(id)?.id == manual.id && model.cases[0].meshes.count == 2)
    model.selectKeptMesh(id, kept.id)
    #expect(model.selectedKeptMesh(id)?.id == kept.id)
}

@MainActor @Test func theMeshButtonSaysWhyItCannotRun() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let model = makeModel()
    #expect(await model.newProject(named: "P", in: try box.folder("p")))
    let id = model.cases[0].id
    #expect(model.meshBlocker(id) == "The case uses no model: choose one in the Geometry section.")
    #expect(model.meshBlocker("case-unknown") == "The case is not in this project.")
    // An open surface: the core's check decides.
    let source = try box.folder("s").appendingPathComponent("open.stl")
    try Data("solid open".utf8).write(to: source)
    #expect(await model.importGeometry(from: source))
    #expect(model.meshBlocker(id)?.hasPrefix("The core's check says the model cannot be meshed: The surface has 3 open edges")
            == true)
    model.closeProject()
    #expect(model.meshBlocker(id) == "No project is open.")
}

@MainActor @Test func missingGmshOrACaseErrorBlocksMesh() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let missing = MeshingToolsLocator { _ in throw MeshingToolsError.wrapperMissing("/w/MeshingTools/gmsh-run.py") }
    let (model, id) = try await meshProject(box, tools: missing)
    await model.ensureMeshingTools()
    #expect(model.meshBlocker(id) == "Gmsh's wrapper not found at /w/MeshingTools/gmsh-run.py.")
    await model.meshCase(id)
    #expect(model.meshingResults[id] == nil && model.cases[0].meshes.isEmpty)
    // An error the core reports in the case comes first.
    try rewrite(model, id) { root in root["mesh"] = .object(["preset": .string("custom"), "growthRate": .number(3)]) }
    await model.refreshProjectContent()
    #expect(model.meshBlocker(id)
            == "The case has an error at case.mesh.growthRate: The growth rate must be greater than 1 and at most 2.")
}

@MainActor @Test func gmshIsLookedForOncePerWorkspace() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let calls = CallCounter()
    let counting = MeshingToolsLocator { workspace in
        calls.add(workspace?.path ?? "none")
        return MeshingTools(python: "/bin/sh", wrapper: URL(fileURLWithPath: "/w/g.py"), gmshVersion: "4.15.2")
    }
    let model = makeModel(tools: counting)
    await model.ensureMeshingTools()
    await model.ensureMeshingTools()
    #expect(calls.count("none") == 1)
    model.setSetting(SettingKey.workspaceRoot, to: .string(box.url.path))
    #expect(model.meshingTools == .unknown)
    await model.ensureMeshingTools()
    guard case .ready(let tools) = model.meshingTools else { Issue.record("\(model.meshingTools)"); return }
    #expect(tools.gmshVersion == "4.15.2" && calls.count(box.url.path) == 1)
    await model.recheckMeshingTools()
    #expect(calls.count(box.url.path) == 2)
}

@MainActor @Test func oneMeshAtATimeAndCancelKeepsNothing() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    var core = FakeCore()
    core.meshScript = FakeMeshing.waiting(for: box.url.appendingPathComponent("go"))  // never created
    let (model, first) = try await meshProject(box, core: core)
    await model.addCase(named: "Second")
    let second = try #require(model.cases.last).id
    let running = Task { await model.meshCase(first) }
    #expect(await until { model.meshingJob?.status.pid != nil })
    #expect(model.isMeshing(first) && model.meshBlocker(first) == "Gmsh is meshing this case.")
    #expect(model.meshBlocker(second) == "Gmsh is meshing Case 1; one engine job runs at a time.")
    await model.meshCase(second)
    #expect(model.meshingResults[second] == nil)
    // Its own job.json is not Gmsh of an earlier session (advisor, session 20).
    await model.refreshProjectContent()
    #expect(model.meshingOrphans.isEmpty)
    // The status follows the capture log while Gmsh runs.
    #expect(await until { model.meshingJob?.status.progress.fraction == 0.1 })
    #expect(model.meshingJob?.status.logTail == ["Info    : Meshing 1D..."])
    model.cancelMeshing()
    #expect(model.meshingJob?.cancelling == true)
    await running.value
    #expect(model.meshingResults[first]?.phase == .cancelled && model.meshingJob == nil)
    #expect(model.cases[0].meshes.isEmpty && model.meshBlocker(first) == nil)
}

@MainActor @Test func openingAnotherProjectStopsGmshFirst() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    var core = FakeCore()
    core.meshScript = FakeMeshing.waiting(for: box.url.appendingPathComponent("go"))
    let (model, id) = try await meshProject(box, core: core)
    let first = try #require(model.project)
    let other = try ProjectStore().create(name: "Other", in: try box.folder("other"), createdBy: "test",
                                          firstCaseJSON: Data(#"{"schema":1}"#.utf8))
    let running = Task { await model.meshCase(id) }
    #expect(await until { model.meshingJob?.status.pid != nil })
    let pid = try #require(model.meshingJob?.status.pid)
    await model.openProject(other.url)
    #expect(model.project?.url == other.url && model.meshingJob == nil)
    #expect(ProcessStartTime.of(pid) == nil)
    await running.value
    #expect(model.meshingResults.isEmpty)  // the result belonged to the project that was closed
    #expect(CaseMeshStore(caseDirectory: first.caseDirectory(id)).keptMeshes().isEmpty)
}

@MainActor @Test func closingWithoutWaitingStillCancels() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    var core = FakeCore()
    core.meshScript = FakeMeshing.waiting(for: box.url.appendingPathComponent("go"))
    let (model, id) = try await meshProject(box, core: core)
    let running = Task { await model.meshCase(id) }
    #expect(await until { model.meshingJob?.status.pid != nil })
    model.closeProject()
    // The slot stays until the run has returned (advisor, session 20).
    #expect(model.project == nil && model.meshingJob?.cancelling == true)
    await running.value
    #expect(model.meshingJob == nil && model.meshingResults.isEmpty)
}

@MainActor @Test func removingTheMeshingCaseStopsGmshFirst() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    var core = FakeCore()
    core.meshScript = FakeMeshing.waiting(for: box.url.appendingPathComponent("go"))
    let (model, id) = try await meshProject(box, core: core)
    await model.addCase(named: "Stays")
    let running = Task { await model.meshCase(id) }
    #expect(await until { model.meshingJob?.status.pid != nil })
    let pid = try #require(model.meshingJob?.status.pid)
    await model.removeCase(id)
    #expect(ProcessStartTime.of(pid) == nil && model.meshingJob == nil)
    #expect(model.cases.map(\.entry.name) == ["Stays"])
    await running.value
}

@MainActor @Test func gmshOfAnEarlierSessionBlocksMeshUntilStopped() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let (model, id) = try await meshProject(box)
    await model.ensureMeshingTools()
    let staging = try CaseMeshStore(caseDirectory: try #require(model.project).caseDirectory(id)).prepareStaging()
    // As a crash of the app leaves it: Gmsh running in staging, with its job.json.
    let orphan = EngineJob(tool: "gmsh", executable: "/bin/sh", arguments: ["-c", "exec sleep 30"],
                           workingDirectory: staging, log: box.url.appendingPathComponent("orphan.log"))
    let running = try ProcessEngineRunner(killGrace: 1).start(orphan)
    try EngineJobRecord(job: orphan, pid: running.pid, project: "/p/earlier.aerotrace", caseID: id).write(into: staging)
    await model.refreshProjectContent()
    #expect(model.meshingOrphans[id]?.record.pid == running.pid)
    #expect(model.meshBlocker(id)?.contains("PID \(running.pid)") == true)
    await model.stopOrphan(id)
    let exit = await running.wait()
    #expect(exit.signalled && exit.exitCode == SIGTERM && !exit.cancelled)
    #expect(model.meshingOrphans.isEmpty && model.meshBlocker(id) == nil)
    // The leftover job.json names a dead process; the next prepare empties staging.
    await model.meshCase(id)
    if case .kept? = model.meshingResults[id]?.phase {} else {
        Issue.record("not meshed after the stop: \(String(describing: model.meshingResults[id]))")
    }
}

@MainActor @Test func meshEditsAreJudgedByTheCoreAndKeepWhatIsInEffect() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let (model, id) = try await meshProject(box)
    #expect(model.meshCapabilities?.presets.map(\.id) == ["draft", "balanced", "high"])
    #expect(model.cases[0].mesh?.preset == "draft" && model.cases[0].mesh?.values.farSize == 3)
    // Refused: the file stays, the reason is kept for the Mesh group, no alert.
    let before = try Data(contentsOf: try #require(model.project).caseFile(id))
    await model.changeCaseMeshNumbers(id, [.growthRate: 3])
    #expect(try Data(contentsOf: try #require(model.project).caseFile(id)) == before)
    #expect(model.caseEditFailure(id, .mesh)?.contains("The growth rate must be greater than 1 and at most 2.") == true)
    #expect(model.alert == nil)
    // Two number edits, the second queued behind the first: neither undoes the other (advisor, session 20).
    async let a: Void = model.changeCaseMeshNumbers(id, [.surfaceSize: 0.03])
    async let b: Void = model.changeCaseMeshNumbers(id, [.farSize: 2])
    _ = await (a, b)
    let mesh = meshSection(try storedCase(model, id))
    #expect(mesh["preset"] == .string("custom") && mesh["surfaceSize"] == .number(0.03) && mesh["farSize"] == .number(2))
    #expect(mesh["growthRate"] == .number(1.3) && mesh["minSize"] == .number(0.01))
    #expect(model.caseEditFailure(id, .mesh) == nil && model.cases[0].mesh?.isCustom == true)
    // A preset writes its six values; the wake length stays the case's.
    let balanced = try #require(model.meshCapabilities?.presets.first { $0.id == "balanced" })
    await model.changeCaseMesh(id, .wake(enabled: nil, length: 3))
    await model.changeCaseMesh(id, .preset(id: balanced.id, values: balanced.values))
    #expect(model.cases[0].mesh?.preset == "balanced" && model.cases[0].mesh?.values == balanced.values)
    #expect(model.cases[0].mesh?.wakeLength == 3)
}

@MainActor @Test func theSelectedMeshsWallReachesTheView() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let counter = CallCounter()
    var core = FakeCore()
    core.counter = counter
    let (model, id) = try await meshProject(box, core: core)
    await model.meshCase(id)
    #expect(model.selectedKeptMesh(id) != nil)
    model.showSimulationCase(id)
    await model.loadMeshWall(id)
    #expect(model.meshWallPreview(id) == nil && counter.count("meshWall") == 0)  // the wall is not shown
    model.showsMeshWall = true
    await model.loadMeshWall(id)
    await model.loadMeshWall(id)
    let wall = try #require(model.meshWallPreview(id))
    #expect(wall.indices.count == 12 && wall.vertexCount == 4 && counter.count("meshWall") == 1)  // 6 edges, once
    #expect(model.meshWallState(id) == .loaded(wall))
    // D-032: the wall stays in its mesh's frame and is drawn with W, which follows the case at each refresh. A rotation
    // edit keeps the mesh and its key, so the cached wall is neither reloaded nor rebaked.
    #expect(model.meshWallMatrix(id)?.matrix.columns.3.x == 0)
    await model.changeCaseGeometry(id, CaseGeometryChange(rotationDeg: [1: 5]))
    #expect(model.meshWallMatrix(id)?.matrix.columns.3.x == 5)
    #expect(model.meshWallPreview(id) == wall && counter.count("meshWall") == 1)
}

// MARK: - Review, session 20

@MainActor @Test func meshUsesTheModelOfTheCaseOnDisk() async throws {
    // A case written but not read in yet (an edit whose refresh has not landed): Mesh reads it in first, so Gmsh gets
    // the model the file names, with that model's check.
    let box = try Sandbox(); defer { box.cleanUp() }
    let counter = CallCounter()
    var core = FakeCore()
    core.counter = counter
    let (model, id) = try await meshProject(box, core: core)
    let other = try box.folder("sources").appendingPathComponent("other.stl")
    try Data("solid closed other".utf8).write(to: other)
    #expect(await model.importGeometry(from: other))  // listed and checked; the case keeps cube.stl
    #expect(model.cases[0].geometry?.file == "geometry/cube.stl")
    try rewrite(model, id) { root in
        guard case .object(var geometry)? = root["geometry"] else { return }
        geometry["file"] = .string("geometry/other.stl")
        root["geometry"] = .object(geometry)
    }
    await model.meshCase(id)
    #expect(counter.count("prepare other.stl") == 1 && counter.count("prepare cube.stl") == 0)
    #expect(model.cases[0].geometry?.file == "geometry/other.stl")
    if case .kept? = model.meshingResults[id]?.phase {} else {
        Issue.record("not kept: \(String(describing: model.meshingResults[id]))")
    }
}

@MainActor @Test func removingACaseWaitsForAStopInProgress() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let (model, id) = try await meshProject(box)
    await model.addCase(named: "Stays")
    let staging = try CaseMeshStore(caseDirectory: try #require(model.project).caseDirectory(id)).prepareStaging()
    // Gmsh of an earlier session that ignores SIGTERM: only SIGKILL after the grace period (1 s here) stops it.
    let orphan = EngineJob(tool: "gmsh", executable: "/bin/sh",
                           arguments: ["-c", "trap '' TERM; echo ready; exec sleep 30"],
                           workingDirectory: staging, log: box.url.appendingPathComponent("orphan.log"))
    let running = try ProcessEngineRunner(killGrace: 30).start(orphan)
    for _ in 0..<500 where !((try? String(contentsOf: orphan.log, encoding: .utf8)) ?? "").contains("ready") {
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    try EngineJobRecord(job: orphan, pid: running.pid, project: "/p/earlier.aerotrace", caseID: id).write(into: staging)
    await model.refreshProjectContent()
    #expect(model.meshingOrphans[id] != nil)
    let stop = Task { await model.stopOrphan(id) }  // Stop pressed…
    #expect(await until { model.meshingOrphans[id]?.stopping == true })
    await model.removeCase(id)  // …then Remove Case: it waits for that stop before the folder goes
    #expect(ProcessStartTime.of(running.pid) == nil)
    let exit = await running.wait()
    #expect(exit.signalled && exit.exitCode == SIGKILL)
    #expect(model.cases.map(\.entry.name) == ["Stays"] && model.alert == nil)
    await stop.value
}
