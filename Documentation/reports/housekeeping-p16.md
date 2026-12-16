# P16 — housekeeping (NEXT_SESSION section 4, items 3, 4 and 6; what items 7-9 need)

_2026-12-10, a cloud session on Linux (no Mac, no T7, no VTK, no Gmsh). Branch `claude/project-thread-7um16m`,
a draft pull request into `develop`. Nothing here was run on the Mac: section 4 lists what the Mac must check
before the three items count as closed._

_2026-12-15: pull request 4 merged; the Mac's check 1 passed (section 4). The user answered section 5's ten
questions: D-037, in a second pull request from the same branch._

## 1. Item 3: `Scripts/build-su2.sh` rewritten

**What was wrong.** The old script was never run to the end. It built in `Build/su2` on the T7, outside the source
tree, which SU2 8.6.0 cannot do, and it called `./meson.py`, which fetches every submodule SU2 knows.

**Facts read in SU2 v8.6.0's source** (tag commit `7048fd35`):
- `SU2_CFD/src/interfaces/fsi/CFlowTractionInterface.cpp` line 34 includes
  `"../../../Common/include/interface_interpolation/CInterpolator.hpp"`, one `../` short. It resolves only through
  the include path `<build>/SU2_CFD/src`, so only when the build folder lies directly inside the source root.
  This is the cause of "SU2 8.6.0 builds only with the build directory inside the source root" (session 3).
- `meson.py` runs `preconfigure.run(own_meson=True)` with every other submodule switched on: CoDiPack, MeDiPack,
  OpDiLib, Mutation++, CoolProp, MEL, FADO, MLPCpp and Eigen. `preconfigure.py` has a switch for each, builds SU2's
  own ninja from `externals/ninja` into the source root and leaves `su2preconfig.timestamp`, which `meson.build`
  demands. In a git clone it asks git for each submodule's state, so the scratch copy keeps its `.git` folder.
- The bundled Meson is 1.8.2, the version `meson.build` requires.

**The script now:**
1. keeps a shallow clone of the tag in `Dependencies/src/SU2` with four submodules (Eigen, MEL, Meson, ninja);
2. copies it to a scratch folder in the user's temp folder (the internal disk on the Mac: DeepGuard refuses the
   locally built ninja every file on the T7, D-023), after checking for 3000 MB of free space;
3. runs `preconfigure.py --with-own-meson` with the seven unneeded submodules switched off;
4. configures with the bundled Meson into `aerotrace-build` inside the source root, with the old script's options
   (serial; no AD, TecIO, CGNS, Python wrapper or tests; `-Dcpu-arch=` empty, so no `-march=native`) plus
   Mutation++, CoolProp and MLPCpp named as off;
5. compiles and installs into the scratch folder with SU2's ninja, and requires that the new `SU2_CFD --help`
   starts;
6. installs with `cp`: `bin/SU2_CFD`, `LICENSE.md`, `COPYING` and a build record `BUILD_INFO.txt` (date, commit,
   host, compiler, options, size, SHA-256);
