#include <doctest/doctest.h>

#include "model/tools.hpp"

using namespace aero;

TEST_CASE("tools accept a path or a command with leading arguments") {
    const Tools tools = parse_tools(
        R"({"gmsh":["/usr/bin/python3","/x y/gmsh-run.py"],"su2":"/opt/SU2_CFD","threads":8})");
    REQUIRE(tools.gmsh.size() == 2);
    CHECK(tools.gmsh[1] == "/x y/gmsh-run.py");
    REQUIRE(tools.su2.size() == 1);
    CHECK(tools.threads == 8);

    const Tools empty = parse_tools(nullptr);
    CHECK(empty.gmsh.empty());
    CHECK(empty.threads == 0);

    CHECK_THROWS_AS(parse_tools(R"({"gmsh":5})"), Error);
    CHECK_THROWS_AS(parse_tools(R"({"gmsh":["a",2]})"), Error);
    CHECK_THROWS_AS(parse_tools(R"({"threads":-1})"), Error);
    CHECK_THROWS_AS(parse_tools("[]"), Error);
}

TEST_CASE("job spec puts the command's leading arguments first") {
    const json spec = make_job_spec("gmsh", {"/usr/bin/python3", "/t/gmsh-run.py"},
                                    {"domain.geo", "-nt", "8"}, "/work dir",
                                    {{"OMP_NUM_THREADS", "8"}}, "gmsh.log", {{"mesh", "mesh.su2"}});
    CHECK(spec["tool"] == "gmsh");
    CHECK(spec["executable"] == "/usr/bin/python3");
    REQUIRE(spec["arguments"].size() == 4);
    CHECK(spec["arguments"][0] == "/t/gmsh-run.py");
    CHECK(spec["arguments"][3] == "8");
    CHECK(spec["workingDirectory"] == "/work dir");
    CHECK(spec["environment"]["OMP_NUM_THREADS"] == "8");
    CHECK(spec["outputs"]["mesh"] == "mesh.su2");
    CHECK(spec["log"] == "gmsh.log");

    try {
        make_job_spec("su2", {}, {}, "/w", {}, "solver.log", {});
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == AERO_ERR_INVALID_ARGUMENT);
        CHECK(std::string(e.what()).find("su2") != std::string::npos);
    }
}
