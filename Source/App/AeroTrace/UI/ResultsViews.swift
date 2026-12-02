import AeroApp
import AeroModel
import AppKit
import SwiftUI

/// The Results section (`Documentation/reports/app-results.md`, section 3.1): a run of the open project, what its
/// results can be trusted for (D-014), the field, colour map, range and shading, and the run's wall in the 3D view with
/// the legend beside it. Every colour comes from a field the core read from SU2's files.
struct ResultsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let runs = model.resultsRuns
        VStack(alignment: .leading, spacing: 8) {
            if runs.isEmpty {
                Text("No runs yet: run a case in the Simulation section.").foregroundStyle(.secondary)
                Spacer()
            } else {
                runPicker(runs)
                content
            }
        }
        .padding(12)
        .task(id: runs.map(\.id)) { await model.showResults() }
    }

    @ViewBuilder private func runPicker(_ runs: [ResultsRunItem]) -> some View {
        HStack {
            Picker("Run", selection: Binding(get: { model.results.ref ?? model.defaultResultsRun },
                                             set: { ref in Task { await model.openResults(ref) } })) {
                ForEach(runs.filter(\.openable)) { item in Text(title(item)).tag(Optional(item.ref)) }
            }
            .fixedSize()
            Spacer()
            if let ref = model.results.ref, let project = model.project {
                Button("Show in Finder") {
                    Actions.showInFinder(project.caseDirectory(ref.caseID).appendingPathComponent("runs/\(ref.runID)"))
                }
            }
        }
        let others = runs.filter { !$0.openable }
        if !others.isEmpty {
            Text("Not runs of this app (no readable run.json): " + others.map { "\($0.caseName)/\($0.ref.runID)" }
                .joined(separator: ", "))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func title(_ item: ResultsRunItem) -> String {
        guard let record = item.entry.record else { return "\(item.caseName): \(item.ref.runID)" }
        let when = record.started.formatted(date: .abbreviated, time: .shortened)
        let state = item.entry.status.map { $0.isConverged ? "converged" : $0.state } ?? "no verdict"
        return "\(item.caseName): \(when), \(record.outcome.rawValue), \(state)"
    }

    @ViewBuilder private var content: some View {
        switch model.results {
        case .none:
            Spacer()
        case .loading:
            ProgressView("Opening the run's results…")
            Spacer()
        case .failed(let ref, let why):
            if let entry = model.resultsRuns.first(where: { $0.ref == ref })?.entry {
                ForEach(Array((entry.labels?.lines ?? []).enumerated()), id: \.offset) { _, line in labelRow(line) }
            }
            Label(why, systemImage: "xmark.octagon").foregroundStyle(.red)
            Spacer()
        case .loaded(let document):
            ResultsDocumentView(document: document)
        }
    }

    private func labelRow(_ line: RunLabels.Line) -> some View {
        Label(line.text, systemImage: Fmt.icon(line.severity))
            .foregroundStyle(line.severity == "warning" ? Color.orange : Color.secondary)
            .font(.caption)
    }
}

/// One opened run: its labels, the controls, the view and the legend (sections 3.1 and 12.2).
private struct ResultsDocumentView: View {
    @Environment(AppModel.self) private var model
    let document: ResultsDocument
    @State private var controller = ViewportController()

    var body: some View {
        trust
        if let id = model.resultsFieldID, let described = document.info.field(id) {
            controls(described)
            SliceRow(document: document)
            StreamlineRow(document: document)
            ProbeRow(document: document)
            let range = model.resultsSceneRange(id)
            let slice = model.resultsSlice.mesh
            let lines = model.resultsStreamlines.mesh
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    Rectangle().fill(.background.secondary)
                    viewport(id, range: range, slice: slice, lines: lines)
                }
                .frame(minHeight: 220, idealHeight: 380)
                ResultsLegend(described: described, range: range, manual: model.resultsRangeIsManual(id), map: model.resultsMap,
                              colorings: colorings(id, range: range, objects: [slice, lines]),
                              carriers: model.resultsSceneCarriers(id), uncarried: uncarried(id, slice: slice, lines: lines))
                    .frame(width: 150)
            }
            if lines != nil {
                Text("Streamlines end at their last point inside the volume, up to half a cell short of the boundary (D-017).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Drag to orbit, shift-drag to pan, scroll or pinch to zoom.").font(.caption).foregroundStyle(.secondary)
        } else {
            Text("The core reports no field on this run.").foregroundStyle(.secondary)
            Spacer()
        }
    }

    /// The colourings of the shown objects that carry the field, for the legend's counts.
    private func colorings(_ id: String, range: ColorRange?, objects: [SceneMesh?]) -> [ScalarColoring] {
        guard let range else { return [] }
        return ([document.field(id)] + objects.map { $0?.field(id) }).compactMap { $0 }
            .map { ScalarColoring(values: $0.values, range: range) }
    }

    /// The shown objects drawn in the model colour because they do not carry the field.
    private func uncarried(_ id: String, slice: SceneMesh?, lines: SceneMesh?) -> [String] {
        var names: [String] = []
        if document.field(id) == nil { names.append("Wall") }
        if let slice, slice.field(id) == nil { names.append("Slice") }
        if let lines, lines.field(id) == nil { names.append("Streamlines") }
        return names
    }

    /// What the result can be trusted for: always visible (section 3.1, item 2).
    @ViewBuilder private var trust: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(document.labels.enumerated()), id: \.offset) { _, line in
                    Label(line.text, systemImage: Fmt.icon(line.severity))
                        .foregroundStyle(line.severity == "warning" ? Color.orange : Color.secondary)
                }
                ForEach(Array(document.info.issues.enumerated()), id: \.offset) { _, issue in
                    Label(issue.message, systemImage: Fmt.icon(issue.severity))
                        .foregroundStyle(issue.severity == "warning" || issue.severity == "error" ? Color.orange : Color.secondary)
                }
                if let f = document.info.freeStream {
                    Text("Free stream (the core): \(Fmt.number(f.speed)) m/s, \(Fmt.number(f.density)) kg/m^3, "
                         + "\(Fmt.number(f.temperature)) K, q \(Fmt.number(f.dynamicPressure)) Pa; \(document.info.physics)")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 120)
    }

    @ViewBuilder private func controls(_ described: ResultsInfo.Field) -> some View {
        @Bindable var model = model
        HStack(spacing: 12) {
            Picker("Colour by", selection: Binding(get: { described.id }, set: { model.selectResultsField($0) })) {
                ForEach(groups, id: \.title) { group in
                    Section(group.title) {
                        ForEach(group.fields) { f in Text("\(f.label) [\(f.unitText)]").tag(f.id) }
                    }
                }
            }
            .fixedSize()
            Picker("Colours", selection: $model.resultsMap) {
                ForEach(ColorMap.allCases) { map in Text(map.title).tag(map) }
            }
            .fixedSize()
            Toggle("Shading (changes the colours' lightness)", isOn: $model.resultsShading).toggleStyle(.checkbox)
            Spacer()
        }
        Text("\(described.definition) Values \(described.sourceText).").font(.caption).foregroundStyle(.secondary)
            .lineLimit(2).textSelection(.enabled)
        RangeRow(fieldID: described.id, automatic: model.resultsRangeIsManual(described.id) ? nil
                 : model.resultsSceneRange(described.id))
        HStack(spacing: 8) {
            Button("Fit") { controller.fit() }
            ForEach(ViewCamera.StandardView.allCases) { view in Button(view.title) { controller.show(view) } }
            Spacer()
        }
        .controlSize(.small)
    }

    /// Every field the core reports (the wall's and the volume's), grouped (section 12.2, item 2).
    private var groups: [(title: String, fields: [ResultsInfo.Field])] {
        var result: [(title: String, fields: [ResultsInfo.Field])] = []
        for f in document.info.fields {
            if let i = result.firstIndex(where: { $0.title == f.groupTitle }) { result[i].fields.append(f) }
            else { result.append((f.groupTitle, [f])) }
        }
        return result
    }

    @ViewBuilder private func viewport(_ id: String, range: ColorRange?, slice: SceneMesh?, lines: SceneMesh?) -> some View {
        switch ViewportRenderer.shared {
        case .failure(let error):
            Label("The 3D view needs Metal: \(error.localizedDescription)", systemImage: "xmark.octagon")
                .foregroundStyle(.red).padding()
        case .success:
            ResultsRepresentable(controller: controller, document: document, fieldID: id, range: range, slice: slice,
                                 lines: lines, map: model.resultsMap, shading: model.resultsShading, marker: model.resultsProbe.point) {
                origin, direction in Task { await model.probeResultsRay(origin: origin, direction: direction) }
            }
        }
    }
}

