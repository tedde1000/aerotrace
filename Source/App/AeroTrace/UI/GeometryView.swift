import AeroApp
import AeroModel
import AeroServices
import SwiftUI

/// The Geometry section: the project's models, the 3D view of the selected one (`app-viewport.md`), the core's check
/// of it, and which model each case uses with its units, scale and axes (`Documentation/reports/app-geometry.md`,
/// sections 4, 5 and 7).
struct GeometryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HSplitView {
            VStack(alignment: .leading, spacing: 0) {
                List(selection: $model.selectedModel) {
                    Section("Models") {
                        if model.models.isEmpty {
                            Text("No geometry in this project.").foregroundStyle(.secondary)
                        }
                        ForEach(model.models) { item in ModelRow(item: item) }
                    }
                    if !model.otherGeometryFiles.isEmpty {
                        Section("Other files in geometry/") {
                            ForEach(model.otherGeometryFiles) { file in
                                Text(file.name).foregroundStyle(.secondary).selectionDisabled()
                            }
                        }
                    }
                }
                Divider()
                HStack {
                    Button("Import Geometry…") { Actions.importGeometry(model) }
                        .disabled(model.geometryActivity != nil || !model.geometryFormatsAvailable)
                    if let activity = model.geometryActivity {
                        ProgressView().controlSize(.small)
                        Text(activity).lineLimit(1).truncationMode(.middle)
                    }
                }
                .padding(8)
            }
            .frame(minWidth: 220, idealWidth: 260, maxWidth: 380)

            VSplitView {
                ViewportPanel()
                    .frame(minHeight: 320, idealHeight: 440)
                form
                    .frame(minHeight: 180)
            }
            .frame(minWidth: 380, maxWidth: .infinity)
        }
    }

    /// The selected model's check and the cases' geometry (slice 1).
    private var form: some View {
            Form {
                if let failure = model.geometryFormatsFailure {
                    Section {
                        Label("The core's geometry formats could not be read: \(failure)", systemImage: "xmark.octagon")
                            .foregroundStyle(.red)
                    }
                }
                if let notice = model.geometryNotice {
                    Section { Label(notice, systemImage: "checkmark.circle") }
                }
                if let item = model.models.first(where: { $0.id == model.selectedModel }) {
                    ModelCheckSections(item: item)
                } else if model.models.isEmpty {
                    Section {
                        Text("Import a model with File ▸ Import Geometry… (\(model.geometryFormatNames)).")
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    ForEach(model.cases) { summary in CaseGeometryRows(summary: summary) }
                } header: {
                    Text("Cases")
                } footer: {
                    Text("Units, scale and axes are the case's statement about the file: STL, OBJ and PLY files carry no unit. Placed size: the core's bounds after placement, in metres, wind axes (X downstream, Y starboard, Z up).")
                }
            }
            .formStyle(.grouped)
    }
}

private struct ModelRow: View {
    let item: ModelItem

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.file.name).lineLimit(1).truncationMode(.middle)
            Group {
                switch item.state {
                case .checking:
                    Text("Checking…")
                case .failed:
                    Label("Could not be read", systemImage: "xmark.octagon").foregroundStyle(.red)
                case .checked(let check):
                    Label(check.meshable ? "Meshable · \(check.triangles.formatted()) triangles"
                                         : "Not meshable · \(check.triangles.formatted()) triangles",
                          systemImage: check.meshable ? "checkmark.circle" : "xmark.octagon")
                        .foregroundStyle(check.meshable ? Color.secondary : Color.red)
                }
            }
            .font(.caption)
        }
        .help(item.file.relativePath)
    }
}

/// The core's check of one model, as reported (section 4, rule 3).
private struct ModelCheckSections: View {
    let item: ModelItem

