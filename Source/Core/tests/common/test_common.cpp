#include <doctest/doctest.h>

#include <clocale>
#include <string>

#include "common/api_support.hpp"
#include "common/files.hpp"
#include "common/json_util.hpp"
#include "common/text.hpp"

#include "../test_support.hpp"

using namespace aero;

TEST_CASE("numbers are written shortest-round-trip with a dot") {
    CHECK(format_number(30.0) == "30");
    CHECK(format_number(0.1) == "0.1");
    CHECK(format_number(-2.5) == "-2.5");
    double back = 0.0;
    REQUIRE(parse_double(format_number(1.7894e-5), back));
    CHECK(back == 1.7894e-5);
    CHECK(format_fixed(0.34567, 2) == "0.35");
    CHECK_THROWS_AS(format_number(std::nan("")), Error);
}

TEST_CASE("number parsing ignores the process locale") {
    // A host application may switch the C locale to one with a decimal comma.
    const char* previous = std::setlocale(LC_NUMERIC, "de_DE.UTF-8");
    double value = 0.0;
    CHECK(parse_double(" 1.5 ", value));
    CHECK(value == doctest::Approx(1.5));
    CHECK(format_number(1.5) == "1.5");
    CHECK_FALSE(parse_double("1,5", value));
    CHECK_FALSE(parse_double("abc", value));
    CHECK_FALSE(parse_double("", value));
    const char* cursor = "2.5e-3 7";
    REQUIRE(parse_double_advance(cursor, value));
    CHECK(value == doctest::Approx(0.0025));
    REQUIRE(parse_double_advance(cursor, value));
    CHECK(value == doctest::Approx(7.0));
    CHECK_FALSE(parse_double_advance(cursor, value));
    if (previous != nullptr) std::setlocale(LC_NUMERIC, "C");
}

TEST_CASE("text helpers") {
    CHECK(trim("  a b \n") == "a b");
    const auto parts = split("a,b,,c", ',');
    REQUIRE(parts.size() == 4);
    CHECK(parts[2].empty());
    CHECK(starts_with("MARKER_TAG= wall", "MARKER_TAG"));
    CHECK(ends_with("mesh.su2", ".su2"));
    CHECK(to_lower("STL") == "stl");
}

TEST_CASE("files: atomic write, read back, paths with spaces") {
    const std::string dir = join_path(test_tmp_dir(), "dir with spaces");
    ensure_directory(dir);
    CHECK(directory_exists(dir));
    const std::string path = join_path(dir, "note.TXT");
    write_file(path, "hello\n");
    CHECK(file_exists(path));
    CHECK(read_file(path) == "hello\n");
    write_file(path, "replaced");
    CHECK(read_file(path) == "replaced");
    CHECK(file_extension(path) == "txt");
    CHECK_THROWS_AS(read_file(join_path(dir, "missing")), Error);
}

TEST_CASE("JSON reader reports the path of a bad member") {
    const json root = parse_json(R"({"a":{"n":"text","v":[1,2,3]}})", "test");
    const JsonReader reader(root, "root");
    const JsonReader a = reader.object("a");
    CHECK(a.number("missing", 4.0) == doctest::Approx(4.0));
    CHECK(a.vec3("v", Vec3{}).z == doctest::Approx(3.0));
    try {
        a.number("n", 0.0);
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == AERO_ERR_INVALID_CASE);
        CHECK(std::string(e.what()).find("root.a.n") != std::string::npos);
    }
    CHECK_THROWS_AS(parse_json("{not json", "test"), Error);
    try {
        parse_json("[1e999]", "test"); // nlohmann reports a number overflow, not a parse error
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == AERO_ERR_INVALID_JSON);
    }
    CHECK(parse_json(nullptr, "test").is_object());
}

TEST_CASE("API guard converts exceptions to status codes and messages") {
    const aero_status ok = api::guard([] {});
    CHECK(ok == AERO_OK);
    const aero_status bad = api::guard([] { fail(AERO_ERR_IO, "disk vanished"); });
    CHECK(bad == AERO_ERR_IO);
    CHECK(std::string(api::last_error()) == "disk vanished");
    const aero_status internal = api::guard([] { throw std::runtime_error("boom"); });
    CHECK(internal == AERO_ERR_INTERNAL);
}
