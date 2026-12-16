import Foundation
import Testing
@testable import AeroModel

// P8's run model (`Documentation/reports/app-solving.md`, sections 2-5), on the real core's outputs (session 22:
// `aerotrace solve status|history|forces` on the runs of `Scripts/cli-e2e.sh`, `case validate` on a RANS-SA case).

private enum Real {
    static let statusConverged = #"{"state":"converged","iterations":37,"residualDrop":4.168445018,"coefficients":{"cl":0.3162271069,"cd":-0.01232221235,"csf":0.000979616504,"cmx":-0.01063980013,"cmy":-0.02686972422,"cmz":0.002109075472,"liftToDrag":-25.66317621},"coefficientChange":{"cl":0.5295152277999999,"cd":0.30008385454,"window":37,"judged":false},"finished":true,"message":"The run converged: after 37 iterations the pressure residual has dropped 4.17 orders of magnitude from its largest value (target 4.00). The change of CL and CD is judged over 100 iterations and the run has 37, so it was not judged; CL changed by 4.26e-6 and CD by 2.67e-6 over the last 10 iterations."}"#
    /// The run the CLI stopped with SIGTERM after 7 iterations: the core reads it as maxIterations (fact 2).
    static let statusStopped = #"{"state":"maxIterations","iterations":7,"residualDrop":0.21879136,"coefficients":{"cl":0.2011826223,"cd":-0.05562568464,"csf":0.0009723247483,"cmx":-0.01131816775,"cmy":0.0108994434,"cmz":0.00251654371,"liftToDrag":-3.616721729},"coefficientChange":{"cl":0.5295152277999999,"cd":0.30008385454,"window":7,"judged":false},"finished":true,"message":"The result is NOT converged: SU2 stopped after 7 of 1000 iterations and the pressure residual has dropped 0.22 orders of magnitude from its largest value (target 4.00). Treat the coefficients as indicative only."}"#
    static let statusNotStarted = #"{"state":"notStarted","iterations":0,"residualDrop":null,"coefficients":{"cl":null,"cd":null,"csf":null,"cmx":null,"cmy":null,"cmz":null,"liftToDrag":null},"coefficientChange":{"cl":null,"cd":null,"window":0,"judged":false},"finished":false,"message":"The solver has not completed an iteration yet."}"#
    static let historyNotStarted = #"{"rows":0,"from":0,"columns":[],"series":{}}"#
    /// The stopped run's history from row 5.
    static let historyFrom5 = #"{"rows":7,"from":5,"columns":["Time_Iter","Outer_Iter","iteration","iterationTime","averageIterationTime","rmsPressure","rmsVelocityX","rmsVelocityY","rmsVelocityZ","linearIterations","linearResidual","MinDT","MaxDT","minCfl","maxCfl","avgCfl","RefForce","cd","cl","csf","cmx","cmy","cmz","cfx","cfy","cfz","liftToDrag","relRmsPressure","relRmsVelocityX","relRmsVelocityY","relRmsVelocityZ"],"series":{"Time_Iter":[0,0],"Outer_Iter":[0,0],"iteration":[5,6],"iterationTime":[0.092086,0.092248],"averageIterationTime":[0.091584,0.09167885714],"rmsPressure":[-3.872950684,-3.905915527],"rmsVelocityX":[-3.476124295,-3.51296781],"rmsVelocityY":[-3.557183432,-3.599638679],"rmsVelocityZ":[-3.392096426,-3.433731925],"linearIterations":[5,5],"linearResidual":[-2.092742726,-2.065190005],"MinDT":[0.04188707232,0.04993903927],"MaxDT":[7.067060869,8.392136552],"minCfl":[29.85984,35.831808],"maxCfl":[29.85984,35.831808],"avgCfl":[29.85984,35.831808],"RefForce":[2.0,2.0],"cd":[-0.05424823894,-0.05562568464],"cl":[0.2477295748,0.2011826223],"csf":[0.001005417315,0.0009723247483],"cmx":[-0.01198611255,-0.01131816775],"cmy":[0.007548580741,0.0108994434],"cmz":[0.002651559008,0.00251654371],"cfx":[-0.07563286311,-0.07294823299],"cfy":[0.001005417315,0.0009723247483],"cfz":[0.2420588434,0.1955689638],"liftToDrag":[-4.566592016,-3.616721729],"relRmsPressure":[-0.1858265172,-0.21879136],"relRmsVelocityX":[0.0,-0.03684351542],"relRmsVelocityY":[0.0,-0.04245524736],"relRmsVelocityZ":[-0.0003380505404,-0.04197354927]}}"#
    /// The converged inviscid run's forces, asked with the case before the reference values were copied (two notes).
    static let forcesInviscid = #"{"coefficients":{"cl":{"total":0.316227,"pressure":0.316227,"friction":0.0,"momentum":0.0},"cd":{"total":-0.012322,"pressure":-0.012322,"friction":0.0,"momentum":0.0},"csf":{"total":0.00098,"pressure":0.00098,"friction":0.0,"momentum":0.0},"cmx":{"total":-0.01064,"pressure":-0.01064,"friction":0.0,"momentum":0.0},"cmy":{"total":-0.02687,"pressure":-0.02687,"friction":0.0,"momentum":0.0},"cmz":{"total":0.002109,"pressure":0.002109,"friction":0.0,"momentum":0.0},"cfx":{"total":-0.039836,"pressure":-0.039836,"friction":0.0,"momentum":0.0},"cfy":{"total":0.00098,"pressure":0.00098,"friction":0.0,"momentum":0.0},"cfz":{"total":0.31395,"pressure":0.31395,"friction":0.0,"momentum":0.0}},"forces":{"lift":697.2805453165005,"drag":-27.170010401989455,"side":2.1609000319712437},"liftToDrag":-25.663176,"reference":{"area":4.0,"length":1.0,"momentOrigin":[0.25,0.0,0.0],"dynamicPressure":551.2500081559295},"source":"solver","notes":["The case passed in differs from the one this run was prepared with (case.snapshot.json): the forces use the run's own dynamic pressure and reference values.","Inviscid (Euler) flow has no viscous stresses: friction is zero by construction and all forces are pressure forces. Pressure drag on coarse meshes is unreliable and can even have the wrong sign."]}"#
    /// The laminar run, 5 iterations (fact 8): friction parts, no notes.
    static let forcesLaminar = #"{"coefficients":{"cl":{"total":0.431058,"pressure":0.43106,"friction":-2e-06,"momentum":0.0},"cd":{"total":0.122381,"pressure":0.122362,"friction":1.9e-05,"momentum":0.0},"csf":{"total":-4.1e-05,"pressure":-4.1e-05,"friction":-0.0,"momentum":0.0},"cmx":{"total":0.000995,"pressure":0.000995,"friction":-0.0,"momentum":0.0},"cmy":{"total":-0.056003,"pressure":-0.056003,"friction":0.0,"momentum":0.0},"cmz":{"total":0.0013,"pressure":0.0013,"friction":-0.0,"momentum":0.0},"cfx":{"total":0.084346,"pressure":0.084327,"friction":1.9e-05,"momentum":0.0},"cfy":{"total":-4.1e-05,"pressure":-4.1e-05,"friction":-0.0,"momentum":0.0},"cfz":{"total":0.440084,"pressure":0.440084,"friction":-0.0,"momentum":0.0}},"forces":{"lift":950.4829040627147,"drag":269.85010899252325,"side":-0.09040500133757244},"liftToDrag":3.522265,"reference":{"area":4.0,"length":1.0,"momentOrigin":[0.25,0.0,0.0],"dynamicPressure":551.2500081559295},"source":"solver","notes":[]}"#
    static let validationRANS = #"{"ok":true,"errors":0,"warnings":1,"issues":[{"severity":"warning","code":"boundary_layer_unresolved","path":"case.mesh.boundaryLayer","message":"The mesh has no boundary-layer prism layers, so the near-wall flow is under-resolved: skin friction and viscous drag are unreliable. Pressure distribution and lift are affected much less."}]}"#
}

