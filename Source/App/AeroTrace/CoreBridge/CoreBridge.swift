import AeroApp
import AeroServices
import Foundation

/// A failed core call: the status code and `aero_last_error()` of the calling thread.
struct CoreError: Error, CustomStringConvertible, LocalizedError {
    let status: Int32
    let message: String
    var description: String { "core error \(status): \(message)" }
    /// The status as `aerocore.h` names it, then the core's message.
    var errorDescription: String? {
        let names: [Int32: String] = [1: "invalid argument", 2: "invalid JSON", 3: "invalid case", 4: "file error",
                                      5: "format error", 6: "unsupported", 7: "geometry error", 8: "not found",
                                      9: "out of memory", 99: "internal error"]
        return "\(names[status] ?? "core error \(status)"): \(message)"
    }
}

/// The app's access to libAeroCore through its C API (`aerocore.h`). Stateless; every call is independent and may
/// run on any thread (the core's error text is thread-local).
struct CoreBridge: CoreAccess {
    func version() -> String {
        String(cString: aero_version())
    }

    func buildInfoJSON() throws -> Data {
        try takeString { aero_build_info_json($0) }
    }

    func capabilitiesJSON() throws -> Data {
        try takeString { aero_capabilities_json($0) }
    }

    func defaultCaseJSON() throws -> Data {
        try takeString { aero_case_default_json($0) }
    }

    func validateCaseJSON(_ caseJSON: Data) throws -> Data {
        try caseText(caseJSON).withCString { input in
            try takeString { aero_case_validate_json(input, $0) }
        }
    }

    func normalizeCaseJSON(_ caseJSON: Data) throws -> Data {
        try caseText(caseJSON).withCString { input in
            try takeString { aero_case_normalize_json(input, $0) }
        }
    }

    func derivedCaseJSON(_ caseJSON: Data) throws -> Data {
        try caseText(caseJSON).withCString { input in
            try takeString { aero_case_derived_json(input, $0) }
        }
    }

    /// One load; the handle is released on every path and never leaves this call (app-geometry.md, section 8).
    func checkGeometry(file: URL, cases: [CaseJSON]) throws -> GeometryCoreOutput {
        var handle: OpaquePointer? = nil
        let status = file.path.withCString { aero_geometry_load($0, nil, &handle) }
        defer { if let handle { aero_geometry_release(handle) } }
        guard status == AERO_OK, let handle else { throw lastError(status) }
        let info = try takeString { aero_geometry_info_json(handle, $0) }
        let validation = try takeString { aero_geometry_validate_json(handle, $0) }
        var placed: [String: PlacedBounds] = [:]
        var domains: [String: DomainOutput] = [:]
        for item in cases {
            domains[item.id] = domain(handle, item.json)
            do {
                var bounds = [Double](repeating: 0, count: 6)
                let result = try caseText(item.json).withCString { input in
                    bounds.withUnsafeMutableBufferPointer { aero_geometry_placed_bounds(handle, input, $0.baseAddress) }
                }
                guard result == AERO_OK else { throw lastError(result) }
                placed[item.id] = PlacedBounds(bounds: bounds)
            } catch {
                placed[item.id] = PlacedBounds(failure: (error as? LocalizedError)?.errorDescription ?? "\(error)")
            }
        }
        return GeometryCoreOutput(info: info, validation: validation, placed: placed, domains: domains)
    }

