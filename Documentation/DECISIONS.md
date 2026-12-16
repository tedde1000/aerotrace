# AEROTRACE — Architectural Decisions

Each entry: the decision, why, what was rejected, and its status. Do not reverse an
entry silently: add a new one that supersedes it and says why.

Status legend: **Accepted** (in force) · **Provisional** (in force, to be confirmed by a
named experiment) · **Superseded**.

---

## D-001 — Native Swift + SwiftUI application; no Kotlin/Compose
*2026-11-10 · Accepted*

**Decision.** The macOS application is written in Swift 6 with SwiftUI (AppKit where SwiftUI
is not enough). Kotlin / Compose Multiplatform is not used.

**Why.**
- Direct, zero-glue import of a C API from Swift; Metal, MetalKit, Swift Charts, document
  packages, file dialogs, volume notifications and Settings scenes are first-class.
- Compose Multiplatform's desktop target runs on a JVM and draws with Skia. A native Metal
  viewport would have to be embedded through Swing/AWT interop, the C++ core reached through
  JNI or the FFM API, and a ~100 MB runtime bundled. The result looks and behaves like a
  cross-platform app, which the brief explicitly does not want.
- The one real Kotlin advantage, UI reuse on Windows, does not apply: Windows is a separate
  future application. What must be reusable is the computational core, and that is C++.

**Rejected.** Compose Multiplatform Desktop; Kotlin/Native + AppKit (thin ecosystem, no
SwiftUI); two UI frameworks side by side.

## D-002 — Metal renderer in the app; VTK is headless
*2026-11-10 · Accepted*

**Decision.** The 3D viewport is a native Metal renderer inside the app. VTK is used only
inside the C++ core for IO and filters (readers, cutting, streamlines, gradients, probing,
mesh quality). No VTK rendering module is built.

**Why.**
- VTK's macOS rendering path is OpenGL through Cocoa. OpenGL has been deprecated on macOS
  since 10.14; `OpenGL.framework` still exists on macOS 27 but a long-lived product should
  not make its defining feature depend on it. VTK's WebGPU backend is still experimental.
- Scalar → colour mapping in the fragment shader (1-D colour-map texture + range uniforms)
  makes switching field, range or colour map instantaneous with no geometry re-upload.
- The core hands the renderer plain buffers (positions, normals, indices, scalars). That
  keeps the visualisation engine replaceable and keeps VTK types out of the app.
- A headless VTK build is small and fast to compile.

**Cost accepted.** Camera control, picking, legends and overlays are written by us (legends
and overlays in SwiftUI, which is where they look native anyway).

## D-003 — Portable C++17 core behind a plain C API
*2026-11-10 · Accepted*

**Decision.** All computational logic lives in `libAeroCore` (C++17, CMake, no Apple
dependencies): geometry import and validation, domain construction, mesh-script and
solver-config generation, parsing of engine output, result extraction. It exposes a C API:
opaque handles, UTF-8 JSON for structured data, raw contiguous buffers for bulk data.

**Why.** One stable, language-neutral boundary: Swift imports it directly, a future Windows
app (any language) can too, and the same library backs the `aerotrace` command-line tool
used for validation and regression runs. JSON at the boundary means the case description
stored in a project file *is* the interface, so there is no second schema to keep in sync.

**Rejected.** Swift–C++ interop (ties the boundary to one compiler and to VTK headers);
putting config generation in Swift (not reusable on Windows).

## D-004 — Gmsh and SU2 run as separate child processes
*2026-11-10 · Accepted*

**Decision.** The mesher and the solver are executables started by the host and driven by
files the core generates (`.geo` script, `.cfg` file). Nothing links against them.

**Why.**
- **Licences.** Gmsh is GPL-2.0-or-later; linking `libgmsh` would put the whole application
  under the GPL. SU2 is LGPL-2.1. Running unmodified executables at arm's length keeps
  AEROTRACE's own licensing open and the obligations simple (ship licence texts, offer source).
- **Robustness.** A solver crash, a runaway mesh or an out-of-memory kill cannot take the
  application down; cancellation is a signal.
- **Replaceability.** An engine is an adapter: "write inputs, run, parse outputs". OpenFOAM or
  another mesher can be added without touching the UI or the project format.

**Cost accepted.** Progress comes from parsing files/stdout rather than callbacks.

## D-005 — SU2 8.6.0 incompressible solver is the first engine
*2026-11-10 · Accepted (tracer-bullet run succeeded 2026-11-11)*

**Decision.** First solver engine: SU2 v8.6.0, incompressible family (`INC_EULER`,
`INC_NAVIER_STOKES`, `INC_RANS` with SA/SST). First domain type: free air with a far-field
boundary on all outer faces; angle of attack and sideslip rotate the freestream vector.

**Why.** The target use (30 m/s, Mach ≈ 0.09) is incompressible; density-based compressible
solvers converge poorly there. SU2 is a validated research code with NASA-TMR verification
cases, native VTU output and a documented config format.

**Conventions fixed here.** SI units internally. Wind axes: **X downstream, Z up (lift),
Y spanwise**, right-handed (SU2's 3-D convention). Imported models are mapped into these
axes in the Geometry step.

## D-006 — Gmsh 4.15.2 via `.geo` scripts; tetrahedra first, prism layers later
*2026-11-10 · Accepted (recipe tested 2026-11-11)*

**Decision.** Meshing uses the official Gmsh 4.15.2 macOS-ARM binary. Surfaces are imported,
classified and re-parametrised, the outer box is built with the built-in kernel, sizes come
from Distance/Threshold/Box fields, and the mesh is written directly in SU2 format with
physical groups as markers. The first release produces tetrahedral meshes without prism
layers.

**Consequence that must be visible to users.** Without wall-resolved prism layers, viscous
drag from RANS runs is unreliable. The default "Draft" physics is therefore inviscid, RANS
results report the achieved y+ and carry an "under-resolved boundary layer" label, and
viscous validation is done in 2-D where Gmsh's boundary-layer field works well.

## D-007 — Workspace root is the repository root on the T7; nothing large on the internal disk
*2026-11-10 · Accepted*

**Decision.** `/Volumes/Samsung T7 SSD/aerotrace` is both the AEROTRACE workspace and the git
repository. Source, scripts and documents are versioned; `Dependencies/`, `Build/`, `Cache/`,
`Libraries/`, `Solvers/`, `MeshingTools/`, `Projects/` and the other data folders are
git-ignored and recreated by scripts. Build tools use the space-free alias `~/T7/aerotrace`.
No Homebrew formulae are installed for the project; CMake and Ninja come from PyPI wheels in
a virtual environment on the T7, engines from official binaries or source builds on the T7.

**Why.** The internal disk has ~12 GB free. One root means one place to back up, one path to
configure and no duplicate source trees for Claude Code and Xcode.

## D-008 — Project format: `.aerotrace` package directory with a JSON manifest
*2026-11-10 · Accepted*

**Decision.** A project is a directory `Name.aerotrace/` containing `manifest.json`, the
imported geometry, and per-case folders with `case.json`, mesh artefacts and immutable run
folders (exact config, solver log, history, result files, run metadata). On macOS it is
registered as a document package; elsewhere it is an ordinary folder.

**Why.** Results are large binary files that already have good formats (VTU, SU2, CSV); a
manifest plus files is inspectable, diff-able, partially recoverable and portable to Windows.
A single monolithic file would be none of these. Every run keeps the configuration that
produced it, so results are reproducible and never detached from their inputs.

## D-009 — macOS 15 deployment target, Swift 6 language mode, Apple frameworks only
*2026-11-10 · Accepted*

**Decision.** Minimum macOS 15.0 for the app and all native libraries (built and tested on
macOS 27). Swift 6 language mode with strict concurrency. No third-party Swift packages:
SwiftUI, Observation, Metal/MetalKit, Swift Charts, UniformTypeIdentifiers, Foundation.

**Why.** Nothing to fetch, cache or license on the Swift side; no package cache on the
internal disk; a conservative API floor.

## D-010 — Usage-aware development process
*2026-11-11 · Accepted*

**Decision.** Development is paced for Claude Pro's 5-hour limit. The lead session designs,
integrates and reviews; scoped tasks (builds, recipes, module implementation against a written
contract) go to a small number of agents on cheaper models, each owning disjoint directories
and writing a report file. Work happens on `develop`; `main` is fast-forwarded only at verified
milestones. State documents and a commit follow every meaningful step.

**Why.** On 2026-11-10 four parallel research agents exhausted the limit in minutes and lost
all their unfinished work. Bounded fan-out with results on disk limits the blast radius.

## D-011 — Documentation layout
*2026-11-10 · Accepted*

Root: `CLAUDE.md`, `README.md`, `PROJECT_STATE.md`, `NEXT_SESSION.md`, `SESSION_LOG.md`.
`Documentation/`: `ARCHITECTURE.md`, `DECISIONS.md`, `ROADMAP.md`, `DEVELOPMENT.md`,
`CFD_METHODS.md`, `VALIDATION.md`, `STORAGE.md`, `PORTABILITY.md`,
`THIRD_PARTY_LICENSES.md`, and `research/` (verified findings from toolchain work).

## D-012 — Interim handling of the macOS restriction on ad-hoc-signed programs
*2026-11-11 · Provisional (to be replaced once a signing identity exists)*

> Cause corrected by D-023 (2026-11-17): the blocker is F-Secure DeepGuard, not macOS or the signature. The measures
> below stay.

**Finding.** On this machine macOS denies ad-hoc-signed programs access to files on the T7
(open/rename fail with EPERM). Apple-signed and Developer-ID-signed programs are unaffected.
There is no code-signing identity on the machine.

**Decision.** Until tools and app can be signed with a real identity:
- Gmsh runs inside Apple's `/usr/bin/python3` through its API (`Scripts/gmsh-run.py`);
- CMake uses Unix Makefiles (Ninja is ad-hoc signed);
- core unit tests stage their files on the internal disk;
- solver runs happen in a scratch directory on the internal disk and results are copied back.

The engine adapters already take a *command* (executable plus leading arguments), so the host
can switch between "wrapper inside Apple Python" and "signed native binary" without code changes.

**Why not more.** Creating certificates or changing privacy settings is the user's decision.
This entry is a deliberate, documented exception to D-007 (nothing on the internal disk); the
scratch data is small and temporary.

## D-013 — Surface patches along sharp edges are produced by the core
*2026-11-11 · Accepted*

**Finding.** Gmsh keeps a sharp edge during surface re-meshing only if it separates two
surface patches. Its own classification dropped the wing's trailing edge (the skin wraps round
the smooth leading edge), and forcing parametrisable patches produced slivers.