@Test func theCoresStatusOfAConvergedAStoppedAndANotStartedRun() throws {
    let converged = try SolverStatus.parse(Data(Real.statusConverged.utf8))
    #expect(converged.isConverged && converged.iterations == 37 && converged.residualDrop == 4.168445018)
    #expect(converged.coefficients["cl"] == 0.3162271069 && converged.finished && converged.message.hasPrefix("The run converged"))
    let stopped = try SolverStatus.parse(Data(Real.statusStopped.utf8))
    #expect(!stopped.isConverged && stopped.state == "maxIterations" && stopped.iterations == 7)
    #expect(stopped.message.contains("NOT converged"))
    let fresh = try SolverStatus.parse(Data(Real.statusNotStarted.utf8))
    #expect(fresh.state == "notStarted" && fresh.residualDrop == nil && fresh.coefficients.isEmpty && !fresh.finished)
    #expect(throws: CoreReportError.self) { try SolverStatus.parse(Data(#"{"state":"running"}"#.utf8)) }
}

@Test func theHistoryIsReadInPartsWithoutSkippingOrRepeatingRows() throws {
    var history = SolverHistory()
    try history.append(Data(Real.historyNotStarted.utf8))
    #expect(history.rows == 0 && history.columns.isEmpty)
    // The real part from row 5 is refused before rows 0-4 are read.
    #expect(throws: CoreReportError.self) { try history.append(Data(Real.historyFrom5.utf8)) }
    // Rows 0-4 in the core's format (made here from the real part's columns), then the real part.
    guard case .object(let real) = try JSONDecoder().decode(JSONValue.self, from: Data(Real.historyFrom5.utf8)),
          case .array(let columns)? = real["columns"] else { Issue.record("fixture"); return }
    var series: [String: JSONValue] = [:]
    for case .string(let name) in columns { series[name] = .array((0..<5).map { .number(Double($0)) }) }
    let first: JSONValue = .object(["rows": .number(5), "from": .number(0), "columns": .array(columns), "series": .object(series)])
    try history.append(try JSONEncoder().encode(first))
    try history.append(Data(Real.historyFrom5.utf8))
    #expect(history.rows == 7 && history.values("iteration") == [0, 1, 2, 3, 4, 5, 6])
    #expect(history.values("cl").last == 0.2011826223)
    #expect(history.residualColumns == ["rmsPressure", "rmsVelocityX", "rmsVelocityY", "rmsVelocityZ"])
    #expect(history.averageIterationTime == 0.09167885714)
    // Asked again from row 7 while nothing new is written: nothing changes; a part from an older row is refused.
    try history.append(Data(#"{"rows":7,"from":7,"columns":[],"series":{}}"#.utf8))
    #expect(history.rows == 7)
    #expect(throws: CoreReportError.self) { try history.append(Data(Real.historyFrom5.utf8)) }
}

@Test func theCoresForcesWithTheirParts() throws {
    let inviscid = try SolverForces.parse(Data(Real.forcesInviscid.utf8))
    #expect(inviscid.total("cl") == 0.316227 && inviscid.total("cd") == -0.012322 && inviscid.source == "solver")
    #expect(inviscid.notes.count == 2 && inviscid.liftToDrag == -25.663176 && inviscid.dynamicPressure == 551.2500081559295)
    let laminar = try SolverForces.parse(Data(Real.forcesLaminar.utf8))
    #expect(laminar.coefficients["cd"]?.friction == 1.9e-05 && laminar.notes.isEmpty && laminar.lift == 950.4829040627147)
    #expect(throws: CoreReportError.self) { try SolverForces.parse(Data(#"{"coefficients":{}}"#.utf8)) }
}

@Test func runIDsAndRunRecords() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 0, minute: 15, second: 7))!
    #expect(RunID.make(date: date, random: 0x3fa2) == "run-20261202T001507Z-3fa2")
    #expect(RunID.isValid("run-20261202T001507Z-3fa2") && RunID.isValid(RunID.make()))
    #expect(!RunID.isValid("run-20261202T001507Z-3FA2") && !RunID.isValid("probe-20261118") && !RunID.isValid(".incoming-x"))
    #expect(RunRecord.sha256(Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    #expect(RunRecord.su2Version(log: #"|   / __| | | |_  )   Release 8.6.0 "Harrier"     |"#) == "8.6.0")
    #expect(RunRecord.su2Version(log: "no banner") == nil)
    var record = RunRecord(runID: "run-20261202T001507Z-3fa2", caseID: "c1", caseName: "Case 1", project: "/p",
                           meshID: "mesh-1", engine: .init(executable: "/tmp/SU2_CFD"),
                           owner: .init(pid: 42, processStart: 1.5), started: date, meshPreset: "draft", physics: "inviscid")
    record.ended = date.addingTimeInterval(7.25)
    record.exit = .init(code: 0, signalled: false, cancelled: false)
    record.outcome = .finished
    record.notes = ["a note"]
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aerotrace-run-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try record.write(into: folder)
    #expect(try RunRecord.read(in: folder) == record)
}

