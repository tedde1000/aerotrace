import AeroModel
import Foundation
import simd
@testable import AeroApp

struct FakeCoreError: Error, LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

/// Counts calls across copies of the fake core.
final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    func add(_ name: String) { lock.lock(); counts[name, default: 0] += 1; lock.unlock() }
    func count(_ name: String) -> Int { lock.lock(); defer { lock.unlock() }; return counts[name, default: 0] }
}

extension FakeCore {
    /// Like the core: parallel forward and up axes are an error at `case.geometry.up`; otherwise `otherwise`.
    static func validated(_ caseJSON: Data, otherwise: String) throws -> Data {
        guard case .object(let root) = try JSONDecoder().decode(JSONValue.self, from: caseJSON) else {
            throw FakeCoreError(message: "invalid JSON: not an object")
        }
        var forward = "-x", up = "+z"  // the core's defaults
        if case .object(let geometry)? = root["geometry"] {
            if case .string(let value)? = geometry["forward"] { forward = value }
            if case .string(let value)? = geometry["up"] { up = value }
        }
        if case .object(let domain)? = root["domain"] {
            for key in ["upstream", "downstream", "lateral", "vertical"] {
                if case .number(let n)? = domain[key], !(n > 0) {
                    return Data(#"{"ok":false,"errors":1,"warnings":0,"issues":[{"severity":"error","code":"domain_distance","path":"case.domain.\#(key)","message":"The \#(key) domain distance must be greater than zero."}]}"#.utf8)
                }
            }
        }
        // The core judges the values in effect: under a named preset the stored growth rate is ignored.
        if case .object(let mesh)? = root["mesh"], mesh["preset"] == .string(MeshCapabilities.customPreset),
           case .number(let growth)? = mesh["growthRate"], !(growth > 1 && growth <= 2) {
            return Data(#"{"ok":false,"errors":1,"warnings":0,"issues":[{"severity":"error","code":"mesh_growth","path":"case.mesh.growthRate","message":"The growth rate must be greater than 1 and at most 2."}]}"#.utf8)
        }
        // P7 (app-flow-solver.md, section 4): the speed, the Mach limit a manual fluid can cross (reported at the
        // speed, as the real core does) and a fractional iteration count, which makes the real validation fail.
        if case .object(let flow)? = root["flow"], case .number(let speed)? = flow["speed"], !(speed > 0) {
            return Data(#"{"ok":false,"errors":1,"warnings":0,"issues":[{"severity":"error","code":"speed","path":"case.flow.speed","message":"The airflow speed must be greater than zero."}]}"#.utf8)
        }
        if case .object(let fluid)? = root["fluid"], fluid["mode"] == .string("manual"),
           case .number(let temperature)? = fluid["temperature"], temperature < 10 {
            return Data(#"{"ok":false,"errors":1,"warnings":0,"issues":[{"severity":"error","code":"mach_too_high","path":"case.flow.speed","message":"Mach 0.89: the flow is compressible."}]}"#.utf8)
        }
        if case .object(let solver)? = root["solver"], case .number(let n)? = solver["iterations"], n != n.rounded() {
            throw FakeCoreError(message: "case.solver.iterations: expected an integer")
        }
        if forward.last == up.last {
            return Data(#"{"ok":false,"errors":1,"warnings":0,"issues":[{"severity":"error","code":"axis_conflict","path":"case.geometry.up","message":"Forward and up must be two different, perpendicular model axes."}]}"#.utf8)
        }
        return Data(otherwise.utf8)
    }

    /// The case with the core's geometry defaults for missing keys, like `aero_case_normalize_json`.
    static func normalized(_ caseJSON: Data) throws -> Data {
        guard case .object(var root) = try JSONDecoder().decode(JSONValue.self, from: caseJSON) else {
            throw FakeCoreError(message: "invalid case: not an object")
        }
        var geometry: [String: JSONValue] = [:]
        if case .object(let stored)? = root["geometry"] { geometry = stored }
        let defaults: [String: JSONValue] = [
            "file": .string(""), "unitScale": .number(1), "forward": .string("-x"), "up": .string("+z"),
            "rotationDeg": .array([.number(0), .number(0), .number(0)]),
            "translation": .array([.number(0), .number(0), .number(0)]), "scale": .number(1),
        ]
        for (key, value) in defaults where geometry[key] == nil { geometry[key] = value }
        root["geometry"] = .object(geometry)
        // Domain and reference: the core's defaults for missing keys, only when the case has the section (tests opt in).
        let sections: [String: [String: JSONValue]] = [
            "domain": ["kind": .string("freeAir"), "upstream": .number(5), "downstream": .number(10),
                       "lateral": .number(5), "vertical": .number(5)],
            "reference": ["mode": .string("auto"), "areaKind": .string("planform"), "length": .number(1),
                          "area": .number(1), "momentOrigin": .array([.number(0), .number(0), .number(0)])],
        ]
        for (name, values) in sections {
            guard case .object(var section)? = root[name] else { continue }
            for (key, value) in values where section[key] == nil { section[key] = value }
            root[name] = .object(section)
        }
        // Mesh: the draft defaults for missing keys, then the core's `resolve_presets`: a named preset fixes the six
        // values; wake on/off and length, optimise, threads and re-meshing stay the case's (tests opt in).
        if case .object(var mesh)? = root["mesh"] {
            var wake: [String: JSONValue] = [:]
            if case .object(let stored)? = mesh["wake"] { wake = stored }
            let draft = FakeMeshing.presets["draft"]!
            let defaults: [String: JSONValue] = [
                "preset": .string("draft"), "surfaceSize": .number(draft.surfaceSize), "minSize": .number(draft.minSize),
                "farSize": .number(draft.farSize), "growthRate": .number(draft.growthRate),
                "curvatureElements": .number(Double(draft.curvatureElements)), "optimize": .bool(true),
                "threads": .number(0), "remeshSurface": .bool(true),
            ]
            for (key, value) in defaults where mesh[key] == nil { mesh[key] = value }
            for (key, value) in ["enabled": JSONValue.bool(true), "length": .number(2), "size": .number(draft.wakeSize)]
                where wake[key] == nil { wake[key] = value }
            if case .string(let preset)? = mesh["preset"], let values = FakeMeshing.presets[preset] {
                mesh["surfaceSize"] = .number(values.surfaceSize)
                mesh["minSize"] = .number(values.minSize)
                mesh["farSize"] = .number(values.farSize)
                mesh["growthRate"] = .number(values.growthRate)
                mesh["curvatureElements"] = .number(Double(values.curvatureElements))
                wake["size"] = .number(values.wakeSize)
            }
            mesh["wake"] = .object(wake)
            root["mesh"] = .object(mesh)
        }
        return try JSONEncoder().encode(JSONValue.object(root))
    }

    /// The captured cube reports: "open" in the file's text gives the open cube, "broken" a load failure. Placed
    /// bounds are the 10-unit cube times the case's unitScale and scale.
    static func check(file: URL, cases: [CaseJSON]) throws -> GeometryCoreOutput {
        let text = try String(contentsOf: file, encoding: .utf8)
        if text.contains("broken") { throw FakeCoreError(message: "format error: no triangles could be read") }
        var placed: [String: PlacedBounds] = [:]
        var domains: [String: DomainOutput] = [:]
        for item in cases {
            guard case .object(let root) = try JSONDecoder().decode(JSONValue.self, from: item.json) else { continue }
            var factor = 1.0
            if case .object(let geometry)? = root["geometry"] {
                if case .number(let unit)? = geometry["unitScale"] { factor *= unit }
                if case .number(let scale)? = geometry["scale"] { factor *= scale }
            }
            placed[item.id] = factor > 0 ? PlacedBounds(bounds: [0, 10 * factor, 0, 10 * factor, 0, 10 * factor])
                                         : PlacedBounds(failure: "invalid case: scale")
            domains[item.id] = factor > 0 ? domain(factor: factor, root: root) : DomainOutput(failure: "invalid case: scale")
        }
        return GeometryCoreOutput(info: Data(Fixtures.cubeInfo.utf8),
                                  validation: Data((text.contains("open") ? Fixtures.openCubeValidation
                                                                          : Fixtures.cubeValidation).utf8),
                                  placed: placed, domains: domains)
    }

    /// The real core's cube domain (`Fixtures.cubeDomain`) times `factor`; in manual mode the case's own reference
    /// values, as the core reports them; the box as its 12 edges; the wing's estimate (`Fixtures.wingMeshEstimate`),
    /// or an estimate failure for a case named "noestimate".
    static func domain(factor f: Double, root: [String: JSONValue]) -> DomainOutput {
        var output = domainOnly(factor: f, root: root)
        if root["name"] == .string("noestimate") {
            output.estimateFailure = "invalid case: no estimate for this case"
        } else {
            output.estimate = Data(Fixtures.wingMeshEstimate.utf8)
        }
        return output
    }

    private static func domainOnly(factor f: Double, root: [String: JSONValue]) -> DomainOutput {
        var length = 10 * f, area = 100 * f * f, origin = [2.5 * f, 5 * f, 5 * f]
        if case .object(let r)? = root["reference"], r["mode"] == .string("manual") {
            if case .number(let n)? = r["length"] { length = n }
            if case .number(let n)? = r["area"] { area = n }
            if case .array(let o)? = r["momentOrigin"] { origin = o.compactMap { if case .number(let n) = $0 { n } else { nil } } }
        }
        let lo = [-50 * f, -50 * f, -50 * f], hi = [110 * f, 60 * f, 60 * f]
        let report: [String: Any] = [
            "body": ["min": [0, 0, 0], "max": [10 * f, 10 * f, 10 * f], "size": [10 * f, 10 * f, 10 * f], "largestExtent": 10 * f],
            "box": ["min": lo, "max": hi, "size": [160 * f, 110 * f, 110 * f]],
            "reference": ["length": length, "area": area, "areaKind": "planform", "momentOrigin": origin],
            "frontalArea": 100 * f * f, "planformArea": 100 * f * f, "blockage": 100.0 / 12100,
        ]
        var positions: [Float] = []
        for i in 0..<8 {
            positions += [Float(i & 1 == 0 ? lo[0] : hi[0]), Float(i & 2 == 0 ? lo[1] : hi[1]), Float(i & 4 == 0 ? lo[2] : hi[2])]
        }
        let edges: [UInt32] = [0, 1, 2, 3, 4, 5, 6, 7, 0, 2, 1, 3, 4, 6, 5, 7, 0, 4, 1, 5, 2, 6, 3, 7]
        let box = RenderMeshData(positions: positions, normals: [], indices: edges, bounds: [lo[0], hi[0], lo[1], hi[1], lo[2], hi[2]])
        return DomainOutput(report: try? JSONSerialization.data(withJSONObject: report), box: box)
    }
}

/// Holds a fake core call until the test opens it.
final class Gate: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    func wait() { semaphore.wait() }
    func open() { semaphore.signal() }
}

/// Hits the file-coordinate plane x = 0 when the ray goes towards it.
struct PlaneRaycaster: SurfaceRaycaster {
    func hit(origin: SIMD3<Double>, direction: SIMD3<Double>) throws -> SurfaceHit? {
        guard direction.x != 0 else { return nil }
        let t = -origin.x / direction.x
        return t > 0 ? SurfaceHit(distance: t, vertices: SIMD3(0, 1, 2), weights: SIMD3(1, 0, 0)) : nil
    }
}

extension FakeCore {
    /// The 10-unit cube as the view's meshes; zmax is the file's byte count, so tests can tell files apart; "open"
    /// adds one open defect edge, "broken" fails, "slow" waits for the gate.
    static func meshes(file: URL, gate: Gate?) throws -> ViewMeshes {
        let text = try String(contentsOf: file, encoding: .utf8)
        if text.contains("broken") { throw FakeCoreError(message: "format error: no triangles could be read") }
        if text.contains("slow") { gate?.wait() }
        let l: Float = 10
        let v: [Float] = [0, 0, 0, l, 0, 0, l, l, 0, 0, l, 0, 0, 0, l, l, 0, l, l, l, l, 0, l, l]
        let quads: [[UInt32]] = [[0, 3, 2, 1], [4, 5, 6, 7], [0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]]
        let indices = quads.flatMap { q in [q[0], q[1], q[2], q[0], q[2], q[3]] }
        let surface = RenderMeshData(positions: v, normals: v.map { _ in 0 }, indices: indices,
                                     bounds: [0, 10, 0, 10, 0, Double(text.utf8.count)])
        let open = text.contains("open")
        let defects = RenderMeshData(positions: open ? [0, 0, 0, 10, 0, 0] : [], normals: [], indices: open ? [0, 1] : [],
                                     bounds: [0, 10, 0, 0, 0, 0])
        return ViewMeshes(surface: surface, defects: defects, defectKinds: open ? [1, 1] : [], raycaster: PlaneRaycaster())
    }

    /// unitScale × scale on the diagonal, the translation in the last column (column-major); "noplacement" in the
    /// case fails.
    static func placement(_ caseJSON: Data) throws -> [Double] {
        if String(decoding: caseJSON, as: UTF8.self).contains("noplacement") {
            throw FakeCoreError(message: "invalid case: placement")
        }
        guard case .object(let root) = try JSONDecoder().decode(JSONValue.self, from: caseJSON) else {
            throw FakeCoreError(message: "invalid JSON: not an object")
        }
        var s = 1.0
        var t: [Double] = [0, 0, 0]
        if case .object(let geometry)? = root["geometry"] {
            if case .number(let unit)? = geometry["unitScale"] { s *= unit }
            if case .number(let scale)? = geometry["scale"] { s *= scale }
            if case .array(let items)? = geometry["translation"], items.count == 3 {
                for (i, item) in items.enumerated() { if case .number(let n) = item { t[i] = n } }
            }
        }
        return [s, 0, 0, 0, 0, s, 0, 0, 0, 0, s, 0, t[0], t[1], t[2], 1]
    }
}
