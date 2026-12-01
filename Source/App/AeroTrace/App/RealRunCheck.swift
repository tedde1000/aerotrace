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

    static func run(core: CoreBridge, workspace: URL?) async throws -> (detail: String, cl: Double?) {
        func require(_ condition: Bool, _ message: @autoclosure () -> String) throws {
            if !condition { throw Failed(description: message()) }
        }
        guard let workspace else { return ("skipped: no --workspace given", nil) }
        let wing = workspace.appendingPathComponent("Validation/runs/gmsh-dev/wing.stl")
        for file in [wing, workspace.appendingPathComponent(MeshingTools.wrapperPath),
                     workspace.appendingPathComponent(SolverTools.sourcePath)]
            where !FileManager.default.fileExists(atPath: file.path) {
            return ("skipped: \(file.path) is missing", nil)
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
        model.closeProject()
        // A passing check leaves nothing on the T7; a failing one keeps its project as evidence.
        var removed = "removed"
        do { try FileManager.default.removeItem(at: project.url) } catch { removed = "not removed: \(error.localizedDescription)" }
        return ("SU2 \(result.record.engine.version ?? "?"): converged in \(status.iterations) iterations, CL "
                + String(format: "%.4f", statusCL) + String(format: " (%.1f s with Gmsh); ", seconds)
                + "the run in the project with the core's files, no mesh.su2, temporary folder gone; a second run "
                + "cancelled: \(answered), " + String(format: "%.1f s", stopSeconds) + " from cancel to the end, kept as "
                + "cancelled; project \(removed)", statusCL)
    }
}