    /// `aero_domain_json` and `aero_domain_render_mesh` for one case on a loaded geometry, or the core's error; then
    /// `aero_meshing_estimate_json`, whose error is its own (app-meshing.md, section 4.2).
    private func domain(_ handle: OpaquePointer, _ caseJSON: Data) -> DomainOutput {
        func describe(_ error: Error) -> String { (error as? LocalizedError)?.errorDescription ?? "\(error)" }
        var output: DomainOutput
        do {
            let text = try caseText(caseJSON)
            let report = try text.withCString { input in try takeString { aero_domain_json(handle, input, $0) } }
            var mesh: OpaquePointer? = nil
            let status = text.withCString { aero_domain_render_mesh(handle, $0, &mesh) }
            guard status == AERO_OK, let mesh else { throw lastError(status) }
            defer { aero_render_mesh_release(mesh) }
            output = DomainOutput(report: report, box: try Self.copy(mesh, expecting: AERO_PRIMITIVE_LINES))
        } catch {
            output = DomainOutput(failure: describe(error))
        }
        do {
            let text = try caseText(caseJSON)
            output.estimate = try text.withCString { input in
                try takeString { aero_meshing_estimate_json(handle, input, $0) }
            }
        } catch {
            output.estimateFailure = describe(error)
        }
        return output
    }

    /// One load, released at once: the surface's render mesh and the defect edges are copied for the view; the
    /// surface's render mesh stays with a CoreSurface for ray casts (app-viewport.md, section 3).
    func viewMeshes(file: URL) throws -> ViewMeshes {
        var handle: OpaquePointer? = nil
        let status = file.path.withCString { aero_geometry_load($0, nil, &handle) }
        defer { if let handle { aero_geometry_release(handle) } }
        guard status == AERO_OK, let handle else { throw lastError(status) }
        var surfaceMesh: OpaquePointer? = nil
        let surfaceStatus = aero_geometry_render_mesh(handle, &surfaceMesh)
        guard surfaceStatus == AERO_OK, let surfaceMesh else { throw lastError(surfaceStatus) }
        let surface = CoreSurface(mesh: surfaceMesh)  // owns the render mesh from here
        let surfaceData = try Self.copy(surfaceMesh, expecting: AERO_PRIMITIVE_TRIANGLES)
        var defectMesh: OpaquePointer? = nil
        let defectStatus = aero_geometry_defect_edges(handle, &defectMesh)
        guard defectStatus == AERO_OK, let defectMesh else { throw lastError(defectStatus) }
        defer { aero_render_mesh_release(defectMesh) }
        let defects = try Self.copy(defectMesh, expecting: AERO_PRIMITIVE_LINES)
        var kinds: [Float] = []
        if defects.vertexCount > 0 {
            var field = aero_field_view()
            let fieldStatus = aero_render_mesh_find_field(defectMesh, "defectKind", &field)
            guard fieldStatus == AERO_OK else { throw lastError(fieldStatus) }
            guard Int(field.count) == defects.vertexCount, let values = field.values else {
                throw CoreError(status: -1, message: "defectKind has \(field.count) values for \(defects.vertexCount) vertices")
            }
            kinds = Array(UnsafeBufferPointer(start: values, count: Int(field.count)))
        }
        return ViewMeshes(surface: surfaceData, defects: defects, defectKinds: kinds, raycaster: surface)
    }

    func placementMatrix(caseJSON: Data) throws -> [Double] {
        var matrix = [Double](repeating: 0, count: 16)
        let status = try caseText(caseJSON).withCString { input in
            matrix.withUnsafeMutableBufferPointer { aero_case_placement_matrix(input, $0.baseAddress) }
        }
        guard status == AERO_OK else { throw lastError(status) }
        return matrix
    }

    func meshToWindMatrix(caseJSON: Data, meshDirectory: URL?) throws -> [Double] {
        var matrix = [Double](repeating: 0, count: 16)
        let text = try caseText(caseJSON)
        let status = text.withCString { input in
            matrix.withUnsafeMutableBufferPointer { out in
                guard let meshDirectory else { return aero_case_mesh_to_wind_matrix(input, nil, out.baseAddress) }
                return meshDirectory.path.withCString { aero_case_mesh_to_wind_matrix(input, $0, out.baseAddress) }
            }
        }
        guard status == AERO_OK else { throw lastError(status) }
        return matrix
    }

