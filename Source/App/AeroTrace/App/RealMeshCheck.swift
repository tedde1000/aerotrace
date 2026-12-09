import AeroApp
import AeroModel
import AeroServices
import Foundation

/// The self-test's `mesh.realGmsh` (`Documentation/reports/app-meshing.md`, section 5; P6 step f; approved by the user
/// on 2026-11-30): the draft wing meshed by real Gmsh through the app model, `CaseMesher` and `ProcessEngineRunner`, in
/// a project on the T7, as the Mesh button does it. Checks that the mesh is kept with its `mesh-inputs.json` (the
/// user's P6 decision 2), that the core's verdict is not unusable, that a second Mesh reuses it without Gmsh, that the
/// real mesh's wall reaches the 3D view's draw path, and that manual reference mode gives a new mesh (D-027).
@MainActor
enum RealMeshCheck {
    struct Failed: Error, CustomStringConvertible { let description: String }

    static func run(core: CoreBridge, workspace: URL?, directory: URL) async throws -> String {
        func require(_ condition: Bool, _ message: @autoclosure () -> String) throws {
            if !condition { throw Failed(description: message()) }
        }
        guard let workspace else { return "skipped: no --workspace given" }
        let wing = workspace.appendingPathComponent("Validation/runs/gmsh-dev/wing.stl")
        let wrapper = workspace.appendingPathComponent(MeshingTools.wrapperPath)
        for file in [wing, wrapper] where !FileManager.default.fileExists(atPath: file.path) {
            return "skipped: \(file.path) is missing"
        }
        let parent = workspace.appendingPathComponent("Temporary/self-test", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let model = AppModel(core: core, registry: .standard(environment: [:]), backend: MemoryBackend(),
                             projectStore: ProjectStore(trash: { try FileManager.default.removeItem(at: $0) }),
                             appVersion: "self-test")
        model.setSetting(SettingKey.workspaceRoot, to: .string(workspace.path))
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current,
                                                formatOptions: [.withYear, .withMonth, .withDay, .withTime])
        guard await model.newProject(named: "Mesh self-test \(stamp)", in: parent), let project = model.project else {
            throw Failed(description: model.alert?.message ?? "the project was not created")
        }
        guard await model.importGeometry(from: wing) else {
            throw Failed(description: model.alert?.message ?? "wing.stl was not imported")
        }
        guard let id = model.cases.first?.id else { throw Failed(description: "no case") }
        await model.ensureMeshingTools()
        guard case .ready(let tools) = model.meshingTools else { throw Failed(description: "Gmsh: \(model.meshingTools)") }
        if let blocker = model.meshBlocker(id) { throw Failed(description: "Mesh cannot run: \(blocker)") }

        // 1. Gmsh meshes the wing (the default case: the Draft preset, auto reference values written by the app).
        let started = Date()
        await model.meshCase(id)
        let seconds = Date().timeIntervalSince(started)
        guard let first = model.meshingResults[id], case .kept(let kept, reused: false) = first.phase else {
            throw Failed(description: "first Mesh: \(String(describing: model.meshingResults[id]))")
        }
        try require(first.exit?.succeeded == true && first.progress.fraction != nil,
                    "first Mesh: exit \(String(describing: first.exit)), progress \(first.progress)")
        let keptDirectory = CaseMeshStore(caseDirectory: project.caseDirectory(id)).meshDirectory(kept.id)
        for name in [CaseMeshStore.meshFile, CaseMeshStore.inputsFile, MeshKey.fileName, CaseMeshStore.reportFile,
                     "gmsh-output.log", "gmsh.log"] {
            try require(FileManager.default.fileExists(atPath: keptDirectory.appendingPathComponent(name).path),
                        "\(name) is not beside the kept mesh")
        }
        guard case .report(let report)? = model.keptMeshReport(id, kept.id) else {
            throw Failed(description: "no report: \(String(describing: model.keptMeshReport(id, kept.id)))")
        }
        try require(!report.isUnusable && report.cells > 0, "the core's verdict: \(report.verdict), \(report.cells) cells")
        try require(kept.key.referenceMode == "auto" && kept.key.mesher == tools.mesher, "key: \(kept.key)")

        // 2. The same inputs again: the kept mesh, no Gmsh run.
        await model.meshCase(id)
        guard let second = model.meshingResults[id], second.phase == .kept(kept, reused: true), second.exit == nil else {
            throw Failed(description: "second Mesh: \(String(describing: model.meshingResults[id]))")
        }

        // 3. The real mesh's wall through the model and the window's draw path.
        model.showSimulationCase(id)
        model.showsMeshWall = true
        await model.loadMeshWall(id)
        guard case .loaded(let wall)? = model.meshWallState(id), model.meshWallPreview(id) == wall else {
            throw Failed(description: "wall: \(String(describing: model.meshWallState(id)))")
        }
        let pixels = try renderWall(core: core, model: model, caseID: id, wall: wall, directory: directory)

        // 4. Manual reference mode: other inputs (D-027), so Gmsh meshes again and a second mesh is kept.
        await model.changeCaseReference(id, CaseReferenceChange(mode: .manual))
        await model.meshCase(id)
        guard case .kept(let manual, reused: false)? = model.meshingResults[id]?.phase else {
            throw Failed(description: "manual mode: \(String(describing: model.meshingResults[id]))")
        }
        try require(manual.id != kept.id && manual.key.referenceMode == "manual",
                    "manual mode kept \(manual.id), mode \(String(describing: manual.key.referenceMode))")
        model.closeProject()
        // A passing check leaves nothing on the T7; a failing one keeps its project as evidence.
        var removed = "removed"
        do { try FileManager.default.removeItem(at: project.url) } catch { removed = "not removed: \(error.localizedDescription)" }
        return "Gmsh \(tools.gmshVersion): \(report.cells.formatted()) cells, \(report.verdict), "
            + String(format: "%.1f s; ", seconds) + "mesh-inputs.json beside mesh.su2; second Mesh reused \(kept.id) "
            + "without Gmsh; wall \((wall.indices.count / 2).formatted()) edges, \(pixels.formatted()) pixels "
            + "(viewport-mesh-wall.png); manual mode kept \(manual.id); project \(removed)"
    }

