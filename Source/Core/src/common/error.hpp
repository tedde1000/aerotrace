#pragma once

#include <stdexcept>
#include <string>

#include "aerocore.h"

namespace aero {

/// Exception carrying an aero_status. Thrown anywhere inside the core and turned
/// into a status code plus aero_last_error() at the C boundary (see api_support.hpp).
class Error : public std::runtime_error {
public:
    Error(aero_status code, const std::string& message)
        : std::runtime_error(message), code_(code) {}
    aero_status code() const noexcept { return code_; }

private:
    aero_status code_;
};

[[noreturn]] inline void fail(aero_status code, const std::string& message) {
    throw Error(code, message);
}

} // namespace aero
