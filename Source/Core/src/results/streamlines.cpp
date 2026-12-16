#include "results/streamlines.hpp"

#include <cmath>
#include <cstdint>
#include <string>
#include <vector>

#include <vtkCellArray.h>
#include <vtkCellData.h>
#include <vtkDataArray.h>
#include <vtkDataObject.h>
#include <vtkGenericCell.h>
#include <vtkIdList.h>
#include <vtkNew.h>
#include <vtkPointData.h>
#include <vtkPoints.h>
#include <vtkPolyData.h>
#include <vtkStreamTracer.h>

#include "common/error.hpp"
#include "common/json_util.hpp"
#include "results/vtk_messages.hpp"

namespace aero {
namespace {

constexpr int kMaxSeeds = 10000;
constexpr std::size_t kMaxVertices = 20000000;
constexpr int kDefaultSeeds = 40;

struct Options {
    std::vector<Vec3> seeds;
    int direction = vtkStreamTracer::BOTH;
    double maxLength = 0.0; // 0 = the volume's bounding-box diagonal
    bool defaultSeed = false;
};

bool finite(const Vec3& v) { return std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z); }

Vec3 required_vec3(const JsonReader& reader, const char* key) {
    if (!reader.has(key)) reader.error(key, "is missing (three numbers [x, y, z] in metres)");
    const Vec3 value = reader.vec3(key, Vec3{});
    if (!finite(value)) reader.error(key, "must be three finite numbers");
    return value;
}

int count_in_range(const JsonReader& reader, const char* key, int fallback) {
    const int value = reader.integer(key, fallback);
    if (value < 1 || value > kMaxSeeds) {
        reader.error(key, "must be a whole number from 1 to " + std::to_string(kMaxSeeds));
    }
    return value;
}

/// A line of `count` points from `from` to `to` inclusive (one point: `from`).
std::vector<Vec3> line_points(const Vec3& from, const Vec3& to, int count) {
    std::vector<Vec3> points;
    for (int i = 0; i < count; ++i) {
        const double t = count == 1 ? 0.0 : static_cast<double>(i) / (count - 1);
        points.push_back(from + t * (to - from));
    }
    return points;
}

/// The default seed: 40 points 0.25 body lengths upstream of the body, at its middle height,
/// across its y extent widened by 10 % on each side. Body = the wall's bounds (the volume's
/// without a wall).
std::vector<Vec3> default_seed(const ResultsData& data) {
    double b[6];
    (data.surface ? data.surface : data.volume)->GetBounds(b);
    const double x = b[0] - 0.25 * (b[1] - b[0]);
    const double z = 0.5 * (b[4] + b[5]);
    const double margin = 0.1 * (b[3] - b[2]);
    return line_points({x, b[2] - margin, z}, {x, b[3] + margin, z}, kDefaultSeeds);
}

std::vector<Vec3> parse_seed(const JsonReader& seed) {
    const std::string type = seed.string("type", "");
    if (type == "line") {
        return line_points(required_vec3(seed, "from"), required_vec3(seed, "to"), count_in_range(seed, "count", kDefaultSeeds));
    }
    if (type == "grid") {
        const Vec3 origin = required_vec3(seed, "origin");
        const Vec3 u = required_vec3(seed, "u");
        const Vec3 v = required_vec3(seed, "v");
        const int countU = count_in_range(seed, "countU", 8);
        const int countV = count_in_range(seed, "countV", 8);
        if (countU * countV > kMaxSeeds) {
            seed.error("countU", "times countV must not exceed " + std::to_string(kMaxSeeds) + " seeds");
        }
        std::vector<Vec3> points;
        for (int j = 0; j < countV; ++j) {
            for (int i = 0; i < countU; ++i) {
                const double a = countU == 1 ? 0.0 : static_cast<double>(i) / (countU - 1);
                const double b = countV == 1 ? 0.0 : static_cast<double>(j) / (countV - 1);
                points.push_back(origin + a * u + b * v);
            }
        }
        return points;
    }
    if (type == "points") {
        const json* list = seed.value().contains("points") ? &seed.value().at("points") : nullptr;
        if (list == nullptr || !list->is_array()) seed.error("points", "must be an array of [x, y, z] points");
        if (list->empty() || list->size() > static_cast<std::size_t>(kMaxSeeds)) {
            seed.error("points", "must hold 1 to " + std::to_string(kMaxSeeds) + " points");
        }
        std::vector<Vec3> points;
        for (const json& item : *list) {
            if (!item.is_array() || item.size() != 3 || !item[0].is_number() || !item[1].is_number() ||
                !item[2].is_number()) {
                seed.error("points", "must be an array of [x, y, z] points (three numbers each)");
            }
            const Vec3 point{item[0].get<double>(), item[1].get<double>(), item[2].get<double>()};
            if (!finite(point)) seed.error("points", "must hold finite numbers");
            points.push_back(point);
        }
        return points;
    }
    seed.error("type", "must be \"line\", \"grid\" or \"points\"" + (type.empty() ? std::string() : ", not \"" + type + "\""));
}

Options parse_options(const ResultsData& data, const char* optionsJson) {
    Options options;
    const json value = parse_json(optionsJson, "streamline options");
    if (!value.is_object()) fail(AERO_ERR_INVALID_ARGUMENT, "The streamline options must be a JSON object.");
    const JsonReader reader(value, "options", AERO_ERR_INVALID_ARGUMENT);
    options.defaultSeed = !reader.has("seed");
    options.seeds = options.defaultSeed ? default_seed(data) : parse_seed(reader.object("seed"));
    const std::string direction = reader.string("direction", "both");
    if (direction == "both") {
        options.direction = vtkStreamTracer::BOTH;
    } else if (direction == "forward") {
        options.direction = vtkStreamTracer::FORWARD;
    } else if (direction == "backward") {
        options.direction = vtkStreamTracer::BACKWARD;
    } else {
        reader.error("direction", "must be \"both\", \"forward\" or \"backward\", not \"" + direction + "\"");
    }
    options.maxLength = reader.number("maxLength", 0.0);
    if (!std::isfinite(options.maxLength) || options.maxLength < 0.0) {
        reader.error("maxLength", "must be a length in metres, 0 or more (0 = automatic)");
    }
    return options;
}

std::size_t seeds_inside(const ResultsData& data, const std::vector<Vec3>& seeds) {
    double b[6];
    data.volume->GetBounds(b);
    const double tolerance = 1e-9 * norm(Vec3{b[1] - b[0], b[3] - b[2], b[5] - b[4]});
    vtkNew<vtkGenericCell> cell;
    int subId = 0;
    double pcoords[3];
    double weights[8];
    std::size_t inside = 0;
    for (const Vec3& seed : seeds) {
        double x[3] = {seed.x, seed.y, seed.z};
        if (data.cellLocator->FindCell(x, tolerance * tolerance, cell, subId, pcoords, weights) >= 0) ++inside;
    }
    return inside;
}

} // namespace