private struct ResultsRepresentable: NSViewRepresentable {
    let controller: ViewportController
    let document: ResultsDocument
    let fieldID: String
    let range: ColorRange?
    let slice: SceneMesh?
    let lines: SceneMesh?
    let map: ColorMap
    let shading: Bool
    let marker: SIMD3<Double>?
    /// A click (no drag): the camera's ray in wind axes, for the probe.
    let onPick: (SIMD3<Double>, SIMD3<Double>) -> Void

    func makeNSView(context: Context) -> ViewportMTKView { controller.makeView() }

    func updateNSView(_ view: ViewportMTKView, context: Context) {
        controller.onPick = onPick
        controller.updateResults(document: document, fieldID: fieldID, range: range, slice: slice, streamlines: lines,
                                 map: map, shading: shading, marker: marker)
    }
}

/// Streamlines (section 12.2, item 6): the core's default seeds (40 on a line a quarter body length upstream of the
/// wall), in a direction; hidden with the reason for a run without a volume.
private struct StreamlineRow: View {
    @Environment(AppModel.self) private var model
    let document: ResultsDocument

    var body: some View {
        if document.volume != nil {
            let settings = model.resultsStreamlines.settings
            HStack(spacing: 8) {
                Toggle("Streamlines (the core's 40 seeds upstream of the wall)", isOn: Binding(get: { settings != nil }, set: { on in
                    Task { await model.showStreamlines(on ? StreamlineSettings() : nil) }
                }))
                .toggleStyle(.checkbox)
                if let settings {
                    Picker("Direction", selection: Binding(get: { settings.direction }, set: { direction in
                        Task { await model.showStreamlines(StreamlineSettings(direction: direction)) }
                    })) {
                        ForEach(StreamlineSettings.Direction.allCases) { d in Text(d.title).tag(d) }
                    }
                    .fixedSize()
                }
                Spacer()
            }
            .font(.callout)
            switch model.resultsStreamlines {
            case .loading: ProgressView().controlSize(.small)
            case .failed(_, let why): Text(why).font(.caption).foregroundStyle(.red)
            default: EmptyView()
            }
        }
    }
}

