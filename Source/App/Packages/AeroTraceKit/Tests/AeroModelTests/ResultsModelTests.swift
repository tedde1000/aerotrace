import Foundation
import Testing
@testable import AeroModel

// P9's results model (`Documentation/reports/app-results.md`, sections 2-5) on the real core's outputs
// (`ResultsFixtures.swift`).

@Test func theCoresResultsInfoOfTheWingRunAndOfTheFixture() throws {
    let wing = try ResultsInfo.parse(Data(ResultsReal.infoWing.utf8))
    #expect(wing.points == 18983 && wing.cells == 91343 && wing.hasVolume && wing.hasSurface && wing.physics == "inviscid")
    #expect(wing.surface == ResultsInfo.Surface(points: 6269, triangles: 12534, closed: true, components: 1))
    #expect(wing.freeStream?.speed == 30 && wing.freeStream.map { abs($0.dynamicPressure - 551.25) < 1e-3 } == true)
    #expect(wing.issues.map(\.code) == ["totalPressureAboveFreeStream", "inviscid"])
    #expect(wing.issues[0].severity == "warning" && wing.issues[0].message.hasPrefix("The total-pressure coefficient reaches 1.333"))
    #expect(wing.fields.count == 13)
    #expect(wing.surfaceFields.map(\.id) == ["pressure", "pressureCoefficient", "totalPressureCoefficient", "velocityMagnitude",
                                             "velocityX", "velocityY", "velocityZ", "density"])
    let q = try #require(wing.field("qCriterion"))
    #expect(!q.onSurface && q.onVolume && q.unit == "1/s^2" && q.source == "derived" && q.groupTitle == "Vorticity")
    // Fact 2: the info's range spans both grids (34.08 m/s; the surface's own maximum is 30.19).
    #expect(wing.field("velocityMagnitude")?.range.map { abs($0.maximum - 34.0811) < 1e-3 } == true)
    let density = try #require(wing.field("density")?.range)
    #expect(density.minimum == density.maximum)
    let cp = try #require(wing.field("pressureCoefficient"))
    #expect(cp.unitText == "no unit" && cp.sourceText == "written by SU2" && cp.definition.hasPrefix("SU2's Pressure_Coefficient"))
    #expect(wing.field("totalPressureCoefficient")?.sourceText == "computed by the core from SU2's values")

    let fixture = try ResultsInfo.parse(Data(ResultsReal.infoFixture.utf8))
    #expect(!fixture.hasVolume && fixture.hasSurface && fixture.points == 6257 && fixture.surface?.triangles == 12510)
    #expect(fixture.surfaceFields.count == 8 && fixture.fields.count == 8)
    #expect(fixture.field("pressureCoefficient")?.range.map { abs($0.minimum + 2.085336) < 1e-6 } == true)

    // A field without a finite value: the core writes "range": null.
    let first = #""range":[-1149.5416259765625,587.2373046875]"#
    #expect(ResultsReal.infoFixture.contains(first))
    let nulled = try ResultsInfo.parse(Data(ResultsReal.infoFixture.replacingOccurrences(of: first, with: #""range":null"#).utf8))
    #expect(nulled.fields[0].range == nil && nulled.fields[1].range != nil)
    #expect(throws: CoreReportError.self) { try ResultsInfo.parse(Data(#"{"points":1}"#.utf8)) }
}

@Test func theColourMapsHaveTheirEndsAndTheirLightness() {
    #expect(abs(ColorMap.lightness(SIMD3(1, 1, 1)) - 100) < 0.01 && abs(ColorMap.lightness(.zero)) < 0.01)
    #expect(abs(ColorMap.lightness(SIMD3(repeating: 0.5)) - 53.39) < 0.02)
    for map in ColorMap.allCases {
        let table = map.table()
        #expect(table.count == 256)
        #expect(table.allSatisfy { c in (0...2).allSatisfy { c[$0] >= 0 && c[$0] <= 1 } }, "\(map)")
        for i in [0, 1, 100, 255] { #expect(table[i] == map.color(at: Double(i) / 255)) }
        #expect(ColorMap.sample(table, at: 0) == table[0] && ColorMap.sample(table, at: 1) == table[255])
        #expect(ColorMap.sample(table, at: -3) == table[0] && ColorMap.sample(table, at: 7) == table[255])
    }
    // Cool to warm: the paper's ends, its grey middle (L* 88), lightness up to the middle and down after.
    let cw = ColorMap.coolToWarm
    #expect(simdDistance(cw.color(at: 0), SIMD3(59, 76, 192) / 255) < 1.0 / 255)
    #expect(simdDistance(cw.color(at: 1), SIMD3(180, 4, 38) / 255) < 1.0 / 255)
    let middle = cw.color(at: 0.5)
    #expect(abs(middle.x - 0.865) < 0.005 && abs(middle.y - 0.865) < 0.005 && abs(middle.z - 0.865) < 0.005)
    let cwL = cw.table().map(ColorMap.lightness)
    #expect(zip(cwL[0..<127], cwL[1..<128]).allSatisfy { $0 < $1 })
    #expect(zip(cwL[128..<255], cwL[129..<256]).allSatisfy { $0 > $1 })
    // Viridis and Grey: lightness strictly increasing (section 3.4).
    #expect(simdDistance(ColorMap.viridis.color(at: 0), SIMD3(0x44, 0x01, 0x54) / 255) < 1e-12)
    #expect(simdDistance(ColorMap.viridis.color(at: 1), SIMD3(0xFD, 0xE7, 0x25) / 255) < 1e-12)
    for map in [ColorMap.viridis, .grey] {
        let l = map.table().map(ColorMap.lightness)
        #expect(zip(l.dropLast(), l.dropFirst()).allSatisfy { $0 < $1 }, "\(map)")
    }
    // Turbo (the user's request, D-028), coefficients from memory: its shape is checked instead of its numbers: dark at
    // both ends, bright in the middle, and blue, then green, then red as the largest channel.
    let turbo = ColorMap.turbo
    #expect(ColorMap.lightness(turbo.color(at: 0)) < 30 && ColorMap.lightness(turbo.color(at: 1)) < 45)
    #expect((turbo.table().map(ColorMap.lightness).max() ?? 0) > 85)
    func largest(_ t: Double) -> Int {
        let c = turbo.color(at: t)
        return c.x >= c.y && c.x >= c.z ? 0 : c.y >= c.z ? 1 : 2
    }
    #expect(largest(0.15) == 2 && largest(0.45) == 1 && largest(0.85) == 0 && turbo.title == "Rainbow (Turbo)")
}

@Test func rangesAndTheColouringOfTheCoresValues() throws {
    let auto = ColorRange.automatic(minimum: -2.085336208343506, maximum: 1.0652830600738525)
    #expect(auto.lower == -2.085336208343506 && auto.upper == 1.0652830600738525 && !auto.isZeroWidth)
    #expect(auto.legendValues.count == 5 && auto.legendValues.first == auto.lower && auto.legendValues.last == auto.upper)
    #expect(auto.coordinate(auto.lower) == 0 && auto.coordinate(auto.upper) == 1)
    #expect(throws: ColorRangeError.notNumbers) { try ColorRange.manual(from: nil, to: 1) }
    #expect(throws: ColorRangeError.notNumbers) { try ColorRange.manual(from: 0, to: .infinity) }
    #expect(throws: ColorRangeError.notIncreasing) { try ColorRange.manual(from: 1, to: 1) }
    #expect(throws: ColorRangeError.notIncreasing) { try ColorRange.manual(from: 2, to: 1) }
    // Finer than Float spacing is still a range: the coordinate is computed in Double, the GPU never divides.
    let fine = try ColorRange.manual(from: 101325, to: 101325.001)
    #expect(fine.coordinate(101325.0005) > 0.49 && fine.coordinate(101325.0005) < 0.51)
    #expect(ColorRange.symmetric(around: auto) == ColorRange(lower: -2.085336208343506, upper: 2.085336208343506))
    #expect(ColorRange.symmetric(around: ColorRange(lower: 0, upper: 0)) == nil)

    // Density of an incompressible run: one value, the map's middle, one legend value.
    let density = ColorRange.automatic(minimum: 1.225, maximum: 1.225)
    #expect(density.isZeroWidth && density.coordinate(1.225) == 0.5 && density.legendValues == [1.225])
    let constant = ScalarColoring(values: [1.225, 1.225], range: density)
    #expect(constant.coordinates == [0.5, 0.5] && constant.flags == [1, 1] && constant.belowCount == 0)

    // No value: flag 0, value 0, counted; outside a manual range: counted, the GPU clamps.
    let manual = try ColorRange.manual(from: 2, to: 4)
    let c = ScalarColoring(values: [.nan, -.infinity, 1, 2, 3, 5], range: manual)
    #expect(c.flags == [0, 0, 1, 1, 1, 1] && c.coordinates == [0, 0, -0.5, 0, 0.5, 1.5])
    #expect(c.noValueCount == 2 && c.belowCount == 1 && c.aboveCount == 1 && !c.hasNoFiniteValue && c.vertexCount == 6)
    let none = ScalarColoring(values: [.nan, .nan], range: .automatic(minimum: 0, maximum: 0))
    #expect(none.hasNoFiniteValue && none.flags == [0, 0])
}

@Test func theProvenanceLineFollowsHowSU2Stopped() {
    var record = RunRecord(runID: "run-20261202T070000Z-0001", caseID: "c", caseName: "Wing", project: "/p", meshID: "m",
                           engine: .init(executable: "/su2"), owner: .init(pid: 1, processStart: nil), meshPreset: "draft",
                           physics: "inviscid")
    let status = SolverStatus(state: "converged", iterations: 37, residualDrop: 4.2, coefficients: [:], finished: true,
                              message: "converged")
    #expect(ResultsProvenance.line(record: record, status: status).severity == "warning")  // running, no exit
    record.outcome = .finished
    record.exit = .init(code: 0, signalled: false, cancelled: false)
    let last = ResultsProvenance.line(record: record, status: status)
    #expect(last.severity == "info" && last.text == "SU2 wrote these fields when it stopped, after 37 iterations (the core's count).")
    #expect(ResultsProvenance.line(record: record, status: nil).text.hasSuffix("after its last iteration."))
    record.outcome = .cancelled
    record.exit = .init(code: 0, signalled: false, cancelled: true)
    #expect(ResultsProvenance.claimsLastIteration(record))
    record.exit = .init(code: 9, signalled: true, cancelled: true)  // killed after the grace
    #expect(!ResultsProvenance.claimsLastIteration(record))
    #expect(ResultsProvenance.line(record: record, status: status).text.contains("may be from an earlier iteration"))
    record.outcome = .failed
    record.exit = .init(code: 1, signalled: false, cancelled: false)
    #expect(!ResultsProvenance.claimsLastIteration(record))
    record.outcome = .interrupted
    record.exit = nil
    #expect(!ResultsProvenance.claimsLastIteration(record))
    // No convergence line without a verdict: RunLabels says so itself.
    #expect(RunLabels.make(record: record, status: nil, forces: nil, validation: []).lines.map(\.text).contains(RunLabels.noVerdict))
}

private func simdDistance(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { ((a - b) * (a - b)).sum().squareRoot() }

@Test func theCoresProbeInTheWakeInsideTheBodyAndBeyondTheDomain() throws {
    let wake = try ProbeResult.parse(Data(ResultsReal.probeWake.utf8))
    #expect(wake.inside && wake.interpolated && wake.values.count == 13)
    #expect(wake.values["pressureCoefficient"].map { abs($0 + 0.034961) < 1e-6 } == true)
    #expect(wake.nearestDistance.map { abs($0 - 0.0973499) < 1e-6 } == true && wake.nearestValues.count == 13)
    #expect(wake.nearestPosition?.count == 3 && wake.nearestIndex != nil)
    for text in [ResultsReal.probeInsideBody, ResultsReal.probeBeyond] {
        let out = try ProbeResult.parse(Data(text.utf8))
        #expect(!out.inside && !out.interpolated && out.values.isEmpty && out.nearestDistance != nil)
    }
    #expect(try ProbeResult.parse(Data(ResultsReal.probeBeyond.utf8)).nearestDistance.map { $0 > 50 } == true)
    #expect(throws: CoreReportError.self) { try ProbeResult.parse(Data(#"{"inside":true}"#.utf8)) }
}

// P11 (app-results.md, section 13): forces with and without their parts, the core's integration, the comparison rows.

@Test func forcesWithTheirPartsWithoutThemAndTheCoresIntegration() throws {
    let su2 = try SolverForces.parse(Data(ResultsReal.laminarSU2.utf8))
    #expect(su2.source == "solver" && su2.notes.isEmpty && su2.surface == nil)
    #expect(su2.referenceArea == 4 && su2.referenceLength == 1 && su2.momentOrigin == [0.25, 0, 0])
    let cd = try #require(su2.coefficients["cd"])
    #expect(cd.total == 0.123405 && cd.pressure == 0.123386 && cd.friction == 1.9e-05 && cd.momentum == 0)
    let core = try SolverForces.parse(Data(ResultsReal.laminarCore.utf8))
    #expect(core.source == "integration" && core.surface?.triangles == 12534 && core.surface?.components == 1)
    #expect(core.notes.first?.hasPrefix("The friction part integrates SU2's skin-friction coefficient") == true)
    // Without forces_breakdown.dat: the totals from the history, the parts nil (never 0), the core's note first.
    let history = try SolverForces.parse(Data(ResultsReal.forcesWithoutBreakdown.utf8))
    #expect(history.source == "history" && history.coefficients["cl"]?.total == 0.281358334)
    #expect(history.coefficients["cl"]?.pressure == nil && history.coefficients["cl"]?.friction == nil)
    #expect(history.notes.first?.hasPrefix("SU2 has not written forces_breakdown.dat") == true)

    // The rows: SU2's parts in their own columns (the laminar parts differ, so a swap fails), the core's total, the
    // difference, CD marked when drag is not reliable.
    let comparison = ForcesComparison(solver: su2, core: core, dragReliable: false)
    #expect(comparison.rows.map(\.id) == ForcesComparison.order)
    let row = try #require(comparison.rows.first { $0.id == "cd" })
    #expect(row.solver?.pressure == 0.123386 && row.solver?.friction == 1.9e-05 && row.dragMarked)
    #expect(row.core.map { abs($0 - 0.123404828) < 1e-9 } == true)
    #expect(row.difference.map { abs($0 - (0.123404828 - 0.123405)) < 1e-9 } == true)
    #expect(comparison.rows.filter(\.dragMarked).map(\.id) == ["cd"])
    #expect(ForcesComparison(solver: su2, core: core, dragReliable: true).rows.allSatisfy { !$0.dragMarked })
    let alone = ForcesComparison(solver: history, core: nil, dragReliable: false)
    #expect(alone.rows.first?.core == nil && alone.rows.first?.difference == nil && alone.rows.first?.solver?.friction == nil)
}
