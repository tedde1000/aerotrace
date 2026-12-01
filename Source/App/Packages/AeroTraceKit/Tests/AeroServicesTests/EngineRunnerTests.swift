import AeroModel
import Darwin
import Foundation
import Testing
@testable import AeroServices

/// A `/bin/sh -c` job in `directory`, logging to `run.log`, as the CLI's runner tests do.
private func shell(_ script: String, in directory: URL, environment: [String: String] = [:]) -> EngineJob {
    EngineJob(tool: "sh", executable: "/bin/sh", arguments: ["-c", script], workingDirectory: directory,
              environment: environment, log: directory.appendingPathComponent("run.log"))
}

private func logText(_ job: EngineJob) -> String { (try? String(contentsOf: job.log, encoding: .utf8)) ?? "" }

@Test func jobSpecFromTheCore() throws {
    // The shape aero_meshing_prepare returns (aerocore.h; the probe's spec).
    let spec = #"{"tool":"gmsh","executable":"/usr/bin/python3","arguments":["-I","/w/gmsh-run.py","domain.geo","-nt","4","-log","gmsh.log","-"],"workingDirectory":"/p/cases/c/meshes/.staging","environment":{"OMP_NUM_THREADS":"4","N":4},"log":"gmsh-output.log","outputs":{"mesh":"mesh.su2","log":"gmsh.log"}}"#
    let job = try EngineJob.parse(Data(spec.utf8))
    #expect(job.tool == "gmsh" && job.executable == "/usr/bin/python3" && job.arguments.count == 8)
    #expect(job.log.path == "/p/cases/c/meshes/.staging/gmsh-output.log")
    #expect(job.environment == ["OMP_NUM_THREADS": "4", "N": "4"])
    #expect(job.outputs["mesh"] == "mesh.su2")
    let absolute = try EngineJob.parse(Data(#"{"executable":"/bin/sh","workingDirectory":"/w","log":"/l/x.log"}"#.utf8))
    #expect(absolute.log.path == "/l/x.log" && absolute.arguments.isEmpty && absolute.tool == "engine")
    #expect(throws: EngineRunnerError.self) { try EngineJob.parse(Data(#"{"workingDirectory":"/w","log":"l"}"#.utf8)) }
    #expect(throws: EngineRunnerError.self) {
        try EngineJob.parse(Data(#"{"executable":"/bin/sh","workingDirectory":"rel","log":"l"}"#.utf8))
    }
}

@Test func exitCodeAndBothStreamsInTheLog() async throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let job = shell("echo to-stdout; echo to-stderr >&2; exit 3", in: tmp.url)
    let exit = try await ProcessEngineRunner().start(job).wait()
    #expect(exit.exitCode == 3 && !exit.signalled && !exit.cancelled && !exit.succeeded)
    #expect(logText(job).contains("to-stdout") && logText(job).contains("to-stderr"))
    let ok = shell("exit 0", in: tmp.url)
    #expect(try await ProcessEngineRunner().start(ok).wait().succeeded)
}

@Test func environmentIsTheAppsPlusTheSpecs() async throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let job = shell(#"echo "value=$AERO_TEST_VALUE home=${HOME:+set} dir=$(pwd -P)""#, in: tmp.url,
                    environment: ["AERO_TEST_VALUE": "42"])
    _ = try await ProcessEngineRunner().start(job).wait()
    let text = logText(job)
    #expect(text.contains("value=42") && text.contains("home=set"))
    #expect(text.contains("dir=/") && text.contains(tmp.url.lastPathComponent))  // the job's working folder
}

@Test func aStartFailureIsThrown() throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    var job = shell("exit 0", in: tmp.url)
    job.executable = tmp.url.appendingPathComponent("no-such-engine").path
    #expect(throws: EngineRunnerError.self) { try ProcessEngineRunner().start(job) }
    job = shell("exit 0", in: tmp.url)
    job.log = tmp.url.appendingPathComponent("missing-folder/run.log")
    #expect(throws: EngineRunnerError.self) { try ProcessEngineRunner().start(job) }
}

@Test func cancelStopsTheEngineWithSIGTERM() async throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let running = try ProcessEngineRunner(killGrace: 5).start(shell("exec sleep 30", in: tmp.url))
    try await Task.sleep(nanoseconds: 200_000_000)
    running.cancel()
    let exit = await running.wait()
    #expect(exit.cancelled && exit.signalled && exit.exitCode == SIGTERM && exit.seconds < 5)
    #expect(await running.wait() == exit)  // waiting again after the end returns at once
}

@Test func anEngineThatIgnoresSIGTERMGetsSIGKILL() async throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    // An ignored signal stays ignored across exec, so `sleep` itself ignores SIGTERM. The cancel waits until the
    // shell has set its trap: under the parallel tests' load a fixed 0.2 s was not always enough (session 20).
    let job = shell("trap '' TERM; echo ready; exec sleep 30", in: tmp.url)
    let running = try ProcessEngineRunner(killGrace: 0.3).start(job)
    for _ in 0..<500 where !logText(job).contains("ready") { try await Task.sleep(nanoseconds: 10_000_000) }
    #expect(logText(job).contains("ready"))
    running.cancel()
    let exit = await running.wait()
    #expect(exit.cancelled && exit.signalled && exit.exitCode == SIGKILL && exit.seconds < 5)
}

@Test func jobRecordNamesOneProcess() async throws {
    let tmp = try TemporaryDirectory(); defer { tmp.cleanUp() }
    let job = shell("exec sleep 30", in: tmp.url)
    let running = try ProcessEngineRunner(killGrace: 5).start(job)
    let record = EngineJobRecord(job: job, pid: running.pid, project: "/p/x.aerotrace", caseID: "case-1")
    try record.write(into: tmp.url)
    let read = try #require(EngineJobRecord.read(in: tmp.url))
    #expect(read == record && read.processStart != nil && read.isAlive)
    var reused = read
    reused.processStart = (read.processStart ?? 0) - 10  // same PID, another process
    #expect(!reused.isAlive && !reused.send(0))
    #expect(read.send(SIGTERM))
    let exit = await running.wait()
    #expect(exit.signalled && !exit.cancelled)
    #expect(!read.isAlive && ProcessStartTime.of(read.pid) == nil)
    EngineJobRecord.remove(in: tmp.url)
    #expect(EngineJobRecord.read(in: tmp.url) == nil)
    #expect(ProcessStartTime.of(getpid()) != nil && ProcessStartTime.of(-1) == nil)
}
