import AeroApp
import AeroModel
import AeroServices
import Foundation

/// Headless checks of the app binary: the embedded core through the bridge, and the shell's services as the app
/// links them (`Documentation/reports/app-shell.md`, section 10). Prints one JSON document; returns the exit code.
/// DIR must be a folder F-Secure DeepGuard does not watch, such as the temp folder: it blocks AeroTrace from writing
/// in the home folder and from using other drives (D-023).
@MainActor
enum SelfTest {
    private struct Check {
        var name: String
        var ok: Bool
        var detail: String
    }

    static func run(arguments: [String]) async -> Int32 {
        guard let first = arguments.first, first.hasPrefix("/") else {
            FileHandle.standardError.write(Data(
                "usage: AeroTrace --self-test DIR [--report-storage PATH] [--workspace WORKSPACE]\n".utf8))
            return 2
        }
        let directory = URL(fileURLWithPath: first, isDirectory: true)
        var reportPath: String?
        if let index = arguments.firstIndex(of: "--report-storage"), index + 1 < arguments.count {
            reportPath = arguments[index + 1]
        }
        // The AEROTRACE workspace on the T7: Gmsh's wrapper and the draft wing for `mesh.realGmsh`.
        var workspace: URL?
        if let index = arguments.firstIndex(of: "--workspace"), index + 1 < arguments.count {
            workspace = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
        }
        var checks: [Check] = []
        func check(_ name: String, _ body: () async throws -> String) async {
            do {
                checks.append(Check(name: name, ok: true, detail: try await body()))
            } catch {
                checks.append(Check(name: name, ok: false, detail: "\(error)"))
            }
        }
        struct Failed: Error, CustomStringConvertible { let description: String }
        func require(_ condition: Bool, _ message: String) throws { if !condition { throw Failed(description: message) } }

        let core = CoreBridge()
        await check("core.version") {
            try require(!core.version().isEmpty, "empty version")
            return core.version()
        }
        await check("core.buildInfo") { String(decoding: try core.buildInfoJSON(), as: UTF8.self) }
        await check("core.defaultCaseValidates") {
            let result = CaseValidation.parse(try core.validateCaseJSON(try core.defaultCaseJSON()))
            try require(result.ok && result.failure == nil, "default case: \(result)")
            return "ok, \(result.warnings) warning(s)"
        }

        await check("geometry.coreCheck") {
            // A closed cube and the same cube with one triangle missing, through the real core (app-geometry.md, (a)).
            let cube = directory.appendingPathComponent("selftest-cube.stl")
            let open = directory.appendingPathComponent("selftest-cube-open.stl")
            try Data(CubeSTL.text(edge: 10).utf8).write(to: cube)
            try Data(CubeSTL.text(edge: 10, dropLast: true).utf8).write(to: open)
            let defaultCase = CaseJSON(id: "default", json: try core.defaultCaseJSON())
            let output = try core.checkGeometry(file: cube, cases: [defaultCase])
            let closed = try GeometryCheck.parse(info: output.info, validation: output.validation)
            try require(closed.meshable && closed.watertight && closed.orientation == "outward" && closed.triangles == 12,
                        "closed cube: \(closed)")
            let size = try (output.placed["default"]?.size).unwrap("no placed bounds: \(output.placed)")
            try require(size == [10, 10, 10], "placed size \(size)")
            let leaky = try core.checkGeometry(file: open, cases: [])
            let report = try GeometryCheck.parse(info: leaky.info, validation: leaky.validation)
            try require(!report.meshable && report.issues.contains { $0.code == "open_edges" && $0.severity == "error" },
                        "open cube: \(report)")
            return "cube meshable, 12 triangles, placed 10 m; open cube not meshable (open_edges)"
        }

        await check("viewport.metalProbe") {
            // Slice 2, step (a): Metal without a window, shader source compiled at run time, read back as PNG.
            try MetalProbe.run(directory: directory)
        }
        await check("viewport.offscreenRender") {
            // Steps (b) and (c): the core's meshes and matrix through the window's draw path, PNGs into DIR.
            try await ViewportCheck.run(core: core, directory: directory)
        }
        await check("simulation.domainPreview") {
            // P5: the core's domain box for the 10 m cube, checked and drawn (app-domain.md, section 5).
            try ViewportCheck.domain(core: core, directory: directory)
        }
        await check("results.fixtureColour") {
            // P9 (d): the pinned fixture of real SU2 output coloured through the window's draw path, judged against
            // the core's ray cast (app-results.md, section 5).
            try ResultsCheck.fixture(core: core, workspace: workspace, directory: directory)
        }
        await check("results.noValue") {
            // P9 (d): a vertex without a value and a zero-width range, on a hand-built wall.
            try ResultsCheck.noValue(directory: directory)
        }
        await check("results.legendImage") {
            // P9 (f): the legend's bar is the GPU's table, the upper end at the top.
            try ResultsCheck.legendImage()
        }
        await check("mesh.bridge") {
            // P6 (d2): the bridge's meshing calls on the real core, without Gmsh (app-meshing.md, section 4.6): the
            // estimate rides on the model check, prepare writes the inputs and a job for the work folder, the parser
            // reads Gmsh's lines, and a one-tetrahedron SU2 mesh gives its wall back as four triangles.
            let cube = directory.appendingPathComponent("selftest-bridge-cube.stl")
            try Data(CubeSTL.text(edge: 10).utf8).write(to: cube)
            let caseJSON = try core.defaultCaseJSON()
            let output = try core.checkGeometry(file: cube, cases: [CaseJSON(id: "c", json: caseJSON)])
            let state = CaseDomainState(try output.domains["c"].unwrap("no domain output"))
            let estimate = try state.estimate.unwrap(state.estimateFailure ?? "no estimate")
            try require(estimate.cells > 0 && estimate.confidence == "rough" && state.report != nil, "\(state)")
            let work = directory.appendingPathComponent("selftest-bridge-mesh", isDirectory: true)
            let tools = MeshingTools(wrapper: directory.appendingPathComponent("gmsh-run.py"), gmshVersion: "0")
            let job = try EngineJob.parse(try core.meshingPrepare(file: cube, caseJSON: caseJSON, workDirectory: work,
                                                                  toolsJSON: tools.toolsJSON))
            try require(job.workingDirectory.resolvingSymlinksInPath().path == work.resolvingSymlinksInPath().path,
                        "job runs in \(job.workingDirectory.path)")
            try require(job.executable == MeshingTools.defaultPython && job.log.lastPathComponent == "gmsh-output.log",
                        "job: \(job.commandLine), log \(job.log.path)")
            for name in [CaseMeshStore.surfaceFile, CaseMeshStore.domainFile, CaseMeshStore.inputsFile] {
                try require(FileManager.default.fileExists(atPath: work.appendingPathComponent(name).path), "\(name) missing")
            }
            try require(CaseMeshStore.referenceMode(inputs: work.appendingPathComponent(CaseMeshStore.inputsFile)) == "auto",
                        "no reference mode in mesh-inputs.json")
            let events = try MeshingEvent.parse(core.meshingParseOutput("Info    : Meshing 1D...\nWarning : x\n"))
            try require(events.first == MeshingEvent(kind: .progress, message: "Meshing 1D...", fraction: 0.1)
                        && events.contains { $0.kind == .warning }, "events: \(events)")
            let tet = directory.appendingPathComponent("selftest-tet.su2")
            try Data(TetSU2.text.utf8).write(to: tet)
            let wall = try core.meshWall(meshFile: tet)
            try require(wall.indices.count == 12 && wall.vertexCount >= 4, "wall: \(wall.indices.count) indices")
            return "estimate \(estimate.cells) cells (\(estimate.confidence)); prepare: inputs and \(job.tool) job in the "
                + "work folder; parse: \(events.count) events; wall: 4 triangles"
        }

        let model = AppModel(core: core, registry: .standard(environment: [:]), backend: MemoryBackend(),
                             projectStore: ProjectStore(trash: { try FileManager.default.removeItem(at: $0) }),
                             appVersion: "self-test")
        await check("storage.selfTestFolder") {
            let status = StorageMonitor().check(path: directory.path, lowSpaceBytes: 0, checkAccess: true)
            try require(status.isUsable, status.summary)
            return status.summary
        }
        await check("project.create") {
            try require(await model.newProject(named: "Self test", in: directory), model.alert?.message ?? "not created")
            let project = try model.project.unwrap("no project open")
            try require(model.cases.count == 1 && model.cases[0].validation?.ok == true, "\(model.cases)")
            return project.url.path
        }
        await check("project.casesAndReopen") {
            await model.addCase(named: "Second")
            let second = try model.cases.last.unwrap("no second case").id
            await model.renameCase(second, to: "Renamed")
            let project = try model.project.unwrap("no project open")
            let reopened = try ProjectStore().open(project.url)
            try require(reopened.0 == project && reopened.1.isEmpty, "reopened project differs")
            return reopened.0.manifest.cases.map(\.name).joined(separator: ", ")
        }
        await check("geometry.importAndPlace") {
            // Import through the model with the real core: copied, checked, used by the cases (app-geometry.md, 10).
            let source = directory.appendingPathComponent("import-source", isDirectory: true)
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            let cube = source.appendingPathComponent("cube.stl")
            try Data(CubeSTL.text(edge: 10).utf8).write(to: cube)
            try require(await model.importGeometry(from: cube), model.alert?.message ?? "not imported")
            let project = try model.project.unwrap("no project open")
            try require(FileManager.default.contentsEqual(atPath: cube.path,
                                                          andPath: project.url.appendingPathComponent("geometry/cube.stl").path),
                        "the copy differs")
            let item = try model.models.first { $0.id == "geometry/cube.stl" }.unwrap("not listed: \(model.models)")
            guard case .checked(let check) = item.state, check.meshable, check.triangles == 12 else {
                throw Failed(description: "check: \(item.state)")
            }
            let caseID = try model.cases.first.unwrap("no case").id
            try require(model.cases.allSatisfy { $0.geometry?.file == "geometry/cube.stl" }, "cases: \(model.cases)")
            await model.changeCaseGeometry(caseID, CaseGeometryChange(unitScale: LengthUnit.millimetres.metresPerUnit))
            let placed = try (model.models.first { $0.id == "geometry/cube.stl" }?.placed[caseID]?.size).unwrap("no size")
            try require(placed.allSatisfy { abs($0 - 0.01) < 1e-12 }, "placed size \(placed)")
            try require(model.alert == nil, model.alert?.message ?? "")
            return "copied, meshable (12 triangles), used by \(model.cases.count) case(s), 10 mm cube placed 0.01 m"
        }
        await check("geometry.importGltf") {
            // A closed glTF tetrahedron with an external buffer: imported as a folder, read by the real core (step d).
            let source = directory.appendingPathComponent("import-gltf", isDirectory: true)
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            var bin = Data()
            for v: Float in [0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1] {
                withUnsafeBytes(of: v.bitPattern.littleEndian) { bin.append(contentsOf: $0) }
            }
            for i: UInt16 in [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3] {
                withUnsafeBytes(of: i.littleEndian) { bin.append(contentsOf: $0) }
            }
            try bin.write(to: source.appendingPathComponent("tet.bin"))
            let json = #"{"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],"meshes":[{"primitives":[{"attributes":{"POSITION":0},"indices":1,"mode":4}]}],"accessors":[{"bufferView":0,"componentType":5126,"count":4,"type":"VEC3","min":[0,0,0],"max":[1,1,1]},{"bufferView":1,"componentType":5123,"count":12,"type":"SCALAR"}],"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":48,"target":34962},{"buffer":0,"byteOffset":48,"byteLength":24,"target":34963}],"buffers":[{"uri":"tet.bin","byteLength":72}]}"#
            let gltf = source.appendingPathComponent("tet.gltf")
            try Data(json.utf8).write(to: gltf)
            try require(await model.importGeometry(from: gltf), model.alert?.message ?? "not imported")
            let item = try model.models.first { $0.id == "geometry/tet/tet.gltf" }
                .unwrap("not listed: \(model.models.map(\.id))")
            guard case .checked(let check) = item.state else { throw Failed(description: "\(item.state)") }
            try require(check.triangles == 4 && check.meshable && check.orientation == "outward", "\(check)")
            return "imported as geometry/tet/ with its buffer; 4 triangles, meshable, outward"
        }
        await check("settings.projectOverride") {
            model.setProjectOverride(SettingKey.lowSpaceWarningGB, to: .integer(20))
            let manifest = try model.project.unwrap("no project open").manifest
            let resolved = model.settings.resolved(SettingKey.lowSpaceWarningGB, project: manifest)
            try require(resolved.value == .integer(20) && resolved.source == .project, "\(resolved)")
            return "project value used"
        }
        await check("mesh.keepAndReuse") {
            let project = try model.project.unwrap("no project open")
            let store = CaseMeshStore(caseDirectory: project.caseDirectory(project.manifest.cases[0].id))
            func stage(_ domain: String) throws {
                let staging = try store.prepareStaging()
                try Data("solid s\nendsolid s\n".utf8).write(to: staging.appendingPathComponent("surface.stl"))
                try Data(domain.utf8).write(to: staging.appendingPathComponent("domain.geo"))
                try Data(#"{"case":{"reference":{"mode":"auto"}}}"#.utf8)
                    .write(to: staging.appendingPathComponent(CaseMeshStore.inputsFile))
            }
            try stage("Merge \"surface.stl\";")
            guard case .mesh(let id, .noKeptMesh) = try store.decide(mesher: "self-test") else { throw Failed(description: "no mesh decision") }
            try Data("NDIME= 3\n".utf8).write(to: store.stagingDirectory.appendingPathComponent("mesh.su2"))
            try require(try store.commit(mesher: "self-test").id == id, "commit gave another ID")
            try stage("Merge \"surface.stl\";")
            try require(try store.decide(mesher: "self-test") == .reuse(meshID: id), "same inputs not reused")
            try stage("Mesh.MeshSizeMax = 1;")
            guard case .mesh(let other, _) = try store.decide(mesher: "self-test"), other != id else {
                throw Failed(description: "changed domain.geo reused the mesh")
            }
            try store.discardStaging()
            return id
        }
        await check("mesh.settingsAndReport") {
            // P6 (f): mesh settings through the real core's normalisation and validation (app-meshing.md, section 5):
            // a preset pick writes its values, a custom edit keeps the others in effect, the estimate follows the
            // surface size, a refused edit leaves the file and is kept for the Mesh group.
            let project = try model.project.unwrap("no project open")
            let caseID = try model.cases.first.unwrap("no case").id
            let caps = try model.meshCapabilities.unwrap(model.meshCapabilitiesFailure ?? "no mesh presets")
            let balanced = try caps.presets.first { $0.id == "balanced" }.unwrap("presets \(caps.presets.map(\.id))")
            await model.changeCaseMesh(caseID, .preset(id: balanced.id, values: balanced.values))
            let picked = try (model.cases.first { $0.id == caseID }?.mesh).unwrap("no mesh settings")
            try require(picked.preset == "balanced" && picked.values == balanced.values, "after the pick: \(picked)")
            let before = try (model.domainState(caseID)?.estimate).unwrap("no estimate after the pick")
            let fine = balanced.values.surfaceSize / 2
            await model.changeCaseMeshNumbers(caseID, [.surfaceSize: fine])
            let custom = try (model.cases.first { $0.id == caseID }?.mesh).unwrap("no mesh settings")
            var expected = balanced.values
            expected.surfaceSize = fine
            try require(custom.isCustom && custom.values == expected, "after the edit: \(custom)")
            let after = try (model.domainState(caseID)?.estimate).unwrap("no estimate after the edit")
            try require(after.cells > before.cells, "estimate \(before.cells) → \(after.cells) cells")
            let file = project.caseFile(caseID)
            let bytes = try Data(contentsOf: file)
            await model.changeCaseMeshNumbers(caseID, [.growthRate: 3])
            let refused = try model.caseEditFailure(caseID, .mesh).unwrap("growth rate 3 was not refused")
            try require(try Data(contentsOf: file) == bytes && refused.contains("growth rate"), "refusal: \(refused)")
            return "balanced picked, surface size \(fine) made it custom with the other values kept; estimate "
                + "\(before.cells) → \(after.cells) cells; growth rate 3 refused by the core"
        }
        await check("simulation.flowFluidSolver") {
            // P7 (d): the Flow, Fluid and Solver edits through the real core (app-flow-solver.md, section 3.4).
            let project = try model.project.unwrap("no project open")
            let id = try model.cases.first.unwrap("no case").id
            let file = project.caseFile(id)
            @MainActor func summary() throws -> CaseSummary { try model.cases.first { $0.id == id }.unwrap("the case is gone") }
            @MainActor func conditions() throws -> FlowConditions {
                let s = try summary()
                return try s.conditions.unwrap(s.conditionsFailure ?? "no derived values")
            }
            let start = try conditions()
            let speed = try summary().settings.unwrap("no settings").number(.speed)
            await model.changeCaseSettings(id, CaseSettingsChange(.speed, speed * 4 / 3))
            let faster = try conditions()
            try require(abs(faster.reynolds / start.reynolds - 4.0 / 3) < 1e-9 && abs(faster.mach / start.mach - 4.0 / 3) < 1e-9,
                        "Re \(start.reynolds) → \(faster.reynolds), Mach \(start.mach) → \(faster.mach)")
            var bytes = try Data(contentsOf: file)
            await model.changeCaseSettings(id, CaseSettingsChange(.speed, 300))
            let fast = try model.caseEditFailure(id, .flow).unwrap("300 m/s was not refused")
            try require(try Data(contentsOf: file) == bytes && fast.contains("Mach"), "300 m/s: \(fast)")
            await model.setFluidMode(id, .manual)
            let manual = try conditions()
            try require(try summary().settings?.fluidMode == .manual, "the fluid mode is not manual")
            try require(abs(manual.reynolds / faster.reynolds - 1) < 1e-9 && abs(manual.mach / faster.mach - 1) < 1e-9,
                        "Manual changed the conditions: Re \(faster.reynolds) → \(manual.reynolds)")
            bytes = try Data(contentsOf: file)
            await model.changeCaseSettings(id, CaseSettingsChange(.temperature, 5))
            let cold = try model.caseEditFailure(id, .fluid).unwrap("5 K was not refused")
            try require(try Data(contentsOf: file) == bytes && cold.contains("Mach"), "5 K: \(cold)")
            await model.changeCaseSettings(id, CaseSettingsChange(.physics, choice: "ransSA"))
            let rans = try summary()
            try require(rans.settings?.choice(.physics) == "ransSA"
                        && rans.validation?.notices(at: "case.mesh.boundaryLayer").isEmpty == false,
                        "RANS-SA: \(rans.validation?.issues ?? [])")
            bytes = try Data(contentsOf: file)
            await model.changeCaseSettings(id, CaseSettingsChange(.iterations, 1000.5))
            let fraction = try model.caseEditFailure(id, .solver).unwrap("1000.5 iterations were not refused")
            try require(try Data(contentsOf: file) == bytes && fraction.contains("integer"), "1000.5: \(fraction)")
            let numerics = try summary().settings.unwrap("no settings")
            await model.changeCaseSettings(id, CaseSettingsChange(.limiter, choice: "none"))
            let after = try summary().settings.unwrap("no settings")
            try require(after.choice(.limiter) == "none" && after.number(.cfl) == numerics.number(.cfl)
                        && after.number(.linearIterations) == numerics.number(.linearIterations)
                        && after.flag(.secondOrder) == numerics.flag(.secondOrder), "limiter: \(after.values)")
            // Back to the case the later checks expect.
            await model.setFluidMode(id, .standardAtmosphere)
            await model.changeCaseSettings(id, CaseSettingsChange([.speed: .number(speed)]))
            await model.changeCaseSettings(id, CaseSettingsChange([.physics: .string("inviscid"),
                                                                   .limiter: .string(numerics.choice(.limiter))]))
            return "speed ×4/3 scaled Re and Mach; 300 m/s refused (\(fast)); Manual kept Re and Mach; 5 K refused "
                + "under Fluid; RANS-SA warned by the core; 1000.5 iterations refused; limiter none kept the other numerics"
        }
        await check("mesh.realGmsh") {
            // P6 (f), the acceptance check (approved by the user, 2026-11-30): the draft wing meshed by real Gmsh
            // through the app model, CaseMesher and ProcessEngineRunner, in a project on the T7 (app-meshing.md, 5).
            try await RealMeshCheck.run(core: core, workspace: workspace, directory: directory)
        }
        var realRunCL: Double?
        var realRunResults: Result<String, any Error>?
        var realRunSlice: Result<String, any Error>?
        var realRunAnalysis: Result<String, any Error>?
        await check("run.realSU2") {
            // P8 (f): the draft wing at α 5° run by real Gmsh and real SU2 through the app model, moved into a project on
            // the T7, then a real cancel (app-solving.md, section 5). Hard checks only.
            let (detail, cl, results, slice, analysis) = try await RealRunCheck.run(core: core, workspace: workspace,
                                                                                    directory: directory)
            realRunCL = cl
            realRunResults = results
            realRunSlice = slice
            realRunAnalysis = analysis
            return detail
        }
        await check("run.realSU2.clBand") {
            // D-020 on its own line (review): Gmsh never repeats a mesh, so a fresh draft mesh's CL may stray.
            guard let cl = realRunCL else { return "skipped: no converged run" }
            let off = (cl - RealRunCheck.referenceCL) / RealRunCheck.referenceCL * 100
            try require(abs(off) <= 10, String(format: "CL %.4f is %+.1f %% from %.4f (D-020: within 10 %%)", cl, off,
                                                    RealRunCheck.referenceCL))
            return String(format: "CL %.4f, %+.1f %% from %.4f (D-020: within 10 %%)", cl, off, RealRunCheck.referenceCL)
        }
        await check("results.realRun") {
            // P9 (e): the real runs' results through the Results section's path, on their own line (advisor).
            guard let outcome = realRunResults else { return "skipped: no real run" }
            return try outcome.get()
        }
        await check("results.realVolume") {
            // P10 (b)-(d): the real run's slice (against the core's ray cast on it), the probe through the app's click
            // path (against the slice) and the streamlines (segment colours by hue), through the app model.
            guard let outcome = realRunSlice else { return "skipped: no real run's results" }
            return try outcome.get()
        }
        await check("results.realAnalysis") {
            // P11 (e): the real run's Analysis against forces.json and the core's integration, then reopened.
            guard let outcome = realRunAnalysis else { return "skipped: no real run" }
            return try outcome.get()
        }

        var reported: [String: String] = [:]
        if let reportPath {
            let status = StorageMonitor().check(path: reportPath, lowSpaceBytes: 0, checkAccess: true)
            reported["storage"] = "\(reportPath): \(status.state) — \(status.summary)"
        }
        model.closeProject()

        let ok = checks.allSatisfy(\.ok)
        let document: [String: Any] = [
            "ok": ok,
            "checks": checks.map { ["name": $0.name, "ok": $0.ok, "detail": $0.detail] },
            "reported": reported,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys]) {
            print(String(decoding: data, as: UTF8.self))
        }
        return ok ? 0 : 1
    }
}

