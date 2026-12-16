import Foundation
import Testing
@testable import AeroModel

private func object(_ data: Data) throws -> [String: JSONValue] {
    guard case .object(let root) = try JSONDecoder().decode(JSONValue.self, from: data) else {
        throw CaseEditError(detail: "not an object")
    }
    return root
}

@Test func theCoresDefaultCaseHasNoGeometryInMetres() throws {
    let geometry = try CaseGeometry.parse(normalizedCase: Data(Fixtures.defaultCase.utf8))
    #expect(geometry == CaseGeometry(file: ""))
    #expect(geometry.unit == .metres && geometry.forwardAxis == .minusX && geometry.upAxis == .plusZ)
    #expect(!geometry.hasRotationOrTranslation)
    let missing = Fixtures.defaultCase.replacingOccurrences(of: #""scale":1.0"#, with: #""scale":"1""#)
    #expect(throws: CoreReportError.self) { try CaseGeometry.parse(normalizedCase: Data(missing.utf8)) }
}

@Test func aGeometryChangeKeepsEveryOtherValueOfTheRealDefaultCase() throws {
    var stored = try object(Data(Fixtures.defaultCase.utf8))
    stored["futureKey"] = .array([.string("kept")])
    let input = try JSONEncoder().encode(JSONValue.object(stored))
    let change = CaseGeometryChange(file: "geometry/wing.stl", unitScale: 0.001, scale: 2, forward: .plusY, up: .minusZ)
    let edited = try object(change.apply(to: input))

    guard case .object(let geometry)? = edited["geometry"] else { Issue.record("no geometry"); return }
    #expect(geometry["file"] == .string("geometry/wing.stl") && geometry["unitScale"] == .number(0.001))
    #expect(geometry["scale"] == .number(2) && geometry["forward"] == .string("+y") && geometry["up"] == .string("-z"))
    #expect(geometry["rotationDeg"] == .array([.number(0), .number(0), .number(0)]))
    var others = edited
    var original = stored
    others["geometry"] = nil
    original["geometry"] = nil
    #expect(others == original)  // parsed values compared, not bytes

    let onlyFile = try object(CaseGeometryChange(file: "geometry/a.obj").apply(to: input))
    guard case .object(let g)? = onlyFile["geometry"] else { Issue.record("no geometry"); return }
    #expect(g["unitScale"] == .number(1) && g["forward"] == .string("-x"))
}

@Test func aCaseThatIsNotAnObjectIsNotChanged() {
    #expect(throws: CaseEditError.self) { try CaseGeometryChange(file: "x").apply(to: Data("[1]".utf8)) }
    #expect(throws: CaseEditError.self) { try CaseGeometryChange(file: "x").apply(to: Data("{".utf8)) }
    #expect(throws: CaseEditError.self) { try CaseGeometryChange(file: "x").apply(to: Data(#"{"geometry":3}"#.utf8)) }
    #expect(throws: Never.self) { try CaseGeometryChange(file: "x").apply(to: Data(#"{"schema":1}"#.utf8)) }
}

@Test func unitsAreTheirDefinitionsAndOtherScalesAreCustom() {
    #expect(LengthUnit.allCases.map(\.metresPerUnit) == [1, 0.01, 0.001, 0.0254, 0.3048])
    for unit in LengthUnit.allCases { #expect(LengthUnit(unitScale: unit.metresPerUnit) == unit) }
    #expect(LengthUnit(unitScale: 0.5) == nil)
    #expect(CaseGeometry(file: "f", unitScale: 0.5).unit == nil)
}

@Test func onlyPerpendicularAxesAreOffered() {
    #expect(ModelAxis.choices(perpendicularTo: .minusX) == [.plusY, .minusY, .plusZ, .minusZ])
    #expect(ModelAxis.choices(perpendicularTo: .plusZ) == [.plusX, .minusX, .plusY, .minusY])
    #expect(ModelAxis.choices(perpendicularTo: nil).count == 6)
    #expect(ModelAxis.minusX.label == "-X" && !ModelAxis.plusY.isPerpendicular(to: .minusY))
}

@Test func rotationAndTranslationMergeOneComponentIntoTheStoredValues() throws {
    var stored = try object(Data(Fixtures.defaultCase.utf8))
    guard case .object(var geometry)? = stored["geometry"] else { Issue.record("no geometry"); return }
    geometry["rotationDeg"] = .array([.number(1), .number(2), .number(3)])
    geometry["futureKey"] = .bool(true)
    stored["geometry"] = .object(geometry)
    let input = try JSONEncoder().encode(JSONValue.object(stored))

    // Two edits of different components, each from the same stored file: neither writes the other's old value back.
    let first = try CaseGeometryChange(rotationDeg: [0: 90]).apply(to: input)
    let second = try object(CaseGeometryChange(rotationDeg: [1: -45]).apply(to: first))
    guard case .object(let g)? = second["geometry"] else { Issue.record("no geometry"); return }
    #expect(g["rotationDeg"] == .array([.number(90), .number(-45), .number(3)]))
    #expect(g["translation"] == .array([.number(0), .number(0), .number(0)]) && g["futureKey"] == .bool(true))

    let moved = try object(CaseGeometryChange(translation: [2: 0.25]).apply(to: input))
    guard case .object(let m)? = moved["geometry"] else { Issue.record("no geometry"); return }
    #expect(m["translation"] == .array([.number(0), .number(0), .number(0.25)]))
    #expect(m["rotationDeg"] == .array([.number(1), .number(2), .number(3)]))

    // A missing array starts at zero.
    geometry["translation"] = nil
    stored["geometry"] = .object(geometry)
    let noTranslation = try JSONEncoder().encode(JSONValue.object(stored))
    let filled = try object(CaseGeometryChange(translation: [0: 1]).apply(to: noTranslation))
    guard case .object(let f)? = filled["geometry"] else { Issue.record("no geometry"); return }
    #expect(f["translation"] == .array([.number(1), .number(0), .number(0)]))
}

@Test func aBadRotationOrTranslationIsRefusedBeforeTheCoreSeesIt() throws {
    let input = Data(Fixtures.defaultCase.utf8)
    #expect(throws: CaseEditError.self) { try CaseGeometryChange(rotationDeg: [0: .infinity]).apply(to: input) }
    #expect(throws: CaseEditError.self) { try CaseGeometryChange(translation: [1: .nan]).apply(to: input) }
    #expect(throws: CaseEditError.self) { try CaseGeometryChange(translation: [3: 1]).apply(to: input) }
    let twoNumbers = Fixtures.defaultCase.replacingOccurrences(of: #""translation":[0.0,0.0,0.0]"#,
                                                               with: #""translation":[0.0,0.0]"#)
    #expect(twoNumbers != Fixtures.defaultCase)
    #expect(throws: CaseEditError.self) {
        try CaseGeometryChange(translation: [0: 1]).apply(to: Data(twoNumbers.utf8))
    }
}
