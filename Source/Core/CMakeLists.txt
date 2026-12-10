cmake_minimum_required(VERSION 3.24)

# Apple's linker (Xcode 15 and later) warns "ignoring duplicate libraries" when a static library is named twice on
# a link line, and CMake repeats the modules' static libraries after their dependencies, as a traditional linker
# needs. CMP0156 (CMake 3.29) drops the repeats where the linker does not need them (Apple's linker, not GNU ld);
# CMP0179 (CMake 3.31) keeps each library's first occurrence, so the order stays as written here.
# A target takes its policies when it is created, so they are set before any target.
foreach(policy CMP0156 CMP0179)
  if(POLICY ${policy})
    cmake_policy(SET ${policy} NEW)
  endif()
endforeach()

# Must precede project(): minimum macOS for every native binary of AEROTRACE.
set(CMAKE_OSX_DEPLOYMENT_TARGET "15.0" CACHE STRING "Minimum macOS version")

project(AeroCore VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_CXX_VISIBILITY_PRESET hidden)
set(CMAKE_VISIBILITY_INLINES_HIDDEN ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
  set(CMAKE_BUILD_TYPE Release)
endif()

option(AEROCORE_BUILD_TESTS "Build unit tests" ON)

# ----------------------------------------------------------------------------
# VTK (headless, static). Private to the core: never visible through aerocore.h.
# The component list is the set of modules the core's sources include from.
set(AERO_VTK_COMPONENTS
  CommonCore CommonDataModel CommonExecutionModel CommonMath CommonTransforms
  FiltersCore FiltersGeneral FiltersGeometry FiltersExtraction FiltersFlowPaths
  FiltersModeling FiltersSources FiltersVerdict
  IOCore IOGeometry IOLegacy IOPLY IOXML)
find_package(VTK 9.5 QUIET COMPONENTS ${AERO_VTK_COMPONENTS})
if(VTK_FOUND)
  message(STATUS "AeroCore: VTK ${VTK_VERSION} found at ${VTK_DIR}")
else()
  message(STATUS "AeroCore: VTK not found - geometry, meshing and results modules are skipped. "
                 "Pass -DCMAKE_PREFIX_PATH=<vtk install prefix>.")
endif()

# ----------------------------------------------------------------------------
# Modules. Each module is src/<name>/*.cpp built as a static library, with unit
# tests in tests/<name>/*.cpp. Dependency lists are transitive closures.
set(AERO_MODULES common physics model render geometry domain meshing volmesh solver results)
set(AERO_VTK_MODULES geometry results)
set(AERO_DEPS_common   "")
set(AERO_DEPS_physics  common)
set(AERO_DEPS_model    common physics)
set(AERO_DEPS_render   common)
set(AERO_DEPS_geometry common physics model render)
set(AERO_DEPS_domain   common physics model render)
set(AERO_DEPS_meshing  common physics model render domain)
set(AERO_DEPS_volmesh  common physics model render)
set(AERO_DEPS_solver   common physics model)
set(AERO_DEPS_results  common physics model render)

set(AERO_WARNINGS -Wall -Wextra -Wpedantic -Wshadow -Wconversion -Wno-sign-conversion)
set(AERO_BUILT_MODULES "")

if(AEROCORE_BUILD_TESTS)
  enable_testing()
endif()

foreach(module IN LISTS AERO_MODULES)
  file(GLOB module_sources CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/src/${module}/*.cpp")
  if(NOT module_sources)
    continue()
  endif()
  list(FIND AERO_VTK_MODULES ${module} uses_vtk)
  if(uses_vtk GREATER -1 AND NOT VTK_FOUND)
    message(STATUS "AeroCore: skipping module '${module}' (needs VTK)")
    continue()
  endif()

  add_library(aero_${module} STATIC ${module_sources})
  target_include_directories(aero_${module} PUBLIC
    "${CMAKE_CURRENT_SOURCE_DIR}/include"
    "${CMAKE_CURRENT_SOURCE_DIR}/src")
  target_include_directories(aero_${module} SYSTEM PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/third_party")
  target_compile_definitions(aero_${module} PRIVATE AEROCORE_BUILD
    AEROCORE_VERSION="${PROJECT_VERSION}")
  target_compile_options(aero_${module} PRIVATE ${AERO_WARNINGS})
  foreach(dep IN LISTS AERO_DEPS_${module})
    if(TARGET aero_${dep})
      target_link_libraries(aero_${module} PUBLIC aero_${dep})
    endif()
  endforeach()
  if(uses_vtk GREATER -1)
    target_link_libraries(aero_${module} PUBLIC ${VTK_LIBRARIES})
    target_compile_definitions(aero_${module} PUBLIC AEROCORE_HAS_VTK)
    vtk_module_autoinit(TARGETS aero_${module} MODULES ${VTK_LIBRARIES})
  endif()
  list(APPEND AERO_BUILT_MODULES ${module})

  if(AEROCORE_BUILD_TESTS)
    file(GLOB test_sources CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/tests/${module}/*.cpp")
    if(test_sources)
      add_executable(test_${module} tests/test_main.cpp ${test_sources})
      target_link_libraries(test_${module} PRIVATE aero_${module})
      target_compile_definitions(test_${module} PRIVATE
        AERO_TEST_DATA_DIR="${CMAKE_CURRENT_SOURCE_DIR}/tests/data"
        AERO_TEST_TMP_DIR="${CMAKE_CURRENT_BINARY_DIR}/test-tmp")
      add_test(NAME ${module} COMMAND test_${module})
    endif()
  endif()
endforeach()

message(STATUS "AeroCore: modules built: ${AERO_BUILT_MODULES}")

# ----------------------------------------------------------------------------
# The shared library: C API glue (src/api/api_<module>.cpp) over the modules.
# A glue file is compiled only when its module was built, so a partial core
# (e.g. without VTK) still links; the missing functions are then absent.
# Some glue also calls modules outside its module's dependency list (only glue
# may call the geometry module). AERO_API_NEEDS_<module> names them; while one of
# them is not built, the glue is compiled (aero_api_pending, so it stays correct)
# but not linked, and the module is left out of the library's module list.
set(AERO_API_NEEDS_domain  geometry)
set(AERO_API_NEEDS_meshing geometry)

set(api_sources "")
set(api_pending_sources "")
set(AERO_API_MODULES "")
foreach(module IN LISTS AERO_BUILT_MODULES)
  set(glue "src/api/api_${module}.cpp")
  if(NOT EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/${glue}")
    list(APPEND AERO_API_MODULES ${module})
    continue()
  endif()
  set(missing "")
  foreach(need IN LISTS AERO_API_NEEDS_${module})
    if(NOT need IN_LIST AERO_BUILT_MODULES)
      list(APPEND missing ${need})
    endif()
  endforeach()
  if(missing)
    list(APPEND api_pending_sources ${glue})
    message(STATUS "AeroCore: C glue of '${module}' compiled but not linked (needs: ${missing})")
  else()
    list(APPEND api_sources ${glue})
    list(APPEND AERO_API_MODULES ${module})
  endif()
endforeach()
string(REPLACE ";" "," AERO_MODULE_LIST "${AERO_API_MODULES}")

if(api_pending_sources)
  add_library(aero_api_pending OBJECT ${api_pending_sources})
  target_include_directories(aero_api_pending PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/include" "${CMAKE_CURRENT_SOURCE_DIR}/src")
  target_include_directories(aero_api_pending SYSTEM PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/third_party")
  target_compile_definitions(aero_api_pending PRIVATE AEROCORE_BUILD AEROCORE_VERSION="${PROJECT_VERSION}")
  target_compile_options(aero_api_pending PRIVATE ${AERO_WARNINGS})
endif()

add_library(AeroCore SHARED src/api/api_library.cpp ${api_sources})
target_include_directories(AeroCore PUBLIC
  $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include> $<INSTALL_INTERFACE:include>)
target_include_directories(AeroCore PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src")
target_include_directories(AeroCore SYSTEM PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/third_party")
target_compile_definitions(AeroCore PRIVATE AEROCORE_BUILD
  AEROCORE_VERSION="${PROJECT_VERSION}" AEROCORE_MODULES="${AERO_MODULE_LIST}")
if(VTK_FOUND)
  target_compile_definitions(AeroCore PRIVATE AEROCORE_VTK_VERSION="${VTK_VERSION}")
endif()
target_compile_options(AeroCore PRIVATE ${AERO_WARNINGS})
foreach(module IN LISTS AERO_BUILT_MODULES)
  target_link_libraries(AeroCore PRIVATE aero_${module})
endforeach()
set_target_properties(AeroCore PROPERTIES
  VERSION ${PROJECT_VERSION} SOVERSION 0
  MACOSX_RPATH ON INSTALL_NAME_DIR "@rpath")
if(APPLE)
  # Export only the C API; everything else (including static VTK) stays private
  # and unused code is stripped.
  target_link_options(AeroCore PRIVATE "LINKER:-exported_symbol,_aero_*" "LINKER:-dead_strip")
endif()

# ----------------------------------------------------------------------------
# Command-line host. Uses nothing but the C API.
file(GLOB cli_sources CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/cli/*.cpp")
if(cli_sources AND NOT VTK_FOUND)
  # The host calls the whole C API, and its tests include the results module's test support (VTK headers):
  # without the VTK modules neither links nor compiles, so a partial core is built without them.
  message(STATUS "AeroCore: skipping the aerotrace CLI and test_cli (they need the VTK modules)")
  set(cli_sources "")
endif()
if(cli_sources)
  add_executable(aerotrace ${cli_sources})
  target_link_libraries(aerotrace PRIVATE AeroCore)
  target_include_directories(aerotrace SYSTEM PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/third_party")
  target_compile_options(aerotrace PRIVATE ${AERO_WARNINGS})
  set_target_properties(aerotrace PROPERTIES
    BUILD_RPATH "$<TARGET_FILE_DIR:AeroCore>" INSTALL_RPATH "@executable_path/../lib")
  install(TARGETS aerotrace RUNTIME DESTINATION bin)
endif()

# Tests of the command-line host: its sources without main.cpp, compiled together with a
# static copy of the core (every module and every glue source), because a test binary
# cannot load libAeroCore.dylib from the T7 (D-018).
if(AEROCORE_BUILD_TESTS AND cli_sources)
  file(GLOB cli_test_sources CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/tests/cli/*.cpp")
  set(cli_host_sources ${cli_sources})
  list(FILTER cli_host_sources EXCLUDE REGEX "/main\\.cpp$")
  if(cli_test_sources)
    add_executable(test_cli tests/test_main.cpp ${cli_test_sources} ${cli_host_sources}
                   src/api/api_library.cpp ${api_sources})
    target_include_directories(test_cli PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/include"
      "${CMAKE_CURRENT_SOURCE_DIR}/src" "${CMAKE_CURRENT_SOURCE_DIR}/cli")
    target_include_directories(test_cli SYSTEM PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/third_party")
    target_compile_definitions(test_cli PRIVATE AEROCORE_BUILD AEROCORE_VERSION="${PROJECT_VERSION}"
      AEROCORE_MODULES="${AERO_MODULE_LIST}"
      AERO_TEST_DATA_DIR="${CMAKE_CURRENT_SOURCE_DIR}/tests/data"
      AERO_TEST_TMP_DIR="${CMAKE_CURRENT_BINARY_DIR}/test-tmp")
    if(VTK_FOUND)
      target_compile_definitions(test_cli PRIVATE AEROCORE_VTK_VERSION="${VTK_VERSION}")
    endif()
    target_compile_options(test_cli PRIVATE ${AERO_WARNINGS})
    foreach(module IN LISTS AERO_BUILT_MODULES)
      target_link_libraries(test_cli PRIVATE aero_${module})
    endforeach()
    add_test(NAME cli COMMAND test_cli)
  endif()
endif()

install(TARGETS AeroCore LIBRARY DESTINATION lib ARCHIVE DESTINATION lib RUNTIME DESTINATION bin)
install(FILES include/aerocore.h include/module.modulemap DESTINATION include)
