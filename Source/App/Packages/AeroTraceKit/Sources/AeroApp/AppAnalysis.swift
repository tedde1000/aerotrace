import AeroModel
import AeroServices
import Foundation

// The Analysis section's model (`Documentation/reports/app-results.md`, section 13; P11 step c): a run read from its
// folder by its own small loader, each part with its own failure, so failed and interrupted runs keep their history even
// when their result files are missing (advisor). Nothing is rerun or written.

/// A run as the Analysis section shows it.
public final class AnalysisDocument: Sendable {
    public let ref: RunRef
    public let record: RunRecord
    public let status: SolverStatus?
    /// `RunLabels`' lines and the provenance line, as the Results section shows them.
    public let labels: [RunLabels.Line]
    public let dragReliable: Bool
    /// SU2's forces: `forces.json`, else the core's `aero_solver_forces_json` once.
    public let forces: SolverForces?
    public let forcesFailure: String?
    /// The core's own integration over the wall (`aero_results_integrate_forces_json` with the run's snapshot).
    public let integration: SolverForces?
    public let integrationFailure: String?
    /// The saved convergence history from row 0.
    public let history: SolverHistory?
    public let historyFailure: String?

    init(ref: RunRef, record: RunRecord, status: SolverStatus?, labels: [RunLabels.Line], dragReliable: Bool,
         forces: SolverForces?, forcesFailure: String?, integration: SolverForces?, integrationFailure: String?,
         history: SolverHistory?, historyFailure: String?) {
        self.ref = ref
        self.record = record
        self.status = status
        self.labels = labels
        self.dragReliable = dragReliable
        self.forces = forces
        self.forcesFailure = forcesFailure
        self.integration = integration
        self.integrationFailure = integrationFailure
        self.history = history
        self.historyFailure = historyFailure
    }

    public var comparison: ForcesComparison {
        ForcesComparison(solver: forces, core: integration, dragReliable: dragReliable)
    }

    /// Reads a run folder (section 13.2, item 2). Off the main actor. Throws only when `run.json` cannot be read.
    public static func load(ref: RunRef, folder: URL, core: CoreAccess) throws -> AnalysisDocument {
        let record: RunRecord
        do { record = try RunRecord.read(in: folder) } catch {
            throw ResultsError(message: "Not a run of this app: its run.json could not be read.")
        }
        func data(_ name: String) -> Data? { try? Data(contentsOf: folder.appendingPathComponent(name)) }
        func describe(_ error: Error) -> String { (error as? LocalizedError)?.errorDescription ?? "\(error)" }
        let snapshot = data(RunRecord.snapshotFile)
        var status = data(RunRecord.statusFile).flatMap { try? SolverStatus.parse($0) }
        if status == nil, let snapshot {
            status = try? SolverStatus.parse(core.solverStatus(caseJSON: snapshot, runDirectory: folder))
        }
        var forces: SolverForces?, forcesFailure: String?
        if let file = data(RunRecord.forcesFile), let parsed = try? SolverForces.parse(file) {
            forces = parsed
        } else if let snapshot {
            do { forces = try SolverForces.parse(core.solverForces(caseJSON: snapshot, runDirectory: folder)) } catch {
                forcesFailure = "The core gave no forces for this run: " + describe(error)
            }
        } else {
            forcesFailure = "The run has neither forces.json nor case.snapshot.json."
        }
        let validation = data(RunRecord.validationFile).flatMap { try? CoreIssue.parse(validation: $0) } ?? []
        let made = RunLabels.make(record: record, status: status, forces: forces, validation: validation)
        var integration: SolverForces?, integrationFailure: String?
        if let snapshot {
            do { integration = try SolverForces.parse(core.integrateForces(runDirectory: folder, caseJSON: snapshot)) } catch {
                integrationFailure = "The core could not integrate the wall's forces: " + describe(error)
            }
        } else {
            integrationFailure = "The run has no case.snapshot.json, so the core cannot integrate its forces."
        }
        var history: SolverHistory?, historyFailure: String?
        do {
            var h = SolverHistory()
            try h.append(core.solverHistory(runDirectory: folder, fromRow: 0))
            history = h
        } catch {
            historyFailure = "The core could not read the convergence history: " + describe(error)
        }
        return AnalysisDocument(ref: ref, record: record, status: status,
                                labels: made.lines + [ResultsProvenance.line(record: record, status: status)],
                                dragReliable: made.dragReliable, forces: forces, forcesFailure: forcesFailure,
                                integration: integration, integrationFailure: integrationFailure, history: history,
                                historyFailure: historyFailure)
    }
}

public enum AnalysisState: Sendable {
    case none
    case loading(RunRef)
    case loaded(AnalysisDocument)
    case failed(RunRef, String)

    public var ref: RunRef? {
        switch self {
        case .none: return nil
        case .loading(let ref), .failed(let ref, _): return ref
        case .loaded(let document): return document.ref
        }
    }

    public var document: AnalysisDocument? {
        if case .loaded(let document) = self { return document }
        return nil
    }
}

extension AppModel {
    /// The run the Analysis section starts with: its own, else the one Results shows, else the newest.
    public var analysisDefaultRun: RunRef? { analysis.ref ?? results.ref ?? defaultResultsRun }

    /// Loads a run for the Analysis section off the main actor; the run shown or being loaded is not loaded again; an
    /// overtaken load, a project change or a close drops it. Only the Analysis section calls this, never a refresh.
    public func showAnalysis(_ ref: RunRef?) async {
        guard let ref else {
            analysisToken += 1
            analysis = .none
            return
        }
        switch analysis {
        case .loading(let current) where current == ref: return
        case .loaded(let document) where document.ref == ref: return
        default: break
        }
        guard let project else { return }
        analysisToken += 1
        let token = analysisToken
        guard resultsRuns.contains(where: { $0.ref == ref && $0.openable }) else {
            analysis = .failed(ref, "Not a run of this app: its run.json could not be read.")
            return
        }
        analysis = .loading(ref)
        let folder = project.caseDirectory(ref.caseID).appendingPathComponent("runs/\(ref.runID)")
        let core = self.core
        let outcome: AnalysisState
        do {
            outcome = .loaded(try await Task.detached { try AnalysisDocument.load(ref: ref, folder: folder, core: core) }.value)
        } catch {
            outcome = .failed(ref, Self.describe(error))
        }
        guard token == analysisToken, self.project?.url == project.url else { return }
        analysis = outcome
    }

    /// Clears the analysed run when it has left the project (after every refresh) or the project closed.
    func reconcileAnalysis() {
        guard let ref = analysis.ref else { return }
        if project == nil || !resultsRuns.contains(where: { $0.ref == ref && $0.openable }) {
            analysisToken += 1
            analysis = .none
        }
    }
}
