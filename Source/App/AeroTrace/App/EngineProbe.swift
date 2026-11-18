import AeroApp
import AeroModel
import AeroServices
import Foundation

/// PROMPT_PLAN step P3: can the staged app start Gmsh and SU2 the way `Scripts/aerotrace.sh` does and bring the
/// results into a project on the T7? (`Documentation/reports/app-simulation.md`, section 2.) Headless; prints one
/// JSON document; never opens a window.
///
///     AeroTrace --probe-engines WORKSPACE PROJECT_PARENT
///
/// WORKSPACE is the AEROTRACE workspace (Gmsh's wrapper, the SU2 build, the tracer wing); PROJECT_PARENT a folder
/// on the T7 where a probe project is created. Engines run as in the launcher (D-018): Gmsh inside Apple's Python
/// through `MeshingTools/gmsh-run.py`, SU2 from a copy in the temp folder, both with their work folders in the temp
/// folder; the app (which has the user's DeepGuard rule, D-023) then copies the results into the project. Two more
/// variants run the engines with their work folders in the project itself, to show which DeepGuard rules running
/// in place would need. A refused file access is evidence here, not a failure of the probe.
@MainActor
enum EngineProbe {
    private struct Step {
        var name: String
        var ok: Bool
        var detail: [String: Any]
    }

    struct Failed: Error, CustomStringConvertible { let description: String }

    static func run(arguments: [String]) async -> Int32 {
        guard arguments.count >= 2, arguments[0].hasPrefix("/"), arguments[1].hasPrefix("/") else {
            FileHandle.standardError.write(Data("usage: AeroTrace --probe-engines WORKSPACE PROJECT_PARENT\n".utf8))
            return 2
        }
        let workspace = URL(fileURLWithPath: arguments[0], isDirectory: true)
        let parent = URL(fileURLWithPath: arguments[1], isDirectory: true)
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current,
                                                formatOptions: [.withYear, .withMonth, .withDay, .withTime])
        let temp = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("aerotrace-engine-probe/\(stamp)", isDirectory: true)
        let core = CoreBridge()
        var steps: [Step] = []
        var stop = false
        func step(_ name: String, required: Bool = true, _ body: () async throws -> [String: Any]) async {
            guard !stop else {
                steps.append(Step(name: name, ok: false, detail: ["skipped": "an earlier required step failed"]))
                return
            }
            do {
                steps.append(Step(name: name, ok: true, detail: try await body()))
            } catch {
                steps.append(Step(name: name, ok: false, detail: ["error": "\(error)"]))
                if required { stop = true }
            }
        }
        let files = FileManager.default
        let gmshWrapper = workspace.appendingPathComponent("MeshingTools/gmsh-run.py")
        let su2Source = workspace.appendingPathComponent("Solvers/su2/bin/SU2_CFD")
        let wingSource = workspace.appendingPathComponent("Validation/runs/gmsh-dev/wing.stl")
        let stagedSU2 = temp.appendingPathComponent("su2/SU2_CFD")
        func tools(su2: URL) -> String {
            // As Scripts/aerotrace.sh: Gmsh through Apple's Python and the wrapper (D-012), 4 threads (D-019).
            let value: [String: Any] = ["gmsh": ["/usr/bin/python3", "-I", gmshWrapper.path], "su2": su2.path, "threads": 4]
            return String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
        }