/// An ASCII STL cube from the origin, outward triangles; `dropLast` leaves one triangle out (3 open edges).
enum CubeSTL {
    static func text(edge: Double, dropLast: Bool = false) -> String {
        let l = edge
        let v: [[Double]] = [[0, 0, 0], [l, 0, 0], [l, l, 0], [0, l, 0], [0, 0, l], [l, 0, l], [l, l, l], [0, l, l]]
        let quads = [[0, 3, 2, 1], [4, 5, 6, 7], [0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]]
        var triangles = quads.flatMap { q in [[q[0], q[1], q[2]], [q[0], q[2], q[3]]] }
        if dropLast { triangles.removeLast() }
        var text = "solid cube\n"
        for t in triangles {
            text += " facet normal 0 0 0\n  outer loop\n"
            for i in t { text += "   vertex \(v[i][0]) \(v[i][1]) \(v[i][2])\n" }
            text += "  endloop\n endfacet\n"
        }
        return text + "endsolid cube\n"
    }
}

/// One tetrahedron in SU2's format with all four faces marked `wall` (the layout of the core's `tiny.su2`).
enum TetSU2 {
    static let text = """
        NDIME= 3
        NELEM= 1
        10 0 1 2 3 0
        NPOIN= 4
        0 0 0 0
        1 0 0 1
        0 1 0 2
        0 0 1 3
        NMARK= 1
        MARKER_TAG= wall
        MARKER_ELEMS= 4
        5 0 2 1
        5 0 1 3
        5 0 3 2
        5 1 2 3

        """
}

private extension Optional {
    func unwrap(_ message: String) throws -> Wrapped {
        guard let value = self else { throw NSError(domain: "SelfTest", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
        return value
    }
}