    /// The wing placed by its case with the mesh's wall over it, from the isometric view, through the window's draw
    /// path; counts the pixels in the wall's colour and writes viewport-mesh-wall.png into DIR.
    private static func renderWall(core: CoreBridge, model: AppModel, caseID: String, wall: RenderMeshData,
                                   directory: URL) throws -> Int {
        guard let summary = model.cases.first(where: { $0.id == caseID }), let file = summary.geometry?.file,
              let item = model.models.first(where: { $0.id == file }), let numbers = summary.placement,
              let placement = Placement(columnMajor: numbers) else {
            throw Failed(description: "no model or placement for the wall's picture")
        }
        let renderer = try ViewportRenderer.makeDefault()
        let meshes = try core.viewMeshes(file: item.file.url)
        renderer.setMeshes(meshes)
        guard let buffers = renderer.lineBuffers(wall), let box = placement.placedBox(fileBounds: meshes.surface.bounds)
        else { throw Failed(description: "no wall buffers or placed box") }
        let (w, h) = (480, 320)
        let camera = ViewCamera(box: box, view: .isometric, aspect: Double(w) / Double(h))
        guard let wallMatrix = model.meshWallMatrix(caseID) else {
            throw Failed(description: "no mesh-to-wind matrix for the wall")
        }
        let image = try renderer.renderImage(width: w, height: h, camera: camera, placement: placement,
                                             options: ViewportRenderer.Options(), marker: nil, wall: buffers,
                                             wallMatrix: wallMatrix.matrix)
        try image.writePNG(to: directory.appendingPathComponent("viewport-mesh-wall.png"))
        // The wall's brown, blended by the anti-aliasing: red well above blue. The background, the blue-grey body
        // and the triad's red X axis (red, but at most a few dozen pixels) are told apart by these bounds.
        var count = 0
        for y in 0..<h { for x in 0..<w {
            let c = image.pixel(x, y)
            if c.x - c.z > 70 && c.y - c.z > 25 && c.x > 90 { count += 1 }
        } }
        guard count > 300 else { throw Failed(description: "only \(count) pixels in the wall's colour") }
        return count
    }
}