    /// A render mesh's arrays copied out (`aero_render_mesh_get_view`); indices are checked against the vertex count,
    /// since the GPU must never read past a buffer.
    private static func copy(_ mesh: OpaquePointer, expecting primitive: aero_primitive) throws -> RenderMeshData {
        var view = aero_mesh_view()
        let status = aero_render_mesh_get_view(mesh, &view)
        guard status == AERO_OK else { throw coreError(status) }
        guard view.primitive == primitive else {
            throw CoreError(status: -1, message: "the render mesh has primitive \(view.primitive.rawValue)")
        }
        let vertices = Int(view.vertex_count), count = Int(view.index_count)
        func array<T>(_ pointer: UnsafePointer<T>?, _ n: Int) -> [T] {
            guard n > 0, let pointer else { return [] }
            return Array(UnsafeBufferPointer(start: pointer, count: n))
        }
        let positions = array(view.positions, 3 * vertices)
        let normals = array(view.normals, 3 * vertices)
        let indices = array(view.indices, count)
        guard positions.count == 3 * vertices, indices.count == count,
              indices.allSatisfy({ Int($0) < vertices }),
              count % (primitive == AERO_PRIMITIVE_TRIANGLES ? 3 : 2) == 0 else {
            throw CoreError(status: -1, message: "the render mesh's arrays do not fit together")
        }
        let bounds = withUnsafeBytes(of: view.bounds) { Array($0.bindMemory(to: Double.self)) }
        return RenderMeshData(positions: positions, normals: normals, indices: indices, bounds: bounds)
    }

    /// The case as text: no silent repair of bad UTF-8, no truncation at a NUL (review, session 12).
    private func caseText(_ caseJSON: Data) throws -> String {
        guard let text = String(data: caseJSON, encoding: .utf8), !caseJSON.contains(0) else {
            throw CoreError(status: -1, message: "The case is not UTF-8 text without NUL bytes.")
        }
        return text
    }

    private func lastError(_ status: aero_status) -> CoreError { coreError(status) }

    /// Calls a core function that returns a string through an out pointer, copies it and frees it exactly once.
    private func takeString(_ call: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> aero_status) throws -> Data {
        var out: UnsafeMutablePointer<CChar>? = nil
        let status = call(&out)
        defer { if let out { aero_string_free(out) } }
        guard status == AERO_OK else {
            let message = aero_last_error().map { String(cString: $0) } ?? "no message"
            throw CoreError(status: Int32(status.rawValue), message: message)
        }
        guard let out else {
            throw CoreError(status: Int32(status.rawValue), message: "the core returned no text")
        }
        return Data(String(cString: out).utf8)
    }
}

/// The status and `aero_last_error()` of the calling thread.
func coreError(_ status: aero_status) -> CoreError {
    CoreError(status: Int32(status.rawValue), message: aero_last_error().map { String(cString: $0) } ?? "no message")
}

/// The core's render mesh of a surface, kept for ray casts and released with the last reference. The core allows
/// one thread at a time per handle, so calls are serialised.
final class CoreSurface: SurfaceRaycaster, @unchecked Sendable {
    private let mesh: OpaquePointer
    private let lock = NSLock()

    init(mesh: OpaquePointer) { self.mesh = mesh }

    deinit { aero_render_mesh_release(mesh) }

    func hit(origin: SIMD3<Double>, direction: SIMD3<Double>) throws -> SurfaceHit? {
        lock.lock()
        defer { lock.unlock() }
        let o = [origin.x, origin.y, origin.z], d = [direction.x, direction.y, direction.z]
        var hit: Int32 = 0
        var distance = 0.0
        var vertices: [UInt32] = [0, 0, 0]
        var weights = [0.0, 0.0, 0.0]
        let status = aero_render_mesh_raycast(mesh, o, d, &hit, &distance, &vertices, &weights)
        guard status == AERO_OK else { throw coreError(status) }
        guard hit != 0 else { return nil }
        return SurfaceHit(distance: distance, vertices: SIMD3(vertices[0], vertices[1], vertices[2]),
                          weights: SIMD3(weights[0], weights[1], weights[2]))
    }
}

