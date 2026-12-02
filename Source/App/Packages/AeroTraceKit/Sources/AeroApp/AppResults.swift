import AeroModel
import AeroServices
import Foundation
import simd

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
    /// Whether any value is finite (the core reports 0 and 0 for a field without one, never a range to use).
    public let hasFiniteValue: Bool

    public init(id: String, values: [Float], minimum: Double, maximum: Double) {
        self.id = id
        self.values = values
        self.minimum = minimum
        self.maximum = maximum
        hasFiniteValue = values.contains(where: \.isFinite)
    }

    public var automaticRange: ColorRange { .automatic(minimum: minimum, maximum: maximum) }
}

/// A render mesh of a run's volume (a slice, streamlines) as the core gave it, in wind axes (section 12.3).
public final class SceneMesh: Sendable {
    public enum Primitive: Sendable { case triangles, lines }

    public let mesh: RenderMeshData
    public let primitive: Primitive
    /// Every field of the mesh, in the core's order, with the core's minimum and maximum.
    public let fields: [ResultsField]
    /// The core's ray cast on this mesh (triangles only).
    public let raycaster: (any SurfaceRaycaster)?

    public init(mesh: RenderMeshData, primitive: Primitive, fields: [ResultsField], raycaster: (any SurfaceRaycaster)?) {
        self.mesh = mesh
        self.primitive = primitive
        self.fields = fields
        self.raycaster = raycaster
    }

    public func field(_ id: String) -> ResultsField? { fields.first { $0.id == id } }
    /// A plane that misses the volume gives an empty mesh (fact 12.1.1).
    public var isEmpty: Bool { mesh.vertexCount == 0 || mesh.indices.isEmpty }
}

/// The core's calls on a run's volume through the handle kept while the run is shown (section 12.2, item 1). One call
/// at a time per handle: implementations serialise.
public protocol ResultsVolume: Sendable {
    /// `aero_results_slice`: the plane's cut with every volume field.
    func slice(origin: SIMD3<Double>, normal: SIMD3<Double>) throws -> SceneMesh
    /// `aero_results_probe_json` at a point (wind axes), unparsed.
    func probe(point: SIMD3<Double>) throws -> Data
    /// `aero_results_streamlines` with `options_json` (nil: the core's default seeds and direction): line segments.
    func streamlines(optionsJSON: String?) throws -> SceneMesh
}

/// Streamlines as asked for (section 12.2, item 6): the core's default seeds, in a direction.
public struct StreamlineSettings: Equatable, Sendable {
    public enum Direction: String, CaseIterable, Identifiable, Sendable {
        case both, forward, backward
        public var id: String { rawValue }
        public var title: String { rawValue.capitalized }
    }

    public var direction: Direction

    public init(direction: Direction = .both) { self.direction = direction }

    /// The core's options: only the direction; the seeds stay the core's default (advisor: one definition of it).
    public var optionsJSON: String { #"{"direction":"\#(direction.rawValue)"}"# }
}

public enum StreamlineState: Sendable {
    case off
    case loading(StreamlineSettings)
    case loaded(StreamlineSettings, SceneMesh)
    case failed(StreamlineSettings, String)

    public var settings: StreamlineSettings? {
        switch self {
        case .off: return nil
        case .loading(let s), .loaded(let s, _), .failed(let s, _): return s
        }
    }

    public var mesh: SceneMesh? {
        if case .loaded(_, let mesh) = self, !mesh.isEmpty { return mesh }
        return nil
    }
}

/// What the probe shows (section 12.2, item 5): the point, where it came from, the core's probe, and at a wall click
/// the wall's own value of the scene's field from the core's ray-cast weights.
public struct ProbeOutcome: Equatable, Sendable {
    public enum Source: String, Sendable { case wall, slice, typed }

    public var point: SIMD3<Double>
    public var source: Source
    public var result: ProbeResult
    public var wallValue: Double?
    public var wallFieldID: String?
}

public enum ProbeState: Sendable {
    case none
    case loading(SIMD3<Double>)
    case loaded(ProbeOutcome)
    case failed(String)

    public var point: SIMD3<Double>? {
        switch self {
        case .loading(let p): return p
        case .loaded(let o): return o.point
        case .none, .failed: return nil
        }
    }
}

/// A slice's plane as asked for.
public struct SliceSettings: Equatable, Sendable {
    public var axis: SliceAxis
    public var position: Double

    public init(axis: SliceAxis, position: Double) {
        self.axis = axis
        self.position = position
    }
}

public enum SliceState: Sendable {
    case off
    case loading(SliceSettings)
    case loaded(SliceSettings, SceneMesh)
    case failed(SliceSettings, String)

