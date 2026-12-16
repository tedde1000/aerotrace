import Foundation
import Testing
@testable import AeroModel

private func object(_ data: Data) throws -> [String: JSONValue] {
    guard case .object(let root) = try JSONDecoder().decode(JSONValue.self, from: data) else {
        throw CaseEditError(detail: "not an object")
    }
    return root
}

private func mesh(_ data: Data) throws -> [String: JSONValue] {
    guard case .object(let m)? = try object(data)["mesh"] else { throw CaseEditError(detail: "no mesh") }
    return m
}

private func wake(_ data: Data) throws -> [String: JSONValue] {
    guard case .object(let w)? = try mesh(data)["wake"] else { throw CaseEditError(detail: "no wake") }
    return w
}

@Test func meshCapabilitiesFromTheCore() throws {
    let caps = try MeshCapabilities.parse(capabilities: Data(Fixtures.capabilitiesWithPresets.utf8))
    #expect(caps.presets.map(\.id) == ["draft", "balanced", "high"])
    #expect(caps.presets.map(\.label) == ["Draft", "Balanced", "High quality"])
    #expect(caps.presets[1].description == "Reasonable accuracy at moderate cost.")
    #expect(caps.presets[1].values == MeshPresetValues(surfaceSize: 0.02, minSize: 0.005, farSize: 2.5,
                                                       growthRate: 1.22, curvatureElements: 20, wakeSize: 0.1))
    #expect(caps.surfaceRemeshing && !caps.boundaryLayers && !caps.curvatureRefinement)
    // The trimmed fixture of session 12 has no presets: an error, not an empty picker.
    #expect(throws: CoreReportError.self) { try MeshCapabilities.parse(capabilities: Data(Fixtures.capabilities.utf8)) }
}

@Test func meshSettingsFromTheNormalisedCase() throws {
    let settings = try CaseMeshSettings.parse(normalizedCase: Data(Fixtures.defaultCase.utf8))
    #expect(settings.preset == "draft" && !settings.isCustom)
    #expect(settings.values == MeshPresetValues(surfaceSize: 0.04, minSize: 0.01, farSize: 3.0, growthRate: 1.3,
                                                curvatureElements: 12, wakeSize: 0.2))
    #expect(settings.wakeEnabled && settings.wakeLength == 2.0 && settings.optimize && settings.remeshSurface)
}

@Test func pickingAPresetWritesItsValuesAndKeepsUnknownKeys() throws {
    let stored = Data(#"{"schema":1,"mesh":{"preset":"draft","later":7,"wake":{"enabled":false,"extra":"x"}},"x":1}"#.utf8)
    let balanced = MeshPresetValues(surfaceSize: 0.02, minSize: 0.005, farSize: 2.5, growthRate: 1.22,
                                    curvatureElements: 20, wakeSize: 0.1)
    let edited = try CaseMeshChange.preset(id: "balanced", values: balanced).apply(to: stored)
    let m = try mesh(edited)
    #expect(m["preset"] == .string("balanced"))
    #expect(m["surfaceSize"] == .number(0.02) && m["minSize"] == .number(0.005) && m["farSize"] == .number(2.5))
    #expect(m["growthRate"] == .number(1.22) && m["curvatureElements"] == .number(20))
    #expect(m["later"] == .number(7))
    let w = try wake(edited)
    #expect(w["size"] == .number(0.1) && w["enabled"] == .bool(false) && w["extra"] == .string("x"))
    #expect(try object(edited)["x"] == .number(1))
}

@Test func editingAFixedNumberMakesTheCaseCustom() throws {
    let stored = Data(Fixtures.defaultCase.utf8)
    let inEffect = try CaseMeshSettings.parse(normalizedCase: stored).values
    let edited = try CaseMeshChange.numbers([.surfaceSize: 0.03], inEffect: inEffect).apply(to: stored)
    let m = try mesh(edited)
    #expect(m["preset"] == .string("custom"))
    #expect(m["surfaceSize"] == .number(0.03))
    // The other values in effect are written as they were, so nothing jumps.
    #expect(m["farSize"] == .number(3.0) && m["growthRate"] == .number(1.3) && m["minSize"] == .number(0.01))
    let w = try wake(edited)
    #expect(m["curvatureElements"] == .number(12) && w["size"] == .number(0.2))
    #expect(m["optimize"] == .bool(true) && m["remeshSurface"] == .bool(true))
    #expect(throws: CaseEditError.self) {
        try CaseMeshChange.numbers([.farSize: .nan], inEffect: inEffect).apply(to: stored)
    }
}