        // A project made by the app's own model, as a user would (M3).
        let model = AppModel(core: core, registry: .standard(environment: [:]), backend: MemoryBackend(),
                             projectStore: ProjectStore(trash: { try FileManager.default.removeItem(at: $0) }),
                             appVersion: "engine-probe")
        var caseDirectory = parent
        var caseJSON = Data()
        var projectWing = parent
        await step("project.create") {
            try files.createDirectory(at: parent, withIntermediateDirectories: true)
            guard await model.newProject(named: "Engine probe \(stamp)", in: parent) else {
                throw Failed(description: model.alert?.message ?? "not created")
            }
            guard let project = model.project else { throw Failed(description: "no project open") }
            guard await model.importGeometry(from: wingSource) else {
                throw Failed(description: model.alert?.message ?? "wing.stl not imported")
            }
            projectWing = project.url.appendingPathComponent("geometry/wing.stl")
            caseDirectory = project.caseDirectory(project.manifest.cases[0].id)
            // The case of Scripts/cli-e2e.sh: the defaults with alpha 5°.
            var value = try json(try core.defaultCaseJSON())
            var flow = value["flow"] as? [String: Any] ?? [:]
            flow["alphaDeg"] = 5.0
            value["flow"] = flow
            caseJSON = try JSONSerialization.data(withJSONObject: value)
            return ["project": project.url.path, "geometry": projectWing.path]
        }
        await step("su2.stage") {
            // As the launcher: a copy of SU2_CFD in the temp folder, which DeepGuard does not watch.
            try files.createDirectory(at: stagedSU2.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(at: su2Source, to: stagedSU2)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stagedSU2.path)
            return ["staged": stagedSU2.path, "bytes": (try files.attributesOfItem(atPath: stagedSU2.path)[.size] as? Int) ?? -1]
        }
        await step("case.reference") {
            // "auto" reference mode: copy aero_domain_json's values into the case (aerocore.h; D-025 will check).
            let domain = try core.withGeometry(projectWing) { try json(core.domainJSON(geometry: $0, caseJSON: caseJSON)) }
            var value = try json(caseJSON)
            var reference = value["reference"] as? [String: Any] ?? [:]
            let derived = domain["reference"] as? [String: Any] ?? [:]
            for key in ["length", "area", "momentOrigin"] { reference[key] = derived[key] }
            value["reference"] = reference
            caseJSON = try JSONSerialization.data(withJSONObject: value)
            try caseJSON.write(to: temp.appendingPathComponent("case.json"))
            return ["reference": reference]
        }