// MARK: - Results (M6, `Documentation/reports/app-results.md`, section 3.2)

extension CoreBridge {
    /// `aero_results_open`, `aero_results_info_json` and `aero_results_surface` on a run's folder: the info unparsed, the
    /// wall copied out with every field and the core's minimum and maximum of each, the wall's render mesh kept by a
    /// `CoreSurface` for ray casts; the results handle is released at once.
    /// P10 (section 12.2, item 1): the handle is kept in a `CoreResults` for slices, streamlines and the probe; the
    /// document drops it when the run has no volume.
    func resultsSurface(runDirectory: URL) throws -> ResultsSurfaceOutput {
        var opened: OpaquePointer? = nil
        let status = runDirectory.path.withCString { aero_results_open($0, &opened) }
        guard status == AERO_OK, let opened else {
            if let opened { aero_results_release(opened) }
            throw lastError(status)
        }
        let results = CoreResults(handle: opened)  // owns the handle from here; no other thread has it yet
        let info = try takeString { aero_results_info_json(results.handle, $0) }
        var mesh: OpaquePointer? = nil
        let surfaceStatus = aero_results_surface(results.handle, &mesh)
        guard surfaceStatus == AERO_OK, let mesh else { throw lastError(surfaceStatus) }
        let surface = CoreSurface(mesh: mesh)  // owns the render mesh from here
        let data = try Self.copy(mesh, expecting: AERO_PRIMITIVE_TRIANGLES)
        return ResultsSurfaceOutput(info: info, surface: data, fields: try Self.fields(mesh, vertexCount: data.vertexCount),
                                    raycaster: surface, volume: results)
    }

    /// P11 (section 13.2, item 2): its own open, so a missing or broken VTU fails only the integration.
    func integrateForces(runDirectory: URL, caseJSON: Data) throws -> Data {
        var handle: OpaquePointer? = nil
        let status = runDirectory.path.withCString { aero_results_open($0, &handle) }
        defer { if let handle { aero_results_release(handle) } }
        guard status == AERO_OK, let handle else { throw lastError(status) }
        let text = try caseText(caseJSON)
        return try text.withCString { input in try takeString { aero_results_integrate_forces_json(handle, input, $0) } }
    }

    /// Every field of a render mesh copied out with the core's minimum and maximum; each must hold one value per vertex.
    fileprivate static func fields(_ mesh: OpaquePointer, vertexCount: Int) throws -> [ResultsField] {
        var fields: [ResultsField] = []
        for index in 0..<aero_render_mesh_field_count(mesh) {
            var view = aero_field_view()
            let fieldStatus = aero_render_mesh_get_field(mesh, index, &view)
            guard fieldStatus == AERO_OK, let name = view.name else { throw coreError(fieldStatus) }
            guard Int(view.count) == vertexCount else {
                throw CoreError(status: -1, message: "field \(String(cString: name)) has \(view.count) values for "
                                + "\(vertexCount) vertices")
            }
            let values = view.values.map { Array(UnsafeBufferPointer(start: $0, count: Int(view.count))) } ?? []
            fields.append(ResultsField(id: String(cString: name), values: values, minimum: view.minimum,
                                       maximum: view.maximum))
        }
        return fields
    }

    /// A slice's or the streamlines' render mesh copied out (wind axes) with its fields, kept for ray casts.
    fileprivate static func sceneMesh(_ mesh: OpaquePointer, primitive: SceneMesh.Primitive,
                                      raycaster: (any SurfaceRaycaster)?) throws -> SceneMesh {
        let data = try copy(mesh, expecting: primitive == .lines ? AERO_PRIMITIVE_LINES : AERO_PRIMITIVE_TRIANGLES)
        return SceneMesh(mesh: data, primitive: primitive, fields: try fields(mesh, vertexCount: data.vertexCount),
                         raycaster: raycaster)
    }
}

