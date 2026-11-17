import Foundation
import Testing
@testable import AeroApp

struct FakeCore: CoreAccess {
    func version() -> String { "0.0.0-test" }
    func buildInfoJSON() throws -> Data { Data(#"{"version":"0.0.0-test"}"#.utf8) }
    func defaultCaseJSON() throws -> Data { Data(#"{"schema":1}"#.utf8) }
    func validateCaseJSON(_ caseJSON: Data) throws -> Data { Data(#"{"ok":true,"errors":0,"warnings":0,"issues":[]}"#.utf8) }
}

@Test func fakeCoreAnswers() throws {
    #expect(FakeCore().version() == "0.0.0-test")
}
