#include <doctest/doctest.h>

#include <algorithm>
#include <cmath>
#include <string>
#include <vector>

#include "common/files.hpp"
#include "solver/history.hpp"
#include "solver_test_support.hpp"

using namespace aero;
using namespace solver_test;

namespace {

std::string tiny_history_text() { return read_file(data_path("solver/tiny/history.csv")); }

const std::vector<double>& values(const History& history, const char* name) {
    const HistoryColumn* column = history.find(name);
    REQUIRE_MESSAGE(column != nullptr, "missing column " << name);
    return column->values;
}

void check_format_error(const std::string& text, const std::string& expected) {
    try {
        parse_history(text);
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == AERO_ERR_FORMAT);
        INFO(e.what());
        CHECK(std::string(e.what()).find(expected) != std::string::npos);
    }
}

} // namespace

TEST_CASE("the history of the real tiny SU2 run") {
    const History history = parse_history(tiny_history_text());
    CHECK(history.rows == 38);

    std::vector<std::string> names;
    for (const HistoryColumn& column : history.columns) names.push_back(column.name);
    const std::vector<std::string> expected = {
        "Time_Iter", "Outer_Iter", "iteration", "iterationTime", "averageIterationTime", "rmsPressure",
        "rmsVelocityX", "rmsVelocityY", "rmsVelocityZ", "linearIterations", "linearResidual", "MinDT", "MaxDT",
        "minCfl", "maxCfl", "avgCfl", "RefForce", "cd", "cl", "csf", "cmx", "cmy", "cmz", "cfx", "cfy", "cfz",
        "liftToDrag", "relRmsPressure", "relRmsVelocityX", "relRmsVelocityY", "relRmsVelocityZ"};
    CHECK(names == expected);

    CHECK(values(history, "cl").front() == 0.561352668);
    CHECK(values(history, "cd").front() == 0.1675552959);
    CHECK(values(history, "cl").back() == 0.3895449394);
    CHECK(values(history, "cd").back() == 0.00611111365);
    CHECK(values(history, "iteration").front() == 0.0);
    CHECK(values(history, "iteration").back() == 37.0);
    CHECK(values(history, "iterationTime").front() == 0.004731);
    CHECK(values(history, "averageIterationTime")[1] == 0.0045125);  // mean of 0.004731 and 0.004294
    CHECK(values(history, "rmsPressure").front() == -2.82145007);
    CHECK(values(history, "rmsPressure").back() == -6.314487622);
    CHECK(values(history, "liftToDrag").back() == 63.74369087);

    // SU2's relrms[P] is measured from the largest residual so far, not from the first.
    const std::vector<double>& rms = values(history, "rmsPressure");
    const double largest = *std::max_element(rms.begin(), rms.end());
    CHECK(largest == -2.156607973);
    CHECK(values(history, "relRmsPressure").back() == doctest::Approx(rms.back() - largest).epsilon(1e-9));
}

TEST_CASE("history JSON from a given row on") {
    const History history = parse_history(tiny_history_text());

    const json all = history_json(history, 0);
    CHECK(all["rows"] == 38);
    CHECK(all["from"] == 0);
    CHECK(all["columns"].size() == 31);
    CHECK(all["columns"][2] == "iteration");
    CHECK(all["series"]["cl"].size() == 38);
    CHECK(all["series"]["iteration"][37].is_number_integer());
    CHECK(all["series"]["iteration"][37] == 37);
    CHECK(all["series"]["cl"][0] == 0.561352668);

    const json tail = history_json(history, 36);
    CHECK(tail["rows"] == 38);
    CHECK(tail["from"] == 36);
    CHECK(tail["series"]["cl"] == json::array({0.3895449311, 0.3895449394}));
    CHECK(tail["series"]["iteration"] == json::array({36, 37}));

    CHECK(history_json(history, 38).at("series").at("cl").empty());
    const json beyond = history_json(history, 1000);
    CHECK(beyond["from"] == 1000);
    CHECK(beyond.at("series").at("cd").empty());

    try {
        history_json(history, -1);
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == AERO_ERR_INVALID_ARGUMENT);
    }
}

