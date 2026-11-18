import Foundation
import Testing
@testable import AeroModel

private func object(_ data: Data) throws -> [String: JSONValue] {
    guard case .object(let root) = try JSONDecoder().decode(JSONValue.self, from: data) else {
        throw CaseEditError(detail: "not an object")
    }
    return root
}

@Test func theDefaultCasesDomainAndReferenceAreReadAsTheCoreNormalisesThem() throws {
    let data = Data(Fixtures.defaultCase.utf8)
    let domain = try CaseDomain.parse(normalizedCase: data)
    #expect(domain.kind == "freeAir" && domain.value(.upstream) > 0 && domain.value(.downstream) > 0)
    let reference = try CaseReference.parse(normalizedCase: data)
    #expect(reference.referenceMode == .auto && reference.referenceAreaKind == .planform)
    #expect(reference.momentOrigin.count == 3)
}

@Test func theCoresDomainReportForTheCubeIsReadAsItIs() throws {
    let report = try DomainReport.parse(Data(Fixtures.cubeDomain.utf8))
    #expect(report.bodySize == [10, 10, 10] && report.largestExtent == 10)
    #expect(report.boxMin == [-50, -50, -50] && report.boxMax == [110, 60, 60] && report.boxSize == [160, 110, 110])
    #expect(report.reference == DomainReport.Reference(length: 10, area: 100, areaKind: "planform",
                                                        momentOrigin: [2.5, 5, 5]))
    #expect(report.frontalArea == 100 && report.planformArea == 100 && abs(report.blockage - 100.0 / 12100) < 1e-15)
    #expect(throws: CoreReportError.self) { try DomainReport.parse(Data(#"{"body":{}}"#.utf8)) }
}

@Test func domainAndReferenceChangesKeepEveryOtherKey() throws {
    var stored = try object(Data(Fixtures.defaultCase.utf8))
    stored["futureKey"] = .string("kept")
    guard case .object(var domain)? = stored["domain"] else { Issue.record("no domain"); return }
    domain["futureDomainKey"] = .bool(true)
    stored["domain"] = .object(domain)
    let input = try JSONEncoder().encode(JSONValue.object(stored))

    let edited = try object(CaseDomainChange(.downstream, 12).apply(to: input))
    guard case .object(let d)? = edited["domain"] else { Issue.record("no domain"); return }
    #expect(d["downstream"] == .number(12) && d["futureDomainKey"] == .bool(true) && d["upstream"] == domain["upstream"])
    var others = edited, original = stored
    others["domain"] = nil
    original["domain"] = nil
    #expect(others == original)

    let reference = try object(CaseReferenceChange(mode: .manual, momentOrigin: [1: 0.5]).apply(to: input))
    guard case .object(let r)? = reference["reference"], case .object(let r0)? = stored["reference"] else {
        Issue.record("no reference"); return
    }
    #expect(r["mode"] == .string("manual") && r["areaKind"] == r0["areaKind"] && r["length"] == r0["length"])
    guard case .array(let origin)? = r["momentOrigin"], case .array(let origin0)? = r0["momentOrigin"] else {
        Issue.record("no origin"); return
    }
    #expect(origin[1] == .number(0.5) && origin[0] == origin0[0] && origin[2] == origin0[2])

    #expect(throws: CaseEditError.self) { try CaseDomainChange(.lateral, .nan).apply(to: input) }
    #expect(throws: CaseEditError.self) { try CaseReferenceChange(length: .infinity).apply(to: input) }
}

@Test func autoValuesAreWrittenOnlyWhenTheCaseDoesNotHoldTheCoresValues() throws {
    let report = try DomainReport.parse(Data(Fixtures.cubeDomain.utf8))
    var current = try CaseReference.parse(normalizedCase: Data(Fixtures.defaultCase.utf8))
    current.mode = "auto"
    let change = try #require(CaseReferenceChange.autoValues(report: report, current: current))
    #expect(change == CaseReferenceChange(length: 10, area: 100, momentOrigin: [0: 2.5, 1: 5, 2: 5]))
    #expect(change.mode == nil && change.areaKind == nil)

    // After the write the case holds them: no further write, also after a JSON round trip's worth of difference.
    let written = try CaseReference.parse(normalizedCase: change.apply(to: Data(Fixtures.defaultCase.utf8)))
    #expect(CaseReferenceChange.autoValues(report: report, current: written) == nil)
    var nearly = written
    nearly.area = 100 * (1 + 1e-13)
    nearly.momentOrigin[1] = 5 + 1e-12
    #expect(CaseReferenceChange.autoValues(report: report, current: nearly) == nil)
    nearly.area = 100.001
    #expect(CaseReferenceChange.autoValues(report: report, current: nearly) != nil)

    // Manual values are the user's: never overwritten.
    var manual = current
    manual.mode = "manual"
    #expect(CaseReferenceChange.autoValues(report: report, current: manual) == nil)
}
