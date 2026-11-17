import AeroApp
import Foundation

/// A failed core call: the status code and `aero_last_error()` of the calling thread.
struct CoreError: Error, CustomStringConvertible, LocalizedError {
    let status: Int32
    let message: String
    var description: String { "core error \(status): \(message)" }
    /// The status as `aerocore.h` names it, then the core's message.
    var errorDescription: String? {
        let names: [Int32: String] = [1: "invalid argument", 2: "invalid JSON", 3: "invalid case", 4: "file error",
                                      5: "format error", 6: "unsupported", 7: "geometry error", 8: "not found",
                                      9: "out of memory", 99: "internal error"]
        return "\(names[status] ?? "core error \(status)"): \(message)"
    }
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

    func capabilitiesJSON() throws -> Data {
        try takeString { aero_capabilities_json($0) }
    }

    func defaultCaseJSON() throws -> Data {
        try takeString { aero_case_default_json($0) }
    }

    func validateCaseJSON(_ caseJSON: Data) throws -> Data {
        try caseText(caseJSON).withCString { input in
            try takeString { aero_case_validate_json(input, $0) }
        }
    }

    func normalizeCaseJSON(_ caseJSON: Data) throws -> Data {
        try caseText(caseJSON).withCString { input in
            try takeString { aero_case_normalize_json(input, $0) }
        }
    }

    /// One load; the handle is released on every path and never leaves this call (app-geometry.md, section 8).
    func checkGeometry(file: URL, cases: [CaseJSON]) throws -> GeometryCoreOutput {
        var handle: OpaquePointer? = nil
        let status = file.path.withCString { aero_geometry_load($0, nil, &handle) }
        defer { if let handle { aero_geometry_release(handle) } }
        guard status == AERO_OK, let handle else { throw lastError(status) }
        let info = try takeString { aero_geometry_info_json(handle, $0) }
        let validation = try takeString { aero_geometry_validate_json(handle, $0) }
        var placed: [String: PlacedBounds] = [:]
        for item in cases {
            do {
                var bounds = [Double](repeating: 0, count: 6)
                let result = try caseText(item.json).withCString { input in
                    bounds.withUnsafeMutableBufferPointer { aero_geometry_placed_bounds(handle, input, $0.baseAddress) }
                }
                guard result == AERO_OK else { throw lastError(result) }
                placed[item.id] = PlacedBounds(bounds: bounds)
            } catch {
                placed[item.id] = PlacedBounds(failure: (error as? LocalizedError)?.errorDescription ?? "\(error)")
            }
        }
        return GeometryCoreOutput(info: info, validation: validation, placed: placed)
    }

    /// The case as text: no silent repair of bad UTF-8, no truncation at a NUL (review, session 12).
    private func caseText(_ caseJSON: Data) throws -> String {
        guard let text = String(data: caseJSON, encoding: .utf8), !caseJSON.contains(0) else {
            throw CoreError(status: -1, message: "The case is not UTF-8 text without NUL bytes.")
        }
        return text
    }

    private func lastError(_ status: aero_status) -> CoreError {
        CoreError(status: Int32(status.rawValue), message: aero_last_error().map { String(cString: $0) } ?? "no message")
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
