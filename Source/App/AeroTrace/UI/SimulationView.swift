import AeroApp
import AeroModel
import SwiftUI

/// The Simulation section (`Documentation/reports/app-domain.md`, section 5; `app-meshing.md`, section 4): one case at
/// a time with its 3D view, the domain box and a kept mesh's wall, the case's rows, its domain distances, its reference
/// values, its mesh settings and Mesh action, and its kept meshes.
struct SimulationView: View {
    @Environment(AppModel.self) private var model
    @State private var removing: CaseSummary?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.cases.count > 1 {
                Picker("Case", selection: Binding(get: { model.simulationCase?.id ?? "" },
                                                  set: { model.showSimulationCase($0) })) {
                    ForEach(model.cases) { summary in Text(summary.entry.name).tag(summary.id) }
                }
                .fixedSize()
                .padding(8)
            }
            if let summary = model.simulationCase {
                // The minimum heights fit the smallest window (820 × 520) with the Case picker shown (session 21).
                VSplitView {
                    preview(summary)
                        .frame(minHeight: 250, idealHeight: 400)
                    Form {
                        CaseSection(summary: summary, onRemove: { removing = summary })
                        FlowRows(summary: summary)
                        FluidRows(summary: summary)
                        DomainRows(summary: summary)
                        ReferenceRows(summary: summary)
                        MeshRows(summary: summary)
                        KeptMeshRows(summary: summary)
                        SolverRows(summary: summary)
                        RunRows(summary: summary)
                        RunsRows(summary: summary)
                    }
                    .formStyle(.grouped)
                    .frame(minHeight: 130)
                }
                // The wall is read when it is shown, once per kept mesh.
                .task(id: "\(summary.id)|\(model.showsMeshWall)|\(model.selectedKeptMesh(summary.id)?.id ?? "")") {
                    await model.loadMeshWall(summary.id)
                }
            } else {
                Text("This project has no case.").foregroundStyle(.secondary).padding()
            }
        }
        // Gmsh is looked for once per workspace; a new workspace looks again.
        .task(id: model.workspaceRoot) { await model.ensureMeshingTools() }
        .onAppear { model.showSimulationCase(model.simulationCase?.id) }
        .onChange(of: model.models.map(\.id)) { _, _ in model.showSimulationCase(model.simulationCase?.id) }
        // A removed case falls back to the first: point the view at that one (advisor, session 17).
        .onChange(of: model.simulationCase?.id) { _, id in model.showSimulationCase(id) }
        .toolbar {
            Button("Add Case", systemImage: "plus") {
                Task { await model.addCase(named: model.suggestedCaseName()) }
            }
            .disabled(model.project == nil)
        }
        .confirmationDialog("Move \"\(removing?.entry.name ?? "")\" to the Trash?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Move to Trash", role: .destructive) {
                if let id = removing?.id { Task { await model.removeCase(id) } }
                removing = nil
            }
        } message: {
            Text("Its case.json, kept meshes and runs go to the Trash with it." + removalNote)
        }
    }

    /// Gmsh working in the case's folder is stopped before the folder goes to the Trash.
    private var removalNote: String {
        guard let id = removing?.id else { return "" }
        if model.isRunning(id) { return " A run of this case is in progress: it is stopped first." }
        if model.isMeshing(id) { return " Gmsh is meshing this case: it is stopped first." }
        if model.meshingOrphans[id] != nil { return " Gmsh from an earlier session runs in it: it is stopped first." }
        return ""
    }

    /// The case's model placed by the case, with the core's domain box; a text when the case has no model.
    @ViewBuilder private func preview(_ summary: CaseSummary) -> some View {
        if let file = summary.geometry?.file, !file.isEmpty, model.models.contains(where: { $0.id == file }),
           model.selectedModel == file {
            ViewportPanel(domainBox: model.domainPreview(summary.id), meshWall: model.meshWallPreview(summary.id),
                          meshWallMatrix: model.meshWallMatrix(summary.id) ?? .identity, showsPlacementPicker: false)
        } else {
            ZStack {
                Rectangle().fill(.background.secondary)
                Text("\(summary.entry.name) uses no model of this project: choose one in the Geometry section.")
                    .foregroundStyle(.secondary).padding()
            }
            .padding(8)
        }
    }
}

/// The core's validation notices and the last refused edit for one group of a case.
struct GroupMessages: View {
    let summary: CaseSummary
    let failure: String?
    let prefix: String

    var body: some View {
        if let failure {
            Label(failure, systemImage: "xmark.octagon").foregroundStyle(.red)
        }
        ForEach(Array((summary.validation?.notices(at: prefix) ?? []).enumerated()), id: \.offset) { _, issue in
            Label(issue.message, systemImage: Fmt.icon(issue.severity))
                .foregroundStyle(issue.severity == "warning" ? Color.orange : Color.secondary)
        }
    }
}

/// Domain kind, the four distances and the core's read-outs (section 5).
private struct DomainRows: View {
    @Environment(AppModel.self) private var model
    let summary: CaseSummary

