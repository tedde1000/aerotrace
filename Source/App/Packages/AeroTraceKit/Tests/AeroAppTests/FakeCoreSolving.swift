import AeroModel
import Foundation

// The core's solver calls for the app model's Run tests (app-solving.md, section 5), as `FakeSolverCore` in the
// services tests (test targets cannot share sources): prepare writes the snapshot and the link to the kept mesh; the
// `/bin/sh` jobs append "iteration,cl" lines to `history.txt`; `done` or `stopped` marks the end SU2 would write.

enum FakeSolving {
    /// Checks that mesh.su2 is a copy, prints the banner, three iterations, the end.
    static let success = #"""
        if [ ! -f mesh.su2 ] || [ -L mesh.su2 ]; then echo 'Error: mesh.su2 is not a copy'; exit 3; fi
        echo '|   / __| | | |_  )   Release 8.6.0 "Harrier"   |'
        i=0; while [ $i -lt 3 ]; do echo "$i,0.3$i" >> history.txt; i=$((i+1)); sleep 0.02; done
        touch done
        """#
    /// Runs until SIGTERM, then exits 0, as SU2 does.
    static let untilStopped = #"""
        trap 'touch stopped; exit 0' TERM
        i=0; while true; do echo "$i,0.3" >> history.txt; i=$((i+1)); sleep 0.05; done
        """#
}

extension FakeCore {
    static func solvePrepare(caseJSON: Data, meshFile: URL, runDirectory: URL, script: String) throws -> Data {
        try caseJSON.write(to: runDirectory.appendingPathComponent("case.snapshot.json"))
        try Data("MESH_FILENAME= mesh.su2\n".utf8).write(to: runDirectory.appendingPathComponent("config.cfg"))
        try FileManager.default.createSymbolicLink(atPath: runDirectory.appendingPathComponent("mesh.su2").path,
                                                   withDestinationPath: meshFile.path)
        let spec: [String: Any] = ["tool": "su2", "executable": "/bin/sh", "arguments": ["-c", script],
                                   "workingDirectory": runDirectory.path, "log": "solver.log", "outputs": [:]]
        return try JSONSerialization.data(withJSONObject: spec)
    }

    private static func rows(_ runDirectory: URL) -> [(Double, Double)] {
        let text = (try? String(contentsOf: runDirectory.appendingPathComponent("history.txt"), encoding: .utf8)) ?? ""
        return text.split(separator: "\n", omittingEmptySubsequences: false).dropLast().compactMap { line in
            let parts = line.split(separator: ",")
            guard parts.count == 2, let i = Double(parts[0]), let cl = Double(parts[1]) else { return nil }
            return (i, cl)
        }
    }

    private static func exists(_ runDirectory: URL, _ name: String) -> Bool {
        FileManager.default.fileExists(atPath: runDirectory.appendingPathComponent(name).path)
    }

    static func solveHistory(_ runDirectory: URL, _ fromRow: Int) throws -> Data {
        let rows = rows(runDirectory)
        guard rows.count > fromRow else {
            return Data(#"{"rows":\#(rows.count),"from":\#(fromRow),"columns":[],"series":{}}"#.utf8)
        }
        let part = rows[fromRow...]
        let value: [String: Any] = [
            "rows": rows.count, "from": fromRow, "columns": ["iteration", "rmsPressure", "cl", "averageIterationTime"],
            "series": ["iteration": part.map(\.0), "rmsPressure": part.map { -0.5 * $0.0 }, "cl": part.map(\.1),
                       "averageIterationTime": part.map { _ in 0.05 }],
        ]
        return try JSONSerialization.data(withJSONObject: value)
    }

    static func solveStatus(_ runDirectory: URL) throws -> Data {
        let rows = rows(runDirectory)
        let done = exists(runDirectory, "done"), stopped = exists(runDirectory, "stopped")
        let state = done ? "converged" : stopped ? "maxIterations" : rows.isEmpty ? "notStarted" : "running"
        let value: [String: Any] = ["state": state, "iterations": rows.count, "residualDrop": 2.0, "coefficients": [:],
                                    "finished": done || stopped, "message": "\(state) after \(rows.count) iterations"]
        return try JSONSerialization.data(withJSONObject: value)
    }

    static func solveForces(_ runDirectory: URL) throws -> Data {
        guard exists(runDirectory, "done") || exists(runDirectory, "stopped") else {
            throw FakeCoreError(message: "io error: no forces_breakdown.dat")
        }
        return Data(#"{"coefficients":{"cl":{"total":0.3,"pressure":0.3,"friction":0.0,"momentum":0.0}},"forces":{"lift":1.0,"drag":0.1,"side":0.0},"liftToDrag":10.0,"reference":{"area":1.0,"length":1.0,"momentOrigin":[0,0,0],"dynamicPressure":551.25},"source":"solver","notes":[]}"#.utf8)
    }
}
