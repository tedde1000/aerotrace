import AeroApp
import AeroModel
import AeroServices
import Foundation

/// The self-test's `run.realSU2` (`Documentation/reports/app-solving.md`, section 5; P8 step f, the P8 prompt's "end
/// with a real run of the wing"): the draft wing at α 5° (the case of `Scripts/cli-e2e.sh`) run by the app model as the
/// Run button does it: real Gmsh, then real SU2 staged in the temp folder, the run moved into a project on the T7.
/// Hard checks only (review: a fresh draft mesh's CL varies, D-020); the CL is returned for its own check line. Then a
/// second run is cancelled while SU2 runs, and the time from SIGTERM to the end is measured.
@MainActor
enum RealRunCheck {
    struct Failed: Error, CustomStringConvertible { let description: String }

    /// D-020's reference: the tracer wing's CL at α 5° (the CLI's end-to-end check allows 10 % for a fresh mesh).
    static let referenceCL = 0.2975

    /// Returns the run's detail, its CL for D-020's line, and the results check's outcome for its own line (P9 step e):
    /// a colouring failure never turns `run.realSU2` red, and keeps the project as evidence.
    static func run(core: CoreBridge, workspace: URL?, directory: URL) async throws
        -> (detail: String, cl: Double?, results: Result<String, any Error>?, slice: Result<String, any Error>?,
            analysis: Result<String, any Error>?) {
        func require(_ condition: Bool, _ message: @autoclosure () -> String) throws {
            if !condition { throw Failed(description: message()) }
        }
        guard let workspace else { return ("skipped: no --workspace given", nil, nil, nil, nil) }
        let wing = workspace.appendingPathComponent("Validation/runs/gmsh-dev/wing.stl")
        for file in [wing, workspace.appendingPathComponent(MeshingTools.wrapperPath),
                     workspace.appendingPathComponent(SolverTools.sourcePath)]
            where !FileManager.default.fileExists(atPath: file.path) {
            return ("skipped: \(file.path) is missing", nil, nil, nil, nil)
        }
        let parent = workspace.appendingPathComponent("Temporary/self-test", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let model = AppModel(core: core, registry: .standard(environment: [:]), backend: MemoryBackend(),
                             projectStore: ProjectStore(trash: { try FileManager.default.removeItem(at: $0) }),
                             appVersion: "self-test")
        model.setSetting(SettingKey.workspaceRoot, to: .string(workspace.path))
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current,
                                                formatOptions: [.withYear, .withMonth, .withDay, .withTime])
        guard await model.newProject(named: "Run self-test \(stamp)", in: parent), let project = model.project else {
            throw Failed(description: model.alert?.message ?? "the project was not created")
        }
        guard await model.importGeometry(from: wing) else {
            throw Failed(description: model.alert?.message ?? "wing.stl was not imported")
        }
        guard let id = model.cases.first?.id else { throw Failed(description: "no case") }
        await model.changeCaseSettings(id, CaseSettingsChange(.alphaDeg, 5))
        try require(model.cases.first { $0.id == id }?.settings?.number(.alphaDeg) == 5,
                    "α 5° not written: \(model.caseEditFailure(id, .flow) ?? "?")")
        await model.ensureMeshingTools()
        if let blocker = model.runBlocker(id) { throw Failed(description: "Run cannot start: \(blocker)") }

        // 1. Run: Gmsh meshes the wing, SU2 solves on the kept mesh, the run moves into the project.
        let started = Date()
        await model.runCase(id)
        let seconds = Date().timeIntervalSince(started)
        guard let final = model.runResults[id], case .ended(let result) = final.phase else {
            throw Failed(description: "Run: \(String(describing: model.runResults[id]?.phase))")
        }
        try require(result.moved, "the run was not moved: \(result.moveFailure ?? "?")")
        try require(result.record.outcome == .finished, "outcome \(result.record.outcome.rawValue): \(result.record.outcomeDetail ?? "")")
        let folder = result.folder
        try require(folder.deletingLastPathComponent().standardizedFileURL.path
                    == project.caseDirectory(id).appendingPathComponent("runs").standardizedFileURL.path, "folder \(folder.path)")
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        for name in [RunRecord.fileName, RunRecord.statusFile, RunRecord.forcesFile, RunRecord.validationFile,
                     RunRecord.snapshotFile, "config.cfg", "history.csv", "flow.vtu", "surface_flow.vtu",
                     "forces_breakdown.dat", "solver.log"] {
            try require(names.contains(name), "\(name) is not in the run")
        }
        try require(!names.contains("mesh.su2") && !names.contains("job.json"), "moved too much: \(names.sorted())")
        let temp = SolverTools.enginesDirectory.appendingPathComponent("runs/\(result.record.runID)")
        try require(!FileManager.default.fileExists(atPath: temp.path), "the temporary run folder is still there")
        let status = try SolverStatus.parse(Data(contentsOf: folder.appendingPathComponent(RunRecord.statusFile)))
        let forces = try SolverForces.parse(Data(contentsOf: folder.appendingPathComponent(RunRecord.forcesFile)))
        try require(status.isConverged, "not converged: \(status.message)")
        guard let statusCL = status.coefficients["cl"], let forcesCL = forces.total("cl") else {
            throw Failed(description: "no CL from the core")
        }
        try require(abs(forcesCL - statusCL) <= 1e-6 + 1e-6 * abs(statusCL), "CL: forces \(forcesCL), status \(statusCL)")
        try require(result.record.engine.version != nil, "no SU2 version in solver.log")
        let entry = model.cases.first { $0.id == id }?.runEntries.first
        try require(entry?.id == result.record.runID && entry?.labels?.indicative == true, "the run is not listed with its labels")

        // 1b. D-032's pitch pair (tilt-as-flow-angle.md, sections 12 and 13, step 5): the same attitude through the
        // placement, rotation (0, 5, 0) at α 0. The mesher's inputs no longer depend on the rotation, so the kept mesh is
        // reused, and CL, CD and CSF must equal run 1's within the breakdown's precision (2e-6, V-9).
        let keptBefore = model.cases.first { $0.id == id }?.meshes.count ?? 0
        await model.changeCaseSettings(id, CaseSettingsChange(.alphaDeg, 0))
        await model.changeCaseGeometry(id, CaseGeometryChange(rotationDeg: [1: 5]))
        try require(model.cases.first { $0.id == id }?.geometry?.rotationDeg == [0, 5, 0]
                    && model.cases.first { $0.id == id }?.settings?.number(.alphaDeg) == 0,
                    "rotation (0, 5, 0) at α 0 not written: \(model.caseEditFailure(id, .flow) ?? "?")")
        if let blocker = model.runBlocker(id) { throw Failed(description: "the pitched run cannot start: \(blocker)") }
        await model.runCase(id)
        guard case .ended(let pitched)? = model.runResults[id]?.phase else {
            throw Failed(description: "pitched run: \(String(describing: model.runResults[id]?.phase))")
        }
        try require(pitched.moved && pitched.record.outcome == .finished,
                    "pitched run: \(pitched.record.outcome.rawValue): \(pitched.record.outcomeDetail ?? "")")
        try require((model.cases.first { $0.id == id }?.meshes.count ?? 0) == keptBefore,
                    "the pitched run made a new mesh instead of reusing the kept one")
        let pitchedForces = try SolverForces.parse(Data(contentsOf: pitched.folder.appendingPathComponent(RunRecord.forcesFile)))
        var pitchWorst = 0.0
        for key in ["cl", "cd", "csf"] {
            guard let a = pitchedForces.total(key), let b = forces.total(key) else {
                throw Failed(description: "pitch pair: no \(key)")
            }
            pitchWorst = max(pitchWorst, abs(a - b))
        }
        try require(pitchWorst <= 2e-6, "pitch pair: CL, CD and CSF differ by up to \(pitchWorst)")
        await model.changeCaseGeometry(id, CaseGeometryChange(rotationDeg: [1: 0]))
        await model.changeCaseSettings(id, CaseSettingsChange(.alphaDeg, 5))

        // 2. A second run, cancelled while SU2 runs (residual reduction 14, so it does not converge first). The mesh
        // stage reuses the kept mesh: solver settings are not mesh inputs.
        await model.changeCaseSettings(id, CaseSettingsChange(.residualReduction, 14))
        let second = Task { await model.runCase(id) }
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline, (model.runJob?.solving?.history.rows ?? 0) < 3 {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        try require((model.runJob?.solving?.history.rows ?? 0) >= 3, "the second run did not reach 3 iterations")
        let pid = model.runJob?.solving?.pid
        let cancelAt = Date()
        model.cancelRun()
        await second.value
        let stopSeconds = Date().timeIntervalSince(cancelAt)
        guard case .ended(let stopped)? = model.runResults[id]?.phase else {
            throw Failed(description: "cancelled run: \(String(describing: model.runResults[id]?.phase))")
        }
        try require(stopped.moved && stopped.record.outcome == .cancelled,
                    "cancelled run: \(stopped.record.outcome.rawValue), moved \(stopped.moved)")
        if let pid { try require(kill(pid, 0) != 0, "SU2 (PID \(pid)) still runs") }
        let answered = stopped.record.exit?.signalled == true ? "killed after the grace" : "SU2 answered SIGTERM"

        // 3. P9 (e): both runs' results through the Results section's path, judged on their own line (advisor).
        let results: Result<String, any Error>
        var slice: Result<String, any Error>?
        do {
            let (detail, sliceOutcome) = try await Self.results(model: model, caseID: id, converged: result.record.runID,
                                                                cancelled: stopped.record.runID, directory: directory)
            results = .success(detail)
            slice = sliceOutcome
        } catch {
            results = .failure(error)
        }
        // P11 (e): the converged run's Analysis, on its own line; a failure keeps the project as evidence.
        let analysis: Result<String, any Error>
        do {
            analysis = .success(try await ResultsCheck.analysis(model: model, core: core,
                                                                ref: RunRef(caseID: id, runID: result.record.runID),
                                                                folder: result.folder,
                                                                cancelled: RunRef(caseID: id, runID: stopped.record.runID),
                                                                directory: directory))
        } catch {
            analysis = .failure(error)
        }
        model.closeProject()
        // A passing check leaves nothing on the T7; a failing one keeps its project as evidence.
        var removed = "removed"
        if case .failure = results {
            removed = "kept as evidence for results.realRun: \(project.url.path)"
        } else if case .failure = analysis {
            removed = "kept as evidence for results.realAnalysis: \(project.url.path)"
        } else if case .failure? = slice {
            removed = "kept as evidence for results.realVolume: \(project.url.path)"
        } else {
            do { try FileManager.default.removeItem(at: project.url) } catch { removed = "not removed: \(error.localizedDescription)" }
        }
        return ("SU2 \(result.record.engine.version ?? "?"): converged in \(status.iterations) iterations, CL "
                + String(format: "%.4f", statusCL) + String(format: " (%.1f s with Gmsh); ", seconds)
                + "the run in the project with the core's files, no mesh.su2, temporary folder gone; the pitch pair "
                + String(format: "(rotation (0, 5, 0) at α 0, the same kept mesh): CL, CD and CSF within %.1g; ", pitchWorst)
                + "a second run cancelled: \(answered), " + String(format: "%.1f s", stopSeconds) + " from cancel to the end, kept as "
                + "cancelled; project \(removed)", statusCL, results, slice, analysis)
    }

    /// `results.realRun` (app-results.md, section 5): the converged run opened through the app model, coloured by its
    /// default field through the window's draw path; then the cancelled run's labels. Fact 6 checked on these runs:
    /// wherever the provenance claims the last iteration, the run's `solver.log` holds SU2's "Exit Success".
    static func results(model: AppModel, caseID: String, converged: String, cancelled: String,
                        directory: URL) async throws -> (String, Result<String, any Error>) {
        func require(_ condition: Bool, _ message: @autoclosure () -> String) throws {
            if !condition { throw Failed(description: message()) }
        }
        func open(_ runID: String) async throws -> ResultsDocument {
            await model.openResults(RunRef(caseID: caseID, runID: runID))
            switch model.results {
            case .loaded(let document) where document.ref.runID == runID: return document
            case .failed(_, let why): throw Failed(description: "\(runID): \(why)")
            default: throw Failed(description: "\(runID) did not open")
            }
        }
        func exitSuccess(_ document: ResultsDocument) throws {
            guard ResultsProvenance.claimsLastIteration(document.record) else { return }
            let log = (try? String(contentsOf: document.folder.appendingPathComponent("solver.log"), encoding: .utf8)) ?? ""
            try require(log.contains("Exit Success"), "\(document.ref.runID): the provenance claims the last iteration, "
                        + "but solver.log has no \"Exit Success\"")
        }

        // The converged run.
        let document = try await open(converged)
        try require(model.resultsFieldID == "pressureCoefficient", "default field \(model.resultsFieldID ?? "none")")
        try require(document.fields.map(\.id) == document.info.surfaceFields.map(\.id), "fields")
        guard let speed = document.field("velocityMagnitude") else { throw Failed(description: "no velocityMagnitude") }
        let finite = speed.values.filter(\.isFinite)
        guard let low = finite.min(), let high = finite.max() else { throw Failed(description: "no velocity value") }
        try require(Double(low) == speed.minimum && Double(high) == speed.maximum
                    && model.resultsRange(speed) == ColorRange(lower: speed.minimum, upper: speed.maximum),
                    "velocityMagnitude: range \(model.resultsRange(speed)), values \(low)…\(high)")
        let infoMaximum = document.info.field("velocityMagnitude")?.range?.maximum
        let message = document.status?.message ?? ""
        try require(document.status?.isConverged == true && document.labels.contains { $0.text == message }
                    && document.labels.contains { $0.text.hasPrefix("Draft mesh") }, "labels \(document.labels.map(\.text))")
        try require(ResultsProvenance.claimsLastIteration(document.record)
                    && document.labels.last?.text.hasPrefix("SU2 wrote these fields when it stopped") == true,
                    "provenance \(document.labels.last?.text ?? "none")")
        try exitSuccess(document)

        guard let field = model.resultsShownField else { throw Failed(description: "no field shown") }
        let renderer = try ViewportRenderer.makeDefault()
        guard let geometry = renderer.fieldGeometry(document.surface), let table = renderer.colorTable(model.resultsMap),
              let colors = renderer.fieldColors(ScalarColoring(values: field.values, range: model.resultsRange(field))) else {
            throw Failed(description: "no GPU buffers")
        }
        let (w, h) = (320, 240)
        let b = document.surface.bounds
        let camera = ViewCamera(box: PlacedBox(min: SIMD3(b[0], b[2], b[4]), max: SIMD3(b[1], b[3], b[5])),
                                view: .isometric, aspect: Double(w) / Double(h))
        let image = try renderer.renderImage(width: w, height: h, camera: camera, placement: .identity,
                                             options: ViewportRenderer.Options(), marker: nil, model: false,
                                             fields: [.init(geometry: geometry, colors: colors, table: table,
                                                          shading: model.resultsShading)])
        try image.writePNG(to: directory.appendingPathComponent("results-wing-cp.png"))
        let background = SIMD4(237, 237, 237, 255)
        let covered = image.coveredFraction(background: background)
        let magenta = image.count(where: ResultsCheck.isMagenta)
        try require(covered > 0.05 && covered < 0.8 && !image.borderCovered(background: background) && magenta == 0,
                    "the wing image: \(Int(covered * 100)) % covered, \(magenta) magenta pixels")

        // P10 (b)-(d): the slice y = 0, the probe and the streamlines on this run's kept handle (results.realVolume).
        let sliceOutcome: Result<String, any Error>
        do {
            await model.showSlice(SliceSettings(axis: .y, position: 0))
            guard let mesh = model.resultsSlice.mesh else {
                throw Failed(description: "no slice: \(String(describing: model.resultsSlice))")
            }
            let sliceDetail = try ResultsCheck.slice(document: document, slice: mesh, directory: directory)
            let probeDetail = try await ResultsCheck.probeThroughClicks(model: model, document: document, slice: mesh)
            await model.showStreamlines(StreamlineSettings())
            guard let lines = model.resultsStreamlines.mesh else {
                throw Failed(description: "no streamlines: \(String(describing: model.resultsStreamlines))")
            }
            let linesDetail = try ResultsCheck.streamlines(document: document, lines: lines, directory: directory)
            await model.showStreamlines(StreamlineSettings(direction: .forward))
            guard let forward = model.resultsStreamlines.mesh, forward.mesh.vertexCount > 0,
                  forward.mesh.vertexCount < lines.mesh.vertexCount else {
                throw Failed(description: "forward streamlines: \(String(describing: model.resultsStreamlines))")
            }
            await model.showStreamlines(nil)
            let uniformDetail = try ResultsCheck.uniform(document: document, slice: mesh, directory: directory)
            sliceOutcome = .success(sliceDetail + "; " + probeDetail + "; " + linesDetail + "; forward only: "
                                    + "\(forward.mesh.vertexCount) of \(lines.mesh.vertexCount) vertices; " + uniformDetail)
        } catch {
            sliceOutcome = .failure(error)
        }
        await model.showSlice(nil)

        // The cancelled run: its own warnings reach the results state.
        let stopped = try await open(cancelled)
        let texts = stopped.labels.map(\.text)
        try require(stopped.labels.first?.text.hasPrefix("Cancelled after") == true
                    && stopped.status.map { !$0.isConverged && texts.contains($0.message) } == true,
                    "cancelled run's labels \(texts)")
        try exitSuccess(stopped)
        let provenance = ResultsProvenance.claimsLastIteration(stopped.record) ? "the last iteration, Exit Success in its log"
            : "may be earlier (SU2 was killed)"
        return ("converged run opened in " + String(format: "%.2f s", document.openSeconds)
            + ": \(document.fields.count) wall fields, Cp shown, velocityMagnitude's range the wall's own "
            + String(format: "(max %.2f m/s; the info's %.2f)", speed.maximum, infoMaximum ?? .nan)
            + ", labels with the core's verdict and the draft mesh, the files of the last iteration (Exit Success in "
            + "solver.log); results-wing-cp.png \(Int(covered * 100)) % covered; the cancelled run says "
            + "\"\(stopped.labels.first?.text ?? "")\", not converged, files: \(provenance)", sliceOutcome)
    }
}
