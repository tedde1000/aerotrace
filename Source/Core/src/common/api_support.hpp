#pragma once

#include <new>
#include <string>

#include "aerocore.h"
#include "common/error.hpp"

/// Helpers for the C API glue files (src/api/api_*.cpp).
namespace aero::api {

void set_last_error(const std::string& message) noexcept;
const char* last_error() noexcept;

/// malloc'ed copy for the caller; released with aero_string_free().
char* duplicate_string(const std::string& value);

/// Checks `out` and stores a caller-owned copy of `value` in it.
void return_string(char** out, const std::string& value);

inline void require(bool condition, const char* what) {
    if (!condition) fail(AERO_ERR_INVALID_ARGUMENT, std::string("invalid argument: ") + what);
}

/// Runs `body`, converting every exception into a status code and a message.
/// Every C API function is a single `return aero::api::guard([&] { ... });`.
template <class Body>
aero_status guard(Body&& body) noexcept {
    try {
        set_last_error(std::string());
        body();
        return AERO_OK;
    } catch (const Error& e) {
        set_last_error(e.what());
        return e.code();
    } catch (const std::bad_alloc&) {
        set_last_error("out of memory");
        return AERO_ERR_OUT_OF_MEMORY;
    } catch (const std::exception& e) {
        set_last_error(std::string("internal error: ") + e.what());
        return AERO_ERR_INTERNAL;
    } catch (...) {
        set_last_error("internal error: unknown exception");
        return AERO_ERR_INTERNAL;
    }
}

} // namespace aero::api
