#pragma once

#include <algorithm>
#include <string>
#include <vector>

#include <vtkAlgorithm.h>
#include <vtkCommand.h>
#include <vtkExecutive.h>

#include "common/error.hpp"
#include "common/text.hpp"

/// Capturing VTK's errors and warnings inside the results module (internal header).
namespace aero::results_detail {

/// Collects VTK's errors and warnings instead of letting them reach stderr. An algorithm
/// is watched together with its executive: pipeline failures are reported there.
class VtkMessageLog : public vtkCommand {
public:
    static VtkMessageLog* New() { return new VtkMessageLog; }

    void Execute(vtkObject*, unsigned long event, void* callData) override {
        if (callData == nullptr) return;
        std::string text = static_cast<const char*>(callData);
        const std::size_t start = text.find("): ");
        if (start != std::string::npos) text.erase(0, start + 3);
        text = std::string(trim(text));
        if (text.empty()) return;
        // The same observer may be registered twice on one object; keep each message once.
        std::vector<std::string>& list = event == vtkCommand::ErrorEvent ? errors : warnings;
        if (std::find(list.begin(), list.end(), text) == list.end()) list.push_back(text);
    }

    void watch(vtkObject* object) {
        object->AddObserver(vtkCommand::ErrorEvent, this);
        object->AddObserver(vtkCommand::WarningEvent, this);
    }

    void watch_algorithm(vtkAlgorithm* algorithm) {
        watch(algorithm);
        watch(algorithm->GetExecutive());
    }

    std::vector<std::string> errors;
    std::vector<std::string> warnings;
};

/// The errors for a message. The executive's "Algorithm ... returned failure for request:"
/// notice repeats a failure already described and carries a dump of the request: it is
/// kept only when nothing else was reported.
inline std::string describe_errors(const std::vector<std::string>& errors) {
    std::string result;
    for (const std::string& text : errors) {
        if (text.find("returned failure for request") != std::string::npos) continue;
        if (!result.empty()) result += " ";
        result += text;
    }
    return result.empty() ? std::string("VTK's pipeline reported a failure without details.") : result;
}

/// Fails with AERO_ERR_INTERNAL when a filter reported an error (inputs were checked before).
inline void check_filter(const VtkMessageLog& log, const std::string& what) {
    if (!log.errors.empty()) fail(AERO_ERR_INTERNAL, what + " failed in VTK: " + describe_errors(log.errors));
}

} // namespace aero::results_detail
