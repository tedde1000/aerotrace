import AeroModel
import AeroServices
import Foundation
import Testing
@testable import AeroApp

struct FakeCore: CoreAccess {
    var validation = #"{"ok":true,"errors":0,"warnings":1,"issues":[{"severity":"warning","code":"w","path":"flow.speed","message":"slow"}]}"#
    /// Counts `viewMeshes` and `meshWall` calls; holds a load of a file whose text contains "slow" until opened.
    var counter: CallCounter? = nil
    var gate: Gate? = nil
    /// What the mesh job runs (`/bin/sh -c`) and what the core reports on its mesh.
    var meshScript = FakeMeshing.success
    var meshReport = Fixtures.wingMeshReport
    /// What the solver job runs (`/bin/sh -c`, app-solving.md section 5).
    var solveScript = FakeSolving.success
    /// `aero_solver_status_json` fails (app-results.md, section 5: no verdict at all).
    var statusFails = false
    func version() -> String { "0.0.0-test" }
    func buildInfoJSON() throws -> Data { Data(#"{"version":"0.0.0-test"}"#.utf8) }
    func capabilitiesJSON() throws -> Data { Data(Fixtures.capabilitiesWithPresets.utf8) }
    func defaultCaseJSON() throws -> Data { Data(#"{"schema":1,"flow":{"speed":30}}"#.utf8) }
    func validateCaseJSON(_ caseJSON: Data) throws -> Data { try FakeCore.validated(caseJSON, otherwise: validation) }
    func normalizeCaseJSON(_ caseJSON: Data) throws -> Data { try FakeCore.normalized(caseJSON) }
    func derivedCaseJSON(_ caseJSON: Data) throws -> Data { try FakeCore.derived(caseJSON) }
    func solverPrepare(caseJSON: Data, meshFile: URL, runDirectory: URL, toolsJSON: String) throws -> Data {
        try FakeCore.solvePrepare(caseJSON: caseJSON, meshFile: meshFile, runDirectory: runDirectory, script: solveScript)
    }
    func solverHistory(runDirectory: URL, fromRow: Int) throws -> Data { try FakeCore.solveHistory(runDirectory, fromRow) }
    func solverStatus(caseJSON: Data, runDirectory: URL) throws -> Data {
        if statusFails { throw FakeCoreError(message: "io error: no history.csv") }
        return try FakeCore.solveStatus(runDirectory)
    }
    func resultsSurface(runDirectory: URL) throws -> ResultsSurfaceOutput {
        counter?.add("resultsSurface")
        return try FakeCore.results(runDirectory, gate: gate, counter: counter)
    }
    func solverForces(caseJSON: Data, runDirectory: URL) throws -> Data {
        counter?.add("solverForces")
        return try FakeCore.solveForces(runDirectory)
    }
    /// P11: a folder whose name contains "broken" fails like a missing VTU; otherwise CL 0.31 from "the core".
    func integrateForces(runDirectory: URL, caseJSON: Data) throws -> Data {
        counter?.add("integrateForces")
        if runDirectory.lastPathComponent.contains("broken") {
            throw FakeCoreError(message: "not found: the run has no result files")
        }
        return Data(#"{"coefficients":{"cl":{"total":0.31,"pressure":0.31,"friction":0.0,"momentum":0.0},"cd":{"total":0.02,"pressure":0.019,"friction":0.001,"momentum":0.0}},"forces":{"lift":1.0,"drag":0.1,"side":0.0},"liftToDrag":15.5,"reference":{"area":1.0,"length":1.0,"momentOrigin":[0,0,0],"dynamicPressure":551.25},"source":"integration","notes":[],"surface":{"triangles":2,"area":1.0,"enclosedVolume":null,"components":1,"componentsReversed":0,"orientationReversed":false}}"#.utf8)
    }
    func checkGeometry(file: URL, cases: [CaseJSON]) throws -> GeometryCoreOutput {
        try FakeCore.check(file: file, cases: cases)
    }
    func viewMeshes(file: URL) throws -> ViewMeshes {
        counter?.add("viewMeshes")
        return try FakeCore.meshes(file: file, gate: gate)
    }
    func placementMatrix(caseJSON: Data) throws -> [Double] { try FakeCore.placement(caseJSON) }
    /// The fake's W: the identity with the case's Y rotation in the translation column, so that a test sees W follow
    /// the case (D-032).
    func meshToWindMatrix(caseJSON: Data, meshDirectory: URL?) throws -> [Double] {
        counter?.add("meshToWind")
        let object = try JSONSerialization.jsonObject(with: caseJSON) as? [String: Any]
        let rotation = ((object?["geometry"] as? [String: Any])?["rotationDeg"] as? [Double]) ?? []
        return [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, rotation.count == 3 ? rotation[1] : 0, 0, 0, 1]
    }
    func meshingPrepare(file: URL, caseJSON: Data, workDirectory: URL, toolsJSON: String) throws -> Data {
        counter?.add("prepare " + file.lastPathComponent)
        return try FakeCore.prepare(caseJSON: caseJSON, workDirectory: workDirectory, script: meshScript)
    }
    func meshingParseOutput(_ text: String) throws -> Data { try FakeCore.parseOutput(text) }
    func meshingReport(workDirectory: URL) throws -> Data {
        try FakeCore.report(workDirectory: workDirectory, report: meshReport)
    }
    func meshWall(meshFile: URL) throws -> RenderMeshData {
        counter?.add("meshWall")
        return try FakeCore.wall(meshFile: meshFile)
    }
}

struct Sandbox {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("aerotrace-app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    func folder(_ name: String) throws -> URL {
        let folder = url.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
    func cleanUp() {
        for item in (FileManager.default.subpaths(atPath: url.path) ?? []) {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.appendingPathComponent(item).path)
        }
        try? FileManager.default.removeItem(at: url)
    }
}

@MainActor
private func makeModel(_ backend: MemoryBackend = MemoryBackend(), core: FakeCore = FakeCore()) -> AppModel {
    AppModel(core: core, registry: .standard(environment: [:]), backend: backend,
             projectStore: ProjectStore(trash: { try FileManager.default.removeItem(at: $0) }), appVersion: "test")
}

@MainActor @Test func launchWithoutAWorkspace() async {
    let model = makeModel()
    await model.launch()
    #expect(model.workspaceStatus.state == .notSet)
    #expect(model.project == nil)
    #expect(model.availableSections == [.home, .projects, .settings])
    #expect(model.defaultProjectFolder() == nil)
    #expect(model.log.fileStatus.hasPrefix("File log off"))
}

@MainActor @Test func newProjectOpensWithTheCoresCase() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let backend = MemoryBackend()
    let model = makeModel(backend)
    await model.launch()
    #expect(await model.newProject(named: "Wing", in: try box.folder("projects")))
    let project = try #require(model.project)
    #expect(project.manifest.createdBy == "AeroTrace test (core 0.0.0-test)")
    #expect(model.availableSections == AppSection.allCases)
    #expect(model.cases.count == 1)
    #expect(model.cases[0].validation?.ok == true)
    #expect(model.cases[0].validation?.issues == ["warning flow.speed: slow"])
    #expect(model.recents.map(\.url.path) == [project.url.path])
    #expect(model.projectStatus?.isUsable == true)
    #expect(model.runs.isEmpty && model.models.isEmpty && model.otherGeometryFiles.isEmpty)
    model.selection = .simulation
    model.closeProject()
    #expect(model.project == nil)
    #expect(model.selection == .home)
    #expect(RecentProjects(backend: backend).lastOpen == nil)
}

@MainActor @Test func reopenLastFollowsTheSetting() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let backend = MemoryBackend()
    let first = makeModel(backend)
    #expect(await first.newProject(named: "Again", in: try box.folder("p")))
    let url = try #require(first.project?.url)
    let second = makeModel(backend)
    await second.launch()
    #expect(second.project?.url == url)
    try SettingsStore(registry: .standard(environment: [:]), backend: backend).set(SettingKey.reopenLast, to: .bool(false))
    let third = makeModel(backend)
    await third.launch()
    #expect(third.project == nil)
    #expect(third.recents.first?.exists == true)
}

@MainActor @Test func casesThroughTheModel() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let model = makeModel()
    #expect(await model.newProject(named: "P", in: try box.folder("p")))
    #expect(model.suggestedCaseName() == "Case 2")
    await model.addCase(named: model.suggestedCaseName())
    #expect(model.cases.map(\.entry.name) == ["Case 1", "Case 2"])
    let second = model.cases[1].id
    await model.renameCase(second, to: "Alpha 10")
    await model.removeCase(model.cases[0].id)
    #expect(model.cases.map(\.entry.name) == ["Alpha 10"])
    await model.removeCase(second)
    #expect(model.alert?.message == "A project keeps at least one case.")
    model.renameProject(to: "Renamed")
    #expect(model.project?.manifest.name == "Renamed")
}

@MainActor @Test func aFailedWriteOffersSaveAgain() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let model = makeModel()
    #expect(await model.newProject(named: "P", in: try box.folder("p")))
    let url = try #require(model.project?.url)
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: url.path)
    model.renameProject(to: "Unsaved")
    #expect(model.project?.manifest.name == "Unsaved")
    #expect(model.saveFailure != nil)
    #expect(model.alert != nil)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    model.saveAgain()
    #expect(model.saveFailure == nil)
    #expect(try ProjectStore().open(url).0.manifest.name == "Unsaved")
}

