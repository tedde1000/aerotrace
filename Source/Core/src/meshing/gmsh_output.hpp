#pragma once

#include <string>

#include "common/json_util.hpp"

namespace aero {

/// Events from Gmsh log text (the -log file or the console output, whole or the part
/// written so far): {"events":[{"kind","message","fraction"}]} in line order.
///
/// Lines are trimmed; "\r\n" endings are accepted. One event per recognised line:
///  - a line starting with "Error": kind "error";
///  - a line starting with "Warning": kind "warning";
///  - "Model has N non manifold mesh edges and M boundary mesh edges" (anywhere in the
///    line, as the volmesh report finds it): kind "error" when N or M is greater than
///    zero (the surface is not closed and the mesh would be wrong), else "info";
///  - "Info : Meshing 1D..." / "2D..." / "3D...": kind "progress" with fraction 0.1 /
///    0.3 / 0.6, and "Info : Done meshing 1D" / "2D" / "3D ...": 0.3 / 0.6 / 0.9 (the
///    end of a stage is the start of the next);
///  - everything else is dropped.
/// "message" is the text after the level word and its colon ("HXT 3D mesh failed"),
/// with invalid UTF-8 and control characters replaced by '?' and cut to 2000 bytes;
/// "fraction" is null except for progress events.
json parse_gmsh_output(const std::string& text);

} // namespace aero
