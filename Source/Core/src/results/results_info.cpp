#include "results/results_info.hpp"

#include <cstdint>
#include <vector>

#include <vtkDataArray.h>
#include <vtkPointData.h>

namespace aero {
namespace {

const char* severity_name(Severity severity) {
    switch (severity) {
    case Severity::Error: return "error";
    case Severity::Warning: return "warning";
    case Severity::Info: return "info";
    }
    return "error";
}

json field_json(const FieldInfo& field) {
    json result = json::object();
    result["id"] = field.id;
    result["label"] = field.label;
    result["unit"] = field.unit;
    result["kind"] = to_string(field.kind);
    result["group"] = field.group;
    result["range"] = field.hasRange ? json::array({field.minimum, field.maximum}) : json(nullptr);
    result["onVolume"] = field.onVolume;
    result["onSurface"] = field.onSurface;
    result["source"] = field.source;
    result["definition"] = field.definition;
    return result;
}

} // namespace

json results_info_json(const ResultsData& data) {
    vtkUnstructuredGrid& main = data.volume ? *data.volume : *data.surface;
    double bounds[6];
    main.GetBounds(bounds);
    json result = json::object();
    result["points"] = main.GetNumberOfPoints();
    result["cells"] = main.GetNumberOfCells();
    result["bounds"] = {{"min", json::array({bounds[0], bounds[2], bounds[4]})},
                        {"max", json::array({bounds[1], bounds[3], bounds[5]})}};
    json fields = json::array();
    for (const FieldInfo& field : data.fields) fields.push_back(field_json(field));
    result["fields"] = std::move(fields);
    result["files"] = {{"volume", static_cast<bool>(data.volume)}, {"surface", static_cast<bool>(data.surface)}};
    result["physics"] = to_string(data.snapshot.solver.physics);
    const FlowState& flow = data.flow;
    result["freeStream"] = {{"speed", flow.speed},
                            {"density", flow.air.density},
                            {"temperature", flow.air.temperature},
                            {"dynamicPressure", flow.dynamicPressure},
                            {"pressureScale", flow.air.density * flow.speed * flow.speed}};
    if (data.surface) {
        result["surface"] = {{"points", data.surface->GetNumberOfPoints()},
                             {"triangles", data.topology.triangles.size()},
                             {"closed", data.topology.closed},
                             {"components", data.topology.components}};
    } else {
        result["surface"] = nullptr;
    }
    json issues = json::array();
    for (const Issue& issue : data.issues) {
        issues.push_back({{"severity", severity_name(issue.severity)}, {"code", issue.code}, {"message", issue.message}});
    }
    result["issues"] = std::move(issues);
    return result;
}

RenderMesh surface_render_mesh(const ResultsData& data) {
    vtkUnstructuredGrid& surface = require_surface(data);
    const SurfaceTopology& topology = data.topology;
    RenderMesh mesh;
    const vtkIdType points = surface.GetNumberOfPoints();
    mesh.positions.reserve(static_cast<std::size_t>(points) * 3);
    mesh.normals.reserve(static_cast<std::size_t>(points) * 3);
    for (vtkIdType node = 0; node < points; ++node) {
        double p[3];
        surface.GetPoint(node, p);
        const Vec3 normal = normalized(topology.nodeArea[static_cast<std::size_t>(node)]);
        for (int axis = 0; axis < 3; ++axis) mesh.positions.push_back(static_cast<float>(p[axis]));
        mesh.normals.push_back(static_cast<float>(normal.x));
        mesh.normals.push_back(static_cast<float>(normal.y));
        mesh.normals.push_back(static_cast<float>(normal.z));
    }
    mesh.indices.reserve(topology.triangles.size() * 3);
    for (const auto& triangle : topology.triangles) {
        for (const vtkIdType corner : triangle) mesh.indices.push_back(static_cast<std::uint32_t>(corner));
    }
    mesh.primitive = AERO_PRIMITIVE_TRIANGLES;
    for (const FieldInfo& field : data.fields) {
        if (!field.onSurface) continue;
        vtkDataArray* array = surface.GetPointData()->GetArray(field.id.c_str());
        std::vector<float> values(static_cast<std::size_t>(points));
        for (vtkIdType node = 0; node < points; ++node) {
            values[static_cast<std::size_t>(node)] = static_cast<float>(array->GetComponent(node, 0));
        }
        mesh.add_field(field.id, std::move(values));
    }
    mesh.finalize();
    return mesh;
}

} // namespace aero