    var body: some View {
        Section {
            switch item.state {
            case .checking:
                HStack { ProgressView().controlSize(.small); Text("Checking…") }
            case .failed(let why):
                Label(why, systemImage: "xmark.octagon").foregroundStyle(.red)
            case .checked(let c):
                Label(c.meshable ? "Meshable" : "Not meshable",
                      systemImage: c.meshable ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .font(.headline)
                    .foregroundStyle(c.meshable ? Color.green : Color.red)
                    .help("The core's verdict on whether a volume mesh may be attempted: the surface is watertight and consistently oriented.")
                LabeledContent("Format", value: c.format.uppercased())
                LabeledContent("Units", value: ["stl", "obj", "ply"].contains(c.format.lowercased())
                               ? "Not stated by the file: lengths are in file units"
                               : "Lengths are in file units; the core applies no unit")
                LabeledContent("Size (file units)", value: Fmt.vector(c.size))
                LabeledContent("Bounds (file units)", value: "\(Fmt.vector(c.boundsMin))  to  \(Fmt.vector(c.boundsMax))")
                LabeledContent("Triangles", value: c.triangles.formatted())
                LabeledContent("Vertices", value: c.vertices.formatted())
                LabeledContent("Components", value: c.components.formatted())
                LabeledContent("Surface area (file units²)", value: Fmt.number(c.surfaceArea))
                LabeledContent("Enclosed volume (file units³)", value: Fmt.number(c.enclosedVolume))
                LabeledContent("Watertight", value: c.watertight ? "Yes" : "No")
                LabeledContent("Orientation", value: c.orientation)
                LabeledContent("Open edges", value: c.openEdges.formatted())
                LabeledContent("Non-manifold edges", value: c.nonManifoldEdges.formatted())
                LabeledContent("Inconsistently oriented edges", value: c.inconsistentEdges.formatted())
                LabeledContent("Degenerate triangles", value: c.degenerateTriangles.formatted())
                LabeledContent("Duplicate triangles", value: c.duplicateTriangles.formatted())
                LabeledContent("Weld tolerance (file units)", value: Fmt.number(c.weldTolerance))
                LabeledContent("Positions merged within it", value: c.weldMerged.formatted())
                LabeledContent("Self-intersections", value: c.selfIntersections.map { $0.formatted() } ?? "Not checked")
            }
        } header: {
            Text(item.file.name)
        } footer: {
            Text("As the core reports it. \(item.file.relativePath)")
        }
        if case .checked(let c) = item.state, !c.issues.isEmpty {
            Section("Issues") {
                ForEach(Array(c.issues.enumerated()), id: \.offset) { _, issue in
                    Label(issue.message, systemImage: Fmt.icon(issue.severity))
                        .foregroundStyle(issue.severity == "error" ? Color.red
                                         : issue.severity == "warning" ? Color.orange : Color.secondary)
                        .help("\(issue.severity): \(issue.code)")
                }
            }
        }
    }
}

/// One case: which model it uses and, with a model, its units, scale, axes and placed size (section 5).
private struct CaseGeometryRows: View {
    @Environment(AppModel.self) private var model
    let summary: CaseSummary