    public var settings: SliceSettings? {
        switch self {
        case .off: return nil
        case .loading(let s), .loaded(let s, _), .failed(let s, _): return s
        }
    }

    /// The slice shown, when it has triangles.
    public var mesh: SceneMesh? {
        if case .loaded(_, let mesh) = self, !mesh.isEmpty { return mesh }
        return nil
    }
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
    /// The open results handle (P10): kept with the document when the run has a volume.
    public var volume: (any ResultsVolume)?

    public init(info: Data, surface: RenderMeshData, fields: [ResultsField], raycaster: (any SurfaceRaycaster)?,
                volume: (any ResultsVolume)? = nil) {
        self.info = info
        self.surface = surface
        self.fields = fields
        self.raycaster = raycaster
        self.volume = volume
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
    /// The open handle for slices, streamlines and the probe; nil for a run without a volume (section 12.2, item 1).
    public let volume: (any ResultsVolume)?
    /// The time the open took, in seconds.
    public let openSeconds: Double

    init(ref: RunRef, folder: URL, record: RunRecord, status: SolverStatus?, labels: [RunLabels.Line], info: ResultsInfo,
         surface: RenderMeshData, fields: [ResultsField], raycaster: (any SurfaceRaycaster)?,
         volume: (any ResultsVolume)?, openSeconds: Double) {
        self.ref = ref
        self.folder = folder
        self.record = record
        self.status = status
        self.labels = labels
        self.info = info
        self.surface = surface
        self.fields = fields
        self.raycaster = raycaster
        self.volume = volume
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
                               volume: info.hasVolume ? output.volume : nil, openSeconds: Date().timeIntervalSince(started))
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
            // Any field the run reports stays chosen, a volume-only one too (advisor, P10).
            if resultsFieldID.flatMap(document.info.field) == nil { resultsFieldID = document.defaultFieldID }
            log.log(.info, "results", "\(ref.caseID)/\(ref.runID) opened: \(document.surface.vertexCount) wall vertices, "
                    + "\(document.fields.count) fields, " + String(format: "%.2f s", document.openSeconds))
        case .failed(_, let why):
            log.log(.warning, "results", "\(ref.caseID)/\(ref.runID): \(why)")
        case .none, .loading:
            break
        }
        // A probe belongs to its run. The plane stays when another run is opened (two runs compare on one slice); a run
        // that failed has none.
        probeToken += 1
        resultsProbe = .none
        if case .loaded = outcome, let settings = resultsSlice.settings {
            await showSlice(settings)
        } else if case .failed = outcome {
            sliceToken += 1
            resultsSlice = .off
        }
        if case .loaded = outcome, let settings = resultsStreamlines.settings {
            await showStreamlines(settings)
        } else if case .failed = outcome {
            streamlineToken += 1
            resultsStreamlines = .off
        }
    }

    /// Clears the shown run when it has left the project (called after every refresh) or the project closed.
    func reconcileResults() {
        guard let ref = results.ref else { return }
        if project == nil || !resultsRuns.contains(where: { $0.ref == ref && $0.openable }) {
            resultsToken += 1
            results = .none
            sliceToken += 1
            resultsSlice = .off
            probeToken += 1
            resultsProbe = .none
            streamlineToken += 1
            resultsStreamlines = .off
        }
    }

    /// Shows the core's streamlines for `settings`, or none (nil): off the main actor on the kept handle; a newer
    /// request drops an older result (section 12.2, item 6).
    public func showStreamlines(_ settings: StreamlineSettings?) async {
        streamlineToken += 1
        let token = streamlineToken
        guard let settings else {
            resultsStreamlines = .off
            return
        }
        guard let document = results.document else { return }
        guard let volume = document.volume else {
            resultsStreamlines = .failed(settings, "This run has no volume solution (flow.vtu), so it has no streamlines.")
            return
        }
        resultsStreamlines = .loading(settings)
        let options = settings.optionsJSON
        let outcome: StreamlineState
        do {
            outcome = .loaded(settings, try await Task.detached { try volume.streamlines(optionsJSON: options) }.value)
        } catch {
            outcome = .failed(settings, "The core could not trace the streamlines: " + Self.describe(error))
        }
        guard token == streamlineToken, results.document === document else { return }
        resultsStreamlines = outcome
    }

    // MARK: the point probe (section 12.2, item 5)