**Decision.** `export_surface_stl` writes an ASCII STL with one solid per patch. Patches come
from flood-filling across non-sharp edges and splitting any region that still contains a sharp
edge (or is closed) by its dominant normal direction. Gmsh then only needs `CreateTopology;
CreateGeometry;`. A second mode keeps the imported triangles unchanged (`remeshSurface: false`).

## D-014 — Draft results are labelled as indicative
*2026-11-11 · Accepted*

**Finding.** The first run gave a plausible lift (−10 % against theory) but a negative,
unphysical pressure drag on a 195k-cell mesh, and both changed strongly on a coarser mesh.

**Decision.** Every result carries its mesh preset and convergence state; inviscid and
draft-mesh drag is presented as "not reliable", and a mesh-refinement comparison is part of
the validation programme before any accuracy claim is made.

## D-015 — Solver verdicts use SU2's own residual measure
*2026-11-12 · Accepted (session 6, after review; confirmed by the user 2026-12-15, D-037); changes the `SOLVER`
specification's status rules*

**Finding.** The specification measured the residual drop as first minus latest `rms[P]` and
judged CL/CD over min(coefficientWindow, rows) iterations. SU2 measures its relative residual
from the largest residual it has recorded and stops on that measure (`CONV_RESIDUAL_MINVAL`,
`COutput.cpp` 1918–1922), and inviscid runs stop after about 40 iterations, so the window also
reached back into the start-up transient. Both real runs, including the validated tracer
(40 iterations, CL 0.305), were labelled NOT converged although SU2 had met the criterion the
core itself configured.

**Decision.** `residualDrop` is −`relrms[P]` of the last history row (first minus latest only
when that column is missing). The CL/CD criterion is judged only once the run has at least
max(coefficientWindow, 10) iterations; before that the verdict rests on the residual, and the
message says the coefficients were not judged and gives their change over the last 10
iterations. The status JSON reports `coefficientChange.judged`.