@Test func labelsFollowD014AndTheCoresOwnWords() throws {
    let converged = try SolverStatus.parse(Data(Real.statusConverged.utf8))
    let forces = try SolverForces.parse(Data(Real.forcesInviscid.utf8))
    var record = RunRecord(runID: "run-20261202T001507Z-3fa2", caseID: "c1", caseName: "Case 1", project: "/p",
                           meshID: "mesh-1", engine: .init(executable: "/tmp/SU2_CFD"), owner: .init(pid: 1, processStart: nil),
                           meshPreset: "draft", physics: "inviscid")
    record.outcome = .finished
    let draft = RunLabels.make(record: record, status: converged, forces: forces, validation: [])
    #expect(draft.indicative && !draft.dragReliable)
    #expect(draft.lines.map(\.text) == [converged.message, "Draft mesh: the results are indicative only.",
                                        "Drag is not reliable: inviscid flow has no friction; the mesh is a draft."] + forces.notes)
    #expect(draft.lines[0].severity == "info")

    // A viscous run on a balanced mesh: no prism layers, so drag is not reliable, with the core's warning.
    let issues = try CoreIssue.parse(validation: Data(Real.validationRANS.utf8))
    record.physics = "ransSA"
    record.meshPreset = "balanced"
    let viscous = RunLabels.make(record: record, status: converged, forces: nil, validation: issues)
    #expect(!viscous.indicative && !viscous.dragReliable)
    #expect(viscous.lines.map(\.text) == [converged.message, "Drag is not reliable: the mesh has no boundary-layer prism layers.",
                                          issues[0].message])
    // Were prism layers there (no warning), a converged viscous balanced run would be reliable.
    #expect(RunLabels.make(record: record, status: converged, forces: nil, validation: []).dragReliable)

    // Cancelled and failed runs say so first.
    let stopped = try SolverStatus.parse(Data(Real.statusStopped.utf8))
    record.outcome = .cancelled
    let cancelled = RunLabels.make(record: record, status: stopped, forces: nil, validation: issues)
    #expect(cancelled.lines.first?.text == "Cancelled after 7 iterations." && cancelled.lines[1].severity == "warning")
    record.outcome = .failed
    record.outcomeDetail = "SU2 ended with exit code 1."
    #expect(RunLabels.make(record: record, status: nil, forces: nil, validation: []).lines.first?.text
            == "Failed: SU2 ended with exit code 1.")
}
