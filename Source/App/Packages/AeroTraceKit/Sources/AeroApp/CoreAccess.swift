import Foundation

/// What the application state needs from libAeroCore. The app target implements it with CoreBridge (the C API);
/// tests use a fake. Every member may be called off the main actor.
public protocol CoreAccess: Sendable {
    /// The core's semantic version, e.g. "0.1.0".
    func version() -> String
    /// `aero_build_info_json`, unparsed.
    func buildInfoJSON() throws -> Data
    /// `aero_case_default_json`, unparsed: the case a new project or case starts from.
    func defaultCaseJSON() throws -> Data
    /// `aero_case_validate_json` of a case, unparsed.
    func validateCaseJSON(_ caseJSON: Data) throws -> Data
}
