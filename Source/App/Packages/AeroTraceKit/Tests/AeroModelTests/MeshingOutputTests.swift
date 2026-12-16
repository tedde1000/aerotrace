import Foundation
import Testing
@testable import AeroModel

@Test func eventsOfARealGmshRun() throws {
    let events = try MeshingEvent.parse(Data(Fixtures.wingGmshEvents.utf8))
    #expect(events.count == 6 && events.allSatisfy { $0.kind == .progress })
    #expect(events.map(\.fraction) == [0.1, 0.3, 0.3, 0.6, 0.6, 0.9])
    #expect(events.first?.message == "Meshing 1D...")
    var progress = MeshingProgress()
    #expect(progress.fraction == nil && progress.stage == nil)  // indeterminate until the first progress event
    progress.apply(events)
    #expect(progress.fraction == 0.9 && progress.stage == "Done meshing 3D (Wall 0.170512s, CPU 0.595449s)")
    #expect(progress.warnings.isEmpty && progress.errors.isEmpty)
}

@Test func warningsAndErrorsFromTheCore() throws {
    let events = try MeshingEvent.parse(Data(Fixtures.warningAndErrorEvents.utf8))
    #expect(events.map(\.kind) == [.progress, .warning, .error, .progress])
    #expect(events[1].fraction == nil && events[2].fraction == nil)
    var progress = MeshingProgress()
    progress.apply([events[1]])
    #expect(progress.fraction == nil && progress.warnings == ["12 elements remain invalid in surface 3"])
    progress.apply(Array(events[2...]))
    #expect(progress.errors == ["Unable to recover the edge 2-7 on curve 4"])
    #expect(progress.fraction == 0.3 && progress.stage == "Done meshing 1D (Wall 0.01s, CPU 0.01s)")
}

@Test func malformedEventsAreRefused() {
    for text in [#"{}"#, #"{"events":[{"kind":"notice","message":"m"}]}"#,
                 #"{"events":[{"kind":"progress","message":"m","fraction":null}]}"#,
                 #"{"events":[{"kind":"progress","message":"m","fraction":1.5}]}"#,
                 #"{"events":[{"kind":"warning"}]}"#, "not json"] {
        #expect(throws: CoreReportError.self, "\(text)") { try MeshingEvent.parse(Data(text.utf8)) }
    }
    #expect((try? MeshingEvent.parse(Data(#"{"events":[]}"#.utf8)))?.isEmpty == true)
}

@Test func logLinesSplitAtNewlineBytes() {
    var lines = LogLines(tailLimit: 3)
    let text = Data("Info    : Caf\u{E9}\r\nsecond\npart".utf8)
    let cut = text.firstIndex(of: 0xC3)! + 1  // inside the two bytes of "é"
    #expect(lines.append(text[..<cut]).isEmpty)
    #expect(lines.append(text[cut...]) == ["Info    : Café", "second"])  // CRLF ends a line too
    #expect(lines.append(Data()).isEmpty)
    #expect(lines.append(Data(" one\n\nfour\n".utf8)) == ["part one", "", "four"])
    #expect(lines.tail == ["part one", "", "four"])  // the last three of five
    #expect(lines.append(Data("five".utf8)).isEmpty)
    #expect(lines.finish() == ["five"] && lines.finish().isEmpty)
    #expect(lines.tail == ["", "four", "five"])
}
