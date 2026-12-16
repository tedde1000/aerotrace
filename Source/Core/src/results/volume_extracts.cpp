#include "results/volume_extracts.hpp"

#include <cmath>
#include <cstdint>
#include <string>
#include <vector>

#include <vtkCellArray.h>
#include <vtkContourFilter.h>
#include <vtkCutter.h>
#include <vtkDataArray.h>
#include <vtkDataObject.h>
#include <vtkGenericCell.h>
#include <vtkIdList.h>
#include <vtkNew.h>
#include <vtkPlane.h>
#include <vtkPointData.h>
#include <vtkPolyData.h>
#include <vtkTriangleFilter.h>

#include "common/error.hpp"
#include "results/vtk_messages.hpp"

namespace aero {
namespace {

using results_detail::VtkMessageLog;

bool finite3(const double v[3]) { return std::isfinite(v[0]) && std::isfinite(v[1]) && std::isfinite(v[2]); }

/// Positions, triangles and every volume field of a filter's output (triangles only).
RenderMesh triangle_mesh(vtkPolyData* poly, const std::vector<FieldInfo>& fields, const std::string& what) {
    RenderMesh mesh;
    const vtkIdType points = poly->GetNumberOfPoints();
    mesh.positions.reserve(static_cast<std::size_t>(points) * 3);
    for (vtkIdType p = 0; p < points; ++p) {
        double x[3];
        poly->GetPoint(p, x);
        for (int axis = 0; axis < 3; ++axis) mesh.positions.push_back(static_cast<float>(x[axis]));
    }
    vtkCellArray* polys = poly->GetPolys();
    vtkNew<vtkIdList> ids;
    for (polys->InitTraversal(); polys->GetNextCell(ids);) {
        if (ids->GetNumberOfIds() != 3) fail(AERO_ERR_INTERNAL, what + ": VTK returned a polygon that is not a triangle.");
        for (vtkIdType k = 0; k < 3; ++k) mesh.indices.push_back(static_cast<std::uint32_t>(ids->GetId(k)));
    }
    mesh.primitive = AERO_PRIMITIVE_TRIANGLES;
    for (const FieldInfo& field : fields) {
        if (!field.onVolume) continue;
        vtkDataArray* array = poly->GetPointData()->GetArray(field.id.c_str());
        if (points > 0 && (array == nullptr || array->GetNumberOfTuples() != points)) {
            fail(AERO_ERR_INTERNAL, what + ": VTK did not carry the field " + field.id + " to its output.");
        }
        std::vector<float> values(static_cast<std::size_t>(points));
        for (vtkIdType p = 0; p < points; ++p) values[static_cast<std::size_t>(p)] = static_cast<float>(array->GetComponent(p, 0));
        mesh.add_field(field.id, std::move(values));
    }
    return mesh;
}

std::string volume_field_ids(const std::vector<FieldInfo>& fields) {
    std::string list;
    for (const FieldInfo& field : fields) {
        if (!field.onVolume) continue;
        if (!list.empty()) list += ", ";
        list += field.id;
    }
    return list;
}

json number_or_null(double value) {
    if (std::isfinite(value)) return value;
    return nullptr;
}

} // namespace

RenderMesh slice_render_mesh(const ResultsData& data, const double origin[3], const double normal[3]) {
    if (!finite3(origin)) fail(AERO_ERR_INVALID_ARGUMENT, "The slice origin must be three finite numbers.");
    if (!finite3(normal)) fail(AERO_ERR_INVALID_ARGUMENT, "The slice normal must be three finite numbers.");
    const Vec3 unit = normalized(Vec3{normal[0], normal[1], normal[2]});
    if (norm(unit) == 0.0) fail(AERO_ERR_INVALID_ARGUMENT, "The slice normal must not be zero.");
    vtkUnstructuredGrid& volume = require_volume(data);
    vtkNew<vtkPlane> plane;
    plane->SetOrigin(origin[0], origin[1], origin[2]);
    plane->SetNormal(unit.x, unit.y, unit.z);
    vtkNew<VtkMessageLog> log;
    vtkNew<vtkCutter> cutter;
    vtkNew<vtkTriangleFilter> triangles;
    log->watch_algorithm(cutter);
    log->watch_algorithm(triangles);
    cutter->SetCutFunction(plane);
    cutter->SetInputData(&volume);
    triangles->SetInputConnection(cutter->GetOutputPort());
    triangles->PassVertsOff();
    triangles->PassLinesOff();
    triangles->Update();
    results_detail::check_filter(*log, "Slicing the volume");
    RenderMesh mesh = triangle_mesh(triangles->GetOutput(), data.fields, "Slicing the volume");
    for (std::size_t v = 0; v < mesh.vertex_count(); ++v) {
        mesh.normals.push_back(static_cast<float>(unit.x));
        mesh.normals.push_back(static_cast<float>(unit.y));
        mesh.normals.push_back(static_cast<float>(unit.z));
    }
    mesh.finalize();
    return mesh;
}

RenderMesh isosurface_render_mesh(const ResultsData& data, const std::string& fieldId, double value) {
    if (!std::isfinite(value)) fail(AERO_ERR_INVALID_ARGUMENT, "The isosurface value must be a finite number.");
    vtkUnstructuredGrid& volume = require_volume(data);
    const FieldInfo* field = find_field(data.fields, fieldId);
    if (field == nullptr || !field->onVolume) {
        fail(AERO_ERR_NOT_FOUND, "There is no volume field \"" + fieldId +
                                     "\" for an isosurface. Volume fields: " + volume_field_ids(data.fields) + ".");
    }
    vtkNew<VtkMessageLog> log;
    vtkNew<vtkContourFilter> contour;
    log->watch_algorithm(contour);
    contour->SetInputData(&volume);
    contour->SetInputArrayToProcess(0, 0, 0, vtkDataObject::FIELD_ASSOCIATION_POINTS, fieldId.c_str());
    contour->SetValue(0, value);
    contour->ComputeNormalsOff();
    contour->ComputeScalarsOn();
    contour->GenerateTrianglesOn();
    contour->Update();
    results_detail::check_filter(*log, "Extracting the isosurface");
    RenderMesh mesh = triangle_mesh(contour->GetOutput(), data.fields, "Extracting the isosurface");
    // Area-weighted vertex normals: the sum of the (unnormalised) triangle normals around a vertex.
    std::vector<Vec3> sums(mesh.vertex_count());
    for (std::size_t i = 0; i < mesh.indices.size(); i += 3) {
        Vec3 corner[3];
        for (int k = 0; k < 3; ++k) {
            const float* p = &mesh.positions[mesh.indices[i + static_cast<std::size_t>(k)] * 3];
            corner[k] = {p[0], p[1], p[2]};
        }
        const Vec3 area = cross(corner[1] - corner[0], corner[2] - corner[0]);
        for (int k = 0; k < 3; ++k) {
            Vec3& sum = sums[mesh.indices[i + static_cast<std::size_t>(k)]];
            sum = sum + area;
        }
    }
    for (const Vec3& sum : sums) {
        const Vec3 n = normalized(sum);
        mesh.normals.push_back(static_cast<float>(n.x));
        mesh.normals.push_back(static_cast<float>(n.y));
        mesh.normals.push_back(static_cast<float>(n.z));
    }
    mesh.finalize();
    return mesh;
}

json probe_json(const ResultsData& data, const double point[3]) {
    if (!finite3(point)) fail(AERO_ERR_INVALID_ARGUMENT, "The probe point must be three finite numbers.");
    vtkUnstructuredGrid& volume = require_volume(data);
    double bounds[6];
    volume.GetBounds(bounds);
    const double diagonal = norm(Vec3{bounds[1] - bounds[0], bounds[3] - bounds[2], bounds[5] - bounds[4]});
    const double tolerance = 1e-9 * diagonal;
    double x[3] = {point[0], point[1], point[2]};
    vtkNew<vtkGenericCell> cell;
    int subId = 0;
    double pcoords[3];
    double weights[8]; // up to the hexahedron's eight corners
    const vtkIdType cellId = data.cellLocator->FindCell(x, tolerance * tolerance, cell, subId, pcoords, weights);

    json values = json::object();
    if (cellId >= 0) {
        vtkIdList* corners = cell->GetPointIds();
        for (const FieldInfo& field : data.fields) {
            if (!field.onVolume) continue;
            vtkDataArray* array = volume.GetPointData()->GetArray(field.id.c_str());
            double sum = 0.0;
            for (vtkIdType k = 0; k < corners->GetNumberOfIds(); ++k) {
                sum += weights[k] * array->GetComponent(corners->GetId(k), 0);
            }
            values[field.id] = number_or_null(sum);
        }
    }
    const vtkIdType nearest = data.pointLocator->FindClosestPoint(x);
    double position[3];
    volume.GetPoint(nearest, position);
    json nodeValues = json::object();
    for (const FieldInfo& field : data.fields) {
        if (!field.onVolume) continue;
        nodeValues[field.id] = number_or_null(volume.GetPointData()->GetArray(field.id.c_str())->GetComponent(nearest, 0));
    }
    json nearestNode = json::object();
    nearestNode["distance"] = norm(Vec3{position[0] - x[0], position[1] - x[1], position[2] - x[2]});
    nearestNode["index"] = nearest;
    nearestNode["position"] = json::array({position[0], position[1], position[2]});
    nearestNode["values"] = std::move(nodeValues);

    json result = json::object();
    result["inside"] = cellId >= 0;
    result["values"] = std::move(values);
    result["interpolated"] = cellId >= 0;
    result["nearestNode"] = std::move(nearestNode);
    return result;
}

} // namespace aero