        // A: as the launcher. Work folders in the temp folder; the app copies the results into the project.
        let tempMesh = temp.appendingPathComponent("mesh", isDirectory: true)
        let tempRun = temp.appendingPathComponent("run", isDirectory: true)
        await step("A.gmsh.tempWorkFolder") {
            let tempWing = temp.appendingPathComponent("wing.stl")
            try files.copyItem(at: projectWing, to: tempWing)
            let spec = try core.withGeometry(tempWing) {
                try core.meshingPrepare(geometry: $0, caseJSON: caseJSON, workDirectory: tempMesh, toolsJSON: tools(su2: stagedSU2))
            }
            let outcome = try await JobRun.run(spec: spec, timeout: 600)
            var detail = outcome.detail
            guard outcome.exitCode == 0 else { throw Failed(description: "\(detail)") }
            let report = try json(core.meshingReport(workDirectory: tempMesh))
            detail["report"] = ["verdict": report["verdict"] ?? "?", "cells": report["cells"] ?? "?", "nodes": report["nodes"] ?? "?"]
            return detail
        }
        await step("A.su2.tempRunFolder") {
            let spec = try core.solverPrepare(caseJSON: caseJSON, meshPath: tempMesh.appendingPathComponent("mesh.su2"),
                                              runDirectory: tempRun, toolsJSON: tools(su2: stagedSU2))
            let outcome = try await JobRun.run(spec: spec, timeout: 600)
            var detail = outcome.detail
            guard outcome.exitCode == 0 else { throw Failed(description: "\(detail)") }
            let status = try json(core.solverStatus(caseJSON: caseJSON, runDirectory: tempRun))
            let forces = try json(core.solverForces(caseJSON: caseJSON, runDirectory: tempRun))
            detail["status"] = ["state": status["state"] ?? "?", "iterations": status["iterations"] ?? "?"]
            detail["cl"] = coefficient(forces, "cl") ?? "?"
            return detail
        }
        var keptMesh = parent
        var keptRun = parent
        await step("A.intoProject") {
            // The mesh through the project's mesh store (D-022), with mesh-inputs.json beside mesh.su2 (D-025);
            // the run folder copied whole into cases/<id>/runs/. Then the core reads both back in the project.
            let store = CaseMeshStore(caseDirectory: caseDirectory)
            let staging = try store.prepareStaging()
            for name in ["surface.stl", "domain.geo", "mesh-inputs.json", "mesh.su2", "gmsh.log", "gmsh-output.log"] {
                try files.copyItem(at: tempMesh.appendingPathComponent(name), to: staging.appendingPathComponent(name))
            }
            let mesher = "Gmsh 4.15.2 via /usr/bin/python3 gmsh-run.py, 4 threads (engine probe)"
            let decision = try store.decide(mesher: mesher)
            let kept = try store.commit(mesher: mesher)
            keptMesh = store.meshDirectory(kept.id)
            keptRun = caseDirectory.appendingPathComponent("runs/probe-\(stamp)", isDirectory: true)
            try files.createDirectory(at: keptRun.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(at: tempRun, to: keptRun)
            let report = try json(core.meshingReport(workDirectory: keptMesh))
            let forces = try json(core.solverForces(caseJSON: caseJSON, runDirectory: keptRun))
            let info = try json(core.resultsInfo(runDirectory: keptRun))
            let tempCL = coefficient(try json(core.solverForces(caseJSON: caseJSON, runDirectory: tempRun)), "cl")
            let projectCL = coefficient(forces, "cl")
            guard let tempCL, let projectCL, tempCL == projectCL else {
                throw Failed(description: "CL differs: temp \(String(describing: tempCL)), project \(String(describing: projectCL))")
            }
            try files.removeItem(at: temp.appendingPathComponent("wing.stl"))   // the app may remove in the temp folder
            return ["decision": "\(decision)", "keptMesh": keptMesh.path,
                    "meshInputsKept": files.fileExists(atPath: keptMesh.appendingPathComponent("mesh-inputs.json").path),
                    "meshVerdictInProject": report["verdict"] ?? "?", "run": keptRun.path, "clInProject": projectCL,
                    "resultsPoints": info["points"] ?? "?", "resultsCells": info["cells"] ?? "?"]
        }

        // C: M5's planned chain (app-simulation.md section 3, after the advisor's review): the core prepares against
        // the kept mesh in the project (D-025 reads mesh-inputs.json beside mesh_path), the run folder is in the
        // temp folder, the app replaces the core's mesh.su2 link (to the T7, which SU2 may not read) by a copy, SU2
        // runs five iterations there, and the app moves the run folder into the project.
        await step("C.su2.keptMeshTempRun") {
            var value = try json(caseJSON)
            var solver = value["solver"] as? [String: Any] ?? [:]
            solver["iterations"] = 5
            value["solver"] = solver
            let shortCase = try JSONSerialization.data(withJSONObject: value)
            let dir = temp.appendingPathComponent("run-kept-mesh", isDirectory: true)
            let keptMeshFile = keptMesh.appendingPathComponent("mesh.su2")
            let spec = try core.solverPrepare(caseJSON: shortCase, meshPath: keptMeshFile, runDirectory: dir,
                                              toolsJSON: tools(su2: stagedSU2))
            let link = dir.appendingPathComponent("mesh.su2")
            let target = try files.destinationOfSymbolicLink(atPath: link.path)
            try files.removeItem(at: link)
            try files.copyItem(at: keptMeshFile, to: link)
            let outcome = try await JobRun.run(spec: spec, timeout: 300)
            var detail = outcome.detail
            detail["linkReplaced"] = target
            guard outcome.exitCode == 0 else { throw Failed(description: "\(detail)") }
            let status = try json(core.solverStatus(caseJSON: shortCase, runDirectory: dir))
            let into = caseDirectory.appendingPathComponent("runs/probe-kept-mesh-\(stamp)", isDirectory: true)
            try files.copyItem(at: dir, to: into)
            try files.removeItem(at: dir)
            let forces = try json(core.solverForces(caseJSON: shortCase, runDirectory: into))
            detail["status"] = ["state": status["state"] ?? "?", "iterations": status["iterations"] ?? "?"]
            detail["movedTo"] = into.path
            detail["clInProject"] = coefficient(forces, "cl") ?? "?"
            detail["environmentVariables"] = ProcessInfo.processInfo.environment.count
            return detail
        }

        // B: the engines' work folders in the project on the T7 (not how the launcher works). Not required: a
        // refusal here says which DeepGuard rule running in place would need.
        let inPlace = caseDirectory.appendingPathComponent("probe-in-place-\(stamp)", isDirectory: true)
        await step("B.gmsh.projectWorkFolder", required: false) {
            let dir = inPlace.appendingPathComponent("mesh", isDirectory: true)
            let spec = try core.withGeometry(projectWing) {
                try core.meshingPrepare(geometry: $0, caseJSON: caseJSON, workDirectory: dir, toolsJSON: tools(su2: stagedSU2))
            }
            let outcome = try await JobRun.run(spec: spec, timeout: 600)
            var detail = outcome.detail
            detail["meshWritten"] = files.fileExists(atPath: dir.appendingPathComponent("mesh.su2").path)
            guard outcome.exitCode == 0 else { throw Failed(description: "\(detail)") }
            let report = try json(core.meshingReport(workDirectory: dir))
            detail["report"] = ["verdict": report["verdict"] ?? "?", "cells": report["cells"] ?? "?"]
            return detail
        }
        await step("B.su2.projectRunFolder", required: false) {
            // Five iterations are enough to see whether SU2 may read the mesh and write its files there.
            var value = try json(caseJSON)
            var solver = value["solver"] as? [String: Any] ?? [:]
            solver["iterations"] = 5
            value["solver"] = solver
            let shortCase = try JSONSerialization.data(withJSONObject: value)
            let dir = inPlace.appendingPathComponent("run", isDirectory: true)
            let spec = try core.solverPrepare(caseJSON: shortCase, meshPath: keptMesh.appendingPathComponent("mesh.su2"),
                                              runDirectory: dir, toolsJSON: tools(su2: stagedSU2))
            let outcome = try await JobRun.run(spec: spec, timeout: 300)
            var detail = outcome.detail
            let written = (try? files.contentsOfDirectory(atPath: dir.path)) ?? []
            detail["filesInRunFolder"] = written.sorted()
            guard outcome.exitCode == 0 else { throw Failed(description: "\(detail)") }
            return detail
        }
        model.closeProject()

        let ok = steps.filter { !$0.name.hasPrefix("B.") }.allSatisfy(\.ok)
        let document: [String: Any] = [
            "ok": ok,
            "temp": temp.path,
            "steps": steps.map { ["name": $0.name, "ok": $0.ok, "detail": $0.detail] },
        ]
        if let data = try? JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys]) {
            print(String(decoding: data, as: UTF8.self))
        }
        return ok ? 0 : 1
    }

    private static func json(_ data: Data) throws -> [String: Any] {
        guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failed(description: "not a JSON object")
        }
        return value
    }

    private static func coefficient(_ forces: [String: Any], _ name: String) -> Double? {
        ((forces["coefficients"] as? [String: Any])?[name] as? [String: Any])?["total"] as? Double
    }
}

