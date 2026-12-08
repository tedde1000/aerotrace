// C API: solver (SU2 input generation and SU2 output parsing).

#include <string>

#include "aerocore.h"
#include "common/api_support.hpp"
#include "common/error.hpp"
#include "common/files.hpp"
#include "common/json_util.hpp"
#include "model/case.hpp"
#include "model/tools.hpp"
#include "solver/forces.hpp"
#include "solver/history.hpp"
#include "solver/run.hpp"
#include "solver/status.hpp"
#include "solver/su2_config.hpp"

extern "C" {

aero_status aero_solver_prepare(const char* case_json, const char* mesh_path, const char* run_dir,
                                const char* tools_json, char** out_job_json) {
    return aero::api::guard([&] {
        aero::api::require(case_json != nullptr, "case JSON is null");
        aero::api::require(mesh_path != nullptr && *mesh_path != '\0', "mesh path is null or empty");
        aero::api::require(run_dir != nullptr && *run_dir != '\0', "run directory is null or empty");
        aero::api::require(out_job_json != nullptr, "output pointer is null");
        namespace files = aero::su2_files;
        const aero::Case value = aero::parse_case(case_json);
        // D-032, until step 3 of tilt-as-flow-angle.md: forces, history, status and results are not yet turned to
        // wind axes, so a rotated run would report mesh-frame numbers. Refused before anything is written.
        if (aero::has_rotation(value.geometry)) {
            aero::fail(AERO_ERR_UNSUPPORTED,
                       "The case has a rotation (case.geometry.rotationDeg): the tilt conversion is not complete in "
                       "this build (D-032), so a rotated case cannot be run yet.");
        }
        const aero::Tools tools = aero::parse_tools(tools_json);
        const std::string runDir = aero::absolute_path(run_dir);
        // The job spec first: a missing SU2 command must fail before anything is written.
        const aero::json job = aero::make_job_spec(
            "su2", tools.su2, {files::kConfig}, runDir, {{"OMP_NUM_THREADS", "1"}}, files::kLog,
            {{"history", files::kHistory},
             {"volume", files::kVolume},
             {"surface", files::kSurface},
             {"forces", files::kForces},
             {"restart", files::kRestart}});
        aero::prepare_run(value, mesh_path, runDir);
        aero::api::return_string(out_job_json, aero::dump_json(job));
    });
}

aero_status aero_solver_history_json(const char* run_dir, int64_t from_row, char** out_json) {
    return aero::api::guard([&] {
        aero::api::require(run_dir != nullptr && *run_dir != '\0', "run directory is null or empty");
        aero::api::require(out_json != nullptr, "output pointer is null");
        // On the case's wind axes; the angles come from the run's case.snapshot.json (D-032).
        const aero::json history = aero::history_json(aero::read_wind_history(run_dir, nullptr), from_row);
        aero::api::return_string(out_json, aero::dump_json(history));
    });
}

aero_status aero_solver_status_json(const char* case_json, const char* run_dir, char** out_json) {
    return aero::api::guard([&] {
        aero::api::require(case_json != nullptr, "case JSON is null");
        aero::api::require(run_dir != nullptr && *run_dir != '\0', "run directory is null or empty");
        aero::api::require(out_json != nullptr, "output pointer is null");
        const aero::Case value = aero::parse_case(case_json);
        aero::api::return_string(out_json, aero::dump_json(aero::run_status(value, run_dir)));
    });
}

aero_status aero_solver_forces_json(const char* case_json, const char* run_dir, char** out_json) {
    return aero::api::guard([&] {
        aero::api::require(case_json != nullptr, "case JSON is null");
        aero::api::require(run_dir != nullptr && *run_dir != '\0', "run directory is null or empty");
        aero::api::require(out_json != nullptr, "output pointer is null");
        const aero::Case value = aero::parse_case(case_json);
        aero::api::return_string(out_json, aero::dump_json(aero::run_forces(value, run_dir)));
    });
}

} // extern "C"