RenderMesh streamlines_render_mesh(const ResultsData& data, const char* optionsJson) {
    vtkUnstructuredGrid& volume = require_volume(data);
    const Options options = parse_options(data, optionsJson);
    if (volume.GetPointData()->GetArray(kVelocityArray) == nullptr) {
        fail(AERO_ERR_NOT_FOUND, "flow.vtu has no Velocity array, so there are no streamlines.");
    }
    if (seeds_inside(data, options.seeds) == 0) {
        std::string message =
            "None of the " + std::to_string(options.seeds.size()) + " seeds lies inside the flow volume.";
        if (options.defaultSeed && !data.surface) {
            message += " Without surface_flow.vtu the default seed lies upstream of the whole volume: give a "
                       "\"seed\" in the options.";
        }
        fail(AERO_ERR_INVALID_ARGUMENT, message);
    }
    double b[6];
    volume.GetBounds(b);
    const double diagonal = norm(Vec3{b[1] - b[0], b[3] - b[2], b[5] - b[4]});

    vtkNew<vtkPoints> seedPoints;
    for (const Vec3& seed : options.seeds) seedPoints->InsertNextPoint(seed.x, seed.y, seed.z);
    vtkNew<vtkPolyData> seeds;
    seeds->SetPoints(seedPoints);

    vtkNew<results_detail::VtkMessageLog> log;
    vtkNew<vtkStreamTracer> tracer;
    log->watch_algorithm(tracer);
    tracer->SetInputData(&volume);
    tracer->SetSourceData(seeds);
    tracer->SetInputArrayToProcess(0, 0, 0, vtkDataObject::FIELD_ASSOCIATION_POINTS, kVelocityArray);
    tracer->SetCellLocatorToStaticCellLocator(); // the volume has a hole where the body is
    tracer->SetComputeVorticity(false);
    tracer->SetIntegratorTypeToRungeKutta45();
    tracer->SetIntegrationStepUnit(vtkStreamTracer::CELL_LENGTH_UNIT);
    tracer->SetInitialIntegrationStep(0.2);
    tracer->SetMinimumIntegrationStep(0.01);
    tracer->SetMaximumIntegrationStep(0.5);
    tracer->SetMaximumNumberOfSteps(20000);
    // VTK's default propagation is 1.0 in length units, whatever the step unit; per direction.
    tracer->SetMaximumPropagation(options.maxLength > 0.0 ? options.maxLength : diagonal);
    tracer->SetTerminalSpeed(1e-6 * data.flow.speed);
    tracer->SetIntegrationDirection(options.direction);
    tracer->Update();
    results_detail::check_filter(*log, "Tracing streamlines");

    vtkPolyData* output = tracer->GetOutput();
    vtkDataArray* time = output->GetPointData()->GetArray("IntegrationTime");
    // VTK makes a line only from two points or more; SeedIds (cell data) is the seed's index in
    // the source points, which are the caller's seeds in order. "both" gives two lines per seed.
    vtkDataArray* seedIds = output->GetCellData()->GetArray("SeedIds");
    vtkCellArray* lines = output->GetLines();
    // Count first: refuse oversized results before allocating them.
    std::size_t vertices = 0;
    vtkNew<vtkIdList> ids;
    for (lines->InitTraversal(); lines->GetNextCell(ids);) {
        if (ids->GetNumberOfIds() >= 2) vertices += static_cast<std::size_t>(ids->GetNumberOfIds());
    }
    if (vertices > kMaxVertices) {
        fail(AERO_ERR_UNSUPPORTED, "The streamlines would have " + std::to_string(vertices) +
                                       " vertices (limit 20 million): use fewer seeds or a shorter maxLength.");
    }
    if (vertices > 0 && (time == nullptr || seedIds == nullptr)) {
        fail(AERO_ERR_INTERNAL, "VTK's stream tracer returned no IntegrationTime or SeedIds.");
    }

    std::vector<const FieldInfo*> fields;
    std::vector<vtkDataArray*> arrays;
    for (const FieldInfo& field : data.fields) {
        if (!field.onVolume) continue;
        vtkDataArray* array = output->GetPointData()->GetArray(field.id.c_str());
        if (vertices > 0 && array == nullptr) {
            fail(AERO_ERR_INTERNAL, "VTK's stream tracer did not carry the field " + field.id + ".");
        }
        fields.push_back(&field);
        arrays.push_back(array);
    }
    RenderMesh mesh;
    mesh.primitive = AERO_PRIMITIVE_LINES;
    std::vector<std::vector<float>> values(fields.size());
    std::vector<float> integrationTime;
    std::vector<float> seedIndex;
    vtkIdType line = 0;
    for (lines->InitTraversal(); lines->GetNextCell(ids); ++line) {
        const vtkIdType count = ids->GetNumberOfIds();
        if (count < 2) continue; // VTK does not make these; kept as a guard
        const auto first = static_cast<std::uint32_t>(mesh.vertex_count());
        for (vtkIdType k = 0; k < count; ++k) {
            const vtkIdType p = ids->GetId(k);
            double x[3];
            output->GetPoint(p, x);
            for (int axis = 0; axis < 3; ++axis) mesh.positions.push_back(static_cast<float>(x[axis]));
            for (std::size_t f = 0; f < fields.size(); ++f) values[f].push_back(static_cast<float>(arrays[f]->GetComponent(p, 0)));
            integrationTime.push_back(static_cast<float>(time->GetComponent(p, 0)));
            seedIndex.push_back(static_cast<float>(seedIds->GetComponent(line, 0)));
            if (k > 0) {
                mesh.indices.push_back(first + static_cast<std::uint32_t>(k - 1));
                mesh.indices.push_back(first + static_cast<std::uint32_t>(k));
            }
        }
    }
    for (std::size_t f = 0; f < fields.size(); ++f) mesh.add_field(fields[f]->id, std::move(values[f]));
    mesh.add_field("integrationTime", std::move(integrationTime));
    mesh.add_field("seedIndex", std::move(seedIndex));
    mesh.finalize();
    return mesh;
}

} // namespace aero
