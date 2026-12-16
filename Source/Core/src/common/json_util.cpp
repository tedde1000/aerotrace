#include "common/json_util.hpp"

#include <cmath>
#include <utility>

namespace aero {

namespace {
const json& empty_object() {
    static const json value = json::object();
    return value;
}

bool is_blank(const char* text) {
    if (text == nullptr) return true;
    for (const char* p = text; *p != '\0'; ++p) {
        if (*p != ' ' && *p != '\t' && *p != '\n' && *p != '\r') return false;
    }
    return true;
}
} // namespace

json parse_json(const char* text, const char* what) {
    if (is_blank(text)) return json::object();
    try {
        return json::parse(text);
    } catch (const nlohmann::json::exception& e) { // parse errors and number overflow (1e999)
        fail(AERO_ERR_INVALID_JSON, std::string(what) + " is not valid JSON: " + e.what());
    }
}

json vec3_to_json(const Vec3& v) { return json::array({v.x, v.y, v.z}); }

JsonReader::JsonReader(const json& value, std::string path, aero_status error_code)
    : value_(&value), path_(std::move(path)), code_(error_code) {
    if (!value.is_object()) fail(code_, path_ + ": expected an object");
}

const json* JsonReader::find(const char* key) const {
    const auto it = value_->find(key);
    if (it == value_->end() || it->is_null()) return nullptr;
    return &(*it);
}

void JsonReader::error(const char* key, const std::string& message) const {
    fail(code_, member_path(key) + ": " + message);
}

bool JsonReader::has(const char* key) const { return find(key) != nullptr; }

double JsonReader::number(const char* key, double fallback) const {
    const json* member = find(key);
    if (member == nullptr) return fallback;
    if (!member->is_number()) error(key, "expected a number");
    const double value = member->get<double>();
    if (!std::isfinite(value)) error(key, "expected a finite number");
    return value;
}

int JsonReader::integer(const char* key, int fallback) const {
    const json* member = find(key);
    if (member == nullptr) return fallback;
    if (!member->is_number()) error(key, "expected an integer");
    const double value = member->get<double>();
    if (!std::isfinite(value) || std::floor(value) != value || std::fabs(value) > 2.0e9) {
        error(key, "expected an integer");
    }
    return static_cast<int>(value);
}

bool JsonReader::boolean(const char* key, bool fallback) const {
    const json* member = find(key);
    if (member == nullptr) return fallback;
    if (!member->is_boolean()) error(key, "expected true or false");
    return member->get<bool>();
}

std::string JsonReader::string(const char* key, const std::string& fallback) const {
    const json* member = find(key);
    if (member == nullptr) return fallback;
    if (!member->is_string()) error(key, "expected a string");
    return member->get<std::string>();
}

Vec3 JsonReader::vec3(const char* key, const Vec3& fallback) const {
    const json* member = find(key);
    if (member == nullptr) return fallback;
    if (!member->is_array() || member->size() != 3) error(key, "expected an array of three numbers");
    Vec3 result;
    double* components[3] = {&result.x, &result.y, &result.z};
    for (std::size_t i = 0; i < 3; ++i) {
        const json& item = (*member)[i];
        if (!item.is_number()) error(key, "expected an array of three numbers");
        *components[i] = item.get<double>();
        if (!std::isfinite(*components[i])) error(key, "expected finite numbers");
    }
    return result;
}

JsonReader JsonReader::object(const char* key) const {
    const json* member = find(key);
    if (member == nullptr) return JsonReader(empty_object(), member_path(key), code_);
    if (!member->is_object()) error(key, "expected an object");
    return JsonReader(*member, member_path(key), code_);
}

} // namespace aero
