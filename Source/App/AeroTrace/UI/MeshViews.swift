import AeroApp
import AeroModel
import AeroServices
import Charts
import SwiftUI

/// The Mesh group of the Simulation section (`Documentation/reports/app-meshing.md`, sections 4.1-4.4): the core's
/// presets and the settings it reads, its estimate, Mesh and Cancel with Gmsh's progress and output, and Gmsh left
/// running by an earlier session. Every option and number shown comes from the core.
struct MeshRows: View {
    @Environment(AppModel.self) private var model
    let summary: CaseSummary
    @State private var advanced = false

    var body: some View {
        Section {
            settings
            estimate
            action
        } header: {
            Text("Mesh")
        } footer: {
            Text("Gmsh meshes the air between the placed model and the domain box. Sizes are multiples of the reference length; a preset fixes them, and editing one makes the settings Custom. A mesh is kept with what it was made from: Mesh with the same inputs uses it again instead of running Gmsh, which never repeats a mesh exactly.")
        }
    }

    // MARK: settings (section 4.1)

    @ViewBuilder private var settings: some View {
        if let caps = model.meshCapabilities, let mesh = summary.mesh {
            Group {
                Picker("Preset", selection: Binding(get: { mesh.preset }, set: { id in
                    guard id != mesh.preset, let preset = caps.presets.first(where: { $0.id == id }) else { return }
                    change(.preset(id: preset.id, values: preset.values))
                })) {
                    ForEach(caps.presets) { preset in Text(preset.label).tag(preset.id) }
                    if mesh.isCustom { Text("Custom").tag(MeshCapabilities.customPreset) }
                }
                Text(caps.presets.first { $0.id == mesh.preset }?.description
                     ?? "Custom: the sizes under Advanced, as set.")
                    .font(.caption).foregroundStyle(.secondary)
                DisclosureGroup("Advanced", isExpanded: $advanced) {
                    ForEach(MeshNumber.allCases) { number in
                        CaseNumberField(title: "\(number.label) (\(number.unit))", value: mesh.values.value(number)) { value in
                            await model.changeCaseMeshNumbers(summary.id, [number: value])
                        }
                    }
                    Toggle("Wake refinement", isOn: Binding(get: { mesh.wakeEnabled },
                                                            set: { change(.wake(enabled: $0, length: nil)) }))
                    CaseNumberField(title: "Wake length (× body length along X)", value: mesh.wakeLength) {
                        await model.changeCaseMesh(summary.id, .wake(enabled: nil, length: $0))
                    }
                    .disabled(!mesh.wakeEnabled)
                    Toggle("Optimise the mesh", isOn: Binding(get: { mesh.optimize },
                                                              set: { change(.flags(optimize: $0, remeshSurface: nil)) }))
                    if caps.surfaceRemeshing {
                        Toggle("Re-mesh the surface", isOn: Binding(get: { mesh.remeshSurface },
                                                                    set: { change(.flags(optimize: nil, remeshSurface: $0)) }))
                        if !mesh.remeshSurface {
                            // D-037 (P16 item 9): not yet validated with Gmsh (core-meshing.md, deviation 5).
                            Text("Off: Gmsh keeps the imported triangles as the wall mesh, so the cells next to the wall "
                                 + "take their shape. Not yet validated: the one test run gave a poor mesh. The mesh "
                                 + "report judges the result.")
                                .font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
            }
            // The settings in effect for a running Gmsh stay as they are until it has ended.
            .disabled(model.isMeshing(summary.id))
            GroupMessages(summary: summary, failure: model.caseEditFailure(summary.id, .mesh), prefix: "case.mesh")
        } else if let failure = model.meshCapabilitiesFailure {
            Label("The core's mesh presets could not be read: \(failure)", systemImage: "xmark.octagon")
                .foregroundStyle(.red)
        } else if model.meshCapabilities != nil {
            Text("The core's mesh settings of this case could not be read.").foregroundStyle(.red)
        } else {
            Text("Reading the core's mesh presets…").foregroundStyle(.secondary)
        }
    }

    private func change(_ change: CaseMeshChange) {
        Task { await model.changeCaseMesh(summary.id, change) }
    }

    // MARK: estimate (section 4.2)

    @ViewBuilder private var estimate: some View {
        if let state = model.domainState(summary.id) {
            if let e = state.estimate {
                LabeledContent("Cells (\(e.confidence) estimate)", value: e.cells.formatted())
                LabeledContent("Nodes", value: e.nodes.formatted())
                LabeledContent("Memory", value: "\(Fmt.number(e.memoryMB)) MB")
                LabeledContent("Meshing time", value: "\(Fmt.number(e.meshSeconds)) s")
                LabeledContent("Solver time per iteration", value: "\(Fmt.number(e.solveSecondsPerIteration)) s")
            } else if let failure = state.estimateFailure {
                Label("No estimate from the core: \(failure)", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }
    }

    // MARK: Mesh, Cancel, progress (section 4.4)

    @ViewBuilder private var action: some View {
        if model.isMeshing(summary.id), let job = model.meshingJob {
            running(job)
        } else {
            if let orphan = model.meshingOrphans[summary.id] {
                LabeledContent {
                    Button(orphan.stopping ? "Stopping…" : "Stop") { Task { await model.stopOrphan(summary.id) } }
                        .disabled(orphan.stopping)
                } label: {
                    Label("Gmsh from an earlier session still runs in this case (PID \(orphan.record.pid), started "
                          + orphan.record.started.formatted(date: .abbreviated, time: .shortened) + ").",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
            HStack {
                // A value typed without Return is written first: Gmsh meshes what the fields show (session 21).
                Button("Mesh") { Task { await FieldEdits.shared.writeAll(); await model.meshCase(summary.id) } }
                    .disabled(model.meshBlocker(summary.id) != nil)
                if case .unavailable = model.meshingTools {
                    Button("Look for Gmsh Again") { Task { await model.recheckMeshingTools() } }
                }
            }
            if let blocker = model.meshBlocker(summary.id), model.meshingOrphans[summary.id] == nil {
                Text(blocker).font(.caption).foregroundStyle(.secondary)
            }
            if let result = model.meshingResults[summary.id] {
                outcome(result)
            }
        }
    }

    @ViewBuilder private func running(_ job: MeshingJob) -> some View {
        let status = job.status
        HStack {
            if let fraction = status.progress.fraction {
                ProgressView(value: fraction)
            } else {
                ProgressView().progressViewStyle(.linear)
            }
            Button(job.cancelling ? "Stopping…" : "Cancel") { model.cancelMeshing() }
                .disabled(job.cancelling)
        }
        Text(phaseText(status)).font(.caption).foregroundStyle(.secondary)
        messages(status)
        output(status)
    }

    private func phaseText(_ status: MeshingStatus) -> String {
        switch status.phase {
        case .preparing: return "The core prepares Gmsh's inputs…"
        case .meshing:
            let pid = status.pid.map { " (PID \($0))" } ?? ""
            return (status.progress.stage.map { "Gmsh: \($0)" } ?? "Gmsh is starting…") + pid
        case .reporting: return "The core reports on the mesh…"
        case .kept, .failed, .cancelled: return ""
        }
    }

    @ViewBuilder private func messages(_ status: MeshingStatus) -> some View {
        ForEach(Array(status.progress.errors.enumerated()), id: \.offset) { _, error in
            Label(error, systemImage: "xmark.octagon").foregroundStyle(.red)
        }
        ForEach(Array(status.progress.warnings.enumerated()), id: \.offset) { _, warning in
            Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        }
        ForEach(Array(status.notes.enumerated()), id: \.offset) { _, note in
            Label(note, systemImage: "info.circle").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func output(_ status: MeshingStatus) -> some View {
        if !status.logTail.isEmpty {
            DisclosureGroup("Gmsh's output (last \(status.logTail.count) lines)") {
                ScrollView {
                    Text(status.logTail.joined(separator: "\n"))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 180)
            }
        }
    }

    @ViewBuilder private func outcome(_ result: MeshingStatus) -> some View {
        switch result.phase {
        case .kept(let kept, let reused):
            if reused {
                Label("Uses the mesh kept on " + kept.key.created.formatted(date: .abbreviated, time: .shortened)
                      + ": it was made from the same inputs, so Gmsh did not run again.", systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
            } else {
                Label("Kept a new mesh: " + [kept.cells.map { "\($0.formatted()) cells" }, kept.verdict]
                        .compactMap { $0 }.joined(separator: ", ") + ".", systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
            }
        case .failed(let why):
            Label(why, systemImage: "xmark.octagon").foregroundStyle(.red)
        case .cancelled:
            Label("Cancelled; nothing was kept.", systemImage: "stop.circle").foregroundStyle(.secondary)
        case .preparing, .meshing, .reporting:
            EmptyView()
        }
        messages(result)
        output(result)
    }
}

/// The case's kept meshes, newest first, and the selected one's report from the core and its wall in the 3D view
/// (`app-meshing.md`, section 4.5). Kept meshes are never deleted here (D-022).
struct KeptMeshRows: View {
    @Environment(AppModel.self) private var model
    let summary: CaseSummary

    var body: some View {
        @Bindable var model = model
        Section {
            if summary.meshes.isEmpty {
                Text("No mesh is kept for this case yet.").foregroundStyle(.secondary)
            } else {
                Picker("Mesh", selection: Binding(get: { model.selectedKeptMesh(summary.id)?.id ?? "" },
                                                  set: { model.selectKeptMesh(summary.id, $0) })) {
                    ForEach(summary.meshes) { kept in Text(row(kept)).tag(kept.id) }
                }
                .pickerStyle(.inline)
                if let kept = model.selectedKeptMesh(summary.id) {
                    details(kept)
                    Toggle("Show its wall in the 3D view", isOn: $model.showsMeshWall)
                    switch model.meshWallState(summary.id) {
                    case .loading?: Text("Reading the mesh's wall…").foregroundStyle(.secondary)
                    case .failed(let why)?: Label(why, systemImage: "xmark.octagon").foregroundStyle(.red)
                    case .loaded?, nil: EmptyView()
                    }
                }
            }
        } header: {
            Text("Kept meshes")
        } footer: {
            Text("Newest first. The numbers come from the core's report on each mesh, written when it was kept.")
        }
    }

    private func row(_ kept: KeptMesh) -> String {
        var parts = [kept.key.created.formatted(date: .abbreviated, time: .shortened)]
        if let cells = kept.cells { parts.append("\(cells.formatted()) cells") }
        if let verdict = kept.verdict { parts.append(verdict) }
        parts.append(ByteCountFormatter.string(fromByteCount: kept.meshBytes, countStyle: .file))
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func details(_ kept: KeptMesh) -> some View {
        LabeledContent("Made with", value: kept.key.mesher)
        LabeledContent("Reference mode", value: kept.key.referenceMode ?? "not recorded (an older mesh; Mesh never reuses it)")
        switch model.keptMeshReport(summary.id, kept.id) {
        case .report(let report)?:
            ReportRows(report: report)
        case .failed(let why)?:
            Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        case nil:
            Text("Reading the core's report…").foregroundStyle(.secondary)
        }
    }
}

/// `aero_meshing_report_json` as written beside a kept mesh.
private struct ReportRows: View {
    let report: MeshReport

    var body: some View {
        LabeledContent("Verdict (core)") {
            Text(report.verdict).foregroundStyle(color(report.verdict))
        }
        LabeledContent("Cells", value: report.cells.formatted())
        LabeledContent("Nodes", value: report.nodes.formatted())
        if !report.cellTypes.isEmpty {
            LabeledContent("Cell types", value: report.cellTypes.map { "\($0.type) \($0.count.formatted())" }
                .joined(separator: ", "))
        }
        if let q = report.quality {
            if let minimum = q.minimum, let mean = q.mean, let maximum = q.maximum {
                LabeledContent("Quality (\(q.measure))",
                               value: "min \(Fmt.number(minimum)) · mean \(Fmt.number(mean)) · max \(Fmt.number(maximum))")
            } else {
                LabeledContent("Quality (\(q.measure))", value: "none: the mesh has no cells")
            }
            LabeledContent("Poor cells (below \(Fmt.number(q.poorThreshold)))", value: q.poorCells.formatted())
            LabeledContent("Inverted cells", value: q.invertedCells.formatted())
            if q.histogramEdges.count == q.histogramCounts.count + 1 {
                // A column from zero up to the bin's count. BarMark(xStart:xEnd:y:) drew a short
                // bar floating at the count (session 21, finding 5), and BarMark has no form with
                // an interval on both axes: RectangleMark has.
                Chart(Array(q.histogramCounts.enumerated()), id: \.offset) { item in
                    RectangleMark(xStart: .value("From", q.histogramEdges[item.offset]),
                                  xEnd: .value("To", q.histogramEdges[item.offset + 1]),
                                  yStart: .value("Cells", 0),
                                  yEnd: .value("Cells", item.element))
                }
                .chartXAxisLabel(q.measure)
                .chartYAxisLabel("Cells")
                .frame(height: 110)
            }
        }
        if let wall = report.wall {
            LabeledContent("Volume inside the mesh's wall",
                           value: wall.enclosedVolume.map { "\(Fmt.number($0)) m³" } ?? "not computed")
            LabeledContent("Volume inside the surface given to Gmsh",
                           value: wall.expectedVolume.map { "\(Fmt.number($0)) m³" } ?? "not recorded")
            if let difference = wall.relativeDifference {
                LabeledContent("Difference", value: "\(Fmt.number(difference * 100)) %")
            }
        }
        ForEach(Array(report.issues.enumerated()), id: \.offset) { _, issue in
            Label(issue.message, systemImage: Fmt.icon(issue.severity))
                .foregroundStyle(issue.severity == "error" ? Color.red
                                 : issue.severity == "warning" ? Color.orange : Color.secondary)
        }
    }

    private func color(_ verdict: String) -> Color {
        switch verdict {
        case "good", "acceptable": return .secondary
        case "poor": return .orange
        default: return .red
        }
    }
}
