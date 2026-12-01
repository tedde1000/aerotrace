import AeroModel
import AeroServices
import Foundation
import Testing
@testable import AeroApp

// P7's app model: the Flow, Fluid and Solver edits (`Documentation/reports/app-flow-solver.md`, sections 3.3 and 4).

extension FakeCore {
    /// The real core's derived values of the default case (`Fixtures.derivedDefault`) with the case's speed; a
    /// negative speed fails, as a core call can.
    static func derived(_ caseJSON: Data) throws -> Data {
        guard case .object(let root) = try JSONDecoder().decode(JSONValue.self, from: caseJSON),
              case .object(var derived) = try JSONDecoder().decode(JSONValue.self, from: Data(Fixtures.derivedDefault.utf8))
        else { throw FakeCoreError(message: "invalid case: not an object") }
        if case .object(let flow)? = root["flow"], case .number(let speed)? = flow["speed"] {
            guard speed >= 0 else { throw FakeCoreError(message: "no derived values for a negative speed") }
            derived["speed"] = .number(speed)
        }
        return try JSONEncoder().encode(JSONValue.object(derived))
    }
}

/// A new project whose case holds the core's full flow, fluid and solver sections (the fake normalises only what the
/// case has).
@MainActor
private func settingsProject(_ box: Sandbox) async throws -> (AppModel, String) {
    let model = AppModel(core: FakeCore(), registry: .standard(environment: [:]), backend: MemoryBackend(),
                         projectStore: ProjectStore(trash: { try FileManager.default.removeItem(at: $0) }),
                         appVersion: "test")
    await model.launch()
    #expect(await model.newProject(named: "Settings", in: try box.folder("projects")))
    let id = try #require(model.cases.first).id
    guard case .object(let defaults) = try JSONDecoder().decode(JSONValue.self, from: Data(Fixtures.defaultCase.utf8)) else {
        throw FakeCoreError(message: "fixture")
    }
    try rewrite(model, id) { root in for key in ["flow", "fluid", "solver"] { root[key] = defaults[key] } }
    await model.refreshProjectContent()
    return (model, id)
}

/// Changes case.json behind the model's back, as another program would.
@MainActor
private func rewrite(_ model: AppModel, _ id: String, _ body: (inout [String: JSONValue]) -> Void) throws {
    let file = try #require(model.project).caseFile(id)
    guard case .object(var root) = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: file)) else {
        throw FakeCoreError(message: "not an object")
    }
    body(&root)
    try JSONEncoder().encode(JSONValue.object(root)).write(to: file)
}

@MainActor
private func settings(_ model: AppModel, _ id: String) throws -> CaseSettings {
    try #require(model.cases.first { $0.id == id }?.settings)
}

