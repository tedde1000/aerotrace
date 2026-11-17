import AppKit
import Foundation

/// The process entry point: `--self-test DIR [--report-storage PATH]` runs the headless checks of section 10 of
/// `Documentation/reports/app-shell.md` and exits; anything else starts the SwiftUI application.
@main
enum Entry {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if let index = arguments.firstIndex(of: "--self-test") {
            let rest = Array(arguments[(index + 1)...])
            Task { @MainActor in
                exit(await SelfTest.run(arguments: rest))
            }
            dispatchMain()
        }
        AeroTraceApp.main()
    }
}
