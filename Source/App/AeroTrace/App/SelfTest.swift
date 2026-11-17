import AeroApp
import Foundation

/// Headless checks of the app binary (app-shell.md, section 10). Prints one JSON document; returns the exit code.
enum SelfTest {
    static func run(arguments: [String]) -> Int32 {
        let core = CoreBridge()
        var checks: [[String: Any]] = []
        func record(_ name: String, _ ok: Bool, _ detail: String) {
            checks.append(["name": name, "ok": ok, "detail": detail])
        }
        record("core.version", !core.version().isEmpty, core.version())
        do {
            let info = try core.buildInfoJSON()
            record("core.buildInfo", !info.isEmpty, String(decoding: info, as: UTF8.self))
        } catch {
            record("core.buildInfo", false, "\(error)")
        }
        let ok = checks.allSatisfy { $0["ok"] as? Bool == true }
        let document: [String: Any] = ["ok": ok, "checks": checks]
        if let data = try? JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys]) {
            print(String(decoding: data, as: UTF8.self))
        }
        return ok ? 0 : 1
    }
}