@Test func wakeAndFlagsAreMergedKeyByKey() throws {
    let stored = Data(Fixtures.defaultCase.utf8)
    let off = try CaseMeshChange.wake(enabled: false, length: nil).apply(to: stored)
    #expect(try wake(off) == ["enabled": .bool(false), "length": .number(2.0), "size": .number(0.2)])
    let longer = try CaseMeshChange.wake(enabled: nil, length: 3.5).apply(to: off)
    #expect(try wake(longer)["length"] == .number(3.5) && (try wake(longer))["enabled"] == .bool(false))
    let flags = try CaseMeshChange.flags(optimize: false, remeshSurface: nil).apply(to: stored)
    #expect(try mesh(flags)["optimize"] == .bool(false) && (try mesh(flags))["remeshSurface"] == .bool(true))
    #expect(try mesh(flags)["preset"] == .string("draft"))
    #expect(throws: CaseEditError.self) { try CaseMeshChange.wake(enabled: nil, length: .infinity).apply(to: stored) }
    let badWake = Data(#"{"mesh":{"wake":3}}"#.utf8)
    #expect(throws: CaseEditError.self) { try CaseMeshChange.wake(enabled: true, length: nil).apply(to: badWake) }
}

@Test func meshReportFromTheCore() throws {
    let report = try MeshReport.parse(Data(Fixtures.wingMeshReport.utf8))
    #expect(report.ok && report.verdict == "good" && !report.isUnusable)
    #expect(report.nodes == 73488 && report.cells == 371997)
    #expect(report.cellTypes == [MeshReport.CellTypeCount(type: "tetrahedron", count: 371997)])
    let quality = try #require(report.quality)
    #expect(quality.measure == "radiusRatio" && quality.histogramEdges.count == 21 && quality.histogramCounts.count == 20)
    #expect(abs(try #require(quality.minimum) - 0.11747432049407197) < 1e-15)
    #expect(quality.poorCells == 0 && quality.invertedCells == 0)
    #expect(quality.histogramCounts.reduce(0, +) == 371997)
    let wall = try #require(report.wall)
    #expect(abs(try #require(wall.relativeDifference) - -0.0010627571651526345) < 1e-15)
    #expect(report.issues.isEmpty)

    // The core writes null where it has no number: no cells, or no volume from mesh-inputs.json (mesh_report.cpp).
    var nulls = try object(Data(Fixtures.wingMeshReport.utf8))
    guard case .object(var q)? = nulls["quality"], case .object(var w)? = nulls["wall"] else {
        Issue.record("fixture without quality or wall"); return
    }
    for key in ["minimum", "mean", "maximum"] { q[key] = .null }
    w["expectedVolume"] = .null
    w["relativeDifference"] = .null
    nulls["quality"] = .object(q)
    nulls["wall"] = .object(w)
    let partial = try MeshReport.parse(JSONEncoder().encode(JSONValue.object(nulls)))
    #expect(partial.quality?.minimum == nil && partial.quality?.mean == nil && partial.quality?.histogramCounts.count == 20)
    #expect(partial.wall?.enclosedVolume != nil && partial.wall?.expectedVolume == nil && partial.wall?.relativeDifference == nil)
    w["enclosedVolume"] = .string("x")
    nulls["wall"] = .object(w)
    #expect(throws: CoreReportError.self) { try MeshReport.parse(JSONEncoder().encode(JSONValue.object(nulls))) }

    var unusable = try object(Data(Fixtures.wingMeshReport.utf8))
    unusable["ok"] = .bool(false)
    unusable["verdict"] = .string("unusable")
    unusable["issues"] = .array([.object(["severity": .string("error"), "code": .string("inverted_cells"),
                                          "path": .string(""), "message": .string("3 cells are inverted.")])])
    let bad = try MeshReport.parse(JSONEncoder().encode(JSONValue.object(unusable)))
    #expect(bad.isUnusable && !bad.ok && bad.issues.first?.message == "3 cells are inverted.")
    #expect(throws: CoreReportError.self) { try MeshReport.parse(Data(#"{"ok":true}"#.utf8)) }
}

@Test func meshEstimateFromTheCore() throws {
    let estimate = try MeshEstimate.parse(Data(Fixtures.wingMeshEstimate.utf8))
    #expect(estimate.cells == 76706 && estimate.nodes == 15040 && estimate.surfaceTriangles == 12482)
    #expect(estimate.confidence == "rough" && abs(estimate.memoryMB - 275.0584439568726) < 1e-9)
    #expect(estimate.meshSeconds > 1.3 && estimate.solveSecondsPerIteration > 0.08)
}
