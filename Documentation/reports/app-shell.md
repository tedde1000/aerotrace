# M3 — Application shell: specification and report

_Session 12, 2026-11-17. Specification first (this part), then the report sections below it as the work lands._

## 1. Probe: what runs from the T7 (2026-11-17, Xcode 27.2, no signing identity)

A throwaway project (`Temporary/xcode-probe/`, git-ignored: SwiftUI app with `ENABLE_DEBUG_DYLIB = NO`, one
hostless Swift Testing bundle, one app-hosted XCTest bundle, and a one-target Swift package) gave:

| # | Check | Result |
|---|---|---|
| P1 | `xcodebuild build`, DerivedData on the T7 | works (15 s; 434 MB DerivedData, mostly SDK module caches) |
| P2 | the ad-hoc app's executable, started from the T7 | starts (it loads only system libraries); **cannot read T7 files** (EPERM); creating a file worked, removing it did not. A copy on the internal disk behaves the same: the restriction follows the process (F-Secure DeepGuard's verdict on it, D-023), not where the binary lies |
| P3 | hostless test bundle, `xcodebuild test`, DerivedData on the T7 | runs inside Apple's `xctest` agent; the test code **can read and write the T7** |
| P4 | app-hosted test bundle | fails: the ad-hoc host cannot `dlopen` the bundle from the T7 (errno 1) |
| P5 | Swift package: `swift test` and `xcodebuild test -scheme Kit` (build directory on the T7) | both run (Apple's `swiftpm-testing-helper` / `xctest`) and can write the T7 |
| P6 | the ad-hoc app on a T7 directory: list it, `isReadableFile`/`isWritableFile`, volume values | listing **works**, both access checks say **true**, volume name, capacities (`volumeAvailableCapacityForImportantUsage` 106 GB) and `volumeIsInternal = false` are right (`volumeIsRemovable` and `volumeIsEjectable` are false for the T7). Only opening a file for reading shows the refusal |

Consequences (D-021): everything testable lives in a Swift package tested hostless from the T7; the app target holds
the UI and the core bridge and has no hosted unit tests; the app is checked by building it and by a headless
`--self-test` run of a copy staged on the internal disk (staging is required anyway once `libAeroCore.0.dylib` is
embedded: D-018). **The app cannot open projects on the T7 until F-Secure DeepGuard allows it** (D-023; first blamed
on the missing signature, D-012); the storage monitor reports this instead of failing obscurely. The refusal comes
from DeepGuard, not from a macOS consent prompt.

Also measured (CLI `mesh prepare`, the tracer wing, the default case): `aero_meshing_prepare` is deterministic. Two
preparations with the same case give byte-identical `surface.stl`, `domain.geo` and `mesh-inputs.json`; α 0° → 7°,
β 0° → 5° and 1.5× the speed each give the same `surface.stl` and `domain.geo` (only `mesh-inputs.json`, which embeds
the case, differs). So with this core and recipe a polar over α (and β) can reuse one mesh; D-020's "consequence"
paragraph does not hold for it (D-022). Other case fields were not tried.

Build order (advisor, 2026-11-17): first the untested slice — project file, local package dependency, embedded
`libAeroCore.0.dylib`, staged `--self-test` printing `aero_version` — then the model and services.

## 2. Scope

In: the Xcode project; app lifecycle and navigation; project create / open / save / close (`.aerotrace` package,
D-008, ARCHITECTURE section 6); cases (add, rename, remove); the settings registry, the searchable Settings section and
project overrides; the storage monitor (presence, free space, access); logging; a minimal core bridge (core version,
default case, case validation) so a new case is the core's own default; the mesh store of D-020 (logic and on-disk
layout; Gmsh is not run by the app until M5).

Out: geometry import and the viewport (M4); domain, mesh and solver panels, the job runner (M5); results (M6).
No control for an M4-M6 action appears in the UI. The sections Geometry, Simulation, Results and Analysis show what
the open project contains (files, cases, kept meshes, runs) and nothing else.

