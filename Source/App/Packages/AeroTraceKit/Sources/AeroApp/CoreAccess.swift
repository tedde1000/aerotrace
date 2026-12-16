import AeroServices
import Foundation

/// What the application state needs from libAeroCore. The app target implements it with CoreBridge (the C API);
/// tests use a fake. Every member may be called off the main actor. It refines `MeshingCore`, so `CaseMesher` meshes
/// through it (`Documentation/reports/app-meshing.md`, section 4.6).
public protocol CoreAccess: MeshingCore, SolverCore {
    /// The core's semantic version, e.g. "0.1.0".
    func version() -> String
    /// `aero_build_info_json`, unparsed.
    func buildInfoJSON() throws -> Data
    /// `aero_capabilities_json`, unparsed.
    func capabilitiesJSON() throws -> Data
    /// `aero_case_default_json`, unparsed: the case a new project or case starts from.
    func defaultCaseJSON() throws -> Data
    /// `aero_case_validate_json` of a case, unparsed.
    func validateCaseJSON(_ caseJSON: Data) throws -> Data
    /// `aero_case_normalize_json` of a case, unparsed: the case as the core reads it, every key present.
    func normalizeCaseJSON(_ caseJSON: Data) throws -> Data
    /// `aero_case_derived_json` of a case, unparsed: the fluid in effect, Mach, Reynolds and dynamic pressure
    /// (`Documentation/reports/app-flow-solver.md`, section 2, fact 1).
    func derivedCaseJSON(_ caseJSON: Data) throws -> Data
    /// Loads a model once and reports it: `aero_geometry_info_json`, `aero_geometry_validate_json` and, for each
    /// given case, `aero_geometry_placed_bounds` (`Documentation/reports/app-geometry.md`, section 8), `aero_domain_json`
    /// and `aero_domain_render_mesh` (`app-domain.md`, section 4) and `aero_meshing_estimate_json` (`app-meshing.md`,
    /// section 4.2). Throws when the core cannot load the file.
    func checkGeometry(file: URL, cases: [CaseJSON]) throws -> GeometryCoreOutput
    /// Loads a model for the 3D view: `aero_geometry_render_mesh` and `aero_geometry_defect_edges` copied out, the
    /// surface kept by the core for ray casts (`Documentation/reports/app-viewport.md`, section 3).
    func viewMeshes(file: URL) throws -> ViewMeshes
    /// `aero_case_placement_matrix`: 16 numbers, column-major, file coordinates to wind axes in metres.
    func placementMatrix(caseJSON: Data) throws -> [Double]
    /// `aero_case_mesh_to_wind_matrix`: 16 numbers, column-major, W from a kept mesh's frame to wind axes (D-032): the
    /// identity without a rotation, and for a mesh made before D-032 with its rotation applied. `meshDirectory` nil:
    /// the case's own W.
    func meshToWindMatrix(caseJSON: Data, meshDirectory: URL?) throws -> [Double]
    /// `aero_volume_mesh_open` and `aero_volume_mesh_boundary` with the marker `wall`: a kept mesh's wall as triangles,
    /// copied out. The mesh is in metres and wind axes, like the domain box (`app-meshing.md`, section 4.5).
    func meshWall(meshFile: URL) throws -> RenderMeshData
    /// `aero_results_open`, `aero_results_info_json` and `aero_results_surface` on a run's folder: the info unparsed,
    /// the wall (wind axes, metres) copied out with every field and the core's minimum and maximum of each, the wall
    /// kept by the core for ray casts; the results handle released at once (`app-results.md`, section 3.2).
    func resultsSurface(runDirectory: URL) throws -> ResultsSurfaceOutput
    /// `aero_results_integrate_forces_json` with a case (the run's snapshot) on its own open of the run's results,
    /// released at once (`app-results.md`, section 13.2): unparsed.
    func integrateForces(runDirectory: URL, caseJSON: Data) throws -> Data
}

/// A case's JSON with its ID, as stored in the project.
public struct CaseJSON: Sendable, Equatable {
    public var id: String
    public var json: Data
    public init(id: String, json: Data) {
        self.id = id
        self.json = json
    }
}

/// Bounds after placement (xmin, xmax, ymin, ymax, zmin, zmax; wind axes, metres), or the core's error.
public struct PlacedBounds: Sendable, Equatable {
    public var bounds: [Double]?
    public var failure: String?
    public init(bounds: [Double]? = nil, failure: String? = nil) {
        self.bounds = bounds
        self.failure = failure
    }

    /// The extents along X, Y and Z.
    public var size: [Double]? {
        guard let b = bounds, b.count == 6 else { return nil }
        return [b[1] - b[0], b[3] - b[2], b[5] - b[4]]
    }
}

/// What one `checkGeometry` call returns, unparsed except for the placed bounds.
public struct GeometryCoreOutput: Sendable, Equatable {
    public var info: Data
    public var validation: Data
    /// By case ID.
    public var placed: [String: PlacedBounds]
    /// By case ID: the domain the core builds around the placed model.
    public var domains: [String: DomainOutput]
    public init(info: Data, validation: Data, placed: [String: PlacedBounds], domains: [String: DomainOutput] = [:]) {
        self.info = info
        self.validation = validation
        self.placed = placed
        self.domains = domains
    }
}

/// `aero_domain_json` (unparsed) and the box's edges from `aero_domain_render_mesh` for one case, or the core's error;
/// and `aero_meshing_estimate_json` (unparsed) or its own error, which never takes the domain with it (advisor,
/// session 20: a refused estimate must not cost the box or the auto reference values of D-025).
public struct DomainOutput: Sendable, Equatable {
    public var report: Data?
    public var box: RenderMeshData?
    public var failure: String?
    public var estimate: Data?
    public var estimateFailure: String?
    public init(report: Data? = nil, box: RenderMeshData? = nil, failure: String? = nil, estimate: Data? = nil,
                estimateFailure: String? = nil) {
        self.report = report
        self.box = box
        self.failure = failure
        self.estimate = estimate
        self.estimateFailure = estimateFailure
    }
}