@MainActor @Test func refusedPlacesAndBadProjects() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let model = makeModel()
    let closed = try box.folder("closed")
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: closed.path)
    #expect(await model.newProject(named: "P", in: closed) == false)
    #expect(model.alert?.title == "The project was not created")
    #expect(model.project == nil)
    model.alert = nil
    await model.openProject(try box.folder("plain"))
    #expect(model.alert?.title == "The project could not be opened")
    #expect(model.project == nil)
}

@MainActor @Test func workspaceSettingDrivesStorageLogAndProjects() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let model = makeModel()
    await model.launch()
    model.setSetting(SettingKey.workspaceRoot, to: .string(box.url.path))
    #expect(model.workspaceStatus.state == .ok)
    #expect(model.log.fileStatus == "File log: \(box.url.path)/Logs/app")
    let folder = try #require(model.defaultProjectFolder())
    #expect(folder.path == box.url.appendingPathComponent("Projects").path)
    #expect(await model.newProject(named: "In workspace", in: folder))
    model.refreshStorage(checkAccess: false)
    #expect(model.workspaceProjects.map(\.lastPathComponent) == ["In workspace.aerotrace"])
    // A project override changes what the project's storage check uses.
    model.setProjectOverride(SettingKey.lowSpaceWarningGB, to: .integer(1000))
    #expect(model.settings.source(SettingKey.lowSpaceWarningGB, project: model.project?.manifest) == .project)
    model.setSetting(SettingKey.checkIntervalSeconds, to: .integer(1))
    #expect(model.alert?.title == "The setting was not changed")
    #expect(model.checkIntervalSeconds == 30)
    // The low-space threshold is in decimal gigabytes; 1000 GB is far above a test machine's free space.
    model.timerTick()
    #expect(model.projectStatus?.state == .lowSpace)
}

