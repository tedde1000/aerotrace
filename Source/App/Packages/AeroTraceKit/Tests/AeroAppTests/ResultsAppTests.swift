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
