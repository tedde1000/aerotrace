#include <cctype>
#include <cerrno>
#include <cmath>
#include <cstdlib>

#include "internal.hpp"

namespace aerotrace {

void usage_error(const std::string& message) {
    throw CliError(kExitUsage, "aerotrace: " + message + "\nRun 'aerotrace help' for the commands.");
}

Args::Args(const std::vector<std::string>& words, std::size_t first, const std::vector<std::string>& positionalNames,
           const std::vector<OptionSpec>& options) {
    for (std::size_t i = first; i < words.size(); ++i) {
        const std::string& word = words[i];
        if (word.rfind("--", 0) != 0) {
            if (positionals_.size() == positionalNames.size()) usage_error("unexpected argument '" + word + "'");
            positionals_.push_back(word);
            continue;
        }
        const std::string name = word.substr(2);
        const OptionSpec* spec = nullptr;
        for (const OptionSpec& option : options) {
            if (option.name == name) spec = &option;
        }
        if (spec == nullptr) usage_error("unknown option '" + word + "'");
        if (has(name)) usage_error("option '" + word + "' is given twice");
        std::vector<std::string> taken;
        for (int k = 0; k < spec->values; ++k) {
            if (i + 1 >= words.size() || words[i + 1].rfind("--", 0) == 0) {
                usage_error("option '" + word + "' needs " +
                            (spec->values == 1 ? std::string("a value") : std::string("three numbers")));
            }
            taken.push_back(words[++i]);
        }
        options_.emplace_back(name, std::move(taken));
    }
    if (positionals_.size() < positionalNames.size()) usage_error("missing " + positionalNames[positionals_.size()]);
    for (const OptionSpec& option : options) {
        if (option.required && !has(option.name)) usage_error("missing --" + option.name + " " + option.shown);
    }
}

bool Args::has(const std::string& option) const {
    for (const auto& entry : options_) {
        if (entry.first == option) return true;
    }
    return false;
}

const std::vector<std::string>& Args::values(const std::string& option) const {
    for (const auto& entry : options_) {
        if (entry.first == option) return entry.second;
    }
    usage_error("missing --" + option);
}

double parse_number(const std::string& text, const std::string& what) {
    // strtod follows the C locale, which this program never changes.
    if (!text.empty() && !std::isspace(static_cast<unsigned char>(text.front()))) {
        char* end = nullptr;
        errno = 0;
        const double value = std::strtod(text.c_str(), &end);
        if (end == text.c_str() + text.size() && errno != ERANGE && std::isfinite(value)) return value;
    }
    usage_error(what + ": '" + text + "' is not a finite number");
}

long long parse_count(const std::string& text, const std::string& what) {
    if (text.empty() || text.size() > 18 || text.find_first_not_of("0123456789") != std::string::npos) {
        usage_error(what + ": '" + text + "' is not a whole number of 0 or more");
    }
    return std::stoll(text);
}

} // namespace aerotrace