/// The point probe (section 12.2, item 5): a typed point or a click on the wall or the slice; the core's values there.
private struct ProbeRow: View {
    @Environment(AppModel.self) private var model
    let document: ResultsDocument
    @State private var x = ""
    @State private var y = ""
    @State private var z = ""

    var body: some View {
        if document.volume != nil {
            HStack(spacing: 6) {
                Text("Probe").foregroundStyle(.secondary)
                TextField("X", text: $x).frame(width: 64)
                TextField("Y", text: $y).frame(width: 64)
                TextField("Z", text: $z).frame(width: 64)
                Text("m").foregroundStyle(.secondary)
                Button("Probe") {
                    guard let px = NumberEntry.parse(x), let py = NumberEntry.parse(y), let pz = NumberEntry.parse(z) else { return }
                    Task { await model.probeResults(at: SIMD3(px, py, pz)) }
                }
                Text("or click the wall or the slice").font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            .font(.callout)
            result
        }
    }

    @ViewBuilder private var result: some View {
        switch model.resultsProbe {
        case .none: EmptyView()
        case .loading: ProgressView().controlSize(.small)
        case .failed(let why): Text(why).font(.caption).foregroundStyle(.red)
        case .loaded(let o):
            let p = o.point
            Text("Point \(Fmt.number(p.x)), \(Fmt.number(p.y)), \(Fmt.number(p.z)) m (wind axes), on the \(o.source.rawValue)")
                .font(.caption)
            if let value = o.wallValue, let id = o.wallFieldID, let f = document.info.field(id) {
                Text("The wall's \(f.label) there: \(Fmt.number(value)) \(f.unitText) (the surface file, the core's ray-cast weights)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !o.result.inside {
                Text("The point is not in the flow volume (inside the body or beyond the domain)"
                     + (o.result.nearestDistance.map { "; the nearest mesh node is \(Fmt.number($0)) m away and its own values are shown" } ?? "") + ".")
                    .font(.caption).foregroundStyle(.orange)
            } else if let d = o.result.nearestDistance {
                Text("Interpolated in the containing cell; the nearest mesh node is \(Fmt.number(d)) m away.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 2) {
                    GridRow {
                        Text("Field").bold()
                        Text(o.result.inside ? "At the point" : "").bold()
                        Text("Nearest node").bold()
                    }
                    ForEach(document.info.fields.filter(\.onVolume)) { f in
                        GridRow {
                            Text("\(f.label) [\(f.unitText)]")
                            Text(o.result.values[f.id].map(Fmt.number) ?? "")
                            Text(o.result.nearestValues[f.id].map(Fmt.number) ?? "").foregroundStyle(.secondary)
                        }
                    }
                }
                .font(.caption.monospacedDigit())
                .textSelection(.enabled)
            }
            .frame(maxHeight: 150)
        }
    }
}

/// The slice (section 12.2, item 3): off, or a plane normal to X, Y or Z at a position on a slider over the volume's
/// bounds or typed; hidden with a reason for a run without a volume.
private struct SliceRow: View {
    @Environment(AppModel.self) private var model
    let document: ResultsDocument
    @State private var position = 0.0
    @State private var typed = ""

    var body: some View {
        if document.volume == nil {
            Text("This run has no volume solution (flow.vtu), so it has no slices.").font(.caption).foregroundStyle(.secondary)
        } else {
            let settings = model.resultsSlice.settings
            HStack(spacing: 8) {
                Picker("Slice", selection: Binding(get: { settings?.axis }, set: { axis in
                    guard let axis else { Task { await model.showSlice(nil) }; return }
                    position = axis.start(wallBounds: document.surface.bounds)
                    Task { await model.showSlice(SliceSettings(axis: axis, position: position)) }
                })) {
                    Text("Off").tag(SliceAxis?.none)
                    ForEach(SliceAxis.allCases) { axis in Text("Normal to \(axis.title)").tag(Optional(axis)) }
                }
                .fixedSize()
                if let settings, let range = settings.axis.range(boundsMin: document.info.boundsMin,
                                                                 boundsMax: document.info.boundsMax) {
                    Slider(value: $position, in: range, onEditingChanged: { editing in
                        if !editing { Task { await model.showSlice(SliceSettings(axis: settings.axis, position: position)) } }
                    })
                    .frame(minWidth: 120)
                    TextField("Position (m)", text: $typed).frame(width: 80).onSubmit {
                        if let value = NumberEntry.parse(typed), range.contains(value) {
                            position = value
                            Task { await model.showSlice(SliceSettings(axis: settings.axis, position: value)) }
                        } else {
                            typed = NumberEntry.format(position)
                        }
                    }
                    Text("m").foregroundStyle(.secondary)
                }
                Spacer()
            }
            .font(.callout)
            .onAppear { if let s = settings { position = s.position; typed = NumberEntry.format(s.position) } }
            .onChange(of: settings) { _, s in if let s { position = s.position; typed = NumberEntry.format(s.position) } }
            switch model.resultsSlice {
            case .loading: ProgressView().controlSize(.small)
            case .failed(_, let why): Text(why).font(.caption).foregroundStyle(.red)
            case .loaded(_, let mesh) where mesh.isEmpty:
                Text("The plane misses the flow volume.").font(.caption).foregroundStyle(.secondary)
            default: EmptyView()
            }
        }
    }
}

/// Automatic (the core's minimum and maximum over the shown objects that carry the field) or manual, per field.
private struct RangeRow: View {
    @Environment(AppModel.self) private var model
    let fieldID: String
    /// The automatic range, when it is in effect.
    let automatic: ColorRange?
    @State private var from = ""
    @State private var to = ""
    @State private var refusal: String?
    @FocusState private var focused: Bool

    var body: some View {
        let manual = model.resultsRangeIsManual(fieldID)
        HStack(spacing: 8) {
            Picker("Range", selection: Binding(get: { manual }, set: { wantsManual in
                if wantsManual, let current = model.resultsSceneRange(fieldID) {
                    refusal = model.setResultsManualRange(fieldID, from: current.lower, to: current.upper)
                } else {
                    model.setResultsAutomaticRange(fieldID)
                    refusal = nil
                }
            })) {
                Text("Automatic").tag(false)
                Text("Manual").tag(true)
            }
            .pickerStyle(.segmented)
            .fixedSize()
            if manual {
                TextField("From", text: $from).frame(width: 90).focused($focused).onSubmit(apply)
                TextField("To", text: $to).frame(width: 90).focused($focused).onSubmit(apply)
                Button("± largest") {
                    model.setResultsAutomaticRange(fieldID)
                    if let auto = model.resultsSceneRange(fieldID), let symmetric = ColorRange.symmetric(around: auto) {
                        refusal = model.setResultsManualRange(fieldID, from: symmetric.lower, to: symmetric.upper)
                    }
                }
            } else if let automatic {
                Text("Minimum and maximum shown: \(Fmt.number(automatic.lower)) to \(Fmt.number(automatic.upper))")
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .font(.callout)
        .onAppear(perform: show)
        .onChange(of: fieldID) { _, _ in refusal = nil; show() }
        .onChange(of: model.resultsSceneRange(fieldID)) { _, _ in show() }
        .onChange(of: focused) { _, isFocused in if !isFocused, manual { apply() } }
        if let refusal { Text(refusal).font(.caption).foregroundStyle(.red) }
    }

    private func show() {
        guard let range = model.resultsSceneRange(fieldID) else { return }
        from = NumberEntry.format(range.lower)
        to = NumberEntry.format(range.upper)
    }

    private func apply() {
        refusal = model.setResultsManualRange(fieldID, from: NumberEntry.parse(from), to: NumberEntry.parse(to))
        if refusal == nil { show() }
    }
}

/// The legend beside the view (section 3.5): the bar drawn from the map's table, the same function as the GPU's.
struct ResultsLegend: View {
    let described: ResultsInfo.Field
    /// The scene's range; nil when no shown object carries the field.
    let range: ColorRange?
    let manual: Bool
    let map: ColorMap
    /// One colouring per shown object that carries the field (the counts cover them all, section 12.2, item 2).
    let colorings: [ScalarColoring]
    /// "wall", "slice": the shown objects that carry the field.
    let carriers: [String]
    /// The shown objects drawn in the model colour because they do not carry it.
    let uncarried: [String]

    private static let barHeight = 200.0

    var body: some View {
        let noValue = colorings.reduce(0) { $0 + $1.noValueCount }
        let below = colorings.reduce(0) { $0 + $1.belowCount }, above = colorings.reduce(0) { $0 + $1.aboveCount }
        let none = !colorings.isEmpty && colorings.allSatisfy(\.hasNoFiniteValue)
        VStack(alignment: .leading, spacing: 6) {
            Text(described.label).font(.caption.bold()).lineLimit(3)
            Text(described.unitText).font(.caption).foregroundStyle(.secondary)
            if let range, !colorings.isEmpty {
            if none {
                swatch(ColorMap.noValue, "No finite values")
            } else if range.isZeroWidth {
                swatch(map.color(at: 0.5), "constant \(Fmt.number(range.lower)) \(described.unitText)")
            } else {
                HStack(alignment: .top, spacing: 6) {
                    bar.frame(width: 18, height: Self.barHeight)
                    ZStack(alignment: .topLeading) {
                        let values = range.legendValues
                        ForEach(Array(values.enumerated()), id: \.offset) { i, value in
                            Text(value.formatted(.number.precision(.significantDigits(1...4))))
                                .font(.caption.monospacedDigit())
                                .offset(y: Self.barHeight * (1 - Double(i) / Double(values.count - 1)) - 7)
                        }
                    }
                    .frame(height: Self.barHeight, alignment: .topLeading)
                }
                Text(manual ? "Manual range" : carriers == ["wall"] ? "Automatic: the wall's minimum and maximum"
                     : "Automatic: minimum and maximum over the " + carriers.joined(separator: " and ")
                        + " (it moves with the slice)")
                    .font(.caption).foregroundStyle(.secondary)
                if manual, below + above > 0 {
                    Text("\(below) vertices below, \(above) above (drawn in the end colours)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if noValue > 0, !none {
                swatch(ColorMap.noValue, "No value: \(noValue) vertices")
            }
            }
            ForEach(uncarried, id: \.self) { name in
                swatch(SIMD3<Double>(Double(ViewportRenderer.surfaceColor.x), Double(ViewportRenderer.surfaceColor.y),
                                     Double(ViewportRenderer.surfaceColor.z)), "\(name): no \(described.label)")
            }
        }
    }

    /// The map's 256 table entries as a 1-pixel-wide sRGB image, the upper end (t = 1) in the top row: the same table
    /// as the GPU's (section 3.4); the self-test reads it back (`results.legendImage`).
    static func barImage(_ map: ColorMap) -> CGImage? {
        let table = map.table()
        var bytes: [UInt8] = []
        for entry in table.reversed() {
            bytes += [UInt8((entry.x * 255).rounded()), UInt8((entry.y * 255).rounded()), UInt8((entry.z * 255).rounded()), 255]
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: 1, height: table.count, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private var bar: some View {
        Group {
            if let image = Self.barImage(map) { Image(decorative: image, scale: 1).resizable().interpolation(.none) }
            else { Rectangle().fill(.gray) }
        }
    }

    private func swatch(_ color: SIMD3<Double>, _ text: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(Color(.sRGB, red: color.x, green: color.y, blue: color.z))
                .frame(width: 12, height: 12)
            Text(text).font(.caption)
        }
    }
}
