import AeroModel
import AeroServices
import Foundation
@testable import AeroApp

/// Gmsh's output for the app model's meshing tests: `/bin/sh -c` scripts that the real `ProcessEngineRunner` runs in
/// the staging folder (review, session 19: no fake runner; app-meshing.md section 9).
enum FakeMeshing {
    /// What Gmsh prints for a wing (the probe's capture, shortened), then the files it writes.
    static let success = #"""
        printf 'Info    : Meshing 1D...\nInfo    : Done meshing 1D (Wall 0.01s, CPU 0.01s)\nInfo    : Meshing 3D...\nInfo    : Done meshing 3D (Wall 0.17s, CPU 0.60s)\n'
        printf 'NDIME= 3\n' > mesh.su2
        printf 'Info : Done\n' > gmsh.log
        """#
    static let unusableReport = #"{"ok":false,"dimension":3,"nodes":4,"cells":0,"cellTypes":{},"verdict":"unusable","issues":[{"severity":"error","code":"no_cells","path":"","message":"The mesh has no volume cells."}]}"#

    /// `success`, counting each run in `counter` (outside the staging folder).
    static func counted(_ counter: URL) -> String { "echo run >> '\(counter.path)'\n" + success }

    /// Gmsh's first line, then a wait until `file` exists (at most 10 s), then `success`: the test acts while it runs.
    static func waiting(for file: URL) -> String {
        "printf 'Info    : Meshing 1D...\\n'; i=0; while [ ! -e '\(file.path)' ] && [ $i -lt 200 ]; do sleep 0.05; "
            + "i=$((i+1)); done\n" + success
    }

    /// The presets of `Fixtures.capabilitiesWithPresets`, as the core resolves them (`case.cpp` `resolve_presets`).
    static let presets: [String: MeshPresetValues] = {
        let caps = try? MeshCapabilities.parse(capabilities: Data(Fixtures.capabilitiesWithPresets.utf8))
        return Dictionary(uniqueKeysWithValues: (caps?.presets ?? []).map { ($0.id, $0.values) })
    }()
}

extension FakeCore {
    /// Like `aero_meshing_prepare`: refuses an invalid case, writes `surface.stl`, `domain.geo` (holding the case's
    /// mesh section, so a mesh edit gives other inputs) and `mesh-inputs.json` with the case's reference mode (auto
    /// when the case has none, as the core normalises it), and returns a `/bin/sh -c` job for the real runner.
    static func prepare(caseJSON: Data, workDirectory: URL, script: String) throws -> Data {
        let verdict = try validated(caseJSON, otherwise: #"{"ok":true,"errors":0,"warnings":0,"issues":[]}"#)
        if let failure = CaseValidation.parse(verdict).pathIssues.first(where: { $0.severity == "error" }) {
            throw FakeCoreError(message: "invalid case: \(failure.path): \(failure.message)")
        }
        guard case .object(let root) = try JSONDecoder().decode(JSONValue.self, from: caseJSON) else {
            throw FakeCoreError(message: "invalid JSON: not an object")
        }
        var mode = "auto"
        if case .object(let reference)? = root["reference"], case .string(let stored)? = reference["mode"] { mode = stored }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let mesh = String(decoding: try encoder.encode(root["mesh"] ?? .object([:])), as: UTF8.self)
        try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        try Data("solid cube\nendsolid cube\n".utf8).write(to: workDirectory.appendingPathComponent("surface.stl"))
        try Data("Merge \"surface.stl\";\n// mesh \(mesh)\n".utf8).write(to: workDirectory.appendingPathComponent("domain.geo"))
        try Data(#"{"case":{"reference":{"mode":"\#(mode)","length":10.0}},"plan":{}}"#.utf8)
            .write(to: workDirectory.appendingPathComponent(CaseMeshStore.inputsFile))
        let spec: [String: Any] = ["tool": "gmsh", "executable": "/bin/sh", "arguments": ["-c", script],
                                   "workingDirectory": workDirectory.path, "log": "gmsh-output.log",
                                   "outputs": ["mesh": "mesh.su2", "log": "gmsh.log"]]
        return try JSONSerialization.data(withJSONObject: spec)
    }

    /// `aero_meshing_parse_output`'s rules for the lines the scripts print.
    static func parseOutput(_ text: String) throws -> Data {
        let starts = ["Meshing 1D...": 0.1, "Meshing 2D...": 0.3, "Meshing 3D...": 0.6]
        let ends = ["Done meshing 1D": 0.3, "Done meshing 2D": 0.6, "Done meshing 3D": 0.9]
        var events: [[String: Any]] = []
        for line in text.split(separator: "\n").map(String.init) {
            if line.hasPrefix("Info    : ") {
                let message = String(line.dropFirst(10))
                if let f = starts[message] ?? ends.first(where: { message.hasPrefix($0.key) })?.value {
                    events.append(["kind": "progress", "message": message, "fraction": f])
                }
            } else if line.hasPrefix("Warning : ") {
                events.append(["kind": "warning", "message": String(line.dropFirst(10)), "fraction": NSNull()])
            } else if line.hasPrefix("Error   : ") {
                events.append(["kind": "error", "message": String(line.dropFirst(10)), "fraction": NSNull()])
            }
        }
        return try JSONSerialization.data(withJSONObject: ["events": events])
    }

    /// The captured report when `mesh.su2` exists, the core's IO error otherwise.
    static func report(workDirectory: URL, report: String) throws -> Data {
        guard FileManager.default.fileExists(atPath: workDirectory.appendingPathComponent("mesh.su2").path) else {
            throw FakeCoreError(message: "file error: there is no mesh.su2")
        }
        return Data(report.utf8)
    }

    /// A tetrahedron's four faces as the wall, when the mesh file exists.
    static func wall(meshFile: URL) throws -> RenderMeshData {
        guard FileManager.default.fileExists(atPath: meshFile.path) else {
            throw FakeCoreError(message: "file error: \(meshFile.path) cannot be read")
        }
        return RenderMeshData(positions: [0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1], normals: [],
                              indices: [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3], bounds: [0, 1, 0, 1, 0, 1])
    }
}
