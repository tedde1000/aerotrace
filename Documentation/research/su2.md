# SU2 v8.6.0 research notes (PARTIAL - install blocked)

Status: SU2_CFD is NOT installed. Steps 4 (smoke test) and most of step 5 were not done.

## Verified
- Official zip SU2_v8.6.0_macos64.zip (22,575,435 bytes) downloaded to Dependencies/downloads/, unzipped to Dependencies/su2-official-bin/.
- `file bin/SU2_CFD`: Mach-O 64-bit executable **x86_64** (not arm64; would need Rosetta). `otool -L`: only /usr/lib/libz.1.dylib, libSystem.B.dylib, libc++.1.dylib (no third-party dylibs).
- Running the official binary (version banner) was refused by the permission classifier, so it was never executed.
- Source: v8.6.0 shallow clone at Dependencies/src/SU2; meson.build:3 version '8.6.0 "Harrier"', meson_version >=1.8.2 (meson.build:4). Licence: LICENSE.md (GNU LGPL-style SU2 licence text; COPYING also present).
- Submodules initialised for a serial build: externals/eigen, externals/mel, externals/meson (ninja from toolchain-venv is used). CLI11 is in-tree.
- Build options exist in meson_options.txt: with-mpi, with-omp, enable-autodiff, enable-directdiff, enable-pywrapper, enable-tecio, enable-cgns, enable-tests, cpu-arch (default native).
- config_template.cfg: SOLVER (line 19), AOA (229), SIDESLIP_ANGLE (232), INC_DENSITY_MODEL (293), INC_VELOCITY_INIT (306), OUTPUT_FILES (2718).
- Signal handling: SU2_CFD/src/output/COutput.cpp:175-177 installs signal(SIGTERM, signalHandler); COutput.cpp:1038 sets convergence on SIGTERM; CSinglezoneDriver.cpp:70 "catch SIGTERM and exit gracefully". SIGINT is not handled in the grep hits. Not tested at run time (no binary).

## Not done
Smoke test, forces breakdown, history header, volume field names, and sections a-e of the task.

## Build script
Scripts/build-su2.sh (UNTESTED; execution was blocked). Uses bundled meson.py, serial release, cpu-arch empty for a portable arm64 binary.

_Later (2026-12-10, P16): the script was rewritten and run to the end on Linux; see
`Documentation/reports/housekeeping-p16.md`. The note above is the state of 2026-11-11._