## 3. Layout and build

```
Source/App/
  AeroTrace.xcodeproj           objectVersion 77, synchronised folder groups; one target "AeroTrace" (macOS app);
                                links the package products AeroModel and AeroServices (static) and libAeroCore
  AeroTrace/                    SwiftUI views, menu commands, the entry point and CoreBridge only
  AeroTrace/CoreBridge/         Swift wrapper over aerocore.h (bridging header), conforms to AeroApp's CoreAccess
  AeroTrace-Info.plist          document type and exported type only; other keys generated
  Packages/AeroTraceKit/        Swift package, no C dependency, no third-party code (D-009)
    Sources/AeroModel/          JSONValue, ProjectManifest, SettingDefinition/Registry/Value, MeshKey
    Sources/AeroServices/       ProjectStore, SettingsStore, StorageMonitor, LogSink, CaseMeshStore
    Sources/AeroApp/            AppModel: lifecycle, navigation, the open project, recents, errors (@MainActor,
                                @Observable); the core is reached through the CoreAccess protocol (injected)
    Tests/AeroModelTests/, Tests/AeroServicesTests/, Tests/AeroAppTests/   Swift Testing (AppModel with a fake core)
Scripts/build-app.sh            package tests + app build (DerivedData Build/DerivedData on the T7) + staged self-test
Scripts/run-app.sh              stage the app on the internal disk, set the workspace default, open it
```

Build settings: macOS 15.0, Swift 6 language mode, `ENABLE_DEBUG_DYLIB = NO` (an ad-hoc debug dylib cannot load
from the T7), no App Sandbox (the app starts Gmsh and SU2 in M5), no hardened runtime yet (M8), `CODE_SIGN_IDENTITY =
"-"`, bundle identifier `local.aerotrace.AeroTrace`, project type `local.aerotrace.project` (placeholders until a
signing identity and a domain exist, M8). `libAeroCore.0.dylib` (install name `@rpath/libAeroCore.0.dylib`) is
copied into `Contents/Frameworks` by a script phase from `Build/core/install/lib`; the build fails with a clear
message when the core is not installed.

`Scripts/build-app.sh` (sources `Scripts/env.sh`, uses `~/T7/aerotrace`):
1. `xcodebuild test` on the package scheme, DerivedData `Build/DerivedData/kit` (hostless, runs from the T7, P3/P5);
2. `xcodebuild build` of the app, DerivedData `Build/DerivedData/app`;
3. stage `AeroTrace.app` into `$(getconf DARWIN_USER_TEMP_DIR)aerotrace-app/` (about 35 MB) and run
   `AeroTrace.app/Contents/MacOS/AeroTrace --self-test <internal temp dir>`; it must print `"ok": true` and exit 0.
Nothing in the script needs a click, a window or a signing identity.

## 4. Project format (schema 1)

```
Name.aerotrace/
  manifest.json
  geometry/
  cases/<case-id>/case.json
  cases/<case-id>/meshes/<mesh-id>/   kept meshes (section 7), immutable once committed
  cases/<case-id>/meshes/.staging/    the mesher's working directory while a mesh is prepared or made
  cases/<case-id>/runs/<run-id>/      M5
  views/  exports/
```

`manifest.json` (written with sorted keys, pretty, ISO 8601 UTC dates):
```json
{"format": "aerotrace.project", "schema": 1, "id": "<UUID>", "name": "Wing study",
 "created": "...", "modified": "...", "createdBy": "AeroTrace 0.1 (core 0.1.0)",
 "cases": [{"id": "case-1a2b3c4d", "name": "Baseline", "created": "...", "modified": "..."}],
 "settings": {"storage.lowSpaceWarningGB": 20}}
```
Rules:
1. Open: the path must be a directory with `manifest.json`; `format` must be `aerotrace.project`; `schema` above 1
   is refused ("made by a newer AeroTrace"); a malformed manifest is refused with the JSON error and the file name.
   Unknown keys (top level and per case) are kept and written back unchanged.