## D-016 — Geometry: exact row silhouettes, full-precision STL only, reader warnings shown
*2026-11-16 · Accepted (session 9, the user's answers to the geometry questions); changes the `GEOMETRY` specification*

**Finding.** The specified 2048-cell occupancy grid put only about 61 cells across a wing's thickness, so
its frontal area was off by up to ±1.6 % (−0.70 % on the tracer wing). The specified binary STL stores
float32 coordinates, so vertices closer than about 6e-8 of the coordinate size could collapse unchecked.
The VTK readers' warnings were silenced.

**Decision.** (1) `projected_area` cuts the projected triangles with 4096 row lines across the shorter side
of the silhouette and takes the exact union of the intervals on each line (tracer wing frontal area now
0.479913, equal to span × thickness). (2) The export without feature patches is an ASCII STL with the
single solid `surface`, coordinates at full precision; no binary STL is written any more. (3) Reader
warnings are kept (`TriMesh::readerWarnings`, `"readerWarnings"` in the info JSON) and listed as info
issues `reader_warning` (at most ten, then a count); they never block meshing.

(4) glTF texture images are never read (`vtkGLTFDocumentLoader::LoadImages` off in a reader subclass), so a
file whose image is missing still loads; a reader warning says how many images were not read.

**Consequence.** Larger mesher input files for `remeshSurface = false` (about four times the binary size).

## D-017 — Streamlines end at the last point inside the flow volume
*2026-11-17 · Accepted for now (session 11, the user's answer to `core-results.md` deviation 11); changes the [B] streamline test of the `RESULTS` specification*

**Finding.** VTK's `vtkStreamTracer` drops the integration step that would leave the volume and takes no
closing step to the boundary. A line therefore ends at its last point inside, up to half a cell length (the
largest step) short of the boundary, and its last `integrationTime` is the time to that point. In uniform
3 m/s flow on the unit cube a line ended 0.0206 m short of the outflow face at 10 and at 20 cells a side; at 10
cells its last time was 2.6 % below (xmax − x_seed)/3. The specification's test (ends on the face, last time
within 1 %) would need about 100 cells a side.

**Decision.** Accepted as is for now. `aerocore.h` and `streamlines.hpp` say where a line ends. The [B] test
checks what holds exactly instead: 3 |t| equals the distance travelled at every vertex (1e-5), and a line ends
between 0 and half a cell diagonal short of the face, forward and backward, at 10 and 20 cells a side.

**Consequence.** On a coarse mesh a drawn streamline stops short of the outflow face and of the body; hosts must
not present the last `integrationTime` as the time to the boundary. The alternative, a closing sub-step to the
boundary, would be new numerical code in `streamlines.cpp`; changing to it needs a new entry here.

## D-018 — The command-line tool runs from a staged copy on the internal disk
*2026-11-17 · Provisional, like D-012, which it extends (session 11, CLI specification)*

> Cause corrected by D-023: F-Secure DeepGuard, not the ad-hoc signature, refuses the dylib. The measures stay.

**Finding.** An ad-hoc-signed program cannot load `libAeroCore.dylib` from the T7: dyld's `open()` fails with
errno 1, so the installed `aerotrace` does not start at all. A copy of `bin/aerotrace` with the one real file
`lib/libAeroCore.0.dylib` on the internal disk runs (checked 2026-11-17 with a probe program). The core's messages
for a T7 file carry no errno ("exists but cannot be opened for reading").

**Decision.** `Scripts/aerotrace.sh` stages the CLI, `libAeroCore.0.dylib` and `SU2_CFD` (about 43 MB) into
`$(getconf DARWIN_USER_TEMP_DIR)aerotrace-cli`, refreshes them when the T7 build is newer, sets
`AEROTRACE_TOOLS` and runs the staged CLI. The CLI's inputs and outputs must be on the internal disk; the CLI opens
every path argument itself first and names D-012 when macOS refuses. `test_cli` links a static copy of the core
instead of the dylib.

**Consequence.** CLI runs need their geometry copied to the internal disk first, and results copied back. This is
another documented exception to D-007, temporary like D-012; it ends when a signing identity exists.

## D-019 — The launcher meshes with 4 Gmsh threads
*2026-11-17 · Accepted (the user's decision, session 11; item 16 of `NEXT_SESSION.md`)*

**Finding.** Gmsh's mesh depends on its thread count (`-nt`, `General.NumThreads`). On the tracer wing
(`Scripts/cli-e2e.sh`, ten CL values each): 8 threads (the launcher's former CPUs − 2) gave mean CL 0.287, σ 0.008,
three of ten more than 5 % below 0.2975; 4 threads (session 10's setting, V-2) gave 0.293, σ 0.005, one of ten
(t ≈ 1.8: suggestive, not proven).

**Decision.** `Scripts/aerotrace.sh` sets `"threads": 4` unless `AEROTRACE_JOBS` says otherwise. The CLI's end-to-end
criterion stays "CL within 5 % of 0.2975", so it can still fail now and then (V-2; item 12 of `NEXT_SESSION.md`).
First run after the change (`General.NumThreads = 4`): 15 of 16 checks, CL 0.2919 and 0.2766 (the second 7 % low):
with 4 threads 2 of 12 CL values are now more than 5 % low.

## D-020 — Meshes are kept and reused; the end-to-end CL check allows 10 %
*2026-11-17 · Accepted (the user's decision, session 11; item 12 of `NEXT_SESSION.md`). Replaces D-019's 5 % criterion;
D-019's 4 threads stay.*

**Finding (V-2, troubleshooting).** No Gmsh 4.15.2 setting tried makes a mesh repeatable: the 2-D Frontal-Delaunay
and Delaunay, the 3-D HXT and classic Delaunay, 1 or 4 threads, `Mesh.Reproducible = 1`, `Mesh.Optimize = 0`. MeshAdapt
surfaces repeat only sometimes. Both the surface and the volume mesh move the draft CL by percent. SU2 on an identical
mesh gives identical results every time. The recipe's 29 draft CL values so far: 0.2744–0.3080 (−7.8 % to +3.5 % of
0.2975), mean 0.290.

**Decision.**
1. A mesh is a kept result. Hosts reuse it while the mesher's inputs are unchanged (`domain.geo` and `surface.stl`
   byte for byte, the same Gmsh) and mesh again only when the geometry or the mesh or domain settings change, so
   rerunning a case gives identical numbers. The application (M3 onward) stores meshes in the project. The CLI's
   `run` always meshes; `mesh run` once, then `solve run` on that mesh, reruns on a kept mesh.
2. `Scripts/cli-e2e.sh` checks repeatability where it exists: `solve run` twice on one mesh must give identical
   coefficients. It checks a fresh mesh's CL within 10 % of 0.2975 (0.268–0.327), not 5 %.
3. Draft lift stays labelled indicative; its spread from meshing alone is about ±6 % (V-2), more than the ±5 % noted
   before.

**Consequence.** A changed angle of attack moves the body in the wind-axes domain and so needs a new mesh: every point
of a polar gets its own meshing spread. Meshing in body axes and turning the flow instead would let one mesh serve a
polar; not decided.

## D-021 — App build layout: logic in a Swift package tested hostless; the app runs staged
*2026-11-17 · Provisional, like D-012 and D-018 (session 12, M3 probe; `Documentation/reports/app-shell.md` section 1)*

> Cause corrected by D-023: F-Secure DeepGuard, not the missing signing identity (a free Apple Development signature
> did not help). The measures stay. Besides the T7, the app cannot change or remove files in the home folder either.
> Since 2026-11-17 19:27 the user's DeepGuard rule lets the staged app use the T7 workspace (D-023, confirmed).

**Finding.** With no signing identity: `xcodebuild` builds with DerivedData on the T7; hostless test bundles (Swift
Testing or XCTest, run by Apple's `xctest` or `swiftpm-testing-helper`) run from the T7 and may read and write it;
app-hosted test bundles cannot load (the ad-hoc host's `dlopen` from the T7 fails with errno 1); the ad-hoc app
starts from the T7 while it loads only system libraries, but cannot read files on the T7 (listing a directory works,
opening a file does not; creating a file works, removing it does not).

**Decision.** Everything testable lives in the Swift package `Source/App/Packages/AeroTraceKit` (AeroModel,
AeroServices, AeroApp) and is tested hostless with `xcodebuild test`, DerivedData in `Build/DerivedData` on the T7.
The app target holds views, menu commands and the core bridge, has no hosted unit tests and is checked by building
it and by `AeroTrace --self-test` on a copy staged in `$(getconf DARWIN_USER_TEMP_DIR)aerotrace-app`
(`Scripts/build-app.sh`). The app embeds `libAeroCore.0.dylib`, so it is always run from a staged copy
(`Scripts/run-app.sh`), as the CLI is (D-018). The storage monitor reports the T7 as not accessible to the app
instead of falling back to the internal disk.

**Consequence.** Until a signing identity exists, the app cannot open the T7 workspace or projects on it; projects for
trying the app must be on the internal disk, chosen by the user. Ends with D-012.

## D-022 — A project keeps every mesh, content-addressed by the mesher's inputs
*2026-11-17 · Accepted for M3 (session 12; implements D-020 in the project format; amends ARCHITECTURE section 6)*

**Decision.** A kept mesh lives in `cases/<case-id>/meshes/<mesh-id>/` with the mesher's inputs and outputs and
`mesh-key.json` (SHA-256 of `surface.stl` and of `domain.geo`, and the host's description of the Gmsh it ran). The ID
is derived from that key, so equal inputs find the same mesh. Preparation and meshing happen in
`meshes/.staging/`; a mesh is committed by renaming the staging directory and is never modified or replaced by a
different mesh afterwards, so a run's mesh link stays true. Removing unused meshes is an explicit user action
(later).

**Correction to D-020's consequence.** Measured on the tracer wing with the default case (CLI `mesh prepare`): α 0° →
7°, β 0° → 5° and 1.5× the speed leave `surface.stl` and `domain.geo` byte-identical (only `mesh-inputs.json`, which
embeds the case, changes). The domain is built in body axes, so with this core and recipe one mesh serves an α or β
polar. D-020's decision stands; only its consequence paragraph was wrong. Other case fields were not tried.

## D-023 — The file-access restriction is F-Secure DeepGuard, not macOS
*2026-11-17 · Accepted as the evidenced cause; corrects the findings of D-012, D-018 and D-021 (session 12). The
confirming test needs the user.*

**Finding.** F-Secure Mac Protection (installed with Telia's Trygghetspaketet) runs DeepGuard, a file-access monitor
(daemon `fscxfenced`, "XFENCE"). It, not macOS, refuses our programs:
- The system log has `fscxfenced` "Got block message" lines for exactly the operations that failed this session:
  reading `CLAUDE.md` and `libAeroCore.0.dylib` on the T7 (operation 1) and removing `.aerotrace-access` in the home
  folder and on the T7 (operation 2). They name the Xcode probe app, the ad-hoc AeroTrace and a copy signed with the
  user's free Apple Development certificate (team Z3735KU4X3) alike, all with the same decision codes (engine 3,
  reputation 0). A Security Cloud verdict was logged only for the probe app: `unknown`.
- The active rule set (`/Library/F-Secure/xfence/support_files/xfence.rc`, version 706) watches `/Users/` for writes
  and `/Volumes/` for reads and writes. The temp folder is not watched, and creating a file is not a watched
  operation. That is the pattern P2 and P6 saw: listing and creating work, reading (T7) and removing do not, the temp
  folder works.
- Other programs pass: Apple's, CMake (why was not looked up), and the user's ad-hoc `uv` Python, which DeepGuard
  scanned as `known_clean` (the unexplained exception in `PROJECT_STATE.md`).
- So a signature alone does not help: DeepGuard passes what it trusts, and it does not know a freshly built
  program.

**Decision.**
- Every measure of D-012, D-018 and D-021 stays (staged CLI and app, Gmsh inside Apple's Python, Unix Makefiles,
  staged core tests, solver runs in a scratch folder) until a test shows it is no longer needed. Only the stated
  cause changes.
- When the app refuses a folder and DeepGuard is installed, it names DeepGuard as the likely cause
  (`StorageMonitor.deepGuardReason`).
- Changing DeepGuard is the user's decision and action. Sessions never edit F-Secure's rule files, run its tools or
  drive its configuration app.
- The narrowest rule that should let the app use the workspace, made by the user in "F-Secure DeepGuard
  Configuration": policy Allow; application the staged binary
  `/private/var/folders/…/T/aerotrace-app/AeroTrace.app/Contents/MacOS/AeroTrace` (`getconf DARWIN_USER_TEMP_DIR`);
  file path of type Prefix, the workspace `/Volumes/Samsung T7 SSD/aerotrace/` (or the user's projects folder);
  Read, Write and Create. It covers neither Gmsh, Ninja, the core tests, the CLI nor SU2: they are separate programs.

**Confirming test.** With the rule in place, the staged ad-hoc app's `--self-test` in a folder the rule covers and its
`--report-storage` on the workspace both pass; then once more after a rebuild, since every build is a new binary and
a rule tied to its hash would not survive. Only that result may end D-012's measures for the app.

**Confirmed 2026-11-17 19:27-19:33.** The user added the rule. Their local rule file
(`/Users/Shared/F-Secure XFENCE/local.xfence.rc`) allows the prefix `/Volumes/Samsung T7 SSD/aerotrace/` to the process
prefix `…/T/aerotrace-app/AeroTrace.app/`, operations `rwc`, no hash. The staged Debug app's self-test in
`Temporary/rule-check/` passed 8/8 with the workspace "Ready"; a Release build staged at the same path (a different
binary) passed the same; the Debug build staged again passed `build-app.sh`'s self-test with the workspace "Ready".
DeepGuard logged no block. So the app may now use the T7 workspace and projects in it. It still runs staged: the rule
names the staged path, and the build on the T7 is not covered. The home folder is not covered either. Gmsh, Ninja, the
core tests, the CLI and SU2 keep D-012's measures: they are separate programs without a rule.

**Older documents** that give the old cause stay as dated records: `Documentation/research/gmsh.md`,
`Documentation/research/tracer-bullet.md`, `Documentation/reports/core-cli.md`,
`Documentation/reports/core-integration.md`, `Validation/tracer/README.md` and earlier `SESSION_LOG.md` entries.

## D-024 — Geometry in a project: `geometry/` is the list; cases name their model; the app edits case geometry
*2026-11-17 · Accepted for M4 slice 1 (session 13; `Documentation/reports/app-geometry.md`, advisor-reviewed). Amends
`app-shell.md` section 4, rule 6.*

**Decision.** (1) Imported models are copies in the project's `geometry/` folder (a file, or one folder level for a
glTF with external buffers); the folder is the list, the manifest does not list models. An import never overwrites:
a taken name gets ` 2`, ` 3`, …. (2) A case uses a model through `case.json` `geometry.file`, the path relative to the
project (`geometry/wing.stl`), as the core's `GeometryPlacement::file` describes it; `""` means none. The CLI does not
read the key (it takes the geometry path as an argument). (3) The app rewrites `case.json` to change the keys `file`,
`unitScale`, `scale`, `forward` and `up` of `geometry`, keeping every other key and value; a change is written only
when `aero_case_validate_json` reports no error under `case.geometry`. Units are the case's statement (STL, OBJ and PLY
carry none): metres, centimetres, millimetres, inches and feet set `unitScale` to their exact definitions.

**Why.** The case is the core's contract for placement (ARCHITECTURE section 3: the app edits it); one copy of each
model keeps a project portable and its runs reproducible (D-008); listing the folder cannot disagree with the disk.

**Consequences.** A model used by several cases is checked once per change of any of them (one core load). Rotation
and translation keep their stored values until the view (slice 2) can show their effect.

**Amended 2026-11-18 (P2, session 15; `m4-closeout.md`):** the app now also edits `rotationDeg` and `translation`,
per component, merged into the stored arrays; the core validates them like every other key.

## D-025 — In "auto" reference mode the core checks the case's reference values against the mesh
*2026-11-18 · Accepted by the user (P2, NEXT_SESSION.md section 4, item 11, option (a)). Design in
`Documentation/reports/m4-closeout.md` section 3, advisor-reviewed. Implemented 2026-11-18 (session 17, P5 step a: `src/solver/run.cpp`,
`tests/solver/test_run.cpp`, `aerocore.h`).*

**Decision.** `aero_solver_prepare`, when `case.reference.mode` is `"auto"`, reads `mesh-inputs.json` next to the mesh
and refuses with `AERO_ERR_INVALID_CASE`, before writing anything, when (1) the file is missing (a mesh made outside
AeroTrace: use manual reference values), (2) the mesh was made in manual mode, or (3) the case's `reference.length`,
`reference.area` or `reference.momentOrigin` differ from the recorded ones: length and moment origin from
`domain.reference`, the area from `domain.planformArea` or `domain.frontalArea` by the current case's `areaKind`;
equal within `1e-9 · max(|a|, |b|, L)`. A malformed file is `AERO_ERR_FORMAT`. Manual mode is not checked.

**Why.** A host that forgot to copy `aero_domain_json`'s reference into the case got CL 1.2189 instead of 0.30 with
nothing flagging it (session 10). "No fabricated physics" (CLAUDE.md) needs the core to catch that, not every host.

**Consequences.** `aerocore.h` at `aero_domain_json` and `aero_solver_prepare` loses "the core does not check". The CLI
and `smoke_solver.py` already copy the values and mesh with `aero_meshing_prepare`, so they keep working. The app's
mesh store (D-022) must keep `mesh-inputs.json` next to each kept `mesh.su2` (P6).

## D-026 — The app runs Gmsh in the project and SU2 in the temp folder
*2026-11-18 · Accepted for M5 by the session (16, PROMPT_PLAN step P3, an unattended run; `Documentation/reports/app-simulation.md`
sections 2-3, advisor-reviewed); **the user has not seen it yet** (`NEXT_SESSION.md` item 18). Extends D-018 and D-021 to
the app's engine jobs.*

**Finding (engine probe, `AeroTrace --probe-engines`, staged app, 2026-11-18 07:19 and 07:25).** DeepGuard judges each
child process by its own executable: the app's rule does not cover SU2. Apple's Python (Gmsh through `gmsh-run.py`)
reads and writes in the T7 project; a staged SU2 in the temp folder runs there (converged, CL 0.2966 and 0.2887) but is
refused reading `config.cfg` in the project (one "Got block", operation 1). A log the app opens on the T7 and hands to
a child as stdout/stderr is written. `aero_solver_prepare` links `mesh.su2` to `mesh_path`; `config.cfg` names it
relatively.

**Decision.** Gmsh runs in the case's `meshes/.staging/` (D-022 as written). SU2 is staged at
`$(DARWIN_USER_TEMP_DIR)aerotrace-app-engines/su2/SU2_CFD`, outside the staged app bundle, and runs in
`aerotrace-app-engines/runs/<run-id>/`; the core prepares against the kept mesh in the project (so D-025 can check),
the app replaces the `mesh.su2` link by a copy, and moves the finished, failed or cancelled run into
`cases/<id>/runs/<run-id>/`. No new DeepGuard rule (P4 not needed). Proposed for P6, not yet checked: the mesh key
gains the case's reference mode; P6 first confirms that `domain.geo` is byte-identical in manual and auto mode at equal
length and that a re-commit then fails as already kept, and only then amends D-022's key.

**Consequence.** Each run copies its mesh to the internal disk (8 MB for the draft wing); free space is checked by the
mesh's size. The engines are found in the workspace until packaging (P15).

## D-027 — The mesh key includes the case's reference mode (amends D-022)
*2026-11-30 · Accepted for P6 by the session (18), on the check D-026 asked for; `Documentation/reports/app-meshing.md`
section 3, advisor-reviewed. Implemented in P6 step (b).*

**Check.** CLI `mesh prepare` on `Validation/runs/gmsh-dev/wing.stl`: auto mode and manual mode with the core's
derived values (length 1.0, area 4.0, moment origin (0.25, 0, 0)) give byte-identical `surface.stl` and `domain.geo`;
only `mesh-inputs.json` (which embeds the case) differs. Manual length 2.0 changes `domain.geo`; auto mode with a
stored length 2.0 does not (the core meshes with its derived length). `CaseMeshStore.commit` refuses a complete kept
mesh with an equal key (`alreadyKept`). So under D-022's key a mesh made in manual mode would be reused in auto mode,
D-025 rule 2 would refuse it, and no new mesh could be kept.

**Decision.** `mesh-key.json` schema 2 adds `referenceMode`, read from the staged `mesh-inputs.json` at
`case.reference.mode` (the field D-025 rule 2 reads); the mesh ID hashes it as a fourth line. Reference values stay
out of the key. Schema-1 keys keep their IDs and stay listed but never match a schema-2 key, so meshes kept before
P6 are not reused. A kept mesh counts as complete only with `mesh-inputs.json` beside `mesh.su2` (D-025; the user's
P6 decision 2).

**Consequence.** Switching a case between auto and manual reference values meshes again once per mode; α, β and speed
still share one mesh (D-022's correction).

## D-028 — Results colour maps and view settings (the user's answers to P9's questions)
*2026-12-02 · Decided by the user (session 23, "Make a rainbow map avaliable sure, while the app runs for 2");
`Documentation/reports/app-results.md` sections 3.4 and 9.*

**Decision.** The Results section offers a rainbow map, Google's Turbo ("Rainbow (Turbo)", Apache-2.0, listed in
`Documentation/THIRD_PARTY_LICENSES.md`), beside Cool to warm (the default), Viridis and Grey. The field, colour map,
range and shading of the Results view are kept only while the app runs; they are not saved in the project.

**Consequence.** Turbo is not uniform in lightness (bright middle, dark ends), so it is never the default. P11 does not
store view settings.

## D-029 — The primary workspace is on the internal disk; the T7 keeps a mirror (amends D-007)
*2026-12-02 · Provisional: decided by the user (session 23), confirmed when `Scripts/build-app.sh` passes 26/26 in the
primary. The user: "nu ändrar vi den mappen som är på internminnet är primära" and "det kommer alltid finnas en kopia på
T7 som jag vill att du redigerar efter du har gjort ändringar".*

**Decision.** The workspace and git repository is `/Users/theodor/Documents/aerotrace` (the user's full copy, 4.6 GB,
identical to the T7 at commit `8d174ce`). Its path has no spaces, so `Scripts/env.sh` makes it its own
`$AEROTRACE_NOSPACE_ROOT`. Editing, builds, tests, meshing and simulations happen there. `/Volumes/Samsung T7 SSD/aerotrace`
stays as a mirror, updated after commits by `Scripts/sync-t7.sh`:
- `develop` is fast-forwarded (and `main` when possible), with graphify's post-merge hook skipped;
- the data git ignores in `Projects`, `Simulations`, `Results`, `Meshes`, `Exports`, `Geometry`, `Validation` and
  `Logs` is copied, newer over older, never deleting on the T7;
- it refuses when the T7 copy is off `develop` or has changes of its own.

Nothing is worked on in the T7 copy.

**Why.** The user's choice: the internal disk is faster for builds and simulations, and since the 2026-12-02 restart
DeepGuard blocks `xctest` on the T7 (NEXT_SESSION item 20).

**Measured in the primary (2026-12-02, 18:00-19:10).**
- **Toolchain.** The venv's entry points (`cmake`, `ctest`, `cpack`, `ccmake`, `pip`, `activate`) ran the T7's Python.
  They were rewritten to the primary, and `Build/core` was configured afresh: 11/11 core tests, the CLI's end-to-end test 19/19,
  no T7 path left in `Build/core`. Installed VTK, Gmsh and SU2 name no T7 path (grep, `otool -L`). VTK's own build trees (`Build/vtk`,
  `Build/vtk-smoke`) still do; they matter only for rebuilding VTK.
- **Package tests.** They run in place: 212 pass (79 + 61 + 72), so `xctest` is not blocked here. On the first run
  after the cold rebuild, `cancelWhileSU2RunsMovesTheRunAsCancelled` and
  `anEngineThatIgnoresSIGTERMIsKilledAfterTheGrace` timed out: no history row within 5 s, and the stopped engine had
  to be killed, so its script had not started. No DeepGuard block was logged, and two reruns passed in 0.2-0.4 s. Not
  explained.
- **The app.** It builds; its staged self-test gives 20/22 with 4 skipped. DeepGuard (process: the staged AeroTrace,
  operation 2) stops it removing `.aerotrace-access` in `/Users/theodor/Documents/aerotrace/` and in
  `Temporary/self-test/`. So `mesh.realGmsh` and `run.realSU2` fail, and the real-run results checks are skipped. The
  user's rule (D-023, line 1 of `/Users/Shared/F-Secure XFENCE/local.xfence.rc`) allows the staged app under the T7
  prefix only.
- **graphify.** `graphify update .` is killed (exit 137; DeepGuard operation 16 on its uv Python 3.12.14);
  `graphify query` works. The PreToolUse hook leaves `.gfy-*.tmp` files in `graphify-out/cache/hook_sessions/`
  (removal blocked, operation 2).

**Consequence.**
- **The app and graph updates wait for the user.** Until the user allows the staged app under
  `/Users/theodor/Documents/aerotrace/`, the app's real runs and the user's look at the app use projects in the T7 copy,
  and the self-test stays red in the primary. Changing DeepGuard is the user's action (D-023). Graph updates
  (CLAUDE.md, graphify) cannot be made in the primary until DeepGuard lets graphify's Python write there.
- **Disk space.** D-007's "nothing large on the internal disk" still holds outside the workspace. The internal disk
  had about 17 GB free after the copy and the rebuilds.
- **Old T7 references.** `~/T7/aerotrace` still resolves to the T7 copy. `Scripts/build-su2.sh` and
  `Scripts/workflows/core-modules.workflow.js` still name it.
- **Still on the T7 outside the workspace.** Xcode's own settings (the user's) put its compilation cache, default
  DerivedData and archives in `/Volumes/Samsung T7 SSD/Xcode/`, and the app build uses that cache while the T7 is
  mounted. `Validation/tools/smoke_solver.py` hard-codes `R = "/Users/theodor/T7/aerotrace"` and writes its evidence
  there; fix it before P13 runs it.
- **D-018 and D-021 are unchanged.** The CLI and the app still run from staged copies.

## D-030 — P13 runs angles of attack by rotating the airfoil in the 2-D mesh (the user's decision A)
*2026-12-02 · Decided by the user (session 23, "Rotate the airfoil"); `Documentation/reports/validation-naca0012.md`
section 3.*

**Decision.** For P13's NACA 0012 2-D case each angle of attack gets its own mesh. The recipe
`Validation/tracer/naca0012_2d.geo` rotates the airfoil nose-up by α about the quarter chord (0.25 c, 0) before
meshing; with X downstream and Y up, that is clockwise in the XY plane. The core's SU2 configuration is then used
unchanged at α = 0. The coefficients are SU2's own: at AOA 0, drag lies along X and lift along Y. Cp is compared
against x/c in the airfoil's own axes. The cross-check proposed with the specification stays: one mesh at α = 10°
with the core's configuration changed in one line (`INC_VELOCITY_INIT` in XY). It measures the mesh-per-angle
confound and is labelled a cross-check.

**Why.** The core's configuration is validated byte for byte, and its Z-up wind axes need no change for P13 (the
specification's fact 5). TMR instead rotates the freestream on one grid; the cross-check measures that difference. A
circular far field is unchanged by the rotation, and the quarter-chord moment reference stays in place.

**Consequence.**
- The recipe gets two tunables: the angle (default 0) and the wall's marker name (default `airfoil`; P13 passes
  `wall`). The defaults keep earlier evidence matching its recipe.
- Each angle's mesh is its own evidence file.
- The core gets no 2-D support in P13; option (c) stays open.

## D-031 — P13's main result turns the flow on a fixed airfoil, as the app does (amends D-030)
*2026-12-07 · Decided by the user (session 23, "Yes, use (b)"); `Documentation/reports/validation-naca0012.md`
section 5.*

**Decision.** P13's main matrix uses variant (b):
- one unrotated mesh per level;
- the free stream turned by α;
- the core's config with one line changed: `INC_VELOCITY_INIT` written in XY instead of the core's Z-up XZ, which is
  only the 2-D form of the velocity the core writes in 3-D.

D-030's variant (a), the airfoil rotated in its own mesh with the config unchanged at α 0, is kept as a documented
comparison (L1 and L2 at 10°, L2 at 15°). It is not the result. 0° is the same in both. L3 in (a) was stopped
unconverged at 12,402 iterations (CL 1.0615) and kept as a record, not evidence.

**Why.**
- **The app turns the flow.** Checked on today's code, `mesh prepare` of the tracer wing at α 0° and 10° gives a
  byte-identical `surface.stl` and `domain.geo`: the app keeps the body fixed and turns the free stream (D-020's
  corrected consequence). Only (b) measures what the app computes.
- **The variants differ by far more than the mesh error.**
  - On L2 at 10° with the default numerics, (a) gave CL 1.0411 and CD 0.00814, and (b) CL 1.0743 and CD 0.01259.
  - The likely cause is SU2's limiter acting on the Cartesian velocity components one by one, which depends on the
    frame. That is a hypothesis under test: the rigid-rotation diagnostic.
  - (b) being nearer CFL3D is not the reason.

**Consequence.**
- **Runs.** (b) is run at L1, L2 and L3 at 10° and at L2 at 15°. L2 at 10° is rerun, because the first (b) run missed
  P13's span test. New runs use residual target 14, so the cap decides.
- **The report** selects its matrix by variant.
- **Outside P13, to raise with the user:**
  - the default limiter coefficient, which costs pressure drag even at 0°;
  - a body pitched through its placement would behave like (a).

## D-032 — P13's follow-ups: tilt in placement becomes a flow angle; the limiter default and the 15° study delegated
*2026-12-08 · Decided by the user (P13's side session, after V-7) · Accepted; the tilt conversion's details are for its
specification*

**The user's words**, answering the three follow-ups of V-7: "1. turn tilt in placement into a flow angle
automatically; 2. Do whatever you think is the best, u know for me quality over speed. 3. Do what u recommend".

**Decision.**
1. **Tilt in placement becomes a flow angle.** A rotation given in the case's placement (`geometry.rotationDeg`) is
   not meshed. The body is meshed without it and the free stream is turned by the opposite rotation, so the same
   attitude given in placement or by α and β computes alike. A specification settles, before any code:
   - which rotations convert (placement rotation also orients models, and a 90° or 180° turn made into a flow
     direction would send the flow through the short side of the box and away from the wake refinement);
   - the reference values (auto mode projects on wind XY and YZ; D-025 checks them against the mesh);
   - the mesh key (D-022, D-027), the moment origin, and the frame of the results;
   - the forces (SU2's CL and CD follow its own angles, derived from `INC_VELOCITY_INIT`; a general rotation needs
     the core to rotate the force vectors);
   - the sign convention, derived from `placement_matrix` and its tests.
   Acceptance: the same physical attitude given through placement and through α gives the same mesh and config.
2. **The limiter default is the session's to choose**, quality before speed. A study registered in advance decides
   it. Its gates do not use the distance to CFL3D: with one validation case, that would be tuning. A change of the
   default is its own entry.
3. **The 15° mesh study runs as recommended:** L1 and L3 at 15° in variant (b), after the limiter decision, at the
   chosen coefficient, with caps fixed in advance.

**Why.** V-7: a body pitched through its placement gets (a)'s answer (D4: on one mesh, the answer depends on the
angle between the free stream and the Cartesian axes). The default coefficient 0.05 costs pressure drag with the flow
along a mesh axis (D2, D3), and 15° has no mesh study.

**Order** (the session's, reviewed by the advisor):
- The limiter study runs first. Its first runs measure whether the frame difference survives a larger coefficient.
  That D4 and the limiter share a cause is a hypothesis: no run with a larger coefficient has had the flow at an angle
  to the axes.
- Then the 15° study, at the chosen coefficient.
- Then the tilt conversion. If the chosen coefficient removes the frame difference, the user is told before the
  conversion is built, because its accuracy reason would then be gone; its specification goes ahead either way.

**Rejected** (the other options put to the user): a warning when the body is tilted; documenting the difference only.

## D-033 — The limiter coefficient stays 0.05 (the registered study, D-032 item 2)
*2026-12-08 · The session's choice under D-032 ("quality over speed"), by the rule registered in advance
(`Documentation/reports/limiter-default.md`, `9ca41f6`, amendments A and B before any result was read) · Accepted*

**Decision.** The core keeps writing `VENKAT_LIMITER_COEFF= 0.05` for every physics. No code changes.

**Why.** It is the registered rule's outcome (stage 1: V-7's L1 mesh at α 10°, with the flow along X, at 10° and at
45° to the mesh axes):
- **K 0.1** makes the frame difference larger: FD_CD 93 % against 0.05's 78 %.
- **K 0.3 and 1.0** fail the cost gate C2. 124 to 184 of 37,957 nodes overshoot the free stream's total pressure by
  more than 5 %, against 0 to 7 at 0.05. That is not physical in steady flow.
- **No K removes the frame difference.** At 1.0 the 45° frame still differs from the flow along X by 62 counts in CD
  (55 %). The distance to CFL3D was never used.
- **What-if, not used.** Without C2, K 0.3 and 1.0 would still not qualify: their FD_CD is 55.3 % and 55.2 %, against
  the 15.5 % G1 allows (a fifth of 0.05's).

**Consequences.**
- **V-7 stays the validation of the app's numerics.**
- **The frame dependence is consistent with SU2's component-wise limiting of the velocity.** Quarter turns are exact
  (the 90° run reproduces (b) bit for bit in CL and CD) and K changes the difference, but its cause is not shown, and
  no K tried removes it.
- **D-032 item 1, the tilt conversion.** In 2-D RANS a tilt and the same α still differ at every K. The conversion
  makes them agree; it does not make either right, because α's own answer moves with the flow's angle to the mesh
  axes (V-8). The app's default physics (3-D, inviscid) is measured only by G4's frame pair at 5°. The user is told
  before the conversion is built.
- **The 15° mesh study** (D-032 item 3) runs at 0.05.
- **Not studied:** other limiter types, the Venkatakrishnan-Wang form, and the limiter of the turbulence variable
  (`MUSCL_TURB= NO`). No limiter diverged (P13's `attempts/`).

## D-034 — The T7 copy is the workspace again; GitHub keeps an off-site copy (reverses D-029)
*2026-12-08 · The user's action and words · Accepted*

The user, 2026-12-08: "I will probably remove the error trace folder on my internal SSD. I will just have it on the
T7, but I'll also have a copy on GitHub." (dictated: "error trace" is AeroTrace). At about 17:33 the folder
`/Users/theodor/Documents/aerotrace` was gone (not in the Trash). Asked whether to create a private GitHub repository
and push `develop` and `main`, the user answered "Yes, create it".

**Decision.**
- **The workspace and repository is `/Volumes/Samsung T7 SSD/aerotrace`** on `develop`, as before D-029. A session in a
  git worktree commits on its branch and fast-forwards `develop`. The git-ignored tools exist only in the main checkout.
- **GitHub keeps an off-site copy:** the private repository `tedde1000/aerotrace`, remote `origin`, default branch
  `develop`. Created 2026-12-08 after a scan of the whole history: no secrets, no file over 5 MB, and the commits carry
  only GitHub's no-reply address. Every commit on `develop` is pushed; `main` is pushed when it moves.
- **GitHub holds only what git tracks** (361 files, 2 MB). `Validation/runs`, projects and the built tools exist only
  on the T7. The user was advised to keep a second copy of `Validation/runs`.
- **The internal disk holds only temporary and staged files:** the staged CLI and SU2, the runs in the temp folder and
  the test staging (D-018, D-023).
- **`Scripts/sync-t7.sh` is retired.** It is kept for its history, not run.

**Why.** The user's choice: one working copy. The internal disk had 5.4 GB free (17 GB on 2026-12-02).

**What it costs (measured for D-029).**
- **DeepGuard blocks `xctest` on the T7** (NEXT_SESSION item 20), so the app's package tests cannot run until the user
  adds a rule for it. `Scripts/build-app.sh --no-test` works.
- **D-029's DeepGuard blocks no longer apply** (item 21): the staged app is allowed under the T7 prefix (D-023).
- **Builds are slower** on the T7.

**What was lost and recovered.**
- **Nothing committed.** The T7 had `16e82f7`, the last commit, and the primary's tree was clean.
- **The 15° mesh study's L1 and L2 evidence** had been written to the deleted folder after its last sync. It was
  rebuilt from SU2's complete output in the temp folder by `p13_naca0012.py collect` (`75a65b6`), which repeats the
  driver's own evidence step. Each `run.json` says so under "recovered".
- **The L3 run** was started from the deleted folder, so its driver cannot write its evidence when SU2 ends. `collect`
  repeats that step (NEXT_SESSION).

## D-035 — The divergence test leaves out a machine-zero first row (amends the `SOLVER` status rules)
*2026-12-10 · Proposed in pull request 1, for the user's review; set to accepted when the user accepts it*

**Finding.** P14's probe (`Documentation/reports/validation-p14.md` fact 3) gave "diverged" on a zero-thickness plate
that SU2 ran without trouble. The free stream satisfies the discrete equations on a body with no thickness, so SU2's
first `rms[P]` is machine zero (1e-17). The core measured the rise as the latest `rms[P]` minus its lowest value over
every row, so each later, normal residual read as a rise of 10 or more orders, above the 3-order limit.

**Decision.** The first row is left out of the lowest `rms[P]` only when the second row lies more than 3 orders
(`kDivergingRise`) above it. Otherwise the test is unchanged. A closed body's first rows differ by less (the tiny wing
fixture: −2.82, then −2.16), so its first row stays in. When the row is left out, the message says "above its lowest
value after the first iteration". `residualDrop` (SU2's `relrms[P]`, D-015) is unchanged.

**What it costs.** A run whose residual jumps more than 3 orders in its first iteration is measured from its second
row, as a machine-zero start is. If it then levels off within 3 orders of that row, the rise test does not flag it. It
is reported as converged only if it falls by the target from its largest residual, as any run is. SU2's own NaN and
1e20 checks still apply. A test pins this case.

**Not covered.**
- A machine-zero start that takes several rows to climb (for example −17, −6, −4, −2.5) would still read as diverged.
  The test histories are invented; the probe's real `history.csv` exists only on the T7 and should become a fixture.
- The fallback without `relrms[P]` (first minus latest, D-015) still starts from the first row. SU2 writes the column
  in every config the core writes.
- An inviscid plate at α 0 has only round-off residuals, and no residual test means anything there.
- V-10's "maxIterations" on the seven plate runs: this change can only alter "diverged", so it does not explain that
  verdict. It is to be checked with `solve status` on the T7.

## D-036 — A run SU2 stopped at its residual target is judged on the row SU2's stop test read (amends D-015)
*2026-12-10, completed 2026-12-14, rule 3 corrected 2026-12-15 · Proposed in pull request 5 (on top of pull request
1), for the user's review; set to accepted when the user accepts it. The advisor (Fable 5.2) was out of credits; an Opus
max-effort advisor checked the reading of SU2 and found the two limits in rule 3 and rule 1's signal clause; an
independent Opus review found that the code bounded the shortfall where this entry's reasons bound the rise.*

**Finding.** The core said "maxIterations" for all seven V-10 plate runs. Two causes:
- **Five runs ran to their caps** (40,000 and 80,000 iterations) and ended 0.11 to 0.47 orders short of the 10-order
  target (`Documentation/reports/validation-p14/report.json`). Right by the core's rule; they pass only the
  specification's cap branch (3.5), which the core does not have.
- **A-L1 and N-L1 were stopped by SU2 at the target** ("All convergence criteria satisfied.") and still got
  "maxIterations". SU2 tests its criterion before it updates the relative residual: `COutput::SetHistoryOutput`
  calls `ConvergenceMonitoring` before `PostprocessHistoryData` sets `REL_RMS_PRESSURE` (`COutput.cpp` 209-211 in
  8.6.0; the same order in 8.0.0 to 8.5.0). The test at iteration N reads row N−1; SU2 then writes row N and stops.
  The core read only the last row (D-015). A-L1: −10.002 on the row before the last (`validation-p14.md` section 9
  item 10), −9.973 on the last. N-L1: −9.986 on the last. The tiny wing fixture shows the lag without a rise: its
  first row at the 4-order target is row 36 of 38, and SU2 stopped on row 37. Any body can be affected; in the app
  such a run was labelled not converged.

**Decision.** The residual target also counts as met when all three hold:
1. `solver.log` has SU2's "All convergence criteria satisfied." and no "Interrupt signal" (SU2 8.1 to 8.5 print the
   same sentence after SIGTERM: `if (STOP) convergence = true;` in `ConvergenceMonitoring`; 8.6.0 prints its own);
2. `relrms[P]` of the row before the last meets the caller's target;
3. `relrms[P]` rose at most 0.1 orders in the last iteration, from the row before the last to the last
   (`kStopRowAllowance` in `status.cpp`; a 1e-12 slack absorbs the binary rounding of the history's 10-digit values,
   so a rise of exactly 0.1 counts). With rule 2 the last row then lies at most 0.1 orders short of the target.

The message then says that SU2 stopped at its target and gives both rows; when rule 3 fails it gives the rise. Where
two decimals would print a deciding number equal to its limit, it gets more (9.996 orders is not "10.00" against a
target of 10.00; a rise of 0.1001 is not "0.10"), in the usual message too. `residualDrop` stays the last row's: no
JSON field is added, and the app shows that number only while SU2 runs (`RunViews.swift`, `SolvingRows`). The CL/CD
test (D-015) and the divergence tests (D-035) are unchanged and apply as before. Without SU2's sentence (running, the
iteration limit, a signal) the last row decides, as before.

**Why these limits.**
- **SU2's sentence, not "either of the last two rows".** `run_status` also re-judges a run with another target, where
  the row before the last means nothing: a run SU2 stopped at 10 orders is not converged at 12. A missing or reworded
  sentence gives the old verdict, never a false "converged".
- **0.1 orders of rise** (a factor 1.26 in the residual). A-L1 rose 0.029 (−10.002 to −9.973) and lies 0.027 short;
  N-L1 lies 0.014 short (its rise is read on the T7). A larger rise in the iteration after SU2's test means the
  residual has not settled where SU2 tested it, and the CL/CD test (100 rows) cannot see a one-row jump. The rise is
  bounded, not only the shortfall: a row SU2 stopped on that overshot the target (−10.50, then −9.95) or a 12-order run
  judged at 10 (−12.01, then −9.95) lies only 0.05 short after a jump of 0.55 or 2.06 orders. Such a run keeps the old
  verdict, and the message gives "a rise of 0.55 orders in one iteration, more than the 0.10 allowed".

**What it costs.**
- A run whose residual rises more than 0.1 orders in the iteration after SU2's test is "maxIterations", as before
  D-036, however close its last row lies to the target: an oscillating residual whose stop row overshot the target is
  judged on its last row.
- A signal that arrives in the iteration whose test passes (8.6.0 then prints the convergence sentence as well) loses
  the rule; the last row decides. Rare, and on the safe side.
- A history without `relrms[P]` (the first-minus-latest fallback, D-015) has no such rule. SU2 writes the column in
  every config the core writes.
- The rule assumes one history row per iteration (`HISTORY_WRT_FREQ_INNER= 1`, always written by the core).

**To check on the T7 before merging** (pull request 5's description has the commands): `solve status` on V-10's seven
runs with the new core gives "converged" with both rows for A-L1 and N-L1 and the old verdicts and messages for the
five others; SU2's exit table in the two L1 logs shows "No" for the last row's value; N-L1's row before the last lies
between −10.086 and −10 (a rise of at most 0.1 to −9.986). If it lies below −10.086, N-L1 stays "maxIterations" by rule
3: record that here and in V-10, do not widen the limit to fit it.

## D-037 — P16 items 7-9, the user's answers: the run's own iteration limit, two-level wall-volume check, no `stalled`
*2026-12-15 · Accepted: the user took all ten suggestions of `Documentation/reports/housekeeping-p16.md` section 5 on
2026-12-15. In force when the pull request that adds this entry merges, after the T7 checks below. Checked on Linux
(the core's non-VTK suites); the Swift lines are not compiled there.*

**Finding.** The core reports (`core-solver.md`, `core-volmesh.md`, `core-meshing.md`) left ten questions for the user
(NEXT_SESSION items 7-9), read against the code on 2026-12-10 and again on 2026-12-15 after pull requests 1-5: none was
settled by later work. Two more (sideslip, the 2-D wall marker) had been settled by D-032 and P13. Four answers change
code; six record what stays.

**Decision.**
1. **D-015 is confirmed** by the user. D-035 and D-036 amend it and wait for their own accept.
2. **No `stalled` state.** It had no criterion and was never reported; a run that stops improving ends as
   `maxIterations` with its "NOT converged" message. Removed from `aerocore.h`, `status.hpp` and `SolverRun.swift`.
3. **The iteration limit is the run's own.** `run_status` takes `solver.iterations` from the run's
   `case.snapshot.json` (written from the same case as `config.cfg`'s `ITER`), else from the caller; the convergence
   targets (`residualReduction`, `coefficientTolerance`, `coefficientWindow`) stay the caller's, so a run can be
   judged again by stricter ones (as D-036's rule 2 already assumes). Before, both came from the caller: a case edited
   after the run turned a running run into "maxIterations" once it asked for fewer iterations than were done, and gave
   a finished run's message the wrong limit. The app passes the run's snapshot in every call (`CaseSolver`,
   `AppResults`, `AppAnalysis`, `RunOrphans`, the self-test), so its verdicts do not change; `aerotrace solve status
   --case OTHER` does.
4. **Two levels for the wall volume** (`mesh_report.cpp`). For a remeshed wall (the default): more than 10 % away from
   the volume of the surface given to the mesher, or not a number, is unusable: `leaky_wall` when the wall is smaller
   (a leak fills the body, a part is missing, or the wall size is far too coarse), `wall_larger_than_surface` when it
   is larger (a leak or a lost part takes whole closed parts out of the wall, so it cannot do that:
   `mesh-inputs.json` describes another surface, or the wall is far too coarse for concave parts). More than 2 % and
   at most 10 %: `wall_volume_differs`, a warning that makes the verdict `poor` (the mesh is kept and shown orange;
   the message asks to check the wall and to treat results on the mesh as indicative). At most 2 %: nothing, as
   before. **With the triangles kept** (`plan.remeshSurface` false in `mesh-inputs.json`) the wall is the given
   surface itself (the one Gmsh run: 0.000002 %, `core-meshing.md`), so no wall size can explain a difference: more
   than 2 % stays unusable, as before this entry. Messages print a difference next to a limit with the digits that
   tell it from the limit (−2.0004 %, not −2 %).
5. **The specification says what the parser does** (`Scripts/workflows/core-modules.workflow.js`): blanks before a
   keyword or its "=", and blank or comment lines inside a block, are read, recorded (`su2MisreadLine`) and make the
   mesh unusable (`su2_would_misread`), as the code has done since the volmesh review. Its text had allowed them.
6. **Consistently mirrored meshes stay unusable** (inverted cells). Only Gmsh's meshes reach the check, and Gmsh
   orients consistently. To revisit if meshes from other tools are imported.
7. **The cell estimate stays** as calibrated at the recipe's box and wake, until P12 shows whether it misleads in use.
8. **The default domain distances stay** (multiples of the largest extent) until P14 Part B's far-field study (V-6)
   measures what the distance does to the wing's coefficients; decided then.
9. **`General.AbortOnError = 3` stays in the script**: a mesh with a Gmsh error must fail.
   `AEROTRACE_GMSH_KEEPGOING` stays for scripts run by hand.
10. **"Re-mesh the surface" off gets a caution line** under the toggle (`MeshViews.swift`): the imported triangles
    become the wall mesh, the path is not validated, its one test run gave a poor mesh, and the mesh report judges
    the result.

**Why two levels (item 4).** Measured (`core-volmesh.md`): draft-preset meshes of the tracer wing −0.2 to −0.4 %; the
tiny test mesh, a correct mesh at a wall size of 0.12 chords (coarser than any preset), −2.49 %; a real leak −100 %
with 24,187 wall faces off the boundary. The 2 % rule called the correct coarse mesh leaky, and Manual mode reaches
such wall sizes. A plain 10 % (the first suggestion, 2026-12-10) would pass without a word a mesh that lost a closed
part of up to a tenth of the volume: a lost part leaves no wall faces off the boundary, so the volume is its only
trace. The band keeps that trace visible without blocking a correct coarse mesh. A real leak is still caught twice: by
the 10 % limit and, at any tolerance, by `marker_faces_not_on_boundary`.

**What it costs.**
- A mesh 2-10 % off is used. Its warning shows in the mesh step, but the results views do not carry mesh verdicts
  (`RunLabels` knows the preset, the physics and the case's issues, not the mesh report), so its results carry only
  the labels any Manual mesh gets. The same holds already for meshes judged `poor` on cell quality. Carrying the mesh
  verdict into the run labels is a follow-up for P12.
- Between 2 and 10 % a lost part is only a warning (on a remeshed wall).
- `aerotrace mesh run` and `aerotrace run` go on with a mesh 2-10 % off (exit 0, or the solver's exit) where they
  stopped with exit 3; a script that relied on exit 3 must read the report's verdict. The CLI now prints the
  report's warnings and errors under its "mesh: done … verdict" line (`cli/pipelines.cpp`). The P14 wing studies
  mesh at the presets' sizes (draft-like meshes −0.2 to −0.4 %), so their meshes should be judged as before; their
  mesh reports on the T7 show it.
- `aerotrace solve status --case OTHER` on a run with a snapshot ignores OTHER's `iterations` (it uses OTHER's targets).

**To check on the T7 before merging:** `Scripts/build-core.sh` (the status and volmesh suites, and the CLI with its
new stderr lines, which the cloud cannot build without VTK), `Scripts/build-app.sh --no-test` (the caution line
compiles; self-test 26/26), and a look at the line under Advanced with "Re-mesh the surface" off.

**Reviewed** before merging by one read-only reviewer at max effort (2026-12-15): the status change was found correct;
its five findings on the wall check (kept triangles, a larger wall's message, limits printed as the limit, the
specification's test list, the CLI's silence) are answered in item 4 and the costs above.