@Test func caseValidationParsing() {
    #expect(CaseValidation.parse(Data("nope".utf8)).failure != nil)
    let parsed = CaseValidation.parse(Data(#"{"ok":false,"errors":2,"warnings":0,"issues":[]}"#.utf8))
    #expect(parsed.ok == false && parsed.errors == 2 && parsed.failure == nil)
}

@MainActor @Test func unsavedChangesAreSettledBeforeClosing() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let model = makeModel()
    #expect(model.resolveUnsavedChanges(.cancel))  // nothing open
    #expect(await model.newProject(named: "P", in: try box.folder("p")))
    #expect(!model.hasUnsavedChanges)
    #expect(model.resolveUnsavedChanges(.cancel))  // nothing unsaved
    let url = try #require(model.project?.url)
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: url.path)
    model.renameProject(to: "Unsaved")
    #expect(model.hasUnsavedChanges)
    #expect(!model.resolveUnsavedChanges(.cancel))
    #expect(!model.resolveUnsavedChanges(.saveAgain))  // still refused
    #expect(model.hasUnsavedChanges)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    #expect(model.resolveUnsavedChanges(.saveAgain))
    #expect(!model.hasUnsavedChanges)
    #expect(try ProjectStore().open(url).0.manifest.name == "Unsaved")
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: url.path)
    model.renameProject(to: "Again")
    #expect(model.resolveUnsavedChanges(.discard))
    #expect(!model.hasUnsavedChanges)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
}

@MainActor @Test func themeSetting() {
    let model = makeModel()
    #expect(model.theme == "system")
    model.setSetting(SettingKey.appearanceTheme, to: .string("dark"))
    #expect(model.theme == "dark")
    model.setSetting(SettingKey.appearanceTheme, to: .string("purple"))  // refused: not a choice
    #expect(model.theme == "dark")
}
