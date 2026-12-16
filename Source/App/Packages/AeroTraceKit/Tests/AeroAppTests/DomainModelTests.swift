import AeroModel
import AeroServices
import Foundation
import Testing
@testable import AeroApp

/// A project whose first case uses the fake cube and has domain and reference sections (auto mode).
@MainActor
private func cubeProject(_ box: Sandbox, mode: String = "auto") async throws -> (AppModel, String) {
    let model = AppModel(core: FakeCore(), registry: .standard(environment: [:]), backend: MemoryBackend(),
                         projectStore: ProjectStore(trash: { try FileManager.default.removeItem(at: $0) }),
                         appVersion: "test")
    await model.launch()
    #expect(await model.newProject(named: "Domain", in: try box.folder("projects")))
    let source = try box.folder("sources").appendingPathComponent("cube.stl")
    try Data("solid closed".utf8).write(to: source)
    #expect(await model.importGeometry(from: source))
    let id = model.cases[0].id
    try edit(model, id) { root in
        root["domain"] = .object(["downstream": .number(10)])
        root["reference"] = .object(["mode": .string(mode), "length": .number(1), "area": .number(1),
                                     "momentOrigin": .array([.number(0), .number(0), .number(0)])])
    }
    await model.refreshProjectContent()
    return (model, id)
}

@MainActor
private func stored(_ model: AppModel, _ id: String) throws -> [String: JSONValue] {
    let data = try Data(contentsOf: try #require(model.project).caseFile(id))
    guard case .object(let root) = try JSONDecoder().decode(JSONValue.self, from: data) else {
        throw FakeCoreError(message: "not an object")
    }
    return root
}

/// Changes case.json behind the model's back, as another program would.
@MainActor
private func edit(_ model: AppModel, _ id: String, _ body: (inout [String: JSONValue]) -> Void) throws {
    var root = try stored(model, id)
    body(&root)
    try JSONEncoder().encode(JSONValue.object(root)).write(to: try #require(model.project).caseFile(id))
}

private func reference(_ root: [String: JSONValue]) -> [String: JSONValue] {
    if case .object(let r)? = root["reference"] { return r }
    return [:]
}

@MainActor @Test func autoReferenceValuesAreWrittenOnceAndFollowThePlacement() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let (model, id) = try await cubeProject(box)
    var r = reference(try stored(model, id))
    #expect(r["length"] == .number(10) && r["area"] == .number(100))
    #expect(r["momentOrigin"] == .array([.number(2.5), .number(5), .number(5)]))
    #expect(model.cases[0].reference?.length == 10)  // read back after the write

    // Nothing left to write: another refresh leaves the file's bytes alone.
    let before = try Data(contentsOf: try #require(model.project).caseFile(id))
    await model.refreshProjectContent()
    #expect(try Data(contentsOf: try #require(model.project).caseFile(id)) == before)

    // A placement edit changes the derived values; they are written after it.
    await model.changeCaseGeometry(id, CaseGeometryChange(scale: 2))
    r = reference(try stored(model, id))
    #expect(r["length"] == .number(20) && r["area"] == .number(400))
    #expect(model.domainState(id)?.report?.reference.length == 20)
}

@MainActor @Test func manualReferenceValuesAreNeverOverwritten() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let (model, id) = try await cubeProject(box, mode: "manual")
    let r = reference(try stored(model, id))
    #expect(r["length"] == .number(1) && r["area"] == .number(1))

    // Switching to auto writes the core's values; back to manual keeps them as the starting point.
    await model.changeCaseReference(id, CaseReferenceChange(mode: .auto))
    #expect(reference(try stored(model, id))["length"] == .number(10))
    await model.changeCaseReference(id, CaseReferenceChange(mode: .manual))
    await model.changeCaseReference(id, CaseReferenceChange(length: 3))
    let after = reference(try stored(model, id))
    #expect(after["mode"] == .string("manual") && after["length"] == .number(3) && after["area"] == .number(100))
}

@MainActor @Test func aStaleAutoWriteIsSkipped() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let (model, id) = try await cubeProject(box, mode: "manual")
    try edit(model, id) { root in
        if case .object(var r)? = root["reference"] { r["mode"] = .string("auto"); root["reference"] = .object(r) }
    }
    await model.readProjectContent()  // the model now knows these bytes and wants to write
    try edit(model, id) { root in root["name"] = .string("Renamed elsewhere") }  // the file changes meanwhile
    #expect(await model.writeAutoReferenceValues() == false)
    let root = try stored(model, id)
    #expect(root["name"] == .string("Renamed elsewhere") && reference(root)["length"] == .number(1))
    #expect(model.caseEditFailure(id, .reference) == nil)
}

