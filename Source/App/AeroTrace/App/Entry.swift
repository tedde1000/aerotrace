import AppKit
import Foundation

/// The process entry point: `--self-test DIR [--report-storage PATH] [--workspace WORKSPACE]` runs the headless checks
/// of section 10 of `Documentation/reports/app-shell.md` (with WORKSPACE, `mesh.realGmsh` meshes the draft wing with
/// real Gmsh, `app-meshing.md` section 5) and exits; anything else starts the SwiftUI application.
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
        if let index = arguments.firstIndex(of: "--probe-engines") {
            // PROMPT_PLAN step P3: headless engine probe (EngineProbe.swift, app-simulation.md section 2).
            let rest = Array(arguments[(index + 1)...])
            Task { @MainActor in
                exit(await EngineProbe.run(arguments: rest))
            }
            dispatchMain()
        }
        AeroTraceApp.main()
    }
}
