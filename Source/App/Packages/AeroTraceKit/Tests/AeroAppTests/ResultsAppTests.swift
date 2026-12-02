import AeroModel
import AeroServices
import Foundation
import Testing
@testable import AeroApp

// The Results section's model (app-results.md, sections 3.1-3.3 and 5; P9 step c) with the fake core's results.

@MainActor
private func resultsProject(_ box: Sandbox, core: FakeCore = FakeCore()) async throws -> (AppModel, String) {
    let model = AppModel(core: core, registry: .standard(environment: [:]), backend: MemoryBackend(),
                         projectStore: ProjectStore(trash: { try FileManager.default.removeItem(at: $0) }), appVersion: "test")
    #expect(await model.newProject(named: "Results", in: try box.folder("projects")))
    return (model, try #require(model.cases.first).id)
}

private let converged = Data(#"{"state":"converged","iterations":3,"residualDrop":2.0,"coefficients":{},"finished":true,"message":"converged after 3 iterations"}"#.utf8)

/// A run folder as P8 leaves it: `run.json`, `status.json` (unless nil) and the snapshot.
@MainActor @discardableResult
private func writeRun(_ model: AppModel, _ caseID: String, _ runID: String, outcome: RunRecord.Outcome = .finished,
                      exit: RunRecord.Exit? = .init(code: 0, signalled: false, cancelled: false),
                      status: Data? = converged) throws -> URL {
    let project = try #require(model.project)
    let folder = project.caseDirectory(caseID).appendingPathComponent("runs/\(runID)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var record = RunRecord(runID: runID, caseID: caseID, caseName: "Case", project: project.url.path, meshID: "mesh-x",
                           engine: .init(executable: "/su2"), owner: .init(pid: 1, processStart: nil), meshPreset: "draft",
                           physics: "inviscid")
    record.outcome = outcome
    record.exit = exit
    try record.write(into: folder)
    if let status { try status.write(to: folder.appendingPathComponent(RunRecord.statusFile)) }
    try Data("{}".utf8).write(to: folder.appendingPathComponent(RunRecord.snapshotFile))
    return folder
}

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(5)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return condition()
}

@Test @MainActor func aRunsResultsOpenOnceWithTheirLabelsFieldsAndRanges() async throws {
    let box = try Sandbox()
    defer { box.cleanUp() }
    let counter = CallCounter()
    let (model, id) = try await resultsProject(box, core: FakeCore(counter: counter))
    try writeRun(model, id, "run-20261202T070000Z-0001")
    try writeRun(model, id, "run-20261202T080000Z-0002", outcome: .cancelled, exit: .init(code: 9, signalled: true, cancelled: true))
    try FileManager.default.createDirectory(at: try #require(model.project).caseDirectory(id).appendingPathComponent("runs/stray"),
                                            withIntermediateDirectories: true)
    await model.refreshProjectContent()
    // A refresh opens nothing (advisor, P9); newest first, folders without run.json last.
    #expect(model.results.ref == nil && counter.count("resultsSurface") == 0)
    #expect(model.resultsRuns.map(\.ref.runID) == ["run-20261202T080000Z-0002", "run-20261202T070000Z-0001", "stray"])
    #expect(model.resultsRuns.last?.openable == false && model.defaultResultsRun?.runID == "run-20261202T080000Z-0002")

    let first = RunRef(caseID: id, runID: "run-20261202T070000Z-0001")
    await model.openResults(first)
    let document = try #require(model.results.document)
    #expect(document.fields.map(\.id) == ["pressureCoefficient", "velocityX"] && model.resultsFieldID == "pressureCoefficient")
    #expect(document.labels.map(\.text).contains("converged after 3 iterations"))
    #expect(document.labels.last?.text == "SU2 wrote these fields when it stopped, after 3 iterations (the core's count).")
    #expect(document.info.issues.first?.code == "inviscid" && document.surface.vertexCount == 4)
    await model.openResults(first)
    #expect(counter.count("resultsSurface") == 1)

    // Automatic: the core's minimum and maximum on the wall (not the info's range); manual: per field, kept across a
    // field change and another run; a refused range keeps the previous one.
    let cp = try #require(model.resultsShownField)
    #expect(model.resultsRange(cp) == ColorRange(lower: -0.5, upper: 1))
    #expect(model.setResultsManualRange("pressureCoefficient", from: -1, to: 1) == nil)
    #expect(model.setResultsManualRange("pressureCoefficient", from: 2, to: 1) == "From must be below To.")
    #expect(model.resultsRange(cp) == ColorRange(lower: -1, upper: 1) && model.resultsRangeIsManual("pressureCoefficient"))
    model.selectResultsField("velocityX")
    let vx = try #require(model.resultsShownField)
    #expect(vx.id == "velocityX" && model.resultsRange(vx) == ColorRange(lower: 10, upper: 30))
    model.selectResultsField("pressureCoefficient")
    await model.openResults(RunRef(caseID: id, runID: "run-20261202T080000Z-0002"))
    let second = try #require(model.results.document)
    let kept = try #require(model.resultsShownField)
    #expect(model.resultsFieldID == "pressureCoefficient" && model.resultsRange(kept) == ColorRange(lower: -1, upper: 1))
    // Cancelled and killed after the grace: said first, and the provenance warns.
    #expect(second.labels.first?.text == "Cancelled after 3 iterations.")
    #expect(second.labels.last?.severity == "warning" && second.labels.last?.text.contains("may be from an earlier iteration") == true)
    model.setResultsAutomaticRange("pressureCoefficient")
    #expect(!model.resultsRangeIsManual("pressureCoefficient"))

    await model.openResults(RunRef(caseID: id, runID: "stray"))
    guard case .failed(_, let why) = model.results else { Issue.record("the stray folder opened"); return }
    #expect(why.hasPrefix("Not a run of this app"))
}

@Test @MainActor func anOpenOvertakenByAnotherRunIsDroppedAndTheSelectionLeavesWithItsRun() async throws {
    let box = try Sandbox()
    defer { box.cleanUp() }
    let gate = Gate()
    let (model, id) = try await resultsProject(box, core: FakeCore(gate: gate))
    try writeRun(model, id, "run-20261202T070000Z-slow")
    let kept = try writeRun(model, id, "run-20261202T080000Z-0002")
    try writeRun(model, id, "run-20261202T060000Z-broken")
    await model.refreshProjectContent()

    let slow = Task { await model.openResults(RunRef(caseID: id, runID: "run-20261202T070000Z-slow")) }
    #expect(await eventually { if case .loading = model.results { return true } else { return false } })
    await model.openResults(RunRef(caseID: id, runID: "run-20261202T080000Z-0002"))
    #expect(model.results.document?.ref.runID == "run-20261202T080000Z-0002")
    gate.open()
    await slow.value
    #expect(model.results.document?.ref.runID == "run-20261202T080000Z-0002")

    await model.openResults(RunRef(caseID: id, runID: "run-20261202T060000Z-broken"))
    guard case .failed(_, let why) = model.results else { Issue.record("the broken run opened"); return }
    #expect(why.contains("format error: flow.vtu: unexpected end of file"))

    // The shown run leaves the project: cleared at the next refresh; closing the project clears it too.
    await model.openResults(RunRef(caseID: id, runID: "run-20261202T080000Z-0002"))
    try FileManager.default.removeItem(at: kept)
    await model.refreshProjectContent()
    #expect(model.results.ref == nil)
    gate.open()  // the newest run left is the slow one
    await model.showResults()
    #expect(model.results.ref?.runID == "run-20261202T070000Z-slow")
    model.closeProject()
    #expect(model.results.ref == nil)
}

@Test @MainActor func withoutStatusJSONTheCoreIsAskedAndWithoutAnyVerdictTheLabelsSaySo() async throws {
    let box = try Sandbox()
    defer { box.cleanUp() }
    let (model, id) = try await resultsProject(box)
    try writeRun(model, id, "run-20261202T070000Z-0001", status: nil)
    await model.refreshProjectContent()
    await model.openResults(RunRef(caseID: id, runID: "run-20261202T070000Z-0001"))
    let asked = try #require(model.results.document)
    // The fake core's status of a folder without history: one path for the convergence line (RunLabels.make).
    #expect(asked.status?.state == "notStarted" && asked.labels.map(\.text).contains("notStarted after 0 iterations"))
    #expect(!asked.labels.map(\.text).contains(RunLabels.noVerdict))

    var failing = FakeCore()
    failing.statusFails = true
    let box2 = try Sandbox()
    defer { box2.cleanUp() }
    let (other, otherID) = try await resultsProject(box2, core: failing)
    try writeRun(other, otherID, "run-20261202T070000Z-0001", status: nil)
    await other.refreshProjectContent()
    await other.openResults(RunRef(caseID: otherID, runID: "run-20261202T070000Z-0001"))
    let none = try #require(other.results.document)
    #expect(none.status == nil && none.labels.map(\.text).contains(RunLabels.noVerdict))
}

// P10 (app-results.md, section 12): the kept handle, the slice and the scene's range.

@Test @MainActor func aSliceUsesTheKeptHandleAndTheSceneRangeCoversWhatIsShown() async throws {
    let box = try Sandbox()
    defer { box.cleanUp() }
    let counter = CallCounter()
    let (model, id) = try await resultsProject(box, core: FakeCore(counter: counter))
    try writeRun(model, id, "run-20261202T070000Z-0001")
    try writeRun(model, id, "run-20261202T080000Z-0002")
    await model.refreshProjectContent()
    await model.openResults(RunRef(caseID: id, runID: "run-20261202T070000Z-0001"))
    // Only the wall shown: slice 1's range; a volume-only field has no shown carrier.
    #expect(model.resultsSceneRange("pressureCoefficient") == ColorRange(lower: -0.5, upper: 1))
    #expect(model.resultsSceneRange("qCriterion") == nil && model.resultsSceneCarriers("qCriterion").isEmpty)

    await model.showSlice(SliceSettings(axis: .y, position: 0.5))
    let slice = try #require(model.resultsSlice.mesh)
    #expect(counter.count("resultsSurface") == 1 && counter.count("slice") == 1 && slice.fields.count == 2)
    // The union over the wall and the slice; a volume-only field from the slice alone; slice 1's wall range unchanged.
    #expect(model.resultsSceneRange("pressureCoefficient") == ColorRange(lower: -2, upper: 3))
    #expect(model.resultsSceneCarriers("pressureCoefficient") == ["wall", "slice"])
    #expect(model.resultsSceneRange("qCriterion") == ColorRange(lower: -5, upper: 5))
    #expect(model.resultsSceneCarriers("qCriterion") == ["slice"])
    let wall = try #require(model.resultsShownField)
    #expect(model.resultsRange(wall) == ColorRange(lower: -0.5, upper: 1))
    #expect(model.setResultsManualRange("pressureCoefficient", from: -1, to: 1) == nil)
    #expect(model.resultsSceneRange("pressureCoefficient") == ColorRange(lower: -1, upper: 1))

    // A plane that misses the volume: an empty slice, which carries nothing.
    await model.showSlice(SliceSettings(axis: .x, position: 500))
    guard case .loaded(_, let empty) = model.resultsSlice else { Issue.record("no empty slice"); return }
    #expect(empty.isEmpty && model.resultsSlice.mesh == nil && model.resultsSceneCarriers("qCriterion").isEmpty)

    // Another run keeps the plane and slices on its own handle; the first handle is released, and the second at close.
    await model.showSlice(SliceSettings(axis: .y, position: 0.5))
    model.selectResultsField("qCriterion")
    await model.openResults(RunRef(caseID: id, runID: "run-20261202T080000Z-0002"))
    #expect(model.resultsSlice.settings == SliceSettings(axis: .y, position: 0.5) && model.resultsSlice.mesh != nil)
    #expect(model.resultsFieldID == "qCriterion")  // a volume-only field is kept across runs
    #expect(counter.count("resultsSurface") == 2)
    #expect(await eventually { counter.count("volumeReleased") == 1 })
    await model.showSlice(nil)
    #expect(model.resultsSlice.settings == nil)
    model.closeProject()
    #expect(await eventually { counter.count("volumeReleased") == 2 })
}

@Test @MainActor func aNewerSliceDropsAnOlderOneAndASurfaceOnlyRunHasNoSlices() async throws {
    let box = try Sandbox()
    defer { box.cleanUp() }
    let gate = Gate()
    let (model, id) = try await resultsProject(box, core: FakeCore(gate: gate))
    try writeRun(model, id, "run-20261202T070000Z-0001")
    try writeRun(model, id, "run-20261202T060000Z-surfaceonly")
    await model.refreshProjectContent()
    await model.openResults(RunRef(caseID: id, runID: "run-20261202T070000Z-0001"))

    let slow = Task { await model.showSlice(SliceSettings(axis: .x, position: 42)) }
    #expect(await eventually { if case .loading = model.resultsSlice { return true } else { return false } })
    await model.showSlice(SliceSettings(axis: .z, position: 0))
    #expect(model.resultsSlice.settings?.axis == .z && model.resultsSlice.mesh != nil)
    gate.open()
    await slow.value
    #expect(model.resultsSlice.settings?.axis == .z && model.resultsSlice.mesh != nil)

    // No volume: no handle is kept, and the plane kept from the other run is refused with the reason.
    await model.openResults(RunRef(caseID: id, runID: "run-20261202T060000Z-surfaceonly"))
    let document = try #require(model.results.document)
    #expect(document.volume == nil && !document.info.hasVolume)
    guard case .failed(_, let why) = model.resultsSlice else { Issue.record("a slice on a surface-only run"); return }
    #expect(why.contains("no volume solution"))
}

@Test @MainActor func aClickProbesTheNearerOfWallAndSliceAndATypedPointIsProbedToo() async throws {
    let box = try Sandbox()
    defer { box.cleanUp() }
    let (model, id) = try await resultsProject(box)
    try writeRun(model, id, "run-20261202T070000Z-0001")
    await model.refreshProjectContent()
    await model.openResults(RunRef(caseID: id, runID: "run-20261202T070000Z-0001"))
    // Only the wall (the fake's plane x = 0): the probe there, and the wall's own Cp from the ray cast's weights.
    await model.probeResultsRay(origin: SIMD3(-5, 0.2, 0.2), direction: SIMD3(1, 0, 0))
    guard case .loaded(let wall) = model.resultsProbe else { Issue.record("no wall probe: \(model.resultsProbe)"); return }
    #expect(wall.source == .wall && wall.point == SIMD3(0, 0.2, 0.2) && wall.wallValue == -0.5)
    #expect(wall.wallFieldID == "pressureCoefficient" && wall.result.inside && wall.result.values["pressureCoefficient"] == 0)
    // With a slice 1 m along the ray, the nearer hit wins; the direction is normalised first.
    await model.showSlice(SliceSettings(axis: .y, position: 0.5))
    await model.probeResultsRay(origin: SIMD3(-5, 0.2, 0.2), direction: SIMD3(2, 0, 0))
    guard case .loaded(let slice) = model.resultsProbe else { Issue.record("no slice probe"); return }
    #expect(slice.source == .slice && slice.point == SIMD3(-4, 0.2, 0.2) && slice.wallValue == nil)
    #expect(slice.result.values["qCriterion"] == -8)
    // A typed point beyond the volume: not inside, nothing interpolated, the nearest node still given.
    await model.probeResults(at: SIMD3(500, 0, 0))
    guard case .loaded(let beyond) = model.resultsProbe else { Issue.record("no typed probe"); return }
    #expect(beyond.source == .typed && !beyond.result.inside && beyond.result.values.isEmpty)
    #expect(beyond.result.nearestDistance == 0.1)
    model.closeProject()
    #expect(model.resultsProbe.point == nil)
}

@Test @MainActor func streamlinesUseTheCoresDefaultSeedsJoinTheRangeAndFollowAnotherRun() async throws {
    let box = try Sandbox()
    defer { box.cleanUp() }
    let counter = CallCounter()
    let (model, id) = try await resultsProject(box, core: FakeCore(counter: counter))
    try writeRun(model, id, "run-20261202T070000Z-0001")
    try writeRun(model, id, "run-20261202T080000Z-0002")
    try writeRun(model, id, "run-20261202T060000Z-surfaceonly")
    await model.refreshProjectContent()
    await model.openResults(RunRef(caseID: id, runID: "run-20261202T070000Z-0001"))
    await model.showStreamlines(StreamlineSettings(direction: .forward))
    let lines = try #require(model.resultsStreamlines.mesh)
    #expect(lines.primitive == .lines && counter.count(#"streamlines {"direction":"forward"}"#) == 1)
    #expect(model.resultsSceneRange("pressureCoefficient") == ColorRange(lower: -3, upper: 4))
    #expect(model.resultsSceneCarriers("pressureCoefficient") == ["wall", "streamlines"])
    await model.openResults(RunRef(caseID: id, runID: "run-20261202T080000Z-0002"))
    #expect(model.resultsStreamlines.mesh != nil && counter.count(#"streamlines {"direction":"forward"}"#) == 2)
    await model.openResults(RunRef(caseID: id, runID: "run-20261202T060000Z-surfaceonly"))
    guard case .failed(_, let why) = model.resultsStreamlines else { Issue.record("streamlines without a volume"); return }
    #expect(why.contains("no volume solution"))
    await model.showStreamlines(nil)
    #expect(model.resultsStreamlines.settings == nil)
}

// P11 (app-results.md, section 13): the Analysis section's own loader.

@Test @MainActor func theAnalysisReadsTheRunFolderAndAsksTheCoreOnlyWhereAFileIsMissing() async throws {
    let box = try Sandbox()
    defer { box.cleanUp() }
    let counter = CallCounter()
    let (model, id) = try await resultsProject(box, core: FakeCore(counter: counter))
    let withForces = try writeRun(model, id, "run-20261202T070000Z-0001")
    try Data(#"{"coefficients":{"cl":{"total":0.3,"pressure":0.29,"friction":0.01,"momentum":0.0},"cd":{"total":0.02,"pressure":null,"friction":null,"momentum":null}},"forces":{"lift":1.0,"drag":0.1,"side":0.0},"liftToDrag":15.0,"reference":{"area":1.0,"length":1.0,"momentOrigin":[0,0,0],"dynamicPressure":551.25},"source":"solver","notes":[]}"#.utf8)
        .write(to: withForces.appendingPathComponent(RunRecord.forcesFile))
    try Data("0,0.29\n1,0.3\n2,0.3\n".utf8).write(to: withForces.appendingPathComponent("history.txt"))
    let noForces = try writeRun(model, id, "run-20261202T080000Z-0002")
    try Data().write(to: noForces.appendingPathComponent("done"))  // the fake core's forces need it
    try writeRun(model, id, "run-20261202T060000Z-broken")
    await model.refreshProjectContent()
    #expect(model.analysis.ref == nil && counter.count("integrateForces") == 0)  // a refresh loads nothing

    await model.showAnalysis(RunRef(caseID: id, runID: "run-20261202T070000Z-0001"))
    let first = try #require(model.analysis.document)
    #expect(first.forces?.source == "solver" && counter.count("solverForces") == 0 && first.history?.rows == 3)
    #expect(first.integration?.source == "integration" && first.integrationFailure == nil)
    #expect(first.labels.map(\.text).contains("converged after 3 iterations") && !first.dragReliable)
    let cl = try #require(first.comparison.rows.first { $0.id == "cl" })
    #expect(cl.solver?.friction == 0.01 && cl.core == 0.31 && cl.difference.map { abs($0 - 0.01) < 1e-12 } == true)
    #expect(first.comparison.rows.first { $0.id == "cd" }?.solver?.pressure == nil)  // null stays "no value"
    // forces.json missing: the core is asked once.
    await model.showAnalysis(RunRef(caseID: id, runID: "run-20261202T080000Z-0002"))
    #expect(model.analysis.document?.forces?.coefficients["cl"]?.total == 0.3 && counter.count("solverForces") == 1)
    // A broken result file fails only the integration.
    await model.showAnalysis(RunRef(caseID: id, runID: "run-20261202T060000Z-broken"))
    let broken = try #require(model.analysis.document)
    #expect(broken.integration == nil && broken.integrationFailure?.contains("no result files") == true)
    #expect(broken.history != nil && broken.labels.isEmpty == false)
    #expect(model.analysisDefaultRun?.runID == "run-20261202T060000Z-broken")
    model.closeProject()
    #expect(model.analysis.ref == nil)
}
