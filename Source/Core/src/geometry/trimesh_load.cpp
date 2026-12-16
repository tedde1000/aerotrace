// Loading geometry files through VTK's readers, then welding.

#include <algorithm>
#include <cmath>
#include <fstream>
#include <string>
#include <vector>

#include <vtkAlgorithm.h>
#include <vtkCellArray.h>
#include <vtkCellArrayIterator.h>
#include <vtkCommand.h>
#include <vtkExecutive.h>
#include <vtkCompositeDataIterator.h>
#include <vtkGLTFDocumentLoader.h>
#include <vtkGLTFReader.h>
#include <vtkMultiBlockDataSet.h>
#include <vtkNew.h>
#include <vtkObjectFactory.h>
#include <vtkOBJReader.h>
#include <vtkPLYReader.h>
#include <vtkPolyData.h>
#include <vtkSTLReader.h>
#include <vtkSmartPointer.h>
#include <vtkTriangleFilter.h>

#include "common/error.hpp"
#include "common/files.hpp"
#include "common/text.hpp"
#include "geometry/surface_topology.hpp"
#include "geometry/trimesh.hpp"
#include "geometry/weld.hpp"

namespace aero {

namespace {

const char* const kSupportedFormats =
    "Supported formats: STL (.stl), OBJ (.obj), PLY (.ply) and glTF (.gltf, .glb).";

bool is_supported(const std::string& format) {
    return format == "stl" || format == "obj" || format == "ply" || format == "gltf" || format == "glb";
}

std::string format_label(const std::string& format) {
    if (format == "gltf") return "glTF";
    if (format == "glb") return "GLB";
    std::string label = format;
    for (char& c : label) c = static_cast<char>(c - 'a' + 'A');
    return label;
}

/// Collects the errors and warnings a VTK object would otherwise print to the
/// console. A VTK message reads "<file>, line <n>\n<Class> (<address>): <text>"; only
/// the text is kept. Repeated warnings are kept once.
class VtkMessages : public vtkCommand {
public:
    static VtkMessages* New() { return new VtkMessages; }

    void Execute(vtkObject* caller, unsigned long event, void* callData) override {
        if (callData == nullptr) return;
        std::string text = static_cast<const char*>(callData);
        const std::size_t start = text.find("): ");
        if (start != std::string::npos) text.erase(0, start + 3);
        // An executive repeats the algorithm's failure with a dump of the request: keep its first line only.
        const bool executive = vtkExecutive::SafeDownCast(caller) != nullptr;
        if (executive) text = text.substr(0, text.find('\n'));
        text = std::string(trim(text));
        if (text.empty()) return;
        std::vector<std::string>& list = event != vtkCommand::ErrorEvent ? warnings
                                         : executive                     ? executiveErrors
                                                                         : errors;
        if (std::find(list.begin(), list.end(), text) == list.end()) list.push_back(text);
    }

    /// The algorithm and its executive: an executive's message would otherwise reach stderr (item 13).
    void watch(vtkAlgorithm* algorithm) {
        for (vtkObject* object : {static_cast<vtkObject*>(algorithm), static_cast<vtkObject*>(algorithm->GetExecutive())}) {
            object->AddObserver(vtkCommand::ErrorEvent, this);
            object->AddObserver(vtkCommand::WarningEvent, this);
        }
    }

    /// The algorithms' own errors. When only an executive reported (its line names objects by memory address), a
    /// plain sentence instead.
    std::string error_text() const {
        if (errors.empty()) return executiveErrors.empty() ? "" : "the reader failed without giving a reason.";
        std::string joined;
        for (const std::string& item : errors) joined += (joined.empty() ? "" : " ") + item;
        return joined;
    }