/// Runs one job spec of `aerocore.h` with Foundation's `Process`: the spec's executable, arguments, working folder
/// and environment (added to the app's), stdout and stderr captured into the spec's log, which the app opens.
/// Probe-grade only (no live parsing, no cancel button); the real runner is specified in app-simulation.md.
enum JobRun {
    struct Outcome {
        var exitCode: Int32
        var detail: [String: Any]
    }

    static func run(spec data: Data, timeout: TimeInterval) async throws -> Outcome {
        guard let spec = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let executable = spec["executable"] as? String,
              let directory = spec["workingDirectory"] as? String,
              let logName = spec["log"] as? String else {
            throw EngineProbe.Failed(description: "the job spec lacks executable, workingDirectory or log")
        }
        let arguments = spec["arguments"] as? [String] ?? []
        let workDirectory = URL(fileURLWithPath: directory, isDirectory: true)
        let log = logName.hasPrefix("/") ? URL(fileURLWithPath: logName) : workDirectory.appendingPathComponent(logName)
        guard FileManager.default.createFile(atPath: log.path, contents: nil) else {
            throw EngineProbe.Failed(description: "the app could not create the log \(log.path): errno \(errno)")
        }
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        var environment = ProcessInfo.processInfo.environment
        for (key, value) in spec["environment"] as? [String: Any] ?? [:] { environment[key] = "\(value)" }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = workDirectory
        process.environment = environment
        process.standardOutput = handle
        process.standardError = handle
        process.standardInput = FileHandle.nullDevice
        let start = Date()
        let finished = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in finished.continuation.yield(); finished.continuation.finish() }
        do {
            try process.run()
        } catch {
            return Outcome(exitCode: -1, detail: ["started": false, "startError": "\(error)",
                                                  "command": ([executable] + arguments).joined(separator: " ")])
        }
        let watchdog = Task {
            try await Task.sleep(nanoseconds: UInt64(timeout * 1e9))
            if process.isRunning { process.terminate() }
        }
        for await _ in finished.stream {}
        watchdog.cancel()
        let seconds = Date().timeIntervalSince(start)
        let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        let refused = lines.filter { $0.contains("Operation not permitted") || $0.contains("Permission denied") }
        return Outcome(exitCode: process.terminationStatus, detail: [
            "started": true,
            "command": ([executable] + arguments).joined(separator: " "),
            "workingDirectory": workDirectory.path,
            "exitCode": process.terminationStatus,
            "terminationReason": process.terminationReason == .exit ? "exit" : "signal",
            "seconds": (seconds * 10).rounded() / 10,
            "logLines": lines.count,
            "logTail": Array(lines.suffix(6)),
            "refusedLines": Array(refused.prefix(6)),
        ])
    }
}