    /// A click: the camera's ray in wind axes (results need no placement) at the wall and the slice with the core's ray
    /// cast on each; the nearer hit is probed. Not the Geometry view's `pick`.
    public func probeResultsRay(origin: SIMD3<Double>, direction: SIMD3<Double>) async {
        guard let document = results.document, simd_length(direction) > 0 else { return }
        let d = simd_normalize(direction)
        let wall = document.raycaster, slice = resultsSlice.mesh?.raycaster
        let hits = await Task.detached { () -> (SurfaceHit?, SurfaceHit?) in
            ((try? wall?.hit(origin: origin, direction: d)) ?? nil, (try? slice?.hit(origin: origin, direction: d)) ?? nil)
        }.value
        guard results.document === document else { return }
        let wallHit = hits.0, sliceHit = hits.1
        if let s = sliceHit, wallHit.map({ s.distance < $0.distance }) ?? true {
            await probeResults(at: origin + d * s.distance, source: .slice)
        } else if let w = wallHit {
            let id = resultsFieldID
            await probeResults(at: origin + d * w.distance, source: .wall,
                               wallValue: id.flatMap(document.field).flatMap { w.interpolate($0.values) }, wallFieldID: id)
        } else {
            probeToken += 1
            resultsProbe = .failed("No wall or slice under the pointer.")
        }
    }

    /// Probes a point (wind axes) on the shown run's kept handle, off the main actor; a newer probe drops an older one.
    public func probeResults(at point: SIMD3<Double>, source: ProbeOutcome.Source = .typed, wallValue: Double? = nil,
                             wallFieldID: String? = nil) async {
        probeToken += 1
        let token = probeToken
        guard let document = results.document else { return }
        guard let volume = document.volume else {
            resultsProbe = .failed("This run has no volume solution (flow.vtu), so it cannot be probed.")
            return
        }
        resultsProbe = .loading(point)
        let outcome: ProbeState
        do {
            let data = try await Task.detached { try volume.probe(point: point) }.value
            outcome = .loaded(ProbeOutcome(point: point, source: source, result: try ProbeResult.parse(data),
                                           wallValue: wallValue, wallFieldID: wallFieldID))
        } catch {
            outcome = .failed("The core could not probe the point: " + Self.describe(error))
        }
        guard token == probeToken, results.document === document else { return }
        resultsProbe = outcome
    }

    // MARK: slices and the scene's colouring (section 12.2, items 2-3)

    /// Shows the slice for `settings`, or none (nil): made off the main actor on the shown run's kept handle; a newer
    /// request drops an older result.
    public func showSlice(_ settings: SliceSettings?) async {
        sliceToken += 1
        let token = sliceToken
        guard let settings else {
            resultsSlice = .off
            return
        }
        guard let document = results.document else { return }
        guard let volume = document.volume else {
            resultsSlice = .failed(settings, "This run has no volume solution (flow.vtu), so it has no slices.")
            return
        }
        resultsSlice = .loading(settings)
        let origin = settings.axis.origin(position: settings.position, wallBounds: document.surface.bounds)
        let normal = settings.axis.normal
        let outcome: SliceState
        do {
            outcome = .loaded(settings, try await Task.detached { try volume.slice(origin: origin, normal: normal) }.value)
        } catch {
            outcome = .failed(settings, "The core could not make the slice: " + Self.describe(error))
        }
        guard token == sliceToken, results.document === document else { return }
        resultsSlice = outcome
    }

    /// The shown objects that carry a field: "wall", "slice" (for the legend).
    public func resultsSceneCarriers(_ id: String) -> [String] {
        var carriers: [String] = []
        if results.document?.field(id) != nil { carriers.append("wall") }
        if resultsSlice.mesh?.field(id) != nil { carriers.append("slice") }
        if resultsStreamlines.mesh?.field(id) != nil { carriers.append("streamlines") }
        return carriers
    }

    /// The range the scene is coloured with (section 12.2, item 2): the manual one when set; else the wall's own minimum
    /// and maximum while only the wall carries the field, and the union of the core's minimum and maximum over the shown
    /// objects that carry it otherwise (it moves with the slice); nil when no shown object carries it.
    public func resultsSceneRange(_ id: String) -> ColorRange? {
        if let manual = resultsManualRanges[id] { return manual }
        let fields = [results.document?.field(id), resultsSlice.mesh?.field(id), resultsStreamlines.mesh?.field(id)]
            .compactMap { $0 }
        guard !fields.isEmpty else { return nil }
        let finite = fields.filter(\.hasFiniteValue)
        guard let first = finite.first else { return fields[0].automaticRange }
        return .automatic(minimum: finite.map(\.minimum).min() ?? first.minimum,
                          maximum: finite.map(\.maximum).max() ?? first.maximum)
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