@MainActor
private func caseBytes(_ model: AppModel, _ id: String) throws -> Data {
    try Data(contentsOf: try #require(model.project).caseFile(id))
}

@Test @MainActor func aFlowEditIsWrittenAndTheDerivedValuesFollow() async throws {
    let box = try Sandbox()
    defer { box.cleanUp() }
    let (model, id) = try await settingsProject(box)
    let before = try #require(model.cases.first { $0.id == id })
    #expect(before.settings?.number(.speed) == 30 && before.conditions?.speed == 30 && before.conditionsFailure == nil)
    #expect(model.solverCapabilities?.physics.count == 4 && model.solverCapabilities?.limiters == ["none", "venkatakrishnan"])
    await model.changeCaseSettings(id, CaseSettingsChange(.speed, 40))
    #expect(try settings(model, id).number(.speed) == 40)
    #expect(model.cases.first { $0.id == id }?.conditions?.speed == 40)
    #expect(model.caseEditFailure(id, .flow) == nil)
    // Refused by the core: the file keeps its bytes and the Flow group shows why; a good edit clears it.
    let bytes = try caseBytes(model, id)
    await model.changeCaseSettings(id, CaseSettingsChange(.speed, 0))
    #expect(try caseBytes(model, id) == bytes)
    #expect(model.caseEditFailure(id, .flow)?.contains("speed must be greater than zero") == true)
    await model.changeCaseSettings(id, CaseSettingsChange(.alphaDeg, 5))
    #expect(try model.caseEditFailure(id, .flow) == nil && settings(model, id).number(.alphaDeg) == 5)
}

@Test @MainActor func manualFluidStartsFromTheValuesInEffectAndAFluidEditMeetsTheMachLimit() async throws {
    let box = try Sandbox()
    defer { box.cleanUp() }
    let (model, id) = try await settingsProject(box)
    await model.changeCaseSettings(id, CaseSettingsChange(.altitude, 1000))
    await model.setFluidMode(id, .manual)
    var fluid = try settings(model, id)
    // The fake core's values in effect (the real core's sea-level output), not the stored manual defaults.
    #expect(fluid.fluidMode == .manual && fluid.number(.density) == 1.225000018124288)
    #expect(fluid.number(.dynamicViscosity) == 1.789380278077583e-05 && fluid.number(.altitude) == 1000)
    // A fluid edit that crosses the Mach limit is refused under Fluid, although the core reports it at the speed.
    let bytes = try caseBytes(model, id)
    await model.changeCaseSettings(id, CaseSettingsChange(.temperature, 5))
    #expect(try caseBytes(model, id) == bytes)
    #expect(model.caseEditFailure(id, .fluid)?.contains("Mach") == true && model.caseEditFailure(id, .flow) == nil)
    await model.changeCaseSettings(id, CaseSettingsChange(.temperature, 250))
    #expect(try model.caseEditFailure(id, .fluid) == nil && settings(model, id).number(.temperature) == 250)
    // Back to the atmosphere: only the mode changes, the manual values stay in the file.
    await model.setFluidMode(id, .standardAtmosphere)
    fluid = try settings(model, id)
    #expect(fluid.fluidMode == .standardAtmosphere && fluid.number(.temperature) == 250 && fluid.number(.altitude) == 1000)
}

@Test @MainActor func solverEditsAtNestedPathsAndAFractionRefusedByTheCore() async throws {
    let box = try Sandbox()
    defer { box.cleanUp() }
    let (model, id) = try await settingsProject(box)
    await model.changeCaseSettings(id, CaseSettingsChange(.cfl, 5))
    await model.changeCaseSettings(id, CaseSettingsChange([.limiter: .string("none"), .cflAdaptive: .bool(false)]))
    await model.changeCaseSettings(id, CaseSettingsChange(.physics, choice: "ransSA"))
    let solver = try settings(model, id)
    #expect(solver.number(.cfl) == 5 && solver.choice(.limiter) == "none" && !solver.flag(.cflAdaptive))
    #expect(solver.choice(.physics) == "ransSA" && solver.number(.linearIterations) == 10 && solver.flag(.secondOrder))
    let bytes = try caseBytes(model, id)
    await model.changeCaseSettings(id, CaseSettingsChange(.iterations, 1000.5))
    #expect(try caseBytes(model, id) == bytes)
    #expect(model.caseEditFailure(id, .solver)?.contains("integer") == true)
    // A change spanning two groups is not one the app makes: nothing is written.
    await model.changeCaseSettings(id, CaseSettingsChange([.cfl: .number(7), .speed: .number(41)]))
    #expect(try caseBytes(model, id) == bytes)
}

@Test @MainActor func aFailingDerivedCallIsKeptAsTheConditionsFailure() async throws {
    let box = try Sandbox()
    defer { box.cleanUp() }
    let (model, id) = try await settingsProject(box)
    try rewrite(model, id) { root in root["flow"] = .object(["speed": .number(-1)]) }
    await model.refreshProjectContent()
    let summary = try #require(model.cases.first { $0.id == id })
    #expect(summary.conditions == nil && summary.conditionsFailure?.contains("negative speed") == true)
}
