import AeroModel
import AeroServices
import Foundation

/// The sidebar's sections (`Documentation/reports/app-shell.md`, section 9).
public enum AppSection: String, CaseIterable, Identifiable, Sendable {
    case home, projects, geometry, simulation, results, analysis, settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .home: return "Home"
        case .projects: return "Projects"
        case .geometry: return "Geometry"
        case .simulation: return "Simulation"
        case .results: return "Results"
        case .analysis: return "Analysis"
        case .settings: return "Settings"
        }
    }

    public var systemImage: String {
        switch self {
        case .home: return "house"
        case .projects: return "folder"
        case .geometry: return "cube"
        case .simulation: return "wind"
        case .results: return "chart.xyaxis.line"
        case .analysis: return "function"
        case .settings: return "gearshape"
        }
    }

    /// Sections that show the open project's content.
    public var needsProject: Bool { [.geometry, .simulation, .results, .analysis].contains(self) }
}

/// The core's verdict on a case (`aero_case_validate_json`), or why it could not be had.
public struct CaseValidation: Equatable, Sendable {
    public var ok: Bool
    public var errors: Int
    public var warnings: Int
    /// "severity path: message", as the core reports them.
    public var issues: [String]
    public var failure: String?
    /// The messages of errors at paths starting with `case.geometry` (app-geometry.md, section 5, rule 7).
    public var geometryErrors: [String] = []
    /// Every issue with its path, for the groups of the Simulation section (app-domain.md, section 4).
    public var pathIssues: [PathIssue] = []

    public struct PathIssue: Equatable, Sendable {
        public var severity: String
        public var path: String
        public var message: String
    }

    /// The messages of errors at paths starting with `prefix`.
    public func errors(at prefix: String) -> [String] {
        pathIssues.filter { $0.severity == "error" && $0.path.hasPrefix(prefix) }.map(\.message)
    }

    /// Warnings and notes at paths starting with `prefix`.
    public func notices(at prefix: String) -> [PathIssue] {
        pathIssues.filter { $0.severity != "error" && $0.path.hasPrefix(prefix) }
    }

    public static func parse(_ data: Data) -> CaseValidation {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ok = object["ok"] as? Bool else {
            return CaseValidation(ok: false, errors: 0, warnings: 0, issues: [],
                                  failure: "The core's validation could not be read.")
        }
        let items = object["issues"] as? [[String: Any]] ?? []
        let issues = items.map { issue in
            let severity = issue["severity"] as? String ?? "?"
            let path = issue["path"] as? String ?? ""
            let message = issue["message"] as? String ?? ""
            return "\(severity) \(path): \(message)"
        }
        let geometryErrors = items.filter {
            ($0["severity"] as? String) == "error" && (($0["path"] as? String) ?? "").hasPrefix("case.geometry")
        }.map { ($0["message"] as? String) ?? "" }
        let pathIssues = items.map { issue in
            PathIssue(severity: issue["severity"] as? String ?? "?", path: issue["path"] as? String ?? "",
                      message: issue["message"] as? String ?? "")
        }
        return CaseValidation(ok: ok, errors: (object["errors"] as? NSNumber)?.intValue ?? 0,
                              warnings: (object["warnings"] as? NSNumber)?.intValue ?? 0, issues: issues, failure: nil,
                              geometryErrors: geometryErrors, pathIssues: pathIssues)
    }
}

/// The core's check of one model (app-geometry.md, section 4).
public enum ModelCheckState: Equatable, Sendable {
    case checking
    case checked(GeometryCheck)
    /// The core could not load the file, or its report could not be read.
    case failed(String)
}

public struct ModelItem: Identifiable, Equatable, Sendable {
    public var file: ModelFile
    public var state: ModelCheckState
    /// Placed bounds by case ID, for the cases that use this model.
    public var placed: [String: PlacedBounds]
    /// The core's domain by case ID, for the cases that use this model (app-domain.md, section 4).
    public var domains: [String: CaseDomainState] = [:]
    public var id: String { file.relativePath }
}