7. removes the scratch folder, also after a failure (Meson's log is copied to `Logs/su2-meson-log.txt` first).

**It never overwrites an installed solver unasked.** Every validation record (V-0 to V-10) belongs to the binary
built by hand on 2026-11-11, whose options were not recorded. With an `SU2_CFD` installed the script stops before
building. `--build-only` builds and reports without installing; `--replace` installs and keeps the old binary as
`SU2_CFD.before-DATE-TIME`.

**Checked on Linux x86_64 (GCC 13.3, 4 jobs), from an empty workspace:**

| Run | Outcome |
|---|---|
| `--build-only` | exit 0; cloned, built in 300 s; scratch folder 329 MB, removed; nothing installed |
| plain, nothing installed | exit 0; built in 202 s; `Solvers/su2/bin/SU2_CFD`, both licence files and `BUILD_INFO.txt` installed; the installed copy's SHA-256 equals the built one's |
| plain, with a solver installed | exit 0 at once, nothing built, nothing changed |
| `--replace --keep-scratch` | exit 0; built in 206 s; the installed binary kept as `SU2_CFD.before-20261210-134408`, the new one installed; the scratch folder left (329 MB) and named |
| `--replace` again, after the install step was changed to copy and check the new binary before renaming anything | exit 0; built in 204 s; the installed binary kept under a second dated name; no `SU2_CFD.new` and no scratch folder left |
| `AEROTRACE_SU2_MIN_FREE_MB=99999999` | exit 1 before any copy, no scratch folder left |
| an unknown option | exit 2 |

All four builds have the same SHA-256 (`ffe8c3ee…`): the build repeats bit for bit on this machine.

**Start check of the built solver** (not a validation): the Linux binary ran the repository's fixture case
`Source/Core/tests/data/su2-tiny/` (`config.cfg`, `tiny.su2`) in 0.35 s, 38 iterations, Exit Success, as the
fixture's own run on the Mac's arm64 binary. Against the fixture's `history.csv`: all 38 rows, every force and
moment coefficient (CL, CD, CSF, CMx-CMz, CFx-CFz, CEff) and `rms[P]` equal in all printed digits (10 decimals);
the largest difference anywhere is 1e-9 in `rms[U]` and the relative residuals, and 7e-9 in the linear solver's
residual. Last row: CL 0.3895449394, CD 0.00611111365 in both. So on this case the script's options give the
solver the installed binary is, to the precision SU2 prints; it says nothing about larger or viscous cases.

## 2. Item 4: `Scripts/gmsh-run.py`

**What was wrong.** Everything starts Gmsh through `MeshingTools/gmsh-run.py`, and `MeshingTools/` is not
versioned: the wrapper every mesh has come through existed on the T7 only. The tracked copy in `Scripts/` looked
for the SDK in `Scripts/gmsh/lib`, which does not exist, so it could not run from where it is.

**Now.** `Scripts/gmsh-run.py` is the tracked master. It looks for the SDK beside itself first, exactly as before,
and when there is no `gmsh.py` there, in `../MeshingTools/gmsh/lib`. Installed in `MeshingTools/` its module
search path is unchanged. `Scripts/setup-workspace.sh` installs the master into `MeshingTools/` when no wrapper
is there and never replaces one; `Scripts/doctor.sh` says whether the installed copy is the same as the master.

**Checked on Linux with a stand-in `gmsh.py`** (the Gmsh SDK could not be fetched here: `gmsh.info` is outside
this session's network): from `MeshingTools/` and from `Scripts/` the same module is loaded and gets the same
arguments (`-setnumber General.AbortOnError 3` first; none with `AEROTRACE_GMSH_KEEPGOING=1`); no argument gives
exit 2, a raised error exit 1, an `Error` line in the `-log` file exit 1, a clean log exit 0; `AEROTRACE_TMP`
moves Gmsh's home folder; from another working directory it still finds the SDK; with no SDK anywhere Python's
`ModuleNotFoundError` and exit 1, as before. The old wrapper and the new one, both in `MeshingTools/`, give the
same `sys.path`. `setup-workspace.sh` and `doctor.sh` were run in a throwaway copy for the three cases (missing,
same, different). **Not checked: the real SDK**, on any platform.

## 3. Item 6: the linker warning `ignoring duplicate libraries`

**Cause.** `AeroCore` and `test_cli` link every module, and the modules name their dependencies, so CMake writes
the static libraries once and then repeats five of them for a traditional linker:
`common physics model render domain meshing volmesh solver domain render model physics common` (read from the
generated build files). Apple's linker since Xcode 15 warns about the repeats and does not need them.

**Fix.** `Source/Core/CMakeLists.txt` sets CMake's policies CMP0156 (CMake 3.29: drop repeats where the linker
does not need them) and CMP0179 (CMake 3.31: keep each library's first occurrence), each only where the running
CMake knows it. CMake reads both per target (`cmComputeLinkDepends.cxx`), so they are set before any target; for
Apple's linker CMake's own module sets `DEDUPLICATION=ALL`. The T7's CMake is 4.4.4.

**Checked on Linux.** The warning itself cannot be produced here (no Apple linker), so the mechanism was checked
on the real `CMakeLists.txt` with LLD, a linker of the same kind:

| Configuration | Link lines naming a library twice | Build and tests |
|---|---|---|
| old file, CMake 4.5.1, clang + LLD | 2 (the line above) | not built |
| new file, CMake 4.5.1, clang + LLD | 0: `common physics model render domain meshing volmesh solver` | 8 of 8 suites pass |
| old and new file, CMake 4.5.1, GCC + GNU ld | identical lines, repeats kept | not built |
| new file, CMake 3.28.3 (knows neither policy), GCC + GNU ld | unchanged | 8 of 8 suites pass |

If the warning survives on the Mac (VTK's libraries were not part of this check), the fallback is the link option
`LINKER:-no_warn_duplicate_libraries` for Apple, which hides the warning instead of removing its cause.

**Also in `CMakeLists.txt`:** a core configured without VTK no longer tries to build the `aerotrace` CLI and
`test_cli`. The CLI calls the whole C API and its tests include the results module's test support, so without
VTK the first failed to link and the second to compile (both seen here before the change). With VTK found
nothing changes. A cloud session can now run the full build and `ctest` for the eight non-VTK modules.

## 4. What is left

**For a session at the Mac** (none needs a decision; in this order):
1. **Done 2026-12-15** (T7; SESSION_LOG "Local T7 verification of the five open pull requests"): no linker warning,
   11 of 11 suites, cli-e2e 19 of 19, self-test 26 of 26. `Scripts/build-core.sh`: the linker warning must be gone
   and 11 of 11 suites pass; then `Scripts/cli-e2e.sh` (19 of 19) and `Scripts/build-app.sh --no-test` (26 of 26),
   because the dylib's link line changed.
2. **Done** (2026-12-16, T7: the diff showed only the docstring text and the SDK lookup block; the master was copied over `MeshingTools/gmsh-run.py` (old copy in `/Volumes/Samsung T7 SSD/aerotrace-backups/`); `doctor.sh` says "same as Scripts/gmsh-run.py"; cli-e2e 19 of 19 and the self-test 26 of 26 ran real Gmsh through it). `diff MeshingTools/gmsh-run.py Scripts/gmsh-run.py`. Expected: the docstring's new paragraph and the lookup
   block, nothing else. Then `cp Scripts/gmsh-run.py MeshingTools/gmsh-run.py`; `Scripts/doctor.sh` must say
   "same as Scripts/gmsh-run.py"; `Scripts/cli-e2e.sh` and the self-test's `mesh.realGmsh` run real Gmsh through
   it. If the installed copy differs in anything else, it is the checked one: bring that into `Scripts/` first.
3. **Done** (2026-12-16 07:24 CET, T7 Mac (Apple clang 21.0.0, arm64): built in 52 s, 266 MB scratch, nothing installed; built sha256 59ee0528…, installed binary untouched (sha256 1bb05d4f…)). `Scripts/build-su2.sh --build-only`: the first run on macOS (Apple clang, arm64, DeepGuard). It fetches the
   ninja submodule (network) and needs about 0.4 GB in the temp folder for some minutes. It installs nothing.
   Record the outcome and correct the script's STATUS lines.

**The user's:**
- Whether to rebuild and replace the installed solver at all (`--replace`). Nothing asks for it now; it would
  start a new provenance for every later run, and P15 (packaging) is the natural moment to decide.
- The questions of items 7-9, section 5: **answered 2026-12-15, D-037** (all ten suggestions, with item 8's leak
  tolerance refined; see there).

## 5. Items 7-9: what each needs from the user

Read against the code as it is on 2026-12-10, and again on 2026-12-15 after pull requests 1-5: unchanged. Two
questions have been settled by later work and need nothing. **Answered by the user on 2026-12-15: all ten
suggestions, D-037.** One was refined before the user answered: the leak tolerance (item 8, first row) became two
levels, 2 % a warning and 10 % a leak, instead of a plain 10 %, because a part lost whole from the mesh leaves no wall
faces off the boundary; its volume is its only trace, and a plain 10 % would pass it without a word.

**Item 7, solver (`core-solver.md`)**

| Question | State now | Needed from you | Suggested |
|---|---|---|---|
| D-015: the verdict uses SU2's own residual measure; CL/CD judged only after a full window | in force since session 6; every validation run and the app rest on it; the open pull request for D-035 amends its divergence test | a yes, or a revert | confirm |
| Sideslip: SU2's β differs from the case's when α and β are both non-zero | **settled** by D-032's projection rule (`CFD_METHODS.md` section 2): the core recomputes CL, CD and CSF on the case's wind axes from CFx-CFz | nothing | closed |
| `stalled` is listed in `aerocore.h`, never reported, has no criterion | unchanged (`status.hpp` says so; the Swift model lists it too) | define a criterion, or agree to remove the word | remove: `maxIterations` with its "NOT converged" message already covers a run that stops improving |
| Status judges with the caller's convergence settings and iteration limit, forces with the run's snapshot | unchanged | choose where the iteration limit comes from | the limit from the run's snapshot, the convergence targets from the caller (so a run can be re-judged more strictly); after the D-035 pull request, which changes the same file |

**Item 8, mesh check (`core-volmesh.md`)**

| Question | State now | Needed from you | Suggested |
|---|---|---|---|
| The 2 % leak tolerance calls a correct, very coarse mesh leaky (−2.49 % at a wall size of 0.12 chords; presets give −0.2 to −0.4 %; a real leak −100 %) | unchanged (`kWallVolumeTolerance = 0.02`) | keep 2 %, or loosen | 10 %: a leak is also caught, independently of any tolerance, by wall faces that are not on the boundary, and Manual mode can reach coarse wall sizes. **Refined 2026-12-15, answered (D-037):** 2-10 % is a warning (verdict poor), above 10 % unusable; with the triangles kept (`remeshSurface` off) 2 % stays the limit |
| The 2-D recipe names its wall `airfoil`, the check requires `wall` | **settled in practice** by P13: `naca0012_2d.geo` takes `wall_name`, and the validation tool passes `wall` | nothing unless the app gets a 2-D path | closed |
| The specification allows spaces around `=` and comment lines that SU2's reader misreads | the parser accepts them and the report then calls the mesh unusable (`su2_would_misread`) | agree to delete the leniency from the specification's text | yes; the code already does the safe thing |
| A mesh with every cell consistently mirrored is called unusable; SU2 would turn the cells around | unchanged; only Gmsh's meshes reach the check today | nothing unless meshes from other tools are to be imported | leave |

**Item 9, domain and meshing (`core-meshing.md`)**

| Question | State now | Needed from you | Suggested |
|---|---|---|---|
| The cell estimate is calibrated at the recipe's box and wake and ignores the wake settings and the domain distances | unchanged; the app shows it as an estimate | accept, or ask for a calibration sweep (a short series of Gmsh runs on the Mac, about 5 s each) | accept until P12 shows whether the estimate misleads you in use |
| Default domain distances are multiples of the largest extent: the tracer wing gets 20 chords upstream and 40 downstream, 7 times the recipe's volume | unchanged; the app shows the box and the distances are editable | intended, or scale by the chordwise length | decide after P14 Part B's far-field study (V-6), which measures what the distance does to the wing's coefficients |
| The script's `General.AbortOnError = 3` overrides `AEROTRACE_GMSH_KEEPGOING` | unchanged | keep the abort inside the script, or make it overridable | keep: a mesh with a Gmsh error must fail; the switch stays for scripts run by hand |
| `remeshSurface = false` meshed poorly in the one manual run | the app offers "Re-mesh the surface" under Advanced without a caution | keep as is, add a caution line when it is off, or hide it | a caution line; the mesh report judges the result either way (an app change, so a Mac build) |
