import AeroApp
import AeroModel
import AeroServices
import Charts
import SwiftUI

/// The Run and Runs groups of the Simulation section (`Documentation/reports/app-solving.md`, section 3.5): Run or
/// Cancel, the stage, SU2's iteration and residual drop, the core's verdict, the charts of SU2's own history, its log;
/// then the result with its labels, and the case's runs. Every number comes from the core's calls on SU2's files.
struct RunRows: View {
    @Environment(AppModel.self) private var model
    let summary: CaseSummary

    var body: some View {
        Section {
            if model.isRunning(summary.id), let job = model.runJob {
                running(job)
            } else {
                ForEach(model.orphanRuns(summary.id)) { orphan in orphanRow(orphan) }
                HStack {
                    // A value typed without Return is written first: the run uses what the fields show (session 21).
                    Button("Run") { Task { await FieldEdits.shared.writeAll(); await model.runCase(summary.id) } }
                        .disabled(model.runBlocker(summary.id) != nil)
                }
                if let blocker = model.runBlocker(summary.id) {
                    Text(blocker).font(.caption).foregroundStyle(.secondary)
                }
                if let result = model.runResults[summary.id] { outcome(result) }
            }
        } header: {
            Text("Run")
        } footer: {
            Text("Run meshes the case, or uses its kept mesh, then runs SU2 in the temporary folder and moves the run into the case's runs folder with SU2's files and the core's verdict. The charts show SU2's own values.")
        }
    }

