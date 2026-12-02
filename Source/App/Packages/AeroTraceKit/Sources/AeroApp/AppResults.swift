import AeroModel
import AeroServices
import Foundation

// The Results section's model (`Documentation/reports/app-results.md`, sections 3.1-3.3; P9 step c): a run of the open
// project opened through the core, the labels that say what it can be trusted for (D-014), the field, colour map and
// range of the colouring. The state is stored in `AppModel`; the logic is here.

/// One field of a run's wall as the core gave it: the value at every vertex and the core's minimum and maximum over
/// the finite ones (`aero_field_view`), the automatic range of a colouring (fact 2: never the info's range).
public struct ResultsField: Equatable, Sendable {
    public var id: String
    public var values: [Float]
    public var minimum: Double
    public var maximum: Double

    public init(id: String, values: [Float], minimum: Double, maximum: Double) {
        self.id = id
        self.values = values
        self.minimum = minimum
        self.maximum = maximum
    }

    public var automaticRange: ColorRange { .automatic(minimum: minimum, maximum: maximum) }
}

/// What `CoreAccess.resultsSurface` returns.
public struct ResultsSurfaceOutput: Sendable {
    /// `aero_results_info_json`, unparsed.
    public var info: Data
    /// The wall in wind axes, metres (fact 3).
    public var surface: RenderMeshData
    /// Every field of the wall's render mesh, in the core's order.
    public var fields: [ResultsField]
    /// The wall kept by the core for ray casts.
    public var raycaster: (any SurfaceRaycaster)?

    public init(info: Data, surface: RenderMeshData, fields: [ResultsField], raycaster: (any SurfaceRaycaster)?) {
        self.info = info
        self.surface = surface
        self.fields = fields
        self.raycaster = raycaster
    }
}

/// A run of the open project: its case and its folder's name.
public struct RunRef: Hashable, Sendable {
    public var caseID: String
    public var runID: String

    public init(caseID: String, runID: String) {
        self.caseID = caseID
        self.runID = runID
    }
}

struct ResultsError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// A run's results as the Results section shows them.
public final class ResultsDocument: Sendable {
    public let ref: RunRef
    public let folder: URL
    public let record: RunRecord
    /// From `status.json`, or the core's status at open when that file is missing (section 3.2, step 2).
    public let status: SolverStatus?
    /// `RunLabels`' lines built with that status, then the provenance line (steps 2-3).
    public let labels: [RunLabels.Line]
    public let info: ResultsInfo
    public let surface: RenderMeshData
    /// The info's surface fields, in its order, each with the core's values on the wall.
    public let fields: [ResultsField]
    public let raycaster: (any SurfaceRaycaster)?
    /// The time the open took, in seconds.
    public let openSeconds: Double

    init(ref: RunRef, folder: URL, record: RunRecord, status: SolverStatus?, labels: [RunLabels.Line], info: ResultsInfo,
         surface: RenderMeshData, fields: [ResultsField], raycaster: (any SurfaceRaycaster)?, openSeconds: Double) {
        self.ref = ref
        self.folder = folder
        self.record = record
        self.status = status
        self.labels = labels
        self.info = info
        self.surface = surface
        self.fields = fields
        self.raycaster = raycaster
        self.openSeconds = openSeconds
    }

    public func field(_ id: String) -> ResultsField? { fields.first { $0.id == id } }

    /// The field the section starts with: the pressure coefficient when the wall has it, else the first.
    public var defaultFieldID: String? { field("pressureCoefficient")?.id ?? fields.first?.id }

    /// Reads a run folder (section 3.2): `run.json`, the verdict, the labels, then the core's results. Off the main actor.
    public static func open(ref: RunRef, folder: URL, core: CoreAccess) throws -> ResultsDocument {
        let started = Date()
        let record: RunRecord
        do { record = try RunRecord.read(in: folder) } catch {
            throw ResultsError(message: "Not a run of this app: its run.json could not be read.")
        }
        func data(_ name: String) -> Data? { try? Data(contentsOf: folder.appendingPathComponent(name)) }
        var status = data(RunRecord.statusFile).flatMap { try? SolverStatus.parse($0) }
        if status == nil, let snapshot = data(RunRecord.snapshotFile) {
            status = try? SolverStatus.parse(core.solverStatus(caseJSON: snapshot, runDirectory: folder))
        }
        let forces = data(RunRecord.forcesFile).flatMap { try? SolverForces.parse($0) }
        let validation = data(RunRecord.validationFile).flatMap { try? CoreIssue.parse(validation: $0) } ?? []
        var labels = RunLabels.make(record: record, status: status, forces: forces, validation: validation).lines
        labels.append(ResultsProvenance.line(record: record, status: status))

        let output = try core.resultsSurface(runDirectory: folder)
        let info = try ResultsInfo.parse(output.info)
        let vertices = output.surface.vertexCount
        var byID: [String: ResultsField] = [:]
        for field in output.fields where byID[field.id] == nil { byID[field.id] = field }
        let fields = try info.surfaceFields.map { described -> ResultsField in
            guard let field = byID[described.id] else {
                throw ResultsError(message: "The core's wall has no values for \(described.id).")
            }
            guard field.values.count == vertices else {
                throw ResultsError(message: "\(described.id) has \(field.values.count) values for \(vertices) vertices.")
            }
            return field
        }
        return ResultsDocument(ref: ref, folder: folder, record: record, status: status, labels: labels, info: info,
                               surface: output.surface, fields: fields, raycaster: output.raycaster,
                               openSeconds: Date().timeIntervalSince(started))
    }
}