/// An open `aero_results` (P10, app-results.md section 12.2, item 1), kept while its run is shown and released with the
/// last reference. The core allows one thread at a time per handle, so every call takes the lock.
final class CoreResults: ResultsVolume, @unchecked Sendable {
    let handle: OpaquePointer
    private let lock = NSLock()

    init(handle: OpaquePointer) { self.handle = handle }

    deinit { aero_results_release(handle) }

    func slice(origin: SIMD3<Double>, normal: SIMD3<Double>) throws -> SceneMesh {
        lock.lock()
        defer { lock.unlock() }
        let o = [origin.x, origin.y, origin.z], n = [normal.x, normal.y, normal.z]
        var mesh: OpaquePointer? = nil
        let status = aero_results_slice(handle, o, n, &mesh)
        guard status == AERO_OK, let mesh else { throw coreError(status) }
        let owner = CoreSurface(mesh: mesh)  // owns the render mesh: ray casts on the slice (the probe, P10 step c)
        return try CoreBridge.sceneMesh(mesh, primitive: .triangles, raycaster: owner)
    }

    func streamlines(optionsJSON: String?) throws -> SceneMesh {
        lock.lock()
        defer { lock.unlock() }
        var mesh: OpaquePointer? = nil
        let status: aero_status
        if let optionsJSON {
            status = optionsJSON.withCString { aero_results_streamlines(handle, $0, &mesh) }
        } else {
            status = aero_results_streamlines(handle, nil, &mesh)
        }
        guard status == AERO_OK, let mesh else { throw coreError(status) }
        defer { aero_render_mesh_release(mesh) }
        return try CoreBridge.sceneMesh(mesh, primitive: .lines, raycaster: nil)
    }

    func probe(point: SIMD3<Double>) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        let p = [point.x, point.y, point.z]
        var out: UnsafeMutablePointer<CChar>? = nil
        let status = aero_results_probe_json(handle, p, &out)
        defer { if let out { aero_string_free(out) } }
        guard status == AERO_OK, let out else { throw coreError(status) }
        return Data(String(cString: out).utf8)
    }
}

// MARK: - Domain, meshing and solver (M5; first used by the engine probe, `Documentation/reports/app-simulation.md`)

extension CoreBridge {
    /// Loads a geometry for the duration of `body` and releases it on every path.
    func withGeometry<T>(_ file: URL, _ body: (OpaquePointer) throws -> T) throws -> T {
        var handle: OpaquePointer? = nil
        let status = file.path.withCString { aero_geometry_load($0, nil, &handle) }
        defer { if let handle { aero_geometry_release(handle) } }
        guard status == AERO_OK, let handle else { throw lastError(status) }
        return try body(handle)
    }

    /// `aero_domain_json`: the box and the reference values in effect.
    func domainJSON(geometry: OpaquePointer, caseJSON: Data) throws -> Data {
        let text = try caseText(caseJSON)
        return try text.withCString { input in try takeString { aero_domain_json(geometry, input, $0) } }
    }

    /// `aero_meshing_prepare`: writes the mesher's inputs into `workDirectory` and returns the job spec.
    func meshingPrepare(geometry: OpaquePointer, caseJSON: Data, workDirectory: URL, toolsJSON: String) throws -> Data {
        let text = try caseText(caseJSON)
        return try text.withCString { input in
            try workDirectory.path.withCString { dir in
                try toolsJSON.withCString { tools in
                    try takeString { aero_meshing_prepare(geometry, input, dir, tools, $0) }
                }
            }
        }
    }

    /// `aero_meshing_report_json` on a finished mesh's folder (`MeshingCore`).
    func meshingReport(workDirectory: URL) throws -> Data {
        try workDirectory.path.withCString { dir in try takeString { aero_meshing_report_json(dir, $0) } }
    }

    /// `aero_meshing_prepare` on the model file, loaded for this call only (`MeshingCore`; app-meshing.md, 4.6).
    func meshingPrepare(file: URL, caseJSON: Data, workDirectory: URL, toolsJSON: String) throws -> Data {
        try withGeometry(file) { geometry in
            try meshingPrepare(geometry: geometry, caseJSON: caseJSON, workDirectory: workDirectory, toolsJSON: toolsJSON)
        }
    }