public struct CaseSummary: Identifiable, Equatable, Sendable {
    public var entry: CaseEntry
    public var missing: Bool
    /// Why an existing case.json could not be read (an access refusal is not "missing").
    public var readError: String?
    public var validation: CaseValidation?
    public var meshes: [KeptMesh]
    /// Run folders found under `runs/` (M5 writes them).
    public var runs: [String]
    /// The case's geometry section as the core reads it, or why it could not be had.
    public var geometry: CaseGeometry? = nil
    public var geometryFailure: String? = nil
    /// The core's placement matrix for the case (column-major), or why there is none.
    public var placement: [Double]? = nil
    public var placementFailure: String? = nil
    /// The case's domain and reference sections as the core reads them (app-domain.md, section 3).
    public var domain: CaseDomain? = nil
    public var reference: CaseReference? = nil
    /// The case's mesh section as the core reads it: presets resolved, every key present (app-meshing.md, 4.1).
    public var mesh: CaseMeshSettings? = nil
    /// The Flow, Fluid and Solver keys as the core reads them, and the core's derived values or why there are none
    /// (app-flow-solver.md, section 3.3).
    public var settings: CaseSettings? = nil
    public var conditions: FlowConditions? = nil
    public var conditionsFailure: String? = nil
    /// The case's runs, newest first, read from their `run.json`, `status.json`, `forces.json` (app-solving.md, 3.5).
    public var runEntries: [RunEntry] = []
    /// W for each kept mesh, by kept-mesh id (`aero_case_mesh_to_wind_matrix`, column-major): the mesh frame to wind
    /// axes, recomputed with the case (D-032). A kept mesh's wall is drawn with it, never baked into the cached wall,
    /// which a rotation edit keeps (same mesh, same key).
    public var meshToWind: [String: [Double]] = [:]
    public var id: String { entry.id }
}

/// The core's domain for one case: the parsed report and the box's edges, or why there is none; and the core's
/// meshing estimate, or why there is none, judged on its own (app-meshing.md, section 4.2).
public struct CaseDomainState: Equatable, Sendable {
    public var report: DomainReport?
    public var box: RenderMeshData?
    public var failure: String?
    public var estimate: MeshEstimate?
    public var estimateFailure: String?

    public init(report: DomainReport? = nil, box: RenderMeshData? = nil, failure: String? = nil,
                estimate: MeshEstimate? = nil, estimateFailure: String? = nil) {
        self.report = report
        self.box = box
        self.failure = failure
        self.estimate = estimate
        self.estimateFailure = estimateFailure
    }

    /// Parses the core's output; an unreadable report or estimate is a failure of that part only.
    public init(_ output: DomainOutput) {
        func describe(_ error: Error) -> String { (error as? LocalizedError)?.errorDescription ?? "\(error)" }
        self.init()
        if let failure = output.failure {
            self.failure = failure
        } else if let data = output.report {
            do {
                report = try DomainReport.parse(data)
                box = output.box
            } catch {
                failure = describe(error)
            }
        } else {
            failure = "The core gave no domain report."
        }
        if let data = output.estimate {
            do { estimate = try MeshEstimate.parse(data) } catch { estimateFailure = describe(error) }
        } else {
            estimateFailure = output.estimateFailure ?? "The core gave no estimate."
        }
    }
}

/// The groups of the Simulation section whose edits can be refused.
public enum CaseEditGroup: String, Sendable {
    case domain, reference, mesh, flow, fluid, solver
}

public struct FileItem: Identifiable, Equatable, Sendable {
    public var name: String
    /// `nil` when the size could not be read (never shown as 0).
    public var bytes: Int64?
    public var id: String { name }
}

public struct RecentEntry: Identifiable, Equatable, Sendable {
    public var url: URL
    public var exists: Bool
    public var id: String { url.path }
}

public struct RunItem: Identifiable, Equatable, Sendable {
    public var caseName: String
    public var caseID: String
    public var runID: String
    public var id: String { caseID + "/" + runID }
}

public struct AppAlert: Identifiable, Equatable, Sendable {
    public var title: String
    public var message: String
    public var id: String { title + "\n" + message }
}
