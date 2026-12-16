import AeroModel
import AeroServices
import Foundation
import Testing
import simd
@testable import AeroApp

// The 3D view's state in AppModel (app-viewport.md, sections 3, 5 and 8), with the fake core.

@MainActor
private func openProject(_ box: Sandbox, core: FakeCore = FakeCore()) async throws -> AppModel {
    let model = AppModel(core: core, registry: .standard(environment: [:]), backend: MemoryBackend(),
                         projectStore: ProjectStore(trash: { try FileManager.default.removeItem(at: $0) }),
                         appVersion: "test")
    await model.launch()
    #expect(await model.newProject(named: "View", in: try box.folder("projects")))
    return model
}

private func source(_ box: Sandbox, _ name: String, _ text: String) throws -> URL {
    let url = try box.folder("sources").appendingPathComponent(name)
    try Data(text.utf8).write(to: url)
    return url
}

private func scale(_ s: Double) -> Placement {
    Placement(matrix: simd_double4x4(diagonal: SIMD4(s, s, s, 1)))
}

@MainActor @Test func theViewLoadsOncePerFileAndPlacesWithTheCase() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let counter = CallCounter()
    let model = try await openProject(box, core: FakeCore(counter: counter))
    await model.loadViewMeshes()
    guard case .placeholder("No model in this project.") = model.viewMeshes else {
        Issue.record("\(model.viewMeshes)"); return
    }
    await model.addCase(named: "Second")
    let (first, second) = (model.cases[0].id, model.cases[1].id)
    #expect(await model.importGeometry(from: try source(box, "cube.stl", "solid closed")))
    #expect(model.viewMeshRequest?.relativePath == "geometry/cube.stl")
    await model.loadViewMeshes()
    guard case .loaded(let meshes) = model.viewMeshes else { Issue.record("\(model.viewMeshes)"); return }
    #expect(meshes.surface.indices.count == 36 && meshes.kindsPresent.isEmpty)
    #expect(model.viewCases.map(\.id) == [first, second])
    #expect(model.viewPlacement == .byCase(id: first, name: "Case 1", scale(1)))

    // A units edit changes the placement, not the meshes.
    await model.changeCaseGeometry(second, CaseGeometryChange(unitScale: 0.001))
    await model.loadViewMeshes()
    guard case .loaded(let again) = model.viewMeshes else { Issue.record("\(model.viewMeshes)"); return }
    #expect(again === meshes && counter.count("viewMeshes") == 1)
    model.setViewCase(second)
    #expect(model.viewPlacement == .byCase(id: second, name: "Second", scale(0.001)))
    // A case that does not use the model is not used; without any, the view is in file coordinates.
    // A translation edit is a new placement too (m4-closeout.md, section 2): the view refits on it.
    await model.changeCaseGeometry(second, CaseGeometryChange(translation: [0: 2, 2: -1]))
    var moved = simd_double4x4(diagonal: SIMD4(0.001, 0.001, 0.001, 1))
    moved.columns.3 = SIMD4(2, 0, -1, 1)
    #expect(model.viewPlacement == .byCase(id: second, name: "Second", Placement(matrix: moved)))
    await model.changeCaseGeometry(second, CaseGeometryChange(file: ""))
    #expect(model.viewPlacement == .byCase(id: first, name: "Case 1", scale(1)))
    await model.changeCaseGeometry(first, CaseGeometryChange(file: ""))
    #expect(model.viewPlacement == .fileCoordinates)
}

@MainActor @Test func aStaleViewLoadIsDropped() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let gate = Gate()
    let model = try await openProject(box, core: FakeCore(gate: gate))
    #expect(await model.importGeometry(from: try source(box, "a.stl", "solid slow")))
    #expect(await model.importGeometry(from: try source(box, "b.stl", "solid closed b")))
    model.selectedModel = "geometry/a.stl"
    let slow = Task { await model.loadViewMeshes() }
    for _ in 0..<1000 {
        if case .loading = model.viewMeshes { break }
        await Task.yield()
    }
    guard case .loading = model.viewMeshes else { Issue.record("not loading: \(model.viewMeshes)"); gate.open(); return }
    model.selectedModel = "geometry/b.stl"
    await model.loadViewMeshes()
    gate.open()
    await slow.value
    guard case .loaded(let meshes) = model.viewMeshes else { Issue.record("\(model.viewMeshes)"); return }
    #expect(meshes.surface.bounds[5] == Double("solid closed b".utf8.count))  // b's, not the slow a's
}

@MainActor @Test func placeholdersForModelsTheViewCannotShow() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let model = try await openProject(box)
    #expect(await model.importGeometry(from: try source(box, "bad.stl", "broken")))
    #expect(model.viewMeshRequest == nil)
    await model.loadViewMeshes()
    guard case .placeholder(let why) = model.viewMeshes else { Issue.record("\(model.viewMeshes)"); return }
    #expect(why.contains("could not read"))
}

@MainActor @Test func pickingGoesThroughThePlacementAndTheCore() async throws {
    let box = try Sandbox(); defer { box.cleanUp() }
    let model = try await openProject(box)
    #expect(await model.importGeometry(from: try source(box, "cube.stl", "solid open")))
    let caseID = model.cases[0].id
    await model.changeCaseGeometry(caseID, CaseGeometryChange(unitScale: 0.001))
    await model.loadViewMeshes()
    guard case .loaded(let meshes) = model.viewMeshes else { Issue.record("\(model.viewMeshes)"); return }
    #expect(meshes.kindsPresent == [.open])
    // The fake surface is the file plane x = 0: a ray along +X from 1 m upstream hits it at (0, 5, 5) mm.
    await model.pick(origin: SIMD3(-1, 0.005, 0.005), direction: SIMD3(1, 0, 0))
    guard case .hit(let point)? = model.pickResult else { Issue.record("\(String(describing: model.pickResult))"); return }
    #expect(simd_length(point - SIMD3(0, 0.005, 0.005)) < 1e-12)
    await model.pick(origin: SIMD3(-1, 0, 0), direction: SIMD3(-1, 0, 0))
    #expect(model.pickResult == .miss)
    // Another placement makes the last pick void.
    await model.changeCaseGeometry(caseID, CaseGeometryChange(unitScale: 0.01))
    #expect(model.pickResult == nil)
}
