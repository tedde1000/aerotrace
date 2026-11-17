import Foundation
import Testing
@testable import AeroModel

private let sample = """
{"format":"aerotrace.project","schema":1,"id":"6F1C2D3E-4A5B-4C6D-8E9F-0A1B2C3D4E5F","name":"Wing",
 "created":"2026-11-17T10:00:00Z","modified":"2026-11-17T11:00:00Z","createdBy":"AeroTrace 0.1",
 "cases":[{"id":"case-0123abcd","name":"Baseline","created":"2026-11-17T10:00:00Z","modified":"2026-11-17T10:30:00Z","colour":"red"}],
 "settings":{"storage.lowSpaceWarningGB":20,"x.flag":true,"x.text":"a"},
 "future":{"nested":[1,2]}}
"""

@Test func manifestRoundTripKeepsUnknownKeys() throws {
    let manifest = try ProjectManifest.decode(Data(sample.utf8))
    #expect(manifest.name == "Wing")
    #expect(manifest.cases.count == 1)
    #expect(manifest.cases[0].extra["colour"] == .string("red"))
    #expect(manifest.extra["future"] == .object(["nested": .array([.number(1), .number(2)])]))
    #expect(manifest.settings["storage.lowSpaceWarningGB"] == .integer(20))
    #expect(manifest.settings["x.flag"] == .bool(true))
    #expect(manifest.modified == AeroJSON.date(from: "2026-11-17T11:00:00Z"))
    let again = try ProjectManifest.decode(manifest.encoded())
    #expect(again == manifest)
    let text = String(decoding: try manifest.encoded(), as: UTF8.self)
    #expect(text.contains("\"future\""))
    #expect(text.contains("\"colour\" : \"red\""))
}

@Test func manifestRefusals() throws {
    func failure(_ text: String) -> ProjectFormatError? {
        do { _ = try ProjectManifest.decode(Data(text.utf8), file: "/p/manifest.json"); return nil }
        catch let error as ProjectFormatError { return error }
        catch { return nil }
    }
    if case .malformed(let file, _)? = failure("{nope") { #expect(file == "/p/manifest.json") } else { Issue.record("malformed") }
    #expect(failure(sample.replacingOccurrences(of: "aerotrace.project", with: "other")) == .wrongFormat("other"))
    #expect(failure(sample.replacingOccurrences(of: "\"schema\":1", with: "\"schema\":2")) == .newerSchema(2))
    #expect(failure(sample.replacingOccurrences(of: "\"schema\":1", with: "\"schema\":1.5")) != nil)
    #expect(failure(sample.replacingOccurrences(of: "6F1C2D3E-", with: "zz")) == .invalidField("id", "expected a UUID"))
    #expect(failure(sample.replacingOccurrences(of: "case-0123abcd", with: "case-XYZ")) != nil)
    #expect(failure(sample.replacingOccurrences(of: "2026-11-17T10:30:00Z", with: "yesterday")) != nil)
    let twice = sample.replacingOccurrences(
        of: "\"colour\":\"red\"}]",
        with: "\"colour\":\"red\"},{\"id\":\"case-0123abcd\",\"name\":\"B\",\"created\":\"2026-11-17T10:00:00Z\",\"modified\":\"2026-11-17T10:00:00Z\"}]")
    #expect(failure(twice) == .invalidField("cases", "a case ID appears twice"))
    #expect(ProjectFormatError.newerSchema(2).errorDescription?.contains("newer AeroTrace") == true)
}

@Test func caseIDs() {
    #expect(CaseEntry.isValidID("case-0123abcd"))
    #expect(!CaseEntry.isValidID("case-0123ABCD"))
    #expect(!CaseEntry.isValidID("case-0123abc"))
    let id = CaseEntry.makeID(avoiding: [])
    #expect(CaseEntry.isValidID(id))
}

@Test func datesAreStoredInWholeSeconds() {
    let date = Date(timeIntervalSince1970: 1_800_000_000.75)
    #expect(AeroJSON.date(from: AeroJSON.string(from: date)) == AeroJSON.stored(date))
    #expect(AeroJSON.string(from: Date(timeIntervalSince1970: 0)) == "1970-01-01T00:00:00Z")
}