    var body: some View {
        if let g = summary.geometry {
            Picker(summary.entry.name, selection: Binding(get: { g.file }, set: { change(CaseGeometryChange(file: $0)) })) {
                Text("No geometry").tag("")
                ForEach(model.models) { item in Text(item.file.name).tag(item.id) }
                if !g.file.isEmpty, !model.models.contains(where: { $0.id == g.file }) {
                    Text("\(g.file): not a model in this project").tag(g.file)
                }
            }
            if !g.file.isEmpty {
                Picker("File units are", selection: Binding<LengthUnit?>(
                    get: { g.unit },
                    set: { if let unit = $0 { change(CaseGeometryChange(unitScale: unit.metresPerUnit)) } })) {
                    ForEach(LengthUnit.allCases) { unit in Text(unit.label).tag(Optional(unit)) }
                    if g.unit == nil {
                        Text("Custom (\(Fmt.number(g.unitScale)) m per file unit)").tag(LengthUnit?.none)
                    }
                }
                TextField("Scale", value: Binding(get: { g.scale }, set: { value in
                    // Written only when really changed: a field that rounds for display must not rewrite the case.
                    if abs(value - g.scale) > 1e-12 * max(1, abs(g.scale)) { change(CaseGeometryChange(scale: value)) }
                }), format: .number.precision(.significantDigits(1...15)))
                    .help("Model scale, applied after the units: 1 = the size the units give.")
                axisPicker("Forward (towards the nose)", current: g.forwardAxis, other: g.upAxis) {
                    CaseGeometryChange(forward: $0)
                }
                axisPicker("Up", current: g.upAxis, other: g.forwardAxis) { CaseGeometryChange(up: $0) }
                vectorRow("Rotation (° about X, Y, Z)", values: g.rotationDeg,
                          help: "Turns the placed model about the wind axes' origin: X first, then Y, then Z, after units, scale and axes.") {
                    CaseGeometryChange(rotationDeg: [$0: $1])
                }
                vectorRow("Translation (m: X, Y, Z)", values: g.translation,
                          help: "Moves the model after the rotation, in metres along the wind axes (X downstream, Y starboard, Z up).") {
                    CaseGeometryChange(translation: [$0: $1])
                }
                LabeledContent("Placed size", value: placedSize(g))
            }
        } else {
            LabeledContent(summary.entry.name, value: summary.geometryFailure ?? summary.readError ?? "case.json is missing")
                .foregroundStyle(.red)
        }
    }

    private func change(_ change: CaseGeometryChange) {
        Task { await model.changeCaseGeometry(summary.id, change) }
    }

    /// Three number fields; each sends only its own component, and only when it really changed (m4-closeout.md, section 2).
    private func vectorRow(_ title: String, values: [Double], help: String,
                           _ make: @escaping (Int, Double) -> CaseGeometryChange) -> some View {
        LabeledContent(title) {
            HStack {
                ForEach(0..<3, id: \.self) { i in
                    let current = values.count == 3 ? values[i] : 0
                    TextField(["X", "Y", "Z"][i], value: Binding(get: { current }, set: { value in
                        if abs(value - current) > 1e-12 * max(1, abs(current)) { change(make(i, value)) }
                    }), format: .number.precision(.significantDigits(1...15)))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(minWidth: 60)
                }
            }
        }
        .help(help)
    }

    private func axisPicker(_ title: String, current: ModelAxis?, other: ModelAxis?,
                            _ make: @escaping (ModelAxis) -> CaseGeometryChange) -> some View {
        Picker(title, selection: Binding<ModelAxis?>(get: { current }, set: { if let axis = $0 { change(make(axis)) } })) {
            ForEach(ModelAxis.choices(perpendicularTo: other)) { axis in Text(axis.label).tag(Optional(axis)) }
        }
    }

    private func placedSize(_ g: CaseGeometry) -> String {
        guard let item = model.models.first(where: { $0.id == g.file }) else { return "No model" }
        switch item.state {
        case .checking: return "Checking…"
        case .failed: return "The core could not read the model"
        case .checked:
            guard let placed = item.placed[summary.id] else { return "Checking…" }
            if let failure = placed.failure { return failure }
            guard let size = placed.size else { return "Not reported" }
            return "X \(Fmt.number(size[0])) m · Y \(Fmt.number(size[1])) m · Z \(Fmt.number(size[2])) m"
        }
    }
}

enum Fmt {
    /// Up to 6 significant digits (section 4, rule 3).
    static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.significantDigits(1...6)))
    }

    static func vector(_ values: [Double]) -> String { values.map(number).joined(separator: " × ") }

    static func icon(_ severity: String) -> String {
        switch severity {
        case "error": return "xmark.octagon"
        case "warning": return "exclamationmark.triangle"
        default: return "info.circle"
        }
    }
}