public enum ResultsState: Sendable {
    case none
    case loading(RunRef)
    case loaded(ResultsDocument)
    case failed(RunRef, String)

    public var ref: RunRef? {
        switch self {
        case .none: return nil
        case .loading(let ref), .failed(let ref, _): return ref
        case .loaded(let document): return document.ref
        }
    }

    public var document: ResultsDocument? {
        if case .loaded(let document) = self { return document }
        return nil
    }
}

/// One entry of the Results section's run picker.
public struct ResultsRunItem: Identifiable, Equatable, Sendable {
    public var ref: RunRef
    public var caseName: String
    public var entry: RunEntry
    public var id: String { ref.caseID + "/" + ref.runID }
    /// Only runs of this app (a readable `run.json`) can be opened (section 3.1).
    public var openable: Bool { entry.record != nil }
}

extension AppModel {
    /// The open project's runs, every case's, newest first (run IDs begin with their UTC start time); folders without
    /// a readable `run.json` come last.
    public var resultsRuns: [ResultsRunItem] {
        let items = cases.flatMap { summary in
            summary.runEntries.map { ResultsRunItem(ref: RunRef(caseID: summary.id, runID: $0.id), caseName: summary.entry.name,
                                                    entry: $0) }
        }
        return items.sorted { a, b in
            if a.openable != b.openable { return a.openable }
            return a.ref.runID > b.ref.runID
        }
    }

    /// The newest run that can be opened.
    public var defaultResultsRun: RunRef? { resultsRuns.first { $0.openable }?.ref }

    /// Opens the shown run again, or the newest one when none is shown (the Results section's task).
    public func showResults() async {
        await openResults(results.ref ?? defaultResultsRun)
    }

    /// Opens a run's results off the main actor (section 3.2). The run shown or being opened is not opened again; an
    /// open overtaken by another selection, a project change or a close is dropped.
    public func openResults(_ ref: RunRef?) async {
        guard let ref else {
            resultsToken += 1
            results = .none
            return
        }
        switch results {
        case .loading(let current) where current == ref: return
        case .loaded(let document) where document.ref == ref: return
        default: break
        }
        guard let project else { return }
        resultsToken += 1
        let token = resultsToken
        guard resultsRuns.contains(where: { $0.ref == ref && $0.openable }) else {
            results = .failed(ref, "Not a run of this app: its run.json could not be read.")
            return
        }
        results = .loading(ref)
        let folder = project.caseDirectory(ref.caseID).appendingPathComponent("runs/\(ref.runID)")
        let core = self.core
        let outcome: ResultsState
        do {
            outcome = .loaded(try await Task.detached { try ResultsDocument.open(ref: ref, folder: folder, core: core) }.value)
        } catch {
            outcome = .failed(ref, "The core could not open the run's results: " + Self.describe(error))
        }
        guard token == resultsToken, self.project?.url == project.url else { return }
        results = outcome
        switch outcome {
        case .loaded(let document):
            if resultsFieldID.flatMap(document.field) == nil { resultsFieldID = document.defaultFieldID }
            log.log(.info, "results", "\(ref.caseID)/\(ref.runID) opened: \(document.surface.vertexCount) wall vertices, "
                    + "\(document.fields.count) fields, " + String(format: "%.2f s", document.openSeconds))
        case .failed(_, let why):
            log.log(.warning, "results", "\(ref.caseID)/\(ref.runID): \(why)")
        case .none, .loading:
            break
        }
    }

    /// Clears the shown run when it has left the project (called after every refresh) or the project closed.
    func reconcileResults() {
        guard let ref = results.ref else { return }
        if project == nil || !resultsRuns.contains(where: { $0.ref == ref && $0.openable }) {
            resultsToken += 1
            results = .none
        }
    }

    /// The field of the shown run the surface is coloured by.
    public var resultsShownField: ResultsField? {
        guard let document = results.document, let id = resultsFieldID else { return nil }
        return document.field(id)
    }

    public func selectResultsField(_ id: String) { resultsFieldID = id }

    /// The range a field is coloured with: the manual one when set, else the core's minimum and maximum on the wall.
    public func resultsRange(_ field: ResultsField) -> ColorRange {
        resultsManualRanges[field.id] ?? field.automaticRange
    }

    public func resultsRangeIsManual(_ id: String) -> Bool { resultsManualRanges[id] != nil }

    /// Sets a field's manual range; returns why not (the previous range stays).
    @discardableResult
    public func setResultsManualRange(_ id: String, from: Double?, to: Double?) -> String? {
        do {
            resultsManualRanges[id] = try ColorRange.manual(from: from, to: to)
            return nil
        } catch {
            return Self.describe(error)
        }
    }

    public func setResultsAutomaticRange(_ id: String) { resultsManualRanges[id] = nil }
}
