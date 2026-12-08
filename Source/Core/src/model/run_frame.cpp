#include "model/run_frame.hpp"

#include <cmath>

#include "common/error.hpp"
#include "common/files.hpp"
#include "common/json_util.hpp"

namespace aero {

RunFrame read_run_frame(const std::string& runDir) {
    RunFrame frame;
    const std::string path = join_path(runDir, run_files::kRunInputs);
    if (!file_exists(path)) return frame;
    json inputs;
    try {
        inputs = parse_json(read_file(path).c_str(), "run-inputs.json");
    } catch (const Error& e) {
        if (e.code() != AERO_ERR_INVALID_JSON) throw;
        fail(AERO_ERR_FORMAT, path + " cannot be read: " + e.what());
    }
    if (!inputs.is_object()) fail(AERO_ERR_FORMAT, path + " is not a JSON object.");
    const auto record = inputs.find("meshToWind");
    if (record == inputs.end()) return frame;
    const json* matrix = nullptr;
    if (record->is_object()) {
        const auto found = record->find("matrix");
        if (found != record->end()) matrix = &*found;
    }
    bool valid = matrix != nullptr && matrix->is_array() && matrix->size() == 16;
    for (std::size_t i = 0; valid && i < 16; ++i) {
        valid = (*matrix)[i].is_number() && std::isfinite((*matrix)[i].get<double>());
        if (valid) frame.meshToWind.m[i] = (*matrix)[i].get<double>();
    }
    if (valid) {
        for (int row = 0; row < 3; ++row) {
            for (int col = 0; col < 3; ++col) frame.rotation.at(row, col) = frame.meshToWind.at(row, col);
        }
        // R^T R = I within the record's precision.
        for (int a = 0; a < 3; ++a) {
            for (int b = 0; b < 3; ++b) {
                double product = 0.0;
                for (int k = 0; k < 3; ++k) product += frame.rotation.at(k, a) * frame.rotation.at(k, b);
                if (std::fabs(product - (a == b ? 1.0 : 0.0)) > 1e-9) valid = false;
            }
        }
        // det R = +1: a reflection passes the test above but would turn moments and the
        // vorticity (pseudovectors) with the wrong sign.
        const Mat4& r = frame.rotation;
        const double det = r.at(0, 0) * (r.at(1, 1) * r.at(2, 2) - r.at(1, 2) * r.at(2, 1)) -
                           r.at(0, 1) * (r.at(1, 0) * r.at(2, 2) - r.at(1, 2) * r.at(2, 0)) +
                           r.at(0, 2) * (r.at(1, 0) * r.at(2, 1) - r.at(1, 1) * r.at(2, 0));
        if (std::fabs(det - 1.0) > 1e-9) valid = false;
    }
    if (!valid) {
        fail(AERO_ERR_FORMAT, path + " has no rotation at meshToWind.matrix (16 finite numbers, column-major, whose "
                                     "3x3 part is a rotation).");
    }
    frame.recorded = true;
    return frame;
}

std::optional<Case> read_run_snapshot(const std::string& runDir) {
    const std::string path = join_path(runDir, run_files::kCaseSnapshot);
    if (!file_exists(path)) return std::nullopt;
    return parse_case(read_file(path).c_str());
}

RunAxes run_axes(const RunFrame& frame, const Case* runCase) {
    RunAxes axes;
    axes.recorded = frame.recorded;
    if (!frame.recorded) {
        if (runCase == nullptr) return axes;
        if (runCase->flow.alphaDeg == 0.0 || runCase->flow.betaDeg == 0.0) return axes;
    } else if (runCase == nullptr) {
        fail(AERO_ERR_FORMAT,
             "The run has a meshToWind record in run-inputs.json but no case.snapshot.json, so its angles are unknown "
             "and its coefficients cannot be put on the case's wind axes.");
    }
    axes.passThrough = false;
    axes.rotation = frame.rotation;
    const FlowState flow = flow_state(*runCase);
    axes.lift = flow.liftDirection;
    axes.drag = flow.dragDirection;
    axes.side = flow.sideDirection;
    return axes;
}

Vec3 to_wind(const RunAxes& axes, const Vec3& meshFrame) {
    return axes.recorded ? axes.rotation.transform_vector(meshFrame) : meshFrame;
}

MeshBody mesh_record_body(const json& record) {
    if (!record.is_object()) return MeshBody::Unknown;
    const auto frame = record.find("meshFrame");
    if (frame != record.end() && frame->is_string() && frame->get<std::string>() == "model") return MeshBody::ModelFrame;
    const auto madeCase = record.find("case");
    if (madeCase == record.end() || !madeCase->is_object()) return MeshBody::Unknown;
    const auto geometry = madeCase->find("geometry");
    if (geometry == madeCase->end() || !geometry->is_object()) return MeshBody::Unknown;
    const auto rotation = geometry->find("rotationDeg");
    if (rotation == geometry->end() || !rotation->is_array() || rotation->size() != 3) return MeshBody::Unknown;
    GeometryPlacement made;
    double* components[3] = {&made.rotationDeg.x, &made.rotationDeg.y, &made.rotationDeg.z};
    for (std::size_t i = 0; i < 3; ++i) {
        if (!(*rotation)[i].is_number()) return MeshBody::Unknown;
        *components[i] = (*rotation)[i].get<double>();
    }
    return has_rotation(made) ? MeshBody::Rotated : MeshBody::Unrotated;
}

} // namespace aero