TEST_CASE("a row SU2 is still writing is ignored") {
    const std::string text = tiny_history_text();
    CHECK(parse_history(text + "          0,           0,          38,          0.0040").rows == 38);
    CHECK(parse_history(text + "          0,           0,          38,          0.0040\n").rows == 38);
    CHECK(parse_history(text.substr(0, text.size() - 1)).rows == 37);  // last line without its line break
}

TEST_CASE("malformed complete rows are reported with their line") {
    const std::string header = "\"Inner_Iter\",     \"rms[P]\"     ,       \"CL\"       \n";
    check_format_error(header + "0, -3.0\n1, -3.5, 0.2\n", "line 2 has 2 values but the header names 3 columns");
    check_format_error(header + "0, -3.0, 0.2, 7\n", "line 2 has 4 values but the header names only 3 columns");
    check_format_error(header + "0, abc, 0.2\n1, -3.5, 0.2\n", "line 2 has \"abc\" in column \"rmsPressure\"");
    check_format_error("\n0, 1\n", "does not start with a header line");
}

TEST_CASE("no history yet") {
    const std::string runDir = fresh_dir("solver-history-none");
    const History none = read_history(runDir);
    CHECK(none.rows == 0);
    CHECK(none.columns.empty());
    const json empty = history_json(none, 0);
    CHECK(empty["rows"] == 0);
    CHECK(empty.at("columns").empty());
    CHECK(empty.at("series").empty());
    CHECK(empty.at("series").is_object());

    const std::string header = "\"Inner_Iter\",     \"rms[P]\"     ,       \"CL\"       ";
    CHECK(parse_history(header).columns.empty());  // the header itself is still being written
    const History headerOnly = parse_history(header + "\n");
    CHECK(headerOnly.rows == 0);
    CHECK(headerOnly.columns.size() == 3);
    CHECK(history_json(headerOnly, 0).at("series").at("cl").empty());

    try {
        read_history(join_path(runDir, "missing"));
        FAIL("expected an error");
    } catch (const Error& e) {
        CHECK(e.code() == AERO_ERR_IO);
    }
}

TEST_CASE("SU2 column names map to AeroCore names") {
    CHECK(history_column_name("Inner_Iter") == "iteration");
    CHECK(history_column_name("rms[P]") == "rmsPressure");
    CHECK(history_column_name("rms[W]") == "rmsVelocityZ");
    CHECK(history_column_name("rms[w]") == "rmsDissipation");  // SST, case matters
    CHECK(history_column_name("rms[nu]") == "rmsNuTilde");
    CHECK(history_column_name("rms[k]") == "rmsTke");
    CHECK(history_column_name("relrms[k]") == "relRmsTke");
    CHECK(history_column_name("CEff") == "liftToDrag");
    CHECK(history_column_name("Avg CFL") == "avgCfl");
    CHECK(history_column_name("LinSolRes") == "linearResidual");
    CHECK(history_column_name("Min DT") == "MinDT");
    CHECK(history_column_name("Buffet(x)") == "Buffetx");

    const History history = parse_history("\"Time(sec)\",\"Time(sec)\",\"Time(sec)\",\"[]\"\n1,2,3,4\n");
    REQUIRE(history.columns.size() == 4);
    CHECK(history.columns[0].name == "iterationTime");
    CHECK(history.columns[1].name == "averageIterationTime");
    CHECK(history.columns[2].name == "iterationTime_2");
    CHECK(history.columns[3].name == "column4");
}

TEST_CASE("non-finite values are kept and written as null; CRLF lines are read") {
    const History history = parse_history("\"Inner_Iter\",\"rms[P]\",\"CL\"\r\n0, -3.0, 0.5\r\n1, nan, -inf\r\n");
    REQUIRE(history.rows == 2);
    CHECK(values(history, "rmsPressure")[0] == -3.0);
    CHECK(std::isnan(values(history, "rmsPressure")[1]));
    CHECK(std::isinf(values(history, "cl")[1]));
    const json series = history_json(history, 0).at("series");
    CHECK(series.at("rmsPressure").at(1).is_null());
    CHECK(series.at("cl").at(1).is_null());
    CHECK(series["cl"][0] == 0.5);
}
