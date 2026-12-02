import AeroModel
import Foundation
@testable import AeroApp

// The core's results calls for the Results section's tests (app-results.md, section 5): a wall of two triangles with
// two surface fields (one with a vertex without a value) and a volume-only field.

extension FakeCore {
    static let resultsInfo = #"{"points":10,"cells":20,"bounds":{"min":[0,0,0],"max":[1,1,0]},"fields":[{"id":"pressureCoefficient","label":"Pressure coefficient","unit":"1","kind":"scalar","group":"pressure","range":[-1.0,1.0],"onVolume":true,"onSurface":true,"source":"solver","definition":"Cp."},{"id":"velocityX","label":"Velocity x (wind axes)","unit":"m/s","kind":"vectorComponent","group":"velocity","range":[0.0,31.0],"onVolume":true,"onSurface":true,"source":"solver","definition":"Vx."},{"id":"qCriterion","label":"Q-criterion","unit":"1/s^2","kind":"scalar","group":"vorticity","range":[-5.0,5.0],"onVolume":true,"onSurface":false,"source":"derived","definition":"Q."}],"files":{"volume":true,"surface":true},"physics":"inviscid","freeStream":{"speed":30.0,"density":1.225,"temperature":288.15,"dynamicPressure":551.25,"pressureScale":1102.5},"surface":{"points":4,"triangles":2,"closed":false,"components":1},"issues":[{"severity":"info","code":"inviscid","message":"Inviscid (Euler) solution: no boundary layer, no friction, no separation."}]}"#

    /// A folder whose name contains "broken" fails like a truncated file; "slow" waits for the gate.
    static func results(_ runDirectory: URL, gate: Gate?) throws -> ResultsSurfaceOutput {
        let name = runDirectory.lastPathComponent
        if name.contains("broken") { throw FakeCoreError(message: "format error: flow.vtu: unexpected end of file") }
        if name.contains("slow") { gate?.wait() }
        let surface = RenderMeshData(positions: [0, 0, 0, 1, 0, 0, 1, 1, 0, 0, 1, 0],
                                     normals: [0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1], indices: [0, 1, 2, 0, 2, 3],
                                     bounds: [0, 1, 0, 1, 0, 0])
        let fields = [ResultsField(id: "pressureCoefficient", values: [-0.5, 0.25, 0.75, 1], minimum: -0.5, maximum: 1),
                      ResultsField(id: "velocityX", values: [10, 20, 30, .nan], minimum: 10, maximum: 30)]
        return ResultsSurfaceOutput(info: Data(resultsInfo.utf8), surface: surface, fields: fields,
                                    raycaster: PlaneRaycaster())
    }
}
