import AeroApp
import AeroModel
import SwiftUI

/// The Analysis section (`Documentation/reports/app-results.md`, section 13): a run of the open project read from its
/// folder: SU2's coefficients with their parts beside the core's own integration and the difference, the forces, the
/// reference values, every note, and the saved convergence history. Nothing is rerun.
struct AnalysisView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let runs = model.resultsRuns
        VStack(alignment: .leading, spacing: 8) {
            if runs.isEmpty {
                Text("No runs yet: run a case in the Simulation section.").foregroundStyle(.secondary)
                Spacer()
            } else {
                Picker("Run", selection: Binding(get: { model.analysis.ref ?? model.analysisDefaultRun },
                                                 set: { ref in Task { await model.showAnalysis(ref) } })) {
                    ForEach(runs.filter(\.openable)) { item in Text(title(item)).tag(Optional(item.ref)) }
                }
                .fixedSize()
                switch model.analysis {
                case .none: Spacer()
                case .loading:
                    ProgressView("Reading the run…")
                    Spacer()
                case .failed(_, let why):
                    Label(why, systemImage: "xmark.octagon").foregroundStyle(.red)
                    Spacer()
                case .loaded(let document):
                    AnalysisDocumentView(document: document)
                }
            }
        }
        .padding(12)
        .task(id: runs.map(\.id)) { await model.showAnalysis(model.analysisDefaultRun) }
    }

    private func title(_ item: ResultsRunItem) -> String {
        guard let record = item.entry.record else { return "\(item.caseName): \(item.ref.runID)" }
        let when = record.started.formatted(date: .abbreviated, time: .shortened)
        let state = item.entry.status.map { $0.isConverged ? "converged" : $0.state } ?? "no verdict"
        return "\(item.caseName): \(when), \(record.outcome.rawValue), \(state)"
    }
}

private struct AnalysisDocumentView: View {
    let document: AnalysisDocument

    private func number(_ value: Double?) -> String { value.map(Fmt.number) ?? "no value" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(document.labels.enumerated()), id: \.offset) { _, line in
                        Label(line.text, systemImage: Fmt.icon(line.severity))
                            .foregroundStyle(line.severity == "warning" ? Color.orange : Color.secondary)
                    }
                }
                .font(.caption)
                coefficients
                forcesAndReference
                notes
                history
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var coefficients: some View {
        let rows = document.comparison.rows
        Text("Coefficients").font(.headline)
        if let why = document.forcesFailure { Text(why).font(.caption).foregroundStyle(.orange) }
        if let why = document.integrationFailure { Text(why).font(.caption).foregroundStyle(.orange) }
        Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 3) {
            GridRow {
                Text("").gridColumnAlignment(.leading)
                Text("SU2 total").bold(); Text("pressure").bold(); Text("friction").bold(); Text("momentum").bold()
                Text("The core's integration").bold(); Text("core − SU2").bold()
            }
            ForEach(rows.filter { !ForcesComparison.axisForces.contains($0.id) }) { row(_: $0) }
        }
        .font(.callout.monospacedDigit())
        DisclosureGroup("Force coefficients along the mesh axes") {
            Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 3) {
                ForEach(rows.filter { ForcesComparison.axisForces.contains($0.id) }) { row(_: $0) }
            }
            .font(.callout.monospacedDigit())
        }
        if document.forces?.source == "solver" {
            Text("SU2's file rounds to 6 decimals; the core integrates the wall again from SU2's surface file.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row(_ row: ForcesComparison.Row) -> some View {
        GridRow {
            HStack(spacing: 4) {
                Text(row.title)
                if row.dragMarked { Text("not reliable").font(.caption).foregroundStyle(.orange) }
            }
            .gridColumnAlignment(.leading)
            Text(number(row.solver?.total)); Text(number(row.solver?.pressure)); Text(number(row.solver?.friction))
            Text(number(row.solver?.momentum)); Text(number(row.core)); Text(number(row.difference))
        }
    }

    @ViewBuilder private var forcesAndReference: some View {
        let su2 = document.forces, core = document.integration
        let dragNote = document.dragReliable ? "" : " (not reliable)"
        Text("Forces").font(.headline)
        Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 3) {
            GridRow { Text("").gridColumnAlignment(.leading); Text("SU2 (N)").bold(); Text("The core (N)").bold() }
            GridRow { Text("Lift"); Text(number(su2?.lift)); Text(number(core?.lift)) }
            GridRow { Text("Drag" + dragNote); Text(number(su2?.drag)); Text(number(core?.drag)) }
            GridRow { Text("Side"); Text(number(su2?.side)); Text(number(core?.side)) }
            GridRow { Text("L/D" + dragNote); Text(number(su2?.liftToDrag)); Text(number(core?.liftToDrag)) }
        }
        .font(.callout.monospacedDigit())
        if let f = su2 ?? core {
            Text("Reference: area \(number(f.referenceArea)) m², length \(number(f.referenceLength)) m, moment origin "
                 + "\(f.momentOrigin.map(Fmt.vector) ?? "no value") m, dynamic pressure \(Fmt.number(f.dynamicPressure)) Pa")
                .font(.caption).foregroundStyle(.secondary)
        }
        if let s = core?.surface {
            Text("The core integrated over \(s.triangles) triangles, \(Fmt.number(s.area)) m², enclosing "
                 + "\(s.enclosedVolume.map { Fmt.number($0) + " m³" } ?? "no volume"), \(s.components) component(s), "
                 + "\(s.componentsReversed) reversed.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var notes: some View {
        let su2 = document.forces?.notes ?? [], core = document.integration?.notes ?? []
        if !su2.isEmpty || !core.isEmpty {
            Text("Notes").font(.headline)
            ForEach(Array(su2.enumerated()), id: \.offset) { _, note in
                Text("SU2's forces (\(document.forces?.source ?? "")): " + note).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(core.enumerated()), id: \.offset) { _, note in
                Text("The core's integration: " + note).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var history: some View {
        Text("Convergence (saved history)").font(.headline)
        if let h = document.history, h.rows > 0 {
            HistoryCharts(history: h)
        } else {
            Text(document.historyFailure ?? "SU2 wrote no history rows.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
