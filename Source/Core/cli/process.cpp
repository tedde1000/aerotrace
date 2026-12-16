// Running an engine (CLI specification item 7): POSIX fork and exec with the engine's output in
// the job's log, polling, and SIGINT/SIGTERM forwarded to the engine's process group.

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <csignal>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <string>
#include <utility>
#include <vector>

#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#include "internal.hpp"

extern char** environ;

namespace aerotrace {
namespace {

using Clock = std::chrono::steady_clock;

constexpr int kPollMilliseconds = 200;
constexpr std::chrono::seconds kKillAfter{10};

// The signals that stop a job: Ctrl-C, kill, the terminal going away (SIGHUP) and Ctrl-\ (SIGQUIT).
constexpr int kStopSignals[] = {SIGINT, SIGTERM, SIGHUP, SIGQUIT};
constexpr std::size_t kStopSignalCount = sizeof(kStopSignals) / sizeof(kStopSignals[0]);

// Counts stop signals while a StopSignals guard exists.
volatile std::sig_atomic_t g_stopSignals = 0;

void on_stop_signal(int) { g_stopSignals = g_stopSignals + 1; }

// The guards alive and the handlers the outermost one replaced (the CLI is single-threaded).
int g_guards = 0;
struct sigaction g_previous[kStopSignalCount];
struct sigaction g_previousChild;

// What the child sends through the close-on-exec pipe when it cannot start the engine. An
// engine's own exit code 127 is therefore never mistaken for a failed start.
enum Step : int { kStepGroup = 1, kStepDirectory, kStepInput, kStepLog, kStepExec };
struct ChildFailure {
    int step;
    int error;
};

// Child side, between fork and exec: async-signal-safe calls only.
[[noreturn]] void child_fail(int pipeFd, int step) {
    const ChildFailure failure{step, errno};
    const ssize_t written = write(pipeFd, &failure, sizeof failure);
    (void)written;
    _exit(127);
}

[[noreturn]] void child_start(int pipeFd, const char* directory, const char* logPath, const char* executable,
                              char* const* argv, char* const* envp) {
    if (setpgid(0, 0) != 0) child_fail(pipeFd, kStepGroup);
    if (chdir(directory) != 0) child_fail(pipeFd, kStepDirectory);
    const int input = open("/dev/null", O_RDONLY);
    if (input < 0 || dup2(input, STDIN_FILENO) < 0) child_fail(pipeFd, kStepInput);
    const int output = open(logPath, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (output < 0 || dup2(output, STDOUT_FILENO) < 0 || dup2(output, STDERR_FILENO) < 0)
        child_fail(pipeFd, kStepLog);
    if (input > STDERR_FILENO) close(input);
    if (output > STDERR_FILENO) close(output);
    execve(executable, argv, envp);
    child_fail(pipeFd, kStepExec);
}

// The executable as execve needs it: a name without a slash is looked up in PATH.
std::string resolve_executable(const std::string& name) {
    if (name.find('/') != std::string::npos) return absolute_path(name); // the child changes directory first
    const char* path = std::getenv("PATH");
    const std::string directories = path != nullptr ? path : "/usr/bin:/bin";
    std::size_t begin = 0;
    while (begin <= directories.size()) {
        const std::size_t end = std::min(directories.find(':', begin), directories.size());
        const std::string directory = directories.substr(begin, end - begin);
        const std::string candidate = join_path(directory.empty() ? "." : directory, name);
        if (access(candidate.c_str(), X_OK) == 0) return absolute_path(candidate);
        begin = end + 1;
    }
    return name;
}

// The CLI's environment with the job's variables added (the job's value wins).
std::vector<std::string> job_environment(const Job& job) {
    std::vector<std::string> merged;
    for (char** entry = environ; entry != nullptr && *entry != nullptr; ++entry) {
        const std::string text = *entry;
        const std::string name = text.substr(0, text.find('='));
        bool replaced = false;
        for (const auto& variable : job.environment) replaced = replaced || variable.first == name;
        if (!replaced) merged.push_back(text);
    }
    for (const auto& variable : job.environment) merged.push_back(variable.first + "=" + variable.second);
    return merged;
}

std::vector<char*> pointers(std::vector<std::string>& strings) {
    std::vector<char*> result;
    result.reserve(strings.size() + 1);
    for (std::string& text : strings) result.push_back(text.data());
    result.push_back(nullptr);
    return result;
}

std::string failure_text(const Job& job, const std::string& executable, const ChildFailure& failure) {
    std::string what;
    switch (failure.step) {
    case kStepDirectory: what = "cannot enter " + job.workingDirectory; break;
    case kStepLog: what = "cannot write " + job.log; break;
    case kStepExec: what = "cannot run " + executable; break;
    default: what = "cannot start " + executable; break;
    }
    return what + ": " + std::strerror(failure.error);
}

// Waits for a child that ends now (after a failed start or an exception).
void reap(pid_t pid) {
    int status = 0;
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {
    }
}

} // namespace

StopSignals::StopSignals() {
    if (g_guards++ > 0) return; // an outer guard holds the handlers and the count
    g_stopSignals = 0;
    struct sigaction action {};
    action.sa_handler = on_stop_signal;
    sigemptyset(&action.sa_mask);
    action.sa_flags = 0; // no SA_RESTART: a signal ends a wait early
    for (std::size_t i = 0; i < kStopSignalCount; ++i) {
        sigaction(kStopSignals[i], &action, &g_previous[i]);
        // nohup: a hangup the caller chose to ignore stays ignored, so the run survives a logout.
        if (kStopSignals[i] == SIGHUP && g_previous[i].sa_handler == SIG_IGN) sigaction(SIGHUP, &g_previous[i], nullptr);
    }
    // An inherited SIG_IGN for SIGCHLD would let the kernel reap the engine and make waitpid fail.
    struct sigaction child {};
    child.sa_handler = SIG_DFL;
    sigemptyset(&child.sa_mask);
    sigaction(SIGCHLD, &child, &g_previousChild);
}

StopSignals::~StopSignals() {
    if (--g_guards > 0) return;
    for (std::size_t i = 0; i < kStopSignalCount; ++i) sigaction(kStopSignals[i], &g_previous[i], nullptr);
    sigaction(SIGCHLD, &g_previousChild, nullptr);
}

bool stop_requested() { return g_stopSignals > 0; }

Job job_from_json(const json& spec) {
    const auto text = [&spec](const char* key) {
        if (!spec.is_object() || !spec.contains(key) || !spec[key].is_string() ||
            spec[key].get<std::string>().empty())
            throw CliError(kExitFailed,
                           std::string("aerotrace: internal error: the job spec has no \"") + key + "\".");
        return spec[key].get<std::string>();
    };
    Job job;
    job.executable = text("executable");
    job.workingDirectory = absolute_path(text("workingDirectory")); // the core keeps a relative one
    const std::string logName = text("log");
    job.log = logName.front() == '/' ? logName : join_path(job.workingDirectory, logName);
    if (spec.contains("arguments")) {
        for (const json& argument : spec["arguments"]) {
            if (!argument.is_string())
                throw CliError(kExitFailed, "aerotrace: internal error: a job argument is not a string.");
            job.arguments.push_back(argument.get<std::string>());
        }
    }
    if (spec.contains("environment")) {
        for (const auto& item : spec["environment"].items()) {
            const json& value = item.value();
            job.environment.emplace_back(item.key(), value.is_string() ? value.get<std::string>() : value.dump());
        }
    }
    return job;
}

JobResult run_job(const Job& job, const std::function<void()>& onTick) {
    // Everything the child uses is built before the fork.
    const std::string executable = resolve_executable(job.executable);
    std::vector<std::string> argumentStrings{job.executable};
    argumentStrings.insert(argumentStrings.end(), job.arguments.begin(), job.arguments.end());
    std::vector<std::string> environmentStrings = job_environment(job);
    const std::vector<char*> argv = pointers(argumentStrings);
    const std::vector<char*> envp = pointers(environmentStrings);
    const char* directory = job.workingDirectory.c_str();
    const char* logPath = job.log.c_str();
    const char* program = executable.c_str();

    int fds[2];
    if (pipe(fds) != 0)
        throw CliError(kExitFailed, "aerotrace: cannot start " + executable + ": " + std::strerror(errno));
    fcntl(fds[0], F_SETFD, FD_CLOEXEC);
    fcntl(fds[1], F_SETFD, FD_CLOEXEC);

    StopSignals stopSignals;
    const Clock::time_point start = Clock::now();
    const pid_t pid = fork();
    if (pid < 0) {
        const int error = errno;
        close(fds[0]);
        close(fds[1]);
        throw CliError(kExitFailed, "aerotrace: cannot start " + executable + ": " + std::strerror(error));
    }
    if (pid == 0) child_start(fds[1], directory, logPath, program, argv.data(), envp.data());

    setpgid(pid, pid); // as in the child, so the group exists before any kill(-pid)
    close(fds[1]);
    // Wait for the exec (end of file) or the child's report. A stop meanwhile kills the child, so a
    // start that hangs (a stalled file system, say) cannot make the CLI deaf to Ctrl-C.
    ChildFailure failure{};
    ssize_t got = 0;
    for (;;) {
        if (g_stopSignals > 0) kill(-pid, SIGKILL);
        struct pollfd ready {};
        ready.fd = fds[0];
        ready.events = POLLIN;
        const int count = ::poll(&ready, 1, kPollMilliseconds);
        if (count == 0 || (count < 0 && errno == EINTR)) continue;
        do {
            got = read(fds[0], &failure, sizeof failure);
        } while (got < 0 && errno == EINTR);
        break;
    }
    close(fds[0]);
    if (got == static_cast<ssize_t>(sizeof failure)) {
        reap(pid);
        const std::string text = failure_text(job, executable, failure);
        if (failure.step != kStepDirectory && failure.step != kStepLog) {
            std::ofstream logFile(job.log, std::ios::app); // best effort
            logFile << "aerotrace: " << text << '\n';
        }
        throw CliError(kExitUnusable, "aerotrace: " + text);
    }

    int status = 0;
    bool terminated = false;
    bool killed = false;
    Clock::time_point terminatedAt{};
    try {
        for (;;) {
            const pid_t done = waitpid(pid, &status, WNOHANG);
            if (done == pid) break;
            if (done < 0 && errno != EINTR)
                throw CliError(kExitFailed, std::string("aerotrace: waitpid: ") + std::strerror(errno));
            if (g_stopSignals > 0 && !terminated) {
                kill(-pid, SIGTERM);
                terminated = true;
                terminatedAt = Clock::now();
            }
            if (terminated && !killed && (g_stopSignals > 1 || Clock::now() - terminatedAt > kKillAfter)) {
                kill(-pid, SIGKILL);
                killed = true;
            }
            if (!terminated && onTick) onTick();
            ::poll(nullptr, 0, kPollMilliseconds);
        }
    } catch (...) {
        kill(-pid, SIGKILL);
        reap(pid);
        throw;
    }

    JobResult result;
    result.seconds = std::chrono::duration<double>(Clock::now() - start).count();
    if (WIFEXITED(status)) result.exitCode = WEXITSTATUS(status);
    if (WIFSIGNALED(status)) result.signal = WTERMSIG(status);
    result.stopped = g_stopSignals > 0;
    if (!result.stopped && onTick) onTick(); // the last lines of the log
    return result;
}

} // namespace aerotrace