    std::vector<std::string> errors;
    std::vector<std::string> executiveErrors;
    std::vector<std::string> warnings;
};

/// vtkGLTFReader that does not read texture images: the core uses geometry only, and a
/// referenced image that is missing would otherwise make the whole file unreadable.
class GeometryOnlyGLTFReader : public vtkGLTFReader {
public:
    static GeometryOnlyGLTFReader* New();
    vtkTypeMacro(GeometryOnlyGLTFReader, vtkGLTFReader)

    std::size_t skipped_images() const {
        return this->Loader && this->Loader->GetInternalModel() ? this->Loader->GetInternalModel()->Images.size() : 0;
    }

protected:
    GeometryOnlyGLTFReader() = default;
    void InitializeLoader() override {
        vtkGLTFReader::InitializeLoader();
        this->Loader->SetLoadImages(false);
    }
};
vtkStandardNewMacro(GeometryOnlyGLTFReader);

/// Triangles as read: raw point indices, before welding.
struct RawSurface {
    std::vector<double> points;
    std::vector<std::size_t> triangles;
    std::vector<std::string> warnings;
};

void append_surface(vtkPolyData* data, RawSurface& raw, VtkMessages* errors) {
    if (data == nullptr || data->GetNumberOfPoints() == 0) return;
    vtkNew<vtkTriangleFilter> filter;
    errors->watch(filter);
    filter->SetInputData(data);
    filter->PassVertsOff();
    filter->PassLinesOff();
    filter->Update();
    vtkSmartPointer<vtkPolyData> triangles = filter->GetOutput();

    const std::size_t offset = raw.points.size() / 3;
    const vtkIdType pointCount = triangles->GetNumberOfPoints();
    for (vtkIdType i = 0; i < pointCount; ++i) {
        double p[3];
        triangles->GetPoint(i, p);
        raw.points.insert(raw.points.end(), p, p + 3);
    }
    auto cell = vtk::TakeSmartPointer(triangles->GetPolys()->NewIterator());
    for (cell->GoToFirstCell(); !cell->IsDoneWithTraversal(); cell->GoToNextCell()) {
        vtkIdType count = 0;
        const vtkIdType* ids = nullptr;
        cell->GetCurrentCell(count, ids);
        if (count != 3) continue;  // vtkTriangleFilter outputs triangles only
        for (int k = 0; k < 3; ++k) raw.triangles.push_back(offset + static_cast<std::size_t>(ids[k]));
    }
}

template <typename Reader>
void read_poly_data(Reader* reader, const std::string& path, RawSurface& raw, VtkMessages* errors) {
    errors->watch(reader);
    reader->SetFileName(path.c_str());
    reader->Update();
    append_surface(reader->GetOutput(), raw, errors);
}

RawSurface read_raw(const std::string& path, const std::string& format) {
    vtkNew<VtkMessages> errors;
    RawSurface raw;
    std::size_t skippedImages = 0;
    if (format == "stl") {
        vtkNew<vtkSTLReader> reader;
        reader->MergingOff();  // VTK's merging also drops degenerate triangles; we weld ourselves
        read_poly_data(reader.GetPointer(), path, raw, errors);
    } else if (format == "obj") {
        vtkNew<vtkOBJReader> reader;
        read_poly_data(reader.GetPointer(), path, raw, errors);
    } else if (format == "ply") {
        vtkNew<vtkPLYReader> reader;
        read_poly_data(reader.GetPointer(), path, raw, errors);
    } else {
        // glTF and GLB: every mesh of the default scene, with the node transforms applied.
        vtkNew<GeometryOnlyGLTFReader> reader;
        errors->watch(reader);
        reader->SetFileName(path.c_str());
        reader->SetOutputPointsPrecision(vtkAlgorithm::DOUBLE_PRECISION);
        reader->Update();
        skippedImages = reader->skipped_images();
        vtkMultiBlockDataSet* blocks = reader->GetOutput();
        if (blocks != nullptr) {
            auto item = vtk::TakeSmartPointer(blocks->NewIterator());
            for (item->InitTraversal(); !item->IsDoneWithTraversal(); item->GoToNextItem()) {
                append_surface(vtkPolyData::SafeDownCast(item->GetCurrentDataObject()), raw, errors);
            }
        }
    }
    if (const std::string text = errors->error_text(); !text.empty()) {
        fail(AERO_ERR_FORMAT, "The file '" + path + "' could not be read as " + format_label(format) + ": " + text);
    }
    raw.warnings = errors->warnings;
    if (skippedImages > 0) {
        raw.warnings.push_back(std::to_string(skippedImages) + (skippedImages == 1 ? " texture image was" : " texture images were") +
                               " not read; the core uses the geometry only.");
    }
    return raw;
}

void require_readable(const std::string& path) {
    if (directory_exists(path)) fail(AERO_ERR_IO, "'" + path + "' is a folder, not a geometry file.");
    if (!file_exists(path)) fail(AERO_ERR_IO, "The geometry file '" + path + "' does not exist.");
    std::ifstream probe(path, std::ios::binary);
    if (!probe) fail(AERO_ERR_IO, "The geometry file '" + path + "' exists but cannot be opened for reading.");
}

} // namespace

TriMesh load_trimesh(const std::string& path, const LoadOptions& options) {
    const std::string format = file_extension(path);
    if (!is_supported(format)) {
        const std::string kind = format.empty() ? "without an extension" : "of type '." + format + "'";
        fail(AERO_ERR_UNSUPPORTED, "Geometry files " + kind + " are not supported. " + kSupportedFormats);
    }
    if (std::isnan(options.weldTolerance) || options.weldTolerance < 0.0) {
        fail(AERO_ERR_INVALID_ARGUMENT, "The weld tolerance must be zero (automatic) or a positive length.");
    }
    require_readable(path);

    const RawSurface raw = read_raw(path, format);
    if (raw.triangles.empty()) fail(AERO_ERR_FORMAT, "The file '" + path + "' contains no triangles.");
    geometry_detail::WeldResult welded =
        geometry_detail::weld_vertices(raw.points, raw.triangles, options.weldTolerance);

    TriMesh mesh;
    mesh.points = std::move(welded.points);
    mesh.triangles = std::move(welded.triangles);
    mesh.format = format;
    mesh.path = path;
    mesh.weldTolerance = welded.tolerance;
    mesh.mergedWithinTolerance = welded.mergedWithinTolerance;
    mesh.readerWarnings = raw.warnings;
    return mesh;
}

json geometry_info_to_json(const TriMesh& mesh) {
    Vec3 lo, hi;
    if (!mesh.points.empty()) {
        lo = hi = {mesh.points[0], mesh.points[1], mesh.points[2]};
        for (std::size_t i = 0; i < mesh.points.size(); i += 3) {
            lo = {std::min(lo.x, mesh.points[i]), std::min(lo.y, mesh.points[i + 1]),
                  std::min(lo.z, mesh.points[i + 2])};
            hi = {std::max(hi.x, mesh.points[i]), std::max(hi.y, mesh.points[i + 1]),
                  std::max(hi.z, mesh.points[i + 2])};
        }
    }
    const GeometryReport report = validate_trimesh(mesh);

    json out = json::object();
    out["format"] = mesh.format;
    out["path"] = mesh.path;
    out["vertices"] = mesh.vertex_count();
    out["triangles"] = mesh.triangle_count();
    json bounds = json::object();
    bounds["min"] = vec3_to_json(lo);
    bounds["max"] = vec3_to_json(hi);
    out["bounds"] = bounds;
    out["size"] = vec3_to_json(hi - lo);
    out["surfaceArea"] = report.surfaceArea;
    out["components"] = report.components;
    json weld = json::object();
    weld["tolerance"] = mesh.weldTolerance;
    weld["mergedWithinTolerance"] = mesh.mergedWithinTolerance;
    out["weld"] = weld;
    out["readerWarnings"] = mesh.readerWarnings;
    return out;
}

} // namespace aero