    var body: some View {
        Section {
            if let d = summary.domain {
                LabeledContent("Kind", value: d.kind == "freeAir" ? "Free air (far field on all sides)" : d.kind)
                ForEach(DomainDistance.allCases) { distance in
                    CaseNumberField(title: distance.label + " (× largest extent)", value: d.value(distance)) { value in
                        await model.changeCaseDomain(summary.id, CaseDomainChange(distance, value))
                    }
                }
                GroupMessages(summary: summary, failure: model.caseEditFailure(summary.id, .domain), prefix: "case.domain")
                readOuts
            } else {
                Text("The core's domain settings of this case could not be read.").foregroundStyle(.red)
            }
        } header: {
            Text("Domain")
        } footer: {
            Text("The box around the placed model: each distance times the model's largest extent, as the core defines it. Read-outs come from the core (metres, wind axes).")
        }
    }

    @ViewBuilder private var readOuts: some View {
        switch model.domainState(summary.id) {
        case .some(let state):
            if let r = state.report {
                LabeledContent("Body size", value: metres(r.bodySize))
                LabeledContent("Largest extent", value: "\(Fmt.number(r.largestExtent)) m")
                LabeledContent("Box size", value: metres(r.boxSize))
                LabeledContent("Blockage", value: "\(Fmt.number(r.blockage * 100)) % of the box cross-section")
            } else {
                Label(state.failure ?? "No domain from the core.", systemImage: "xmark.octagon").foregroundStyle(.red)
            }
        case .none:
            Text(summary.geometry?.file.isEmpty ?? true ? "No model: the core builds the domain around the case's model."
                                                        : "Checking…")
                .foregroundStyle(.secondary)
        }
    }

    private func metres(_ v: [Double]) -> String { v.map { Fmt.number($0) }.joined(separator: " × ") + " m" }
}

/// Mode, area kind and the three reference values (section 5; D-025).
private struct ReferenceRows: View {
    @Environment(AppModel.self) private var model
    let summary: CaseSummary

    var body: some View {
        Section {
            if let ref = summary.reference {
                Picker("Mode", selection: Binding<ReferenceMode?>(get: { ref.referenceMode }, set: { mode in
                    if let mode { change(CaseReferenceChange(mode: mode)) }
                })) {
                    ForEach(ReferenceMode.allCases) { Text($0.label).tag(Optional($0)) }
                }
                if ref.referenceMode == .manual {
                    manual(ref)
                } else {
                    // The area kind only chooses which area the core derives: shown in Auto only.
                    Picker("Area", selection: Binding<ReferenceAreaKind?>(get: { ref.referenceAreaKind }, set: { kind in
                        if let kind { change(CaseReferenceChange(areaKind: kind)) }
                    })) {
                        ForEach(ReferenceAreaKind.allCases) { Text($0.label).tag(Optional($0)) }
                    }
                    auto(ref)
                }
                GroupMessages(summary: summary, failure: model.caseEditFailure(summary.id, .reference),
                              prefix: "case.reference")
                if let r = model.domainState(summary.id)?.report {
                    LabeledContent("Planform area (core)", value: "\(Fmt.number(r.planformArea)) m²")
                    LabeledContent("Frontal area (core)", value: "\(Fmt.number(r.frontalArea)) m²")
                }
            } else {
                Text("The core's reference values of this case could not be read.").foregroundStyle(.red)
            }
        } header: {
            Text("Reference values")
        } footer: {
            Text("Coefficients are forces divided by the dynamic pressure and these values. Auto: the core derives them from the placed model (length = X extent, moment origin at a quarter of it) and AeroTrace writes them into the case, where the solver's preparation checks them.")
        }
    }

    @ViewBuilder private func auto(_ ref: CaseReference) -> some View {
        if let state = model.domainState(summary.id), let r = state.report {
            LabeledContent("Length", value: "\(Fmt.number(r.reference.length)) m")
            LabeledContent("Area", value: "\(Fmt.number(r.reference.area)) m²")
            LabeledContent("Moment origin", value: r.reference.momentOrigin.map { Fmt.number($0) }.joined(separator: ", ") + " m")
            if ref.holds(r.reference) {
                Label("Written to the case", systemImage: "checkmark.circle").foregroundStyle(.secondary)
            } else {
                Label("Not yet in the case", systemImage: "clock").foregroundStyle(.orange)
            }
        } else if let failure = model.domainState(summary.id)?.failure {
            Label("No derived values: \(failure)", systemImage: "xmark.octagon").foregroundStyle(.red)
        } else {
            Text(summary.geometry?.file.isEmpty ?? true
                 ? "No model, so the core cannot derive reference values: choose a model or switch to Manual."
                 : "Checking…")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func manual(_ ref: CaseReference) -> some View {
        CaseNumberField(title: "Length (m)", value: ref.length) {
            await model.changeCaseReference(summary.id, CaseReferenceChange(length: $0))
        }
        CaseNumberField(title: "Area (m²)", value: ref.area) {
            await model.changeCaseReference(summary.id, CaseReferenceChange(area: $0))
        }
        LabeledContent("Moment origin (m: X, Y, Z)") {
            HStack {
                ForEach(0..<3, id: \.self) { i in
                    CaseNumberField(title: ["X", "Y", "Z"][i], value: ref.momentOrigin.count == 3 ? ref.momentOrigin[i] : 0) {
                        await model.changeCaseReference(summary.id, CaseReferenceChange(momentOrigin: [i: $0]))
                    }
                    .labelsHidden()
                    .frame(minWidth: 60)
                }
            }
        }
    }

    private func change(_ change: CaseReferenceChange) {
        Task { await model.changeCaseReference(summary.id, change) }
    }
}