2. Open reports cases listed without `cases/<id>/case.json` (shown as missing) and case directories not listed
   (shown as "not in the manifest"). The only change open makes is finishing an interrupted mesh commit (section
   7), which it reports.
3. Create: `<parent>/<name>.aerotrace` must not exist; the name is trimmed, 1–100 characters, no `/`, `:` or leading
   `.`; the tree is created and the manifest written; the new project has one case, "Case 1", whose `case.json` is
   the core's `aero_case_default_json` output. Creating refuses a parent the storage monitor does not report as
   usable (section 6); there is no fallback location.
4. Every change (rename the project, add, rename or remove a case, set or clear an override) is written at once:
   `manifest.json` with an atomic replace, `modified` updated. There is no unsaved state. A failed write keeps the
   in-memory change, shows the error and offers "Save Again" (⌘S); that command is enabled only then.
5. Case IDs are `case-` plus 8 random lowercase hex digits, unique in the project. Removing a case moves
   `cases/<id>` to the Trash (`FileManager.trashItem`, injectable for tests), then updates the manifest.
6. A project's `case.json` is the core's JSON, stored as the core returned it; the app does not rewrite it in M3.
   (Since M4, D-024: the app rewrites the case's `geometry` keys; `app-geometry.md` section 5, rule 7.)
7. One project is open at a time; opening another closes the first. Recent projects (paths, newest first, at most
   `projects.recentLimit`) live in the user's preferences; missing ones are shown as missing, not dropped silently.

## 5. Settings registry

A setting is declared once: key, category, title, description, kind (bool, integer with range, choice, directory
path), default, unit, scope (`global` or `globalAndProject`). The Settings section, its search, reset-to-default and
the project-override controls are generated from the registry. Values: project override (scope permitting, when a
project is open) > the user's value (UserDefaults of the app; an injectable key-value backend for tests) > default.
Setting a value outside its range or of the wrong kind is refused with a message; a stored value that is invalid is
ignored (default used) and logged. Search matches every word of the query (case- and diacritic-insensitive) against
key, title, description, category and unit.

M3 declares only settings that M3 uses:

| Key | Kind | Default | Scope | Used by |
|---|---|---|---|---|
| `storage.workspaceRoot` | directory | `AEROTRACE_ROOT` from the environment, else unset | global | storage monitor; default folder for new projects (`<root>/Projects`); log files (`<root>/Logs/app`) |
| `storage.lowSpaceWarningGB` | integer 1–1000 GB | 10 | global and project | storage monitor's "low space" state |
| `storage.checkIntervalSeconds` | integer 5–3600 s | 30 | global | storage monitor timer (volume mount/unmount also trigger a check) |
| `projects.recentLimit` | integer 0–50 | 10 | global | recent projects |
| `projects.reopenLast` | bool | true | global | open the last project at launch |
| `logging.level` | choice debug/info/warning/error | info | global | the file log |

## 6. Storage monitor

`StorageMonitor.check(path:lowSpaceBytes:) -> StorageStatus` with `state` one of `ok`, `lowSpace`, `notSet`,
`missing` (path absent, or its volume is not mounted), `notADirectory`, `notAccessible(reason)`; plus volume name,
whether the volume is internal, free bytes (`volumeAvailableCapacityForImportantUsage`, else
`volumeAvailableCapacity`; 0 or absent counts as unknown), total bytes, time of the check.

Access (P2, P6: listing and `isReadableFile` succeed on the T7 although reading fails) is checked by **reading**:
open the first ordinary (not hidden) regular file in the directory (`.DS_Store` can be readable on the T7 when the
user's files are not) and read one byte. If the directory has no regular file, or the read
worked, write, read back and remove a probe file with the fixed name `.aerotrace-access` (a refused removal can
leave at most this one file). EPERM/EACCES give `notAccessible` with "AeroTrace may not use files in this folder."
or, for a write refusal on a readable directory, "read-only"; where F-Secure DeepGuard is installed, every refusal
says that DeepGuard may be blocking AeroTrace (D-023). The access check runs at launch, when the path setting changes and on volume
mount/unmount/rename, never on the timer; the timer (`storage.checkIntervalSeconds`) re-checks presence and free
space only. `preflight(path:requiredBytes:lowSpaceBytes:)` answers whether an operation that needs `requiredBytes`
may start: refused when the state is not `ok`/`lowSpace` or when free − required < the low-space threshold. The
workspace root and the open project's folder are both monitored. Jobs (M5) will subscribe to state changes; M3 shows
the states on Home and in the status line.

Degraded mode (the normal state on this Mac while DeepGuard blocks the app and the root is on the T7): Home shows the
root's state with its reason and "Choose Workspace Folder…"; Projects lists no workspace projects but keeps the
recent list, each entry with its own state; New Project's save panel starts in `<root>/Projects` only when that is
usable and otherwise in the panel's own default, and creation still refuses an unusable parent; the file log is off
(unified logging only) and the status line says "File log off: <reason>". The app never picks an internal-disk
location by itself.

## 7. Mesh store (D-020, D-022)

A kept mesh lives in `cases/<case-id>/meshes/<mesh-id>/` with the mesher's inputs and outputs (`surface.stl`,
`domain.geo`, `mesh-inputs.json`, `mesh.su2`, `gmsh.log`, `mesh-report.json` when the host wrote it) and
`mesh-key.json`:
```json
{"schema": 1, "surfaceSHA256": "<hex>", "domainSHA256": "<hex>", "mesher": "<identity>", "created": "..."}
```
`mesher` is the host's description of the Gmsh it ran (M5: version and command); two different strings never match.
`mesh-id` is `mesh-` plus the first 16 hex digits of SHA-256 over `surfaceSHA256 + "\n" + domainSHA256 + "\n" +
mesher`: equal inputs give an equal ID, so a kept mesh is found by its ID.

`CaseMeshStore(caseDirectory:)`:
1. `prepareStaging()` empties and creates `meshes/.staging` (the directory `aero_meshing_prepare` writes into).
2. `decide(mesher:) -> .reuse(meshID) | .mesh(meshID, reason)` hashes the staged `surface.stl` and `domain.geo`
   (streamed, CryptoKit SHA-256); reuse when `meshes/<id>/mesh-key.json` equals the computed key in all three fields
   and `meshes/<id>/mesh.su2` exists and is not empty. Reasons: `noKeptMesh` (no mesh with this ID),
   `keptMeshIncomplete` (key or `mesh.su2` missing, unreadable or different). Missing staged inputs is an error.
3. After `.reuse`: `discardStaging()`. After `.mesh`: the host runs Gmsh in `.staging`, writes `mesh-report.json`,
   and calls `commit(mesher:)`, which requires a non-empty `.staging/mesh.su2`, recomputes the key from the staged
   files, writes `mesh-key.json` and renames `.staging` to `meshes/<id>` (an incomplete directory with that ID is
   moved aside first and removed after the rename; a crash in between is repaired at the next open: section 4,
   rule 2). On failure or cancel the host leaves `.staging` (its `gmsh.log` explains) and nothing kept changes.
4. `keptMeshes()` lists committed meshes (ID, key, `mesh.su2` size, the report's `cells` and `verdict` when present),
   newest first; the Simulation section shows them per case.

Runs (M5) record the mesh ID they used. A kept mesh is never modified or replaced by a different mesh, so a run's
mesh link stays true. Removing unused meshes is a later, explicit user action. Note for M5: `aero_solver_prepare`
links the mesh with the path it is given (absolute paths break when a project moves).

## 8. Core bridge (app target)

`CoreBridge` wraps: `aero_version`, `aero_build_info_json`, `aero_case_default_json`, `aero_case_validate_json`,
`aero_last_error`, `aero_string_free`. Every call returns Swift values or throws `CoreError(status, message)`;
strings are freed exactly once. Simulation shows each case's validation (`ok`, errors, warnings, issues) as the
core returns it. Calls are made off the main actor. The bridge uses a bridging header that includes `aerocore.h`
(less fragile than a module map inside a synchronised folder); the dylib is copied with `cp -L` (the installed name is
a symlink) by a script phase whose input and output files are declared (user script sandboxing stays on).

## 9. Navigation and lifecycle

One main window (`Window` scene) with a sidebar: Home, Projects, then — with a project open — Geometry, Simulation,
Results, Analysis, and Settings (also the standard ⌘, Settings window). Home: workspace status, recent projects,
New Project…, Open Project…. Projects: the `.aerotrace` packages in `<workspace>/Projects` (one level) and the recent
list. Geometry: files in `geometry/` (name, size) or "No geometry in this project.". Simulation: cases (add, rename,
remove), each with its core validation and kept meshes. Results and Analysis: runs found under `cases/*/runs/*`, or
"No runs in this project.". Menu: New Project… ⌘N, Open Project… ⌘O, Open Recent, Close Project ⇧⌘W, Save Again ⌘S
(only after a failed write). Finder opens (`.aerotrace` double-click) arrive through the app delegate. A status line
shows the workspace and project storage state. Errors appear in an alert with the underlying message.

## 10. Self-test (`AeroTrace --self-test DIR`)

Headless (no `NSApplication`): checks core version and build info; default case validates `ok`; creates a project in
DIR, adds and renames a case, reopens it and compares; resolves settings with an in-memory backend and a project
override; storage check of DIR is `ok`/`lowSpace`; mesh store round trip with fake mesher files (prepare, decide
→ mesh, commit, decide → reuse, changed `domain.geo` → mesh). With `--report-storage PATH` it also reports, without
judging, the storage state of PATH as this app process sees it (the T7 root: expected `notAccessible`). Prints one
JSON document `{"ok", "checks": [...], "reported": {...}}`, exit 0 only when every check passed. DIR must be on the
internal disk (P2). Later slices added checks (17 in session 20); with `--workspace WORKSPACE` (passed by
`Scripts/build-app.sh`) `mesh.realGmsh` meshes the draft wing with real Gmsh in a project under
`WORKSPACE/Temporary/self-test/` (`app-meshing.md`, section 5); a check that cannot run says "skipped: why", which
`build-app.sh` prints as SKIP, never as a pass.

## 11. Tests (package, Swift Testing, hostless)

JSONValue round trips; manifest decode/encode with unknown keys kept; schema/format refusals; project create (name
rules, existing path, tree, default case written as given), open (missing and orphan cases), every change written
atomically, recent list; settings resolution order, range/kind refusal, invalid stored values, search; storage states
for an existing directory, a missing path, a file, an unset root, low space (threshold above free), `notAccessible`
(a directory with mode 000; a readable directory with mode 555 → read-only), the preflight; the log sink's level
filter and daily file names; mesh store: decide on empty store, commit, reuse, each input change, mesher change,
incomplete kept mesh, commit without `mesh.su2`, crash repair; AppModel with a fake core: launch with and without a
last project, new/open/close, navigation availability, a failed write and "Save Again", degraded workspace. Tests use
temporary directories; T7 access from tests works (P3) but tests do not depend on it.

## 12. What needs the user at the Mac

1. A DeepGuard rule for AeroTrace (D-023; a signing identity does not help): **added by the user 2026-11-17 and
   confirmed** (self-test 8/8 inside the T7 workspace, also after a rebuild). Still to check by looking: that the app
   opens `Projects/` on the T7. The home folder stays refused (the rule does not cover it).
2. Looking at the app: launch it (`Scripts/run-app.sh`), click through Home, Projects, a new project, Settings.
   Nothing in the build or tests needs this.
3. (Answered: no macOS consent prompt is involved; DeepGuard refuses, D-023.)

## 13. Report (session 12, 2026-11-17)

| Item | State | Checked by |
|---|---|---|
| Xcode project, local package, embedded core, bridging header | done | `Scripts/build-app.sh` (clean build, no warnings) |
| AeroModel: manifest (unknown keys kept), settings registry, mesh key | done | 11 package tests |
| AeroServices: project store, settings store, recents, storage monitor, log file, mesh store (D-022) | done | 28 package tests |
| AeroApp: AppModel (lifecycle, navigation, project session, overrides, Save Again) | done | 8 package tests with a fake core |
| SwiftUI views, menus, status line, Finder opens, volume notifications, timer | done, **never looked at** | compiles; nobody could look at a window |
| `AeroTrace --self-test` (core, project, settings, mesh store, storage report) | done | 8/8 on the staged copy |
| D-020 in the project | done as format and logic | the app runs no Gmsh before M5 |

Package tests: 48 (`xcodebuild test`, hostless, from the T7). The self-test reports the T7 workspace root as not
accessible, naming F-Secure DeepGuard as the likely cause (D-023).

**Found while testing.** The user reported that AeroTrace would not open on the Mac. The only crash report
(17:38, `DYLD Library missing`) was this session's own test run of the build on the T7 (responsible process: the
session), so the user's attempt left no report and is **not diagnosed**. Known regardless: Xcode registers the build
on the T7 with LaunchServices, and that copy cannot load its embedded core there (D-021). `Scripts/build-app.sh` now
unregisters it and registers the staged copy; `Scripts/run-app.sh` opens the staged copy. The access check first sampled `.DS_Store`, which the app
could read on the T7 although it cannot read the user's files; the probe file it then wrote could not be removed.
It now samples ordinary files first, removes a leftover probe where it may, and names DeepGuard as the likely cause of
every refusal where DeepGuard is installed (D-023).

**Deviations from sections 3-10.** `ARCHS = arm64` only (the core is arm64). The workspace default reaches the app
through `open --env AEROTRACE_ROOT` (no preference is written). LaunchServices registration (above) is new.

**Not checked.** How the window looks and behaves; the save and open panels; Finder double-click of a `.aerotrace`
package; menu enabling; the Settings window.

**Review (one read-only Sonnet agent, 10 findings; no manifest corruption, every core string freed once).** Fixed and
tested (48 package tests): a commit deleted a kept `mesh.su2` whose key was unreadable (now moved to
`meshes/.superseded-<id>-<time>`, never deleted); a folder that appeared later skipped the access check; overlapping
refreshes could show an older list; a case could be added to a project opened meanwhile; `create` could remove a folder
another process made; an unreadable `case.json` showed as "missing" and an unreadable geometry size as 0; the leftover
probe was removed even if a directory; the bridge repaired bad UTF-8 before validation. Open: storage checks run on the
main actor (a sleeping drive can stall the UI; move them off it in M4); the access check reads a file in a folder the
user picks for a new project (an iCloud placeholder may download); a failed manifest write after trashing a case leaves
the case in the Trash, listed as missing until "Save Again".

**Usage.** 5-hour window 0 % → 37 % for probe, specification, advisor review and all code (17:10–17:58);
weekly 47 % → 52 %. One read-only review agent at the end.

**DeepGuard (later in session 12).** The access refusals were F-Secure DeepGuard's, not macOS's (D-023); a free Apple
Development signature did not change them. With the user's DeepGuard rule for the staged app, the self-test passes
inside the T7 workspace and the workspace reads "Ready", also with a different binary at the same path.

**Added after the report (session 12, the user's request).** A Theme setting (Appearance: Match System, Light, Dark;
`appearance.theme`, applied to every window). Closing the project, opening or creating another, or quitting while a
write has failed asks first: Save Again, close or quit without saving, or Cancel (`AppModel.resolveUnsavedChanges`).
Every other change is written at once, so there is nothing else to lose. File menu: Show Project in Finder (⌥⌘R),
Show Workspace in Finder. View menu: the seven sections on ⌘1-⌘7. No menu item for features that do not exist yet
(geometry import comes with M4). 50 package tests, self-test 8/8.
