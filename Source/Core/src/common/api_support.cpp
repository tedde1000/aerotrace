#include "common/api_support.hpp"

#include <cstdlib>
#include <cstring>

namespace aero::api {

namespace {
std::string& error_slot() noexcept {
    thread_local std::string slot;
    return slot;
}
} // namespace

void set_last_error(const std::string& message) noexcept {
    try {
        error_slot() = message;
    } catch (...) {
        // Out of memory while recording an error: keep the previous message.
    }
}

const char* last_error() noexcept { return error_slot().c_str(); }

char* duplicate_string(const std::string& value) {
    char* copy = static_cast<char*>(std::malloc(value.size() + 1));
    if (copy == nullptr) throw std::bad_alloc();
    std::memcpy(copy, value.c_str(), value.size() + 1);
    return copy;
}

void return_string(char** out, const std::string& value) {
    require(out != nullptr, "output string pointer is null");
    *out = duplicate_string(value);
}

} // namespace aero::api
