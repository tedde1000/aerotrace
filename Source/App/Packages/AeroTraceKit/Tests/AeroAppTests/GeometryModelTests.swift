import AeroModel
import AeroServices
import Foundation
import Testing
@testable import AeroApp

@MainActor
private func openProject(_ box: Sandbox) async throws -> AppModel {
    let model = AppModel(core: FakeCore(), registry: .standard(environment: [:]), backend: MemoryBackend(),
                         projectStore: ProjectStore(trash: { try FileManager.default.removeItem(at: $0) }),
                         appVersion: "test")
    await model.launch()
    #expect(await model.newProject(named: "Geo", in: try box.folder("projects")))
    return model
}

private func source(_ box: Sandbox, _ name: String, _ text: String) throws -> URL {
    let url = try box.folder("sources").appendingPathComponent(name)
    try Data(text.utf8).write(to: url)
    return url
}

@MainActor
private func storedGeometry(_ model: AppModel, _ caseID: String) throws -> [String: JSONValue] {
    let data = try Data(contentsOf: try #require(model.project).caseFile(caseID))
    guard case .object(let root) = try JSONDecoder().decode(JSONValue.self, from: data),
          case .object(let geometry)? = root["geometry"] else { throw FakeCoreError(message: "no geometry") }
    return geometry
}

@MainActor @Test func importingNeedsAnOpenProject() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let model = AppModel(core: FakeCore(), registry: .standard(environment: [:]), backend: MemoryBackend(),
                         appVersion: "test")
    #expect(await model.importGeometry(from: try source(box, "cube.stl", "solid closed")) == false)
    #expect(model.alert?.title == "The geometry was not imported")
}

@MainActor @Test func anImportIsCopiedCheckedListedAndUsedByCasesWithoutGeometry() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let model = try await openProject(box)
    await model.addCase(named: "Second")
    let first = model.cases[0].id
    let second = model.cases[1].id
    let before = try #require(model.project).manifest.cases[0].modified

    #expect(await model.importGeometry(from: try source(box, "cube.stl", "solid closed")))
    #expect(model.models.map(\.id) == ["geometry/cube.stl"] && model.selectedModel == "geometry/cube.stl")
    guard case .checked(let check) = model.models[0].state else { Issue.record("not checked"); return }
    #expect(check.meshable && check.triangles == 12)
    #expect(model.geometryNotice == "Imported cube.stl. Case 1, Second now use it.")
    #expect(try storedGeometry(model, first)["file"] == .string("geometry/cube.stl"))
    #expect(model.cases.allSatisfy { $0.geometry?.file == "geometry/cube.stl" })
    #expect(model.models[0].placed[second]?.size == [10, 10, 10])
    #expect(try #require(model.project).manifest.cases[0].modified >= before)

    // A second import gets a free name and changes no case that has a model.
    #expect(await model.importGeometry(from: try source(box, "cube.stl", "solid open")))
    #expect(Set(model.models.map(\.id)) == ["geometry/cube 2.stl", "geometry/cube.stl"])
    #expect(model.geometryNotice == "Imported cube 2.stl." && model.selectedModel == "geometry/cube 2.stl")
    #expect(model.cases.allSatisfy { $0.geometry?.file == "geometry/cube.stl" })
    let added = try #require(model.models.first { $0.id == "geometry/cube 2.stl" })
    guard case .checked(let open) = added.state else { Issue.record("not checked"); return }
    #expect(!open.meshable)
}

@MainActor @Test func unitsScaleAndAxesAreWrittenAndThePlacedSizeFollows() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let model = try await openProject(box)
    #expect(await model.importGeometry(from: try source(box, "cube.stl", "solid closed")))
    let id = model.cases[0].id
    await model.changeCaseGeometry(id, CaseGeometryChange(unitScale: LengthUnit.millimetres.metresPerUnit))
    await model.changeCaseGeometry(id, CaseGeometryChange(scale: 2))
    await model.changeCaseGeometry(id, CaseGeometryChange(up: .plusY))
    let stored = try storedGeometry(model, id)
    #expect(stored["unitScale"] == .number(0.001) && stored["scale"] == .number(2) && stored["up"] == .string("+y"))
    #expect(model.cases[0].geometry?.unit == .millimetres)
    let size = try #require(model.models[0].placed[id]?.size)
    #expect(abs(size[0] - 0.02) < 1e-12)
    #expect(model.alert == nil)
}

@MainActor @Test func aChangeTheCoreRefusesIsNotWritten() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let model = try await openProject(box)
    let id = model.cases[0].id
    let before = try Data(contentsOf: try #require(model.project).caseFile(id))
    await model.changeCaseGeometry(id, CaseGeometryChange(up: .plusX))  // parallel to forward -x
    #expect(try Data(contentsOf: try #require(model.project).caseFile(id)) == before)
    #expect(model.alert?.message.contains("perpendicular") == true)
    #expect(model.saveFailure == nil)
}

@MainActor @Test func aFileTheCoreCannotReadIsListedAsSuch() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let model = try await openProject(box)
    #expect(await model.importGeometry(from: try source(box, "junk.obj", "broken")))
    guard case .failed(let why) = model.models[0].state else { Issue.record("not failed"); return }
    #expect(why == "The core could not read this file: format error: no triangles could be read")
}

@MainActor @Test func aChangedFileIsCheckedAgain() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let model = try await openProject(box)
    #expect(await model.importGeometry(from: try source(box, "cube.stl", "solid closed")))
    guard case .checked(let closed) = model.models[0].state, closed.meshable else { Issue.record("not meshable"); return }
    let file = try #require(model.project).url.appendingPathComponent("geometry/cube.stl")
    try Data("solid open, edited".utf8).write(to: file)
    await model.refreshProjectContent()
    guard case .checked(let open) = model.models[0].state else { Issue.record("not checked"); return }
    #expect(!open.meshable)
}

@MainActor @Test func overlappingEditsOfOneCaseAreBothKept() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let model = try await openProject(box)
    let id = model.cases[0].id
    async let first: Void = model.changeCaseGeometry(id, CaseGeometryChange(unitScale: 0.001))
    async let second: Void = model.changeCaseGeometry(id, CaseGeometryChange(scale: 3))
    _ = await (first, second)
    let stored = try storedGeometry(model, id)
    #expect(stored["unitScale"] == .number(0.001) && stored["scale"] == .number(3))
}

@MainActor @Test func aCaseWrittenWithAFailedManifestOffersSaveAgain() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let clock = CallCounter()  // a second per call, so the manifest's `modified` really changes
    let model = AppModel(core: FakeCore(), registry: .standard(environment: [:]), backend: MemoryBackend(),
                         projectStore: ProjectStore(trash: { try FileManager.default.removeItem(at: $0) }, now: {
                             clock.add("now")
                             return Date(timeIntervalSince1970: 1_800_000_000 + Double(clock.count("now")))
                         }), appVersion: "test")
    #expect(await model.newProject(named: "Geo", in: try box.folder("projects")))
    let id = model.cases[0].id
    let root = try #require(model.project).url
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }
    await model.changeCaseGeometry(id, CaseGeometryChange(scale: 2))
    #expect(try storedGeometry(model, id)["scale"] == .number(2))
    #expect(model.alert?.title == "The project was not saved" && model.saveFailure != nil)
}
