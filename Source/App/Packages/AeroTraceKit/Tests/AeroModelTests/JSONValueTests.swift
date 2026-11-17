import Foundation
import Testing
@testable import AeroModel

@Test func jsonValueRoundTrip() throws {
    let text = #"{"a":[1,2.5,"x",true,null,{"b":{}}],"c":"ü"}"#
    let value = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    let again = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
    #expect(value == again)
    guard case .object(let object) = value, case .array(let items)? = object["a"] else {
        Issue.record("not an object with an array")
        return
    }
    #expect(items.count == 6)
    #expect(items[3] == .bool(true))
    #expect(items[4] == .null)
}