@MainActor @Test func aRefusedDomainEditLeavesTheFileAndIsShownUnderItsGroup() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let (model, id) = try await cubeProject(box)
    let before = try Data(contentsOf: try #require(model.project).caseFile(id))
    await model.changeCaseDomain(id, CaseDomainChange(.upstream, 0))
    #expect(try Data(contentsOf: try #require(model.project).caseFile(id)) == before)
    #expect(model.caseEditFailure(id, .domain)?.contains("upstream domain distance must be greater than zero") == true)
    #expect(model.alert == nil)

    await model.changeCaseDomain(id, CaseDomainChange(.upstream, 7))
    #expect(model.caseEditFailure(id, .domain) == nil)
    guard case .object(let d)? = try stored(model, id)["domain"] else { Issue.record("no domain"); return }
    #expect(d["upstream"] == .number(7) && d["downstream"] == .number(10))
    #expect(model.cases[0].domain?.upstream == 7)
}

@MainActor @Test func theEstimateRidesOnTheModelCheck() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let (model, id) = try await cubeProject(box)
    let state = try #require(model.domainState(id))
    #expect(state.estimate?.cells == 76706 && state.estimate?.confidence == "rough" && state.estimateFailure == nil)
    // A refused estimate is the estimate's failure only: the box and the auto reference values stay (advisor, session 20).
    try edit(model, id) { root in root["name"] = .string("noestimate") }
    await model.refreshProjectContent()
    let refused = try #require(model.domainState(id))
    #expect(refused.estimate == nil && refused.estimateFailure == "invalid case: no estimate for this case")
    #expect(refused.report != nil && refused.box != nil && refused.failure == nil)
    #expect(reference(try stored(model, id))["length"] == .number(10))
}

@Test func theEstimateAndTheDomainAreReadApart() {
    let badEstimate = CaseDomainState(DomainOutput(report: Data(Fixtures.cubeDomain.utf8), estimate: Data("{}".utf8)))
    #expect(badEstimate.report?.largestExtent == 10 && badEstimate.estimate == nil)
    #expect(badEstimate.estimateFailure?.contains("mesh estimate") == true)
    let noDomain = CaseDomainState(DomainOutput(failure: "geometry error: x", estimate: Data(Fixtures.wingMeshEstimate.utf8)))
    #expect(noDomain.failure == "geometry error: x" && noDomain.estimate?.nodes == 15040)
    let neither = CaseDomainState(DomainOutput())
    #expect(neither.failure == "The core gave no domain report." && neither.estimateFailure == "The core gave no estimate.")
}

@MainActor @Test func theSimulationCasePointsTheViewAndItsBoxReachesThePreview() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let (model, id) = try await cubeProject(box)
    await model.addCase(named: "Empty")
    model.selectedModel = nil
    model.showSimulationCase(id)
    #expect(model.simulationCase?.id == id && model.selectedModel == "geometry/cube.stl")
    let preview = try #require(model.domainPreview(id))
    #expect(preview.indices.count == 24 && preview.vertexCount == 8)
    #expect(preview.bounds == [-50, 110, -50, 60, -50, 60])

    let other = try #require(model.cases.first { $0.id != id }).id
    model.showSimulationCase(other)
    #expect(model.simulationCase?.id == other && model.domainPreview(other) == nil && model.domainState(other) == nil)
}
