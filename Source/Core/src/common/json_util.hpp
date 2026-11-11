#pragma once

#include <string>

#include <nlohmann/json.hpp>

#include "common/error.hpp"
#include "common/math.hpp"

namespace aero {

/// Insertion-ordered JSON: files written by the core keep a stable, readable key order.
using json = nlohmann::ordered_json;

/// Parses UTF-8 JSON text. NULL or blank text yields an empty object.
/// Throws Error(AERO_ERR_INVALID_JSON) naming `what` on malformed input.
json parse_json(const char* text, const char* what);

inline std::string dump_json(const json& value) { return value.dump(); }
inline std::string dump_json_pretty(const json& value) { return value.dump(2); }

json vec3_to_json(const Vec3& v);

/// Type-checked access to the members of a JSON object. Missing or null members
/// yield the fallback; members of the wrong type throw an Error that names the
/// JSON path (e.g. "case.fluid.density: expected a number").
class JsonReader {
public:
    JsonReader(const json& value, std::string path, aero_status error_code = AERO_ERR_INVALID_CASE);

    bool has(const char* key) const;
    double number(const char* key, double fallback) const;
    int integer(const char* key, int fallback) const;
    bool boolean(const char* key, bool fallback) const;
    std::string string(const char* key, const std::string& fallback) const;
    Vec3 vec3(const char* key, const Vec3& fallback) const;
    /// Reader over a member object; an empty object when the member is missing.
    JsonReader object(const char* key) const;

    const json& value() const { return *value_; }
    const std::string& path() const { return path_; }
    std::string member_path(const char* key) const { return path_ + "." + key; }
    [[noreturn]] void error(const char* key, const std::string& message) const;

private:
    const json* find(const char* key) const;

    const json* value_;
    std::string path_;
    aero_status code_;
};

} // namespace aero