    /// SU2 left by an earlier session (section 3.6): Stop, or Move into the Project.
    @ViewBuilder private func orphanRow(_ orphan: SolverOrphan) -> some View {
        let busy = model.solverOrphanWork.contains(orphan.id)
        let when = orphan.record.started.formatted(date: .abbreviated, time: .shortened)
        LabeledContent {
            switch orphan.kind {
            case .running:
                Button(busy ? "Stopping…" : "Stop") { Task { await model.stopSolverOrphan(orphan.id) } }.disabled(busy)
            case .interrupted, .unmoved:
                Button(busy ? "Moving…" : "Move into the Project") { Task { await model.moveOrphanRun(orphan.id) } }
                    .disabled(busy)
            }
        } label: {
            switch orphan.kind {
            case .running(let job):
                Label("SU2 from an earlier session still runs this case (PID \(job.pid), started \(when)).",
                      systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            case .interrupted:
                Label("A run started \(when) was interrupted: AeroTrace or the Mac stopped before it was finished. It is in the temporary folder.",
                      systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            case .unmoved:
                Label("A run started \(when) ended but was not moved into the project. It is in the temporary folder.",
                      systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder private func running(_ job: RunJob) -> some View {
        HStack {
            Button(job.cancelling ? "Stopping…" : "Cancel") { model.cancelRun() }
                .disabled(job.cancelling || job.solving?.phase == .moving)
            ProgressView().controlSize(.small)
        }
        switch job.stage {
        case .meshing:
            Text("Stage 1 of 2: the mesh (progress in the Mesh group).").foregroundStyle(.secondary)
        case .solving:
            if let s = job.solving { SolvingRows(status: s, limit: job.iterationLimit, target: job.residualTarget) }
            else { Text("Stage 2 of 2: preparing SU2…").foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private func outcome(_ final: SolvingStatus) -> some View {
        switch final.phase {
        case .ended(let result):
            if let entry = summary.runEntries.first(where: { $0.id == result.record.runID }) {
                RunSummaryRows(entry: entry)
            }
            if !result.moved {
                Label("The run could not be moved into the project: \(result.moveFailure ?? ""). It is in \(result.folder.path).",
                      systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            Button("Show the Run in Finder") { Actions.showInFinder(result.folder) }
        case .failed(let why):
            Label(why, systemImage: "xmark.octagon").foregroundStyle(.red)
        case .cancelled:
            Text("Cancelled before SU2 started; nothing was kept.").foregroundStyle(.secondary)
        case .preparing, .solving, .finishing, .moving:
            EmptyView()
        }
        ForEach(final.notes, id: \.self) { note in
            Label(note, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption)
        }
    }
}

/// SU2 while it runs: where it stands, the remaining time at most, the charts and the log.
private struct SolvingRows: View {
    let status: SolvingStatus
    let limit: Int?
    let target: Double?

    var body: some View {
        LabeledContent("Stage 2 of 2", value: phase)
        if let s = status.status {
            LabeledContent("Iteration", value: limit.map { "\(s.iterations) of \($0)" } ?? "\(s.iterations)")
            if let drop = s.residualDrop {
                LabeledContent("Residual drop", value: "\(Fmt.number(drop)) of \(target.map(Fmt.number) ?? "?") orders")
            }
            Text(s.message).font(.caption).foregroundStyle(.secondary)
        }
        if let started = status.started {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                LabeledContent("Elapsed", value: duration(context.date.timeIntervalSince(started)))
            }
        }
        if let left = remaining {
            LabeledContent("Remaining", value: "at most \(duration(left)), if it runs to the limit (SU2's current pace)")
        }
        if status.history.rows > 0 { HistoryCharts(history: status.history) }
        if !status.logTail.isEmpty {
            DisclosureGroup("SU2's output (last \(status.logTail.count) lines)") {
                ScrollView {
                    Text(status.logTail.joined(separator: "\n"))
                        .font(.caption.monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 160)
            }
        }
    }

    private var phase: String {
        switch status.phase {
        case .preparing: return "Preparing SU2"
        case .solving: return "SU2 is solving"
        case .finishing: return "SU2 has ended: reading its results"
        case .moving: return "Moving the run into the project"
        case .ended, .failed, .cancelled: return "Ended"
        }
    }

    /// (limit − iteration) × SU2's own average time per iteration (section 3.5).
    private var remaining: Double? {
        guard let limit, let average = status.history.averageIterationTime, let done = status.status?.iterations,
              limit > done else { return nil }
        return Double(limit - done) * average
    }
}

func duration(_ seconds: Double) -> String {
    let s = Int(seconds.rounded())
    return s < 60 ? "\(s) s" : s < 3600 ? "\(s / 60) min \(s % 60) s" : "\(s / 3600) h \(s / 60 % 60) min"
}

/// SU2's residuals (log10, as it writes them) and CL, CD, CMy against the iteration, at most 2,000 points per series.
struct HistoryCharts: View {
    let history: SolverHistory

    private struct Point: Identifiable {
        let series: String
        let x: Double
        let y: Double
        var id: String { "\(series)/\(x)" }
    }

    private func points(_ columns: [String]) -> [Point] {
        let x = history.values("iteration")
        let step = max(1, x.count / 2000)
        var result: [Point] = []
        for column in columns {
            let y = history.values(column)
            guard y.count == x.count else { continue }
            for i in stride(from: 0, to: x.count, by: step) where x[i].isFinite && y[i].isFinite {
                result.append(Point(series: column, x: x[i], y: y[i]))
            }
        }
        return result
    }

    var body: some View {
        Chart(points(history.residualColumns)) { p in
            LineMark(x: .value("Iteration", p.x), y: .value("log10 residual", p.y))
                .foregroundStyle(by: .value("Residual", p.series))
        }
        .chartXAxisLabel("Iteration")
        .chartYAxisLabel("log10 residual")
        .frame(height: 150)
        HStack {
            ForEach(["cl", "cd", "cmy"].filter { history.columns.contains($0) }, id: \.self) { name in
                Chart(points([name])) { p in
                    LineMark(x: .value("Iteration", p.x), y: .value(name.uppercased(), p.y))
                }
                .chartYAxisLabel(name == "cmy" ? "CMy" : name.uppercased())
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 110)
            }
        }
    }
}

/// A run's verdict, coefficients and labels (D-014).
struct RunSummaryRows: View {
    let entry: RunEntry

    var body: some View {
        if let forces = entry.forces {
            LabeledContent("CL, CD, CMy", value: ["cl", "cd", "cmy"].map { forces.total($0).map(Fmt.number) ?? "?" }
                .joined(separator: "   "))
            if let ld = forces.liftToDrag { LabeledContent("L/D", value: Fmt.number(ld)) }
        }
        ForEach(Array((entry.labels?.lines ?? []).enumerated()), id: \.offset) { _, line in
            Label(line.text, systemImage: Fmt.icon(line.severity))
                .foregroundStyle(line.severity == "warning" ? Color.orange : Color.secondary)
                .font(.caption)
        }
        if let failure = entry.failure { Text(failure).foregroundStyle(.secondary) }
    }
}

/// The case's runs, newest first (section 3.5).
struct RunsRows: View {
    @Environment(AppModel.self) private var model
    let summary: CaseSummary

    var body: some View {
        Section {
            if summary.runEntries.isEmpty {
                Text("No runs yet.").foregroundStyle(.secondary)
            }
            ForEach(summary.runEntries) { entry in
                DisclosureGroup {
                    RunSummaryRows(entry: entry)
                    if let folder = model.project?.caseDirectory(summary.id).appendingPathComponent("runs/\(entry.id)") {
                        Button("Show in Finder") { Actions.showInFinder(folder) }
                    }
                } label: {
                    HStack {
                        Text(title(entry))
                        Spacer()
                        if let cl = entry.forces?.total("cl"), let cd = entry.forces?.total("cd") {
                            Text("CL \(Fmt.number(cl))  CD \(Fmt.number(cd))").monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } header: {
            Text("Runs")
        } footer: {
            Text("Each run keeps SU2's files, the case as run and the core's verdict in the case's runs folder. Results that are not converged, or come from a draft mesh, are labelled.")
        }
    }

    private func title(_ entry: RunEntry) -> String {
        guard let record = entry.record else { return entry.id }
        let when = record.started.formatted(date: .abbreviated, time: .shortened)
        let state = entry.status.map { $0.isConverged ? "converged" : $0.state } ?? "no verdict"
        return "\(when): \(record.outcome.rawValue), \(state)"
    }
}
