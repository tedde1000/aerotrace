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
        return CaseValidation(ok: ok, errors: (object["errors"] as? NSNumber)?.intValue ?? 0,
                              warnings: (object["warnings"] as? NSNumber)?.intValue ?? 0, issues: issues, failure: nil,
                              geometryErrors: geometryErrors)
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
    public var id: String { entry.id }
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
