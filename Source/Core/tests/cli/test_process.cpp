#include <doctest/doctest.h>

#include <cerrno>
#include <chrono>
#include <csignal>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <string>
#include <thread>

#include <signal.h>
#include <sys/types.h>

#include "../results/results_test_support.hpp"
#include "internal.hpp"

namespace fs = std::filesystem;
using aerotrace::Job;
using aerotrace::JobResult;
using aerotrace::json;
using results_test::contains;

namespace {

std::string slurp(const std::string& path) {
    std::ifstream in(path);
    std::ostringstream text;
    text << in.rdbuf();
    return text.str();
}

Job shell_job(const std::string& directory, const std::string& script) {
    return aerotrace::job_from_json(json{{"tool", "test"},
                                         {"executable", "/bin/sh"},
                                         {"arguments", json::array({"-c", script})},
                                         {"workingDirectory", directory},
                                         {"environment", {{"AERO_JOB_TEST", "from the job"}}},
                                         {"log", "job.log"}});
}

std::string start_error(const Job& job) {
    try {
        aerotrace::run_job(job, nullptr);
    } catch (const aerotrace::CliError& error) {
        CHECK(error.exitCode() == aerotrace::kExitUnusable);
        return error.what();
    }
    return "no error";
}

} // namespace

TEST_CASE("[B] run_job: exit code, log with stdout and stderr, working directory, environment") {
    const std::string dir = results_test::fresh_dir("cli-job-basic");
    const Job job =
        shell_job(dir, "echo to-stdout; echo to-stderr 1>&2; pwd; echo \"$AERO_JOB_TEST\"; sleep 0.5; exit 3");
    CHECK(job.log == aerotrace::join_path(dir, "job.log"));
    int ticks = 0;
    const JobResult result = aerotrace::run_job(job, [&] { ++ticks; });
    CHECK(result.exitCode == 3);
    CHECK(result.signal == 0);
    CHECK_FALSE(result.stopped);
    CHECK(ticks >= 2); // polled while the engine ran, not only the tick after it ended
    const std::string log = slurp(job.log);
    CHECK(contains(log, "to-stdout"));
    CHECK(contains(log, "to-stderr"));
    CHECK(contains(log, fs::canonical(dir).string()));
    CHECK(contains(log, "from the job"));
}

TEST_CASE("[B] run_job: the engine's own exit 127 and a signal are results, not start errors") {
    const std::string dir = results_test::fresh_dir("cli-job-codes");
    CHECK(aerotrace::run_job(shell_job(dir, "exit 127"), nullptr).exitCode == 127);
    const JobResult killed = aerotrace::run_job(shell_job(dir, "kill -KILL $$"), nullptr);
    CHECK(killed.signal == SIGKILL);
    CHECK(killed.exitCode == -1);
}

TEST_CASE("[B] run_job: a missing executable or working directory is exit 3 with the reason") {
    const std::string dir = results_test::fresh_dir("cli-job-missing");
    Job job = shell_job(dir, "true");
    job.executable = aerotrace::join_path(dir, "no-such-engine");
    const std::string error = start_error(job);
    CHECK(contains(error, "cannot run"));
    CHECK(contains(error, "No such file or directory"));
    CHECK(contains(slurp(job.log), "No such file or directory"));

    const Job lost = shell_job(aerotrace::join_path(dir, "missing-dir"), "true");
    CHECK(contains(start_error(lost), "cannot enter"));
}

TEST_CASE("[B] run_job: SIGINT to the CLI stops the engine's whole process group") {
    const std::string dir = results_test::fresh_dir("cli-job-stop");
    const std::string pidFile = aerotrace::join_path(dir, "sleeper.pid");
    bool sent = false;
    const auto start = std::chrono::steady_clock::now();
    const JobResult result =
        aerotrace::run_job(shell_job(dir, "sleep 30 & echo $! > sleeper.pid; wait; echo late"), [&] {
            if (!sent && fs::exists(pidFile) && fs::file_size(pidFile) > 0) {
                sent = true;
                std::raise(SIGINT);
            }
        });
    const double seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
    CHECK(sent);
    CHECK(result.stopped);
    CHECK(result.signal == SIGTERM);
    CHECK(seconds < 10.0);
    CHECK_FALSE(contains(slurp(aerotrace::join_path(dir, "job.log")), "late"));

    // The background sleep was in the engine's group, so it got SIGTERM too.
    const pid_t sleeper = static_cast<pid_t>(std::stol(slurp(pidFile)));
    bool gone = false;
    for (int attempt = 0; attempt < 40 && !gone; ++attempt) {
        gone = ::kill(sleeper, 0) != 0 && errno == ESRCH;
        if (!gone) std::this_thread::sleep_for(std::chrono::milliseconds(50));
    }
    CHECK(gone);
}

TEST_CASE("[B] run_job: a relative executable is found from the CLI's directory, not the job's") {
    const std::string dir = results_test::fresh_dir("cli-job-relative");
    fs::create_directories(dir + "/bin");
    fs::create_directories(dir + "/work");
    {
        std::ofstream script(dir + "/bin/engine");
        script << "#!/bin/sh\necho engine-ran\n";
    }
    fs::permissions(dir + "/bin/engine", fs::perms::owner_all);
    Job job = shell_job(dir + "/work", "unused");
    job.executable = "bin/engine"; // relative to the CLI's directory; the child runs in work/
    job.arguments.clear();

    std::error_code ignored;
    const fs::path previous = fs::current_path(ignored);
    fs::current_path(dir);
    std::string error;
    JobResult result;
    try {
        result = aerotrace::run_job(job, nullptr);
    } catch (const aerotrace::CliError& failure) {
        error = failure.what();
    }
    if (!previous.empty()) fs::current_path(previous, ignored); // the T7 may refuse it (D-012): harmless
    CHECK_MESSAGE(error.empty(), error);
    CHECK(result.exitCode == 0);
    CHECK(contains(slurp(job.log), "engine-ran"));
}
