import AeroApp
import Foundation

/// A failed core call: the status code and `aero_last_error()` of the calling thread.
struct CoreError: Error, CustomStringConvertible {
    let status: Int32
    let message: String
    var description: String { "core error \(status): \(message)" }
}

/// The app's access to libAeroCore through its C API (`aerocore.h`). Stateless; every call is independent and may
/// run on any thread (the core's error text is thread-local).
struct CoreBridge: CoreAccess {
    func version() -> String {
        String(cString: aero_version())
    }

    func buildInfoJSON() throws -> Data {
        try takeString { aero_build_info_json($0) }
    }

    func defaultCaseJSON() throws -> Data {
        try takeString { aero_case_default_json($0) }
    }

    func validateCaseJSON(_ caseJSON: Data) throws -> Data {
        // Validate the bytes as they are: no silent repair of bad UTF-8, no truncation at a NUL (review, session 12).
        guard let text = String(data: caseJSON, encoding: .utf8), !caseJSON.contains(0) else {
            throw CoreError(status: -1, message: "The case is not UTF-8 text without NUL bytes.")
        }
        return try text.withCString { input in
            try takeString { aero_case_validate_json(input, $0) }
        }
    }

    /// Calls a core function that returns a string through an out pointer, copies it and frees it exactly once.
    private func takeString(_ call: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> aero_status) throws -> Data {
        var out: UnsafeMutablePointer<CChar>? = nil
        let status = call(&out)
        defer { if let out { aero_string_free(out) } }
        guard status == AERO_OK else {
            let message = aero_last_error().map { String(cString: $0) } ?? "no message"
            throw CoreError(status: Int32(status.rawValue), message: message)
        }
        guard let out else {
            throw CoreError(status: Int32(status.rawValue), message: "the core returned no text")
        }
        return Data(String(cString: out).utf8)
    }
}