    /// `aero_meshing_parse_output` on whole lines of the mesher's output (`MeshingCore`). A NUL byte would cut the
    /// text short, so it is refused rather than passed on.
    func meshingParseOutput(_ text: String) throws -> Data {
        guard !text.utf8.contains(0) else {
            throw CoreError(status: -1, message: "The mesher's output holds a NUL byte, so it was not passed to the core.")
        }
        return try text.withCString { input in try takeString { aero_meshing_parse_output(input, $0) } }
    }

    /// A kept mesh's wall: `aero_volume_mesh_open`, then `aero_volume_mesh_boundary` with the marker `wall` as
    /// triangles, copied out; the volume mesh is released at once (app-meshing.md, section 4.5).
    func meshWall(meshFile: URL) throws -> RenderMeshData {
        var volume: OpaquePointer? = nil
        let status = meshFile.path.withCString { aero_volume_mesh_open($0, &volume) }
        defer { if let volume { aero_volume_mesh_release(volume) } }
        guard status == AERO_OK, let volume else { throw lastError(status) }
        var wall: OpaquePointer? = nil
        let boundary = aero_volume_mesh_boundary(volume, "wall", &wall)
        guard boundary == AERO_OK, let wall else { throw lastError(boundary) }
        defer { aero_render_mesh_release(wall) }
        return try Self.copy(wall, expecting: AERO_PRIMITIVE_TRIANGLES)
    }

    /// `aero_solver_prepare`: writes the solver's configuration into `runDirectory` and returns the job spec.
    func solverPrepare(caseJSON: Data, meshPath: URL, runDirectory: URL, toolsJSON: String) throws -> Data {
        let text = try caseText(caseJSON)
        return try text.withCString { input in
            try meshPath.path.withCString { mesh in
                try runDirectory.path.withCString { dir in
                    try toolsJSON.withCString { tools in
                        try takeString { aero_solver_prepare(input, mesh, dir, tools, $0) }
                    }
                }
            }
        }
    }

    /// `aero_solver_status_json`: the core's verdict on a run.
    /// `SolverCore` (app-solving.md, section 4): the kept mesh as `mesh_path`.
    func solverPrepare(caseJSON: Data, meshFile: URL, runDirectory: URL, toolsJSON: String) throws -> Data {
        try solverPrepare(caseJSON: caseJSON, meshPath: meshFile, runDirectory: runDirectory, toolsJSON: toolsJSON)
    }

    func solverHistory(runDirectory: URL, fromRow: Int) throws -> Data {
        try runDirectory.path.withCString { dir in try takeString { aero_solver_history_json(dir, Int64(fromRow), $0) } }
    }

    func solverStatus(caseJSON: Data, runDirectory: URL) throws -> Data {
        let text = try caseText(caseJSON)
        return try text.withCString { input in
            try runDirectory.path.withCString { dir in try takeString { aero_solver_status_json(input, dir, $0) } }
        }
    }

    /// `aero_solver_forces_json`: forces and coefficients of a run.
    func solverForces(caseJSON: Data, runDirectory: URL) throws -> Data {
        let text = try caseText(caseJSON)
        return try text.withCString { input in
            try runDirectory.path.withCString { dir in try takeString { aero_solver_forces_json(input, dir, $0) } }
        }
    }

    /// `aero_results_open` and `aero_results_info_json` on a run's folder; the handle is released at once.
    func resultsInfo(runDirectory: URL) throws -> Data {
        var handle: OpaquePointer? = nil
        let status = runDirectory.path.withCString { aero_results_open($0, &handle) }
        defer { if let handle { aero_results_release(handle) } }
        guard status == AERO_OK, let handle else { throw lastError(status) }
        return try takeString { aero_results_info_json(handle, $0) }
    }
}
