#!/usr/bin/python3 -I
"""P14 Part B: the 3-D wing, inviscid, through the app's own path (Documentation/reports/validation-p14.md, section 4;
the readings this tool makes are section 10 there, recorded before any wing run).

  p14_wing.py plan                      every mesh and run of section 4 in its fixed order, with its settings
  p14_wing.py status                    what has evidence, what is missing, the temp folder's size and free space
  p14_wing.py all [--workers N] [--min-free-gb G] [--no-pause-at-cap]
                                        makes every mesh and runs every run that has no evidence yet, N meshes'
                                        chains at a time (2 on the 24 GB Mac: a Fine run needs about 5 GB); resumable.
                                        Pauses (exit 1, nothing lost) when an inviscid default-limiter run reaches
                                        its cap without SU2's target, before its rerun (section 10 item 15)
  p14_wing.py mesh NAME                 one mesh of the plan
  p14_wing.py run NAME                  one run of the plan (its mesh first if it has no evidence; its rerun when 4.1
                                        asks for one: an inviscid default-limiter run this command took to its cap
                                        just now pauses like `all`, and `run NAME` again makes the rerun)
  p14_wing.py report                    sections 4.2-4.6 from the evidence: wing-report.json and .md
  p14_wing.py clean-abandoned           deletes the working folders set aside in the temp folder's abandoned/
  p14_wing.py selftest SCRATCH          the statistics, the report and the readers on fabricated evidence (no SU2)

The plan (4.1-4.6): meshes D1-D5 (Draft), B1-B5 (Balanced), H1-H3 (High), F1-F3 (Fine: High's wall and wake
sizes over sqrt 2; its minSize and curvatureElements change too, but the mesher uses neither, section 10 item 4), then
the far-field meshes f050-1..5, f025-1..5, f0125-1..5 (Balanced sizes, the domain's distances times f, the far-field
size min(2.5, 1.25 f D/L)). Every mesh is solved once inviscid with the default limiter (NAME-inv, cap 3,000); B1-B5
again with limiter none (Bk-none); D1 and B1 with ransSA (D1-sa, B1-sa, cap 4,000).
Residual target 10 orders, alpha 5 deg, 30 m/s, standard air, auto reference values (--geometry). A run that SU2 takes
to its cap without meeting its target is rerun once from scratch on the same mesh with the cap doubled (NAME-r2),
whatever the core's verdict, except a `none` run (4.4: it counts as "limiter needed"); a run SU2 stops before its cap
is reported, not rerun. A mesh Gmsh fails to make is a failure and is never made again. Converged (section 10): SU2's
log says its target was met and relrms[P] <= -10 on one of the last two rows; the literal 4.1 test is shown beside it.

Gmsh runs on 4 threads (D-019): every CLI call sources Scripts/env.sh and then sets AEROTRACE_JOBS=4 (env.sh alone gives
CPUs - 2, 8 on the 10-core Mac), an AEROTRACE_TOOLS already set in the shell is refused, and each mesh's own record
(mesh-inputs.json, domain.geo) must match the plan, threads included, before the mesh counts. A CLI exit is a result
only when it is the engine's verdict (section 10 item 14): mesh 0 or 3, solve 0, 3 or 4, with the CLI's JSON, not
stopped, no signal from outside (an engine's own crash is a verdict). Anything else (130 stopped, 1, 2, 126, 127, no
JSON, a kill) records nothing, sets the working folder aside in abandoned/ (shown by `status`, named in the next
attempt's record, deleted only by `clean-abandoned`) and halts the batch. So does a run whose solver.log has
"Interrupt signal": SU2 catches SIGTERM, saves its files and exits 0 (COutput.cpp), so a SIGTERM from outside reaches
the CLI as a normal end (section 10 item 14, note of 2026-12-15); so does a `solve status` that does not exit 0 with
the core's verdict. Every mesh and run uses one staged core: the first step that starts records the three staged
binaries' SHA-256 in binaries.json, and a step whose staged binaries differ from it, before or after, is not made or
not a result (item 16 (e)); an AEROTRACE_CLI_STAGE set in the shell is refused like AEROTRACE_TOOLS. Ctrl-C or
SIGTERM halts too: nothing new starts, the steps in flight are waited for, never killed (a killed CLI leaves its engine
running), exit 130. Never kill an aerotrace, Gmsh or SU2 process by hand: stop with the STOP file or Ctrl-C.

Works in `$(getconf DARWIN_USER_TEMP_DIR)aerotrace-p14-wing` (the CLI, SU2 and their files must be on the internal
disk, D-018, D-023) and copies the evidence to Validation/runs/p14-wing/ (meshes/NAME, runs/NAME), verifying every copy
by SHA-256 before it deletes a working folder; a run's working folder is deleted when its evidence is verified, a
mesh's when the last run on it is done. Stops before a step when the temp volume has less than --min-free-gb free
(default 3). `touch "$(getconf DARWIN_USER_TEMP_DIR)aerotrace-p14-wing/STOP"` stops `all` after the steps running.
Evidence is never overwritten. One meshing or solving command at a time (a lock in the temp folder). Runs from the
main checkout (its Build/core/install), like Part A's tool. Standard library only; Apple's /usr/bin/python3.
Tests: `selftest` (statistics, studies and report) and Validation/tools/test_p14_wing.py (the commands, fake CLI).
"""
from __future__ import annotations

import concurrent.futures, contextlib, hashlib, importlib.util, json, math, os, re, shutil, signal, struct, subprocess, sys, threading, time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CLI = ROOT / "Scripts/aerotrace.sh"
WING = ROOT / "Validation/runs/gmsh-dev/wing.stl"
_spec = importlib.util.spec_from_file_location("p13", ROOT / "Validation/tools/p13_naca0012.py")
P13 = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(P13)
EVIDENCE = ROOT / "Validation/runs/p14-wing"
PUB = ROOT / "Documentation/reports/validation-p14"
TEMP = P13.TEMP.parent / "aerotrace-p14-wing"
STAGE = P13.TEMP.parent / "aerotrace-cli"

ALPHA, SPEED, TARGET = 5.0, 30.0, 10.0
CAP_INVISCID, CAP_RANS = 3000, 4000
SPAN_D, CHORD_L = 4.0, 1.0                       # the body's largest extent and its x extent (fact 5)
DEFAULT_DOMAIN = {"upstream": 5.0, "downstream": 10.0, "lateral": 5.0, "vertical": 5.0}
SQRT2 = math.sqrt(2.0)
SIZES = {   # fact 5 and 4.2; lengths relative to L
    "draft": {"surfaceSize": 0.04, "minSize": 0.01, "farSize": 3.0, "growthRate": 1.30, "curvatureElements": 12,
              "wake.size": 0.2},
    "balanced": {"surfaceSize": 0.02, "minSize": 0.005, "farSize": 2.5, "growthRate": 1.22, "curvatureElements": 20,
                 "wake.size": 0.10},
    "high": {"surfaceSize": 0.01, "minSize": 0.0025, "farSize": 2.0, "growthRate": 1.15, "curvatureElements": 32,
             "wake.size": 0.06},
    "fine": {"surfaceSize": 0.01 / SQRT2, "minSize": 0.0025 / SQRT2, "farSize": 2.0, "growthRate": 1.15,
             "curvatureElements": 45, "wake.size": 0.06 / SQRT2},
}
LEVELS = (("D", "Draft", "draft", 5), ("B", "Balanced", "balanced", 5), ("H", "High", "high", 3), ("F", "Fine", "fine", 3))
FARFIELD = ((0.5, "f050"), (0.25, "f025"), (0.125, "f0125"))
FAR_N = 5
GMSH_THREADS = 4            # D-019 (the user's decision): Gmsh's mesh depends on its thread count; the app passes 4
CLI_WRAPPER = ('source "$0/Scripts/env.sh" >/dev/null 2>&1; export AEROTRACE_JOBS=%d; exec "$@"' % GMSH_THREADS)
CRASH_SIGNALS = {getattr(signal, n) for n in ("SIGSEGV", "SIGABRT", "SIGBUS", "SIGFPE", "SIGILL", "SIGTRAP", "SIGSYS")
                 if hasattr(signal, n)}   # an engine's own crash is its verdict; any other signal came from outside
# SU2's SIGTERM handler prints "Interrupt signal (15) received, saving files and exiting." and 8.6.0's exit block
# "Interrupt signal received, exiting before ..." (COutput.cpp, CSinglezoneDriver.cpp); SU2 then exits 0, so only its
# log shows the signal. The core reads the same words (solver_log.cpp, D-036).
SU2_INTERRUPT = "Interrupt signal"
WALL_VOLUME_TOLERANCE = 0.02   # the core's wall-volume limit when 4.1 was registered (section 10 item 16 (f))
STOP_ROW_ALLOWANCE = 0.1    # D-036's rise in the last iteration (status.cpp); the report names it, no rule here uses it
RUN_FILES = ["case.json", "case.snapshot.json", "config.cfg", "solver.log", "history.csv", "forces_breakdown.dat",
             "surface_flow.vtu", "flow.vtu", "run-inputs.json", "status.json", "solve-run.json", "solve-run.log"]
MESH_FILES = ["case.json", "mesh-run.json", "mesh-run.log", "mesh/mesh.su2", "mesh/mesh-inputs.json", "mesh/gmsh.log",
              "mesh/gmsh-output.log", "mesh/domain.geo"]
PRINT_LOCK = threading.Lock()


def say(*a):
    with PRINT_LOCK:
        print(time.strftime("%H:%M:%S"), "p14-wing:", *a, flush=True)


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def cli_cmd(args, root=None):
    """The command line of one CLI call: bash sources env.sh (caches, PATH), pins AEROTRACE_JOBS to 4, then execs the
    command. env.sh exports CPUs - 2 (8 on the 10-core Mac) and aerotrace.sh passes that to Gmsh as its thread count;
    D-019 fixes 4, because the mesh depends on it (V-2) and the app passes 4."""
    return ["/bin/bash", "-c", CLI_WRAPPER, str(root or ROOT)] + [str(a) for a in args]


def sh(args, log=None):
    cmd = cli_cmd(args)
    if log is None:
        return subprocess.run(cmd, capture_output=True, text=True)
    with open(log, "w") as out:
        return subprocess.run(cmd, stdout=out, stderr=subprocess.STDOUT)


def staged_hashes():
    return {n: sha256(STAGE / p) if (STAGE / p).exists() else None
            for n, p in (("aerotrace", "bin/aerotrace"), ("libAeroCore", "lib/libAeroCore.0.dylib"),
                         ("SU2_CFD", "su2/SU2_CFD"))}


def stamp():
    return time.strftime("%Y-%m-%dT%H:%M:%S")


# ------------------------------------------------------------------------------------------------------- the plan
def far_size(f):
    """4.3: the far-field size min(2.5, 1.25 f D/L), relative to L."""
    return min(2.5, 1.25 * f * SPAN_D / CHORD_L)


def plan():
    meshes, runs = [], []
    for tag, level, sizes, n in LEVELS:
        for k in range(1, n + 1):
            meshes.append({"name": f"{tag}{k}", "study": "mesh", "level": level, "f": 1.0, "sizes": sizes,
                           "preset": sizes if sizes != "fine" else "custom"})
    for f, tag in FARFIELD:
        for k in range(1, FAR_N + 1):
            meshes.append({"name": f"{tag}-{k}", "study": "farfield", "level": "Balanced", "f": f, "sizes": "balanced",
                           "preset": "custom"})
    for m in meshes:
        runs.append({"name": m["name"] + "-inv", "mesh": m["name"], "physics": "inviscid", "limiter": "default",
                     "cap": CAP_INVISCID, "rerun": True, "study": m["study"]})
    for k in range(1, 6):
        runs.append({"name": f"B{k}-none", "mesh": f"B{k}", "physics": "inviscid", "limiter": "none",
                     "cap": CAP_INVISCID, "rerun": False, "study": "limiter"})
    for mesh in ("D1", "B1"):
        runs.append({"name": f"{mesh}-sa", "mesh": mesh, "physics": "ransSA", "limiter": "default", "cap": CAP_RANS,
                     "rerun": True, "study": "v5"})
    return meshes, runs


def mesh_settings(m):
    """The mesh object's sizes for a plan entry (the preset's own values for a preset; custom otherwise)."""
    s = dict(SIZES[m["sizes"]])
    if m["study"] == "farfield":
        s["farSize"] = far_size(m["f"])
    return s


def make_case(m, physics, limiter, cap):
    case = json.loads(sh([CLI, "case", "default"]).stdout)
    checks = {"speed": case["flow"]["speed"] == SPEED, "fluid": case["fluid"]["mode"] == "standardAtmosphere",
              "reference": case["reference"]["mode"] == "auto",
              "domain": all(case["domain"][k] == v for k, v in DEFAULT_DOMAIN.items())}
    if not all(checks.values()):
        raise RuntimeError(f"the core's default case is not the one section 4.1 assumes: {checks}")
    case["name"] = f"P14 wing {m['name']}: {m['level']}, f {m['f']}, {physics}, limiter {limiter}"
    case["flow"].update({"alphaDeg": ALPHA, "betaDeg": 0.0})
    case["solver"]["physics"] = physics
    case["solver"]["iterations"] = cap
    case["solver"]["convergence"]["residualReduction"] = TARGET
    if limiter == "none":
        case["solver"]["numerics"]["limiter"] = "none"
    for k, v in DEFAULT_DOMAIN.items():
        case["domain"][k] = v * m["f"]
    s = mesh_settings(m)
    case["mesh"]["preset"] = m["preset"]
    for k in ("surfaceSize", "minSize", "farSize", "growthRate", "curvatureElements"):
        case["mesh"][k] = s[k]
    case["mesh"]["wake"]["size"] = s["wake.size"]
    return case


def check_snapshot(snap, m, physics, limiter, cap):
    """The core's own record of what it ran (case.snapshot.json) against the plan."""
    s = mesh_settings(m)
    out = {"alpha": abs(snap["flow"]["alphaDeg"] - ALPHA) < 1e-12, "speed": abs(snap["flow"]["speed"] - SPEED) < 1e-12,
           "physics": snap["solver"]["physics"] == physics, "iterations": snap["solver"]["iterations"] == cap,
           "target": abs(snap["solver"]["convergence"]["residualReduction"] - TARGET) < 1e-12,
           "limiter": snap["solver"]["numerics"]["limiter"] == ("none" if limiter == "none" else "venkatakrishnan"),
           "domain": all(abs(snap["domain"][k] - v * m["f"]) < 1e-9 for k, v in DEFAULT_DOMAIN.items()),
           "mesh": all(abs(float(snap["mesh"][k]) - float(s[k])) < 1e-12 for k in
                       ("surfaceSize", "minSize", "farSize", "growthRate", "curvatureElements"))
           and abs(snap["mesh"]["wake"]["size"] - s["wake.size"]) < 1e-12}
    return out


# ------------------------------------------------------------------------------------------------- the wing (4.1)
def stl_extent(path):
    data = Path(path).read_bytes()
    pts = []
    if data[:5] == b"solid" and b"facet" in data[:400]:
        for m in re.finditer(rb"vertex\s+(\S+)\s+(\S+)\s+(\S+)", data):
            pts.append(tuple(float(v) for v in m.groups()))
    else:
        n = struct.unpack_from("<I", data, 80)[0]
        for t in range(n):
            vals = struct.unpack_from("<12f", data, 84 + 50 * t)
            pts += [vals[3:6], vals[6:9], vals[9:12]]
    lo = [min(p[i] for p in pts) for i in range(3)]
    hi = [max(p[i] for p in pts) for i in range(3)]
    return lo, hi


_WING_LOCK = threading.Lock()


def stage_wing():
    """The wing in the temp folder, its SHA-256 recorded on first use and checked on every later use (4.1)."""
    with _WING_LOCK:
        TEMP.mkdir(parents=True, exist_ok=True)
        EVIDENCE.mkdir(parents=True, exist_ok=True)
        rec_path = EVIDENCE / "wing.json"
        staged = TEMP / "wing.stl"
        if not staged.exists():
            shutil.copy2(WING, staged)
        digest = sha256(staged)
        if rec_path.exists():
            rec = json.loads(rec_path.read_text())
            if rec["sha256"] != digest or sha256(WING) != digest:
                raise RuntimeError(f"wing.stl changed since {rec['recorded']}: {rec['sha256']} -> {digest}")
            return staged
        if sha256(WING) != digest:
            raise RuntimeError("the staged wing.stl differs from Validation/runs/gmsh-dev/wing.stl")
        lo, hi = stl_extent(staged)
        ext = [h - l for l, h in zip(lo, hi)]
        rec = {"path": str(WING), "sha256": digest, "recorded": stamp(), "bounds_lo": lo, "bounds_hi": hi,
               "extent": ext, "D": max(ext), "L": ext[0]}
        if abs(rec["D"] - SPAN_D) > 1e-6 or abs(rec["L"] - CHORD_L) > 1e-6:
            raise RuntimeError(f"wing.stl's extents {ext} are not the D = 4 m, L = 1 m that section 4.3 assumes")
        rec_path.write_text(json.dumps(rec, indent=2) + "\n")
        return staged


_CORE_LOCK = threading.Lock()


def core_differs(hashes):
    """None when `hashes` (staged_hashes()) are the batch's staged core, otherwise why not (section 10 item 16 (e)).
    The first step that starts records the three staged binaries in EVIDENCE/binaries.json; every later mesh and run
    must find the same ones before it starts and after it ends. aerotrace.sh restages whatever was installed since
    (a rebuilt core, a replaced SU2_CFD), so without this a batch could be split between cores unnoticed."""
    with _CORE_LOCK:
        missing = sorted(k for k, v in hashes.items() if not v)
        if missing:
            return f"the staged {', '.join(missing)} {'is' if len(missing) == 1 else 'are'} missing in {STAGE}"
        path = EVIDENCE / "binaries.json"
        if path.exists():
            ref = json.loads(path.read_text())
        else:
            # evidence made before this record existed must have used the binaries staged now
            used = set()
            for kind, record in (("meshes", "mesh.json"), ("runs", "run.json")):
                for p in sorted((EVIDENCE / kind).glob(f"*/{record}")):
                    rec = json.loads(p.read_text())
                    used.update(json.dumps(rec.get(k), sort_keys=True) for k in ("binaries_before", "binaries_after"))
            if used - {json.dumps(hashes, sort_keys=True)}:
                return ("evidence made before binaries.json existed used other staged binaries than the ones staged "
                        "now: a person decides which core the batch uses")
            ref = {"sha256": hashes, "stage": str(STAGE), "recorded": stamp()}
            EVIDENCE.mkdir(parents=True, exist_ok=True)
            path.write_text(json.dumps(ref, indent=2) + "\n")
        if ref["sha256"] != hashes:
            changed = sorted(k for k in hashes if ref["sha256"].get(k) != hashes[k])
            return (f"the staged {', '.join(changed)} {'differs' if len(changed) == 1 else 'differ'} from the batch's "
                    f"core (binaries.json, recorded {ref['recorded']}): every mesh and run of the plan uses one core. "
                    "Stage that build again; the tool does not carry a batch on with another core, and anything else "
                    "is a person's decision, written in section 10 first")
        return None


# -------------------------------------------------------------------------------------------- copying and cleaning
def copy_verified(src_dir, names, dst_dir):
    """Copies each existing file and checks the copy's SHA-256 against the source; returns {name: sha256}."""
    dst_dir.mkdir(parents=True, exist_ok=True)
    out = {}
    for name in names:
        src = src_dir / name
        if not src.exists():
            continue
        dst = dst_dir / Path(name).name
        if dst.exists():
            raise RuntimeError(f"{dst} exists; evidence is never overwritten")
        shutil.copy2(src, dst)
        a, b = sha256(src), sha256(dst)
        if a != b:
            raise RuntimeError(f"copy of {src} to {dst} does not verify ({a} != {b})")
        out[Path(name).name] = a
    return out


def remove_work(work, verified, root):
    """Deletes a working folder under TEMP only, and only after its evidence verified."""
    work = Path(work).resolve()
    if not verified or root.resolve() not in work.parents or not work.is_dir():
        say(f"kept {work} (not verified or not under {root})")
        return False
    shutil.rmtree(work)
    return True


def free_gb(path):
    path.mkdir(parents=True, exist_ok=True)
    return shutil.disk_usage(path).free / 1e9


HALT = threading.Event()
_HALT_WHY = []


def halt(why):
    """No step starts after this, in any chain (a pause, a step that was not a result, an interrupt): a person looks."""
    if not HALT.is_set():
        _HALT_WHY.append(why)
        HALT.set()
        say("HALT:", why)


def reset_halt():
    HALT.clear()
    del _HALT_WHY[:]


def stop_requested():
    return HALT.is_set() or (TEMP / "STOP").exists()


def stop_reason():
    return _HALT_WHY[0] if HALT.is_set() and _HALT_WHY else f"the STOP file is present ({TEMP / 'STOP'})"


class Stop(Exception):
    """A step did not start, or was not a result. `cause` is False for a chain that only found the halt already set."""

    def __init__(self, why, cause=True):
        super().__init__(why)
        self.cause = cause


def folder_gb(path):
    path = Path(path)
    return sum(p.stat().st_size for p in path.rglob("*") if p.is_file()) / 1e9 if path.exists() else 0.0


def abandoned_dir():
    return TEMP / "abandoned"


def set_aside(work, step, why):
    """A working folder that did not reach its evidence moves to TEMP/abandoned/STEP__TIME, with why.txt in it. Only
    `clean-abandoned` deletes it. Returns the new path."""
    dest = abandoned_dir() / f"{step}__{time.strftime('%Y%m%dT%H%M%S')}"
    dest.parent.mkdir(parents=True, exist_ok=True)
    base, k = dest, 1
    while dest.exists():
        dest = base.with_name(f"{base.name}-{k}")
        k += 1
    Path(work).rename(dest)
    (dest / "why.txt").write_text(why + "\n")
    return dest


def abandoned_for(step):
    d = abandoned_dir()
    return sorted(p.name for p in d.glob(f"{step}__*")) if d.exists() else []


def may_start(min_free):
    """Before every step: no halt, no STOP file, and the free space the guard asks for."""
    if stop_requested():
        raise Stop(stop_reason(), cause=False)
    free = free_gb(TEMP)
    if free < min_free:
        held = folder_gb(abandoned_dir())
        raise Stop(f"less than {min_free} GB free in {TEMP} ({free:.1f} GB)"
                   + (f"; abandoned attempts there hold {held:.1f} GB: `p14_wing.py clean-abandoned` deletes them"
                      if held else ""))


def refuse(work, step, why):
    """A step that is not a result: nothing is recorded, its working folder is set aside, and no step starts after it."""
    dest = set_aside(work, step, why)
    msg = f"{step} is not a result and nothing is recorded: {why}. Its working folder is set aside as {dest}."
    halt(msg)
    raise Stop(msg)


def not_started(step, why):
    """A step that cannot start on the batch's terms (item 16 (e)): nothing is made, and no step starts after it."""
    msg = f"{step} was not started: {why}"
    halt(msg)
    raise Stop(msg)


def core_changed(before, after):
    """Why a step is not a result when the staged binaries changed while it ran (item 16 (e)), or None."""
    if after == before:
        return None
    changed = sorted(k for k in set(before) | set(after) if before.get(k) != after.get(k))
    return (f"the staged {', '.join(changed)} changed while it ran (aerotrace.sh staged another build): it may have "
            "used either core")


EXIT_MEANING = {1: "a CLI failure: it could not start the engine, or a core call failed", 2: "a usage error",
                126: "the staged CLI could not be executed", 127: "the staged CLI was not found",
                130: "stopped by a signal"}


def run_cli(args, out_path, err_path):
    """One engine-running CLI call, stdout and stderr in files; returns its exit code. Called from a worker thread
    (`supervise`), so a Ctrl-C reaches the main thread only; the terminal's SIGINT reaches the CLI as well, which then
    stops its own engine and exits 130. Nothing here kills a CLI: subprocess.run would SIGKILL it on a
    KeyboardInterrupt and leave its engine running."""
    with open(out_path, "w") as out, open(err_path, "w") as err:
        proc = subprocess.Popen(cli_cmd(args), stdout=out, stderr=err)
        while True:
            try:
                return proc.wait()
            except KeyboardInterrupt:     # only when called from the main thread (tests): wait for the CLI all the same
                halt("interrupted (Ctrl-C or SIGTERM); the CLI in flight is waited for, never killed")


def engine_outcome(kind, returncode, text):
    """Is the CLI's exit the engine's own verdict? (cli/internal.hpp: 0 ok; 1 CLI failure; 2 usage; 3 the engine ran
    and ended abnormally, logged errors, or the mesh is unusable; 4 SU2 ended normally and the run is not converged;
    130 stopped.) Returns (the CLI's JSON or None, None) for a result, or (JSON or None, why) when it is not one: a
    stop, a CLI or start failure, no JSON, or an engine ended by a signal from outside (SIGKILL, SIGTERM...; its own
    crash, SIGSEGV and the like, is a verdict)."""
    allowed = {"mesh": (0, 3), "solve": (0, 3, 4)}[kind]
    try:
        doc = json.loads(text) if text.strip() else None
    except ValueError:
        doc = None
    if not isinstance(doc, dict):
        doc = None
    if returncode not in allowed:
        what = EXIT_MEANING.get(returncode, "not an exit code of the engine's verdict")
        return doc, (f"the CLI exited {returncode} ({what}); a {kind} result is exit "
                     + " or ".join(str(c) for c in allowed))
    if doc is None:
        return None, f"the CLI exited {returncode} without its JSON on stdout"
    if doc.get("stopped"):
        return doc, "the CLI reports that it was stopped"
    sig = doc.get("signal")
    if sig is not None and sig not in CRASH_SIGNALS:
        return doc, f"the engine was ended by signal {sig} from outside"
    return doc, None


# ------------------------------------------------------------------------------------------------------- meshing
def mesh_record(name):
    p = EVIDENCE / "meshes" / name / "mesh.json"
    return json.loads(p.read_text()) if p.exists() else None


def _close(a, b, tol=1e-9):
    return (isinstance(a, (int, float)) and isinstance(b, (int, float)) and not isinstance(a, bool)
            and abs(a - b) <= tol * max(1.0, abs(a), abs(b)))


def _dig(d, *path):
    for k in path:
        if not isinstance(d, dict) or k not in d:
            return None
        d = d[k]
    return d


def _vec3(v):
    return isinstance(v, list) and len(v) == 3 and all(isinstance(x, (int, float)) and not isinstance(x, bool) for x in v)


def mesh_inputs_checks(inputs, geo_text, m):
    """The mesher's own record against the plan: mesh-inputs.json (written by aero_meshing_prepare before Gmsh starts:
    the normalised case, the domain, the plan with its thread count) and the Gmsh script it wrote. Returns (checks,
    values): every check must be true, or the mesh is not the one the plan asks for (D-019's 4 threads first of all)."""
    s_ = mesh_settings(m)
    f = m["f"]
    plan_ = _dig(inputs, "plan") or {}
    nan = float("nan")
    L = plan_.get("referenceLength")
    L = L if isinstance(L, (int, float)) and not isinstance(L, bool) else nan
    D = _dig(inputs, "domain", "body", "largestExtent")
    D = D if isinstance(D, (int, float)) and not isinstance(D, bool) else nan
    wall, far, growth = s_["surfaceSize"] * L, s_["farSize"] * L, s_["growthRate"]
    dist_min = wall * 2.0 / 3.0
    dist_max = dist_min + (far - wall) / (growth - 1.0)
    cm, cd = _dig(inputs, "case", "mesh") or {}, _dig(inputs, "case", "domain") or {}
    dist = {k: v * f for k, v in DEFAULT_DOMAIN.items()}
    lo, hi = _dig(inputs, "domain", "body", "min"), _dig(inputs, "domain", "body", "max")
    box_lo, box_hi = _dig(inputs, "domain", "box", "min"), _dig(inputs, "domain", "box", "max")
    want_lo = ([lo[0] - dist["upstream"] * D, lo[1] - dist["lateral"] * D, lo[2] - dist["vertical"] * D]
               if _vec3(lo) else None)
    want_hi = ([hi[0] + dist["downstream"] * D, hi[1] + dist["lateral"] * D, hi[2] + dist["vertical"] * D]
               if _vec3(hi) else None)

    def vec_close(a, b):
        return _vec3(a) and _vec3(b) and all(_close(x, y) for x, y in zip(a, b))

    geo = re.search(r"General\.NumThreads\s*=\s*(\d+)\s*;", geo_text or "")
    wake = _dig(plan_, "wake") or {}
    checks = {
        "threads": plan_.get("threads") == GMSH_THREADS,
        "script_threads": bool(geo) and int(geo.group(1)) == GMSH_THREADS,
        "case_mesh": (all(_close(cm.get(k), s_[k]) for k in ("surfaceSize", "minSize", "farSize", "growthRate",
                                                              "curvatureElements"))
                      and _close(_dig(cm, "wake", "size"), s_["wake.size"])),
        "case_domain": all(_close(cd.get(k), v) for k, v in dist.items()),
        "reference_length": _close(L, CHORD_L),
        "largest_extent": _close(D, SPAN_D),
        "wall_size": _close(plan_.get("wallSize"), wall),
        "far_size": _close(plan_.get("farSize"), far),
        "growth_rate": _close(plan_.get("growthRate"), growth),
        "dist_min": _close(plan_.get("distMin"), dist_min),
        "dist_max": _close(plan_.get("distMax"), dist_max),
        "wake": (wake.get("enabled") is True and _close(wake.get("size"), s_["wake.size"] * L)
                 and _close(wake.get("thickness"), 1.5 * L)),
        "box": (vec_close(box_lo, want_lo) and vec_close(box_hi, want_hi)
                and vec_close(_dig(plan_, "box", "min"), box_lo) and vec_close(_dig(plan_, "box", "max"), box_hi)),
    }
    values = {"threads": plan_.get("threads"), "script_threads": int(geo.group(1)) if geo else None,
              "referenceLength": plan_.get("referenceLength"), "largestExtent": _dig(inputs, "domain", "body", "largestExtent"),
              "wallSize": plan_.get("wallSize"), "farSize": plan_.get("farSize"), "growthRate": plan_.get("growthRate"),
              "distMin": plan_.get("distMin"), "distMax": plan_.get("distMax")}
    return checks, values


def make_mesh(m, min_free):
    rec = mesh_record(m["name"])
    if rec:
        return rec
    out = EVIDENCE / "meshes" / m["name"]
    if out.exists():
        raise RuntimeError(f"{out} exists without mesh.json: an earlier copy did not finish; look at it before "
                           "anything is deleted (evidence is never overwritten)")
    may_start(min_free)
    wing = stage_wing()
    step = f"mesh-{m['name']}"
    case = make_case(m, "inviscid", "default", CAP_INVISCID)   # `case default` runs aerotrace.sh, which stages first
    before = staged_hashes()
    differs = core_differs(before)
    if differs:
        not_started(step, differs)
    work = TEMP / "meshes" / m["name"]
    if work.exists():   # left by a run of this tool that was killed before it could set its folder aside
        set_aside(work, step, "found at the start of a new attempt: an earlier attempt never reached its evidence")
    earlier = abandoned_for(step)
    work.mkdir(parents=True)
    (work / "case.json").write_text(json.dumps(case, indent=2) + "\n")
    say(f"mesh {m['name']}: {m['level']}, f {m['f']}, {m['preset']} (started)")
    started, t0 = stamp(), time.time()
    rc = run_cli([CLI, "mesh", "run", wing, "--case", work / "case.json", "--dir", work / "mesh"],
                 work / "mesh-run.json", work / "mesh-run.log")
    seconds = round(time.time() - t0, 1)
    after = staged_hashes()
    doc, why = engine_outcome("mesh", rc, (work / "mesh-run.json").read_text(errors="replace"))
    if why is None:
        why = core_changed(before, after)
    checks = values = None
    if why is None:   # the CLI's exit is Gmsh's own verdict; was it the mesh the plan asks for?
        try:
            inputs = json.loads((work / "mesh" / "mesh-inputs.json").read_text())
        except (OSError, ValueError):
            inputs = {}
        geo_file = work / "mesh" / "domain.geo"
        checks, values = mesh_inputs_checks(inputs, geo_file.read_text(errors="replace") if geo_file.exists() else "", m)
        if not all(checks.values()):
            why = ("the mesher's own record (mesh-inputs.json, domain.geo) disagrees with the plan on "
                   + ", ".join(k for k, v in checks.items() if not v) + f" (recorded {values})")
    if why:
        refuse(work, step, why)
    mesh = work / "mesh" / "mesh.su2"
    report = doc.get("report") if isinstance(doc.get("report"), dict) else {}
    wall = _dig(report, "wall", "relativeDifference")
    wall = wall if isinstance(wall, (int, float)) and not isinstance(wall, bool) else None
    # 4.1's failed mesh: Gmsh failed or the core judged the mesh unusable (exit 3), or its wall encloses a volume more
    # than 2 % off the surface's, which the core judged unusable when 4.1 was registered and calls "poor" since D-037
    # (results on it "indicative"): another body than the wing, so not a sample of the mesh study (item 16 (f))
    failed_because = ("the CLI's exit 3 (Gmsh failed, logged errors, or the mesh is unusable)" if rc != 0 else
                      "no mesh.su2" if not mesh.exists() else
                      f"its wall encloses {abs(100 * wall):.2f} % {'less' if wall < 0 else 'more'} volume than the "
                      "surface given to the mesher (more than 2 %)"
                      if wall is not None and abs(wall) > WALL_VOLUME_TOLERANCE else None)
    failed = failed_because is not None
    rec = {"name": m["name"], "study": m["study"], "level": m["level"], "f": m["f"], "preset": m["preset"],
           "sizes": mesh_settings(m), "domain": {k: v * m["f"] for k, v in DEFAULT_DOMAIN.items()},
           "exit": rc, "engine_exit": doc.get("exit"), "engine_signal": doc.get("signal"), "failed": failed,
           "seconds": seconds, "started": started, "finished": stamp(), "threads": values["threads"],
           "mesh_inputs_checks": checks, "binaries_before": before, "binaries_after": after,
           "wing_sha256": sha256(wing), "report_cells": report.get("cells"), "report_verdict": report.get("verdict"),
           "report_issues": [i.get("code") for i in report.get("issues") or [] if isinstance(i, dict)],
           "wall_relative_difference": wall, "failed_because": failed_because, "abandoned_attempts": earlier}
    if rc == 0 and mesh.exists():
        rec["header"] = P13.mesh_header(mesh)
        rec["cells"] = rec["header"].get("NELEM")
        rec["sha256"] = sha256(mesh)
    rec["files"] = copy_verified(work, MESH_FILES, out)
    (out / "mesh.json").write_text(json.dumps(rec, indent=2) + "\n")
    say(f"mesh {m['name']}: exit {rc} in {seconds} s, {rec.get('cells')} cells, verdict {rec['report_verdict']}"
        + (f" (FAILED: {failed_because}; counted as a failure, never made again)" if failed else ""))
    if failed:
        remove_work(work, True, TEMP)
    return rec


def staged_mesh(rec):
    """mesh.su2 and mesh-inputs.json in the temp folder, each verified against the evidence's SHA-256 (copied back
    from the T7 when the working folder was cleaned). `solve run` in auto reference mode refuses a mesh without its
    mesh-inputs.json beside it (run.cpp, read_mesh_record)."""
    folder = TEMP / "meshes" / rec["name"] / "mesh"
    want = {"mesh.su2": rec["sha256"], "mesh-inputs.json": rec["files"]["mesh-inputs.json"]}
    folder.mkdir(parents=True, exist_ok=True)
    for name, digest in want.items():
        path = folder / name
        if path.exists() and sha256(path) == digest:
            continue
        tmp = folder / (name + ".part")
        shutil.copy2(EVIDENCE / "meshes" / rec["name"] / name, tmp)
        if sha256(tmp) != digest:
            raise RuntimeError(f"restaged {name} of mesh {rec['name']} does not verify")
        tmp.replace(path)
    return folder / "mesh.su2"


# ----------------------------------------------------------------------------------------------------------- runs
def run_record(name):
    p = EVIDENCE / "runs" / name / "run.json"
    return json.loads(p.read_text()) if p.exists() else None


def solve(r, m, mrec, attempt, min_free):
    name = r["name"] if attempt == 1 else r["name"] + "-r2"
    cap = r["cap"] * (1 if attempt == 1 else 2)
    rec = run_record(name)
    if rec:
        return rec
    out = EVIDENCE / "runs" / name
    if out.exists():
        raise RuntimeError(f"{out} exists without run.json: look at it before anything is deleted")
    may_start(min_free)
    wing = stage_wing()
    step = f"run-{name}"
    case = make_case(m, r["physics"], r["limiter"], cap)   # `case default` runs aerotrace.sh, which stages first
    before = staged_hashes()
    differs = core_differs(before)
    if differs:
        not_started(step, differs)
    mesh = staged_mesh(mrec)    # after the check: a step not started leaves no copy on the internal disk
    work = TEMP / "runs" / name
    if work.exists():   # left by a run of this tool that was killed before it could set its folder aside
        set_aside(work, step, "found at the start of a new attempt: an earlier attempt never reached its evidence")
    earlier = abandoned_for(step)
    work.mkdir(parents=True)
    (work / "case.json").write_text(json.dumps(case, indent=2) + "\n")
    rundir = work / "run"
    say(f"run {name}: {r['physics']}, limiter {r['limiter']}, cap {cap}, on {mrec['name']} ({mrec['cells']} cells)")
    started, t0 = stamp(), time.time()
    rc = run_cli([CLI, "solve", "run", "--case", work / "case.json", "--mesh", mesh, "--dir", rundir, "--geometry", wing],
                 work / "solve-run.json", work / "solve-run.log")
    seconds = round(time.time() - t0, 1)
    doc, why = engine_outcome("solve", rc, (work / "solve-run.json").read_text(errors="replace"))
    log = (rundir / "solver.log").read_text(errors="replace") if (rundir / "solver.log").exists() else ""
    if why is None and SU2_INTERRUPT in log:   # section 10 item 14, note of 2026-12-15
        why = (f'solver.log has "{SU2_INTERRUPT}": a SIGTERM reached SU2 from outside the CLI. SU2 catches it, saves '
               "its files and exits 0 (COutput.cpp), so the CLI saw a normal end, but the run is not SU2's own verdict")
    if why:
        refuse(work, step, why)
    rundir.mkdir(exist_ok=True)
    for n in ("solve-run.json", "solve-run.log", "case.json"):
        shutil.copy2(work / n, rundir / n)
    snap_path = rundir / "case.snapshot.json"
    st = sh([CLI, "solve", "status", rundir, "--case", snap_path if snap_path.exists() else work / "case.json"])
    (rundir / "status.json").write_text(st.stdout or st.stderr)
    after = staged_hashes()
    try:
        status_doc = json.loads(st.stdout)
    except ValueError:
        status_doc = None
    core_state = status_doc.get("state") if isinstance(status_doc, dict) else None
    if st.returncode != 0 or not isinstance(core_state, str):
        why = (f"`solve status` exited {st.returncode} without the core's verdict on stdout"
               + (f" (stderr: {st.stderr.strip()[:300]})" if st.stderr.strip() else ""))
    else:
        why = core_changed(before, after)
    if why:
        refuse(work, step, why)
    hist, history_error = [], None
    if (rundir / "history.csv").exists():
        try:
            hist = P13.read_history(rundir / "history.csv")
        except (ValueError, IndexError) as e:
            history_error = f"{type(e).__name__}: {e}"
    # A row that does not parse (P13's reader skips a short one) is SU2's own verdict only when SU2 did not end
    # normally (its crash in mid-write): recorded so, it counts as not converged. After SU2's normal end it would
    # record 0 rows and skip 4.1's rerun for good, so a person looks first.
    if history_error and "Exit Success (SU2_CFD)" in log:
        refuse(work, step, f"SU2 ended normally, but a row of its history.csv does not parse ({history_error})")
    rec = {"name": name, "plan_name": r["name"], "attempt": attempt, "mesh": mrec["name"], "mesh_sha256": mrec["sha256"],
           "mesh_sha256_used": sha256(mesh), "physics": r["physics"], "limiter": r["limiter"], "cap": cap,
           "target": TARGET, "study": r["study"], "level": m["level"], "f": m["f"], "exit": rc,
           "engine_exit": doc.get("exit"), "engine_signal": doc.get("signal"),
           "seconds": seconds, "started": started, "finished": stamp(), "rows": len(hist),
           "history_error": history_error, "relrms_p": residual_summary(hist),
           "su2_exit_success": "Exit Success (SU2_CFD)" in log,
           "su2_target_reached": "All convergence criteria satisfied" in log, "core_state": core_state,
           "binaries_before": before, "binaries_after": after, "wing_sha256": sha256(wing),
           "abandoned_attempts": earlier}
    if snap_path.exists():
        rec["snapshot_checks"] = check_snapshot(json.loads(snap_path.read_text()), m, r["physics"], r["limiter"], cap)
    rec["files"] = copy_verified(rundir, RUN_FILES, out)
    (out / "run.json").write_text(json.dumps(rec, indent=2) + "\n")
    lowest = rec["relrms_p"]["lowest"]
    say(f"run {name}: exit {rc} in {seconds} s, {len(hist)} rows, SU2 target "
        f"{'reached' if rec['su2_target_reached'] else 'not reached'}, core {core_state}, lowest relrms[P] "
        + (f"{lowest:.3f} (row {rec['relrms_p']['lowest_row']})" if lowest is not None else "-"))
    remove_work(work, True, TEMP)
    return rec


def residual_summary(hist):
    """SU2's relrms[P] in a run's history, for section 10 item 15's look at the residual's floor (rows are history rows,
    counted from 0, one per iteration): the last value, the lowest and its row, and the first row at the target."""
    rel = [(k, h.get("relrms[P]")) for k, h in enumerate(hist)]
    fin = [(k, x) for k, x in rel if isinstance(x, float) and math.isfinite(x)]
    low = min(fin, key=lambda t: t[1]) if fin else None
    last = rel[-1][1] if rel else None
    return {"last": last if isinstance(last, float) and math.isfinite(last) else None,
            "lowest": low[1] if low else None, "lowest_row": low[0] if low else None,
            "first_row_at_target": next((k for k, x in fin if x <= -TARGET), None)}


def needs_rerun(rec, r):
    """4.1 as written: a run SU2 took to its cap (every iteration done, SU2's normal exit) without meeting its target
    is run once more from scratch on the same mesh with the cap doubled, whatever the core's verdict (a "diverged" by
    the core's residual-rise rule included). Not a `none` run (4.4: it counts as "limiter needed"), not a run SU2
    stopped before its cap (a crash or SU2's own divergence stop), never a run SU2 ended at its target (a rerun on the
    same mesh would only repeat it), and never a rerun."""
    return (r["rerun"] and rec["attempt"] == 1 and rec["su2_exit_success"] and not rec["su2_target_reached"]
            and rec["rows"] >= rec["cap"])


def pauses(r):
    """The runs that wait for a person when they reach their cap without SU2's target: the default-limiter inviscid runs
    (the mesh and far-field studies' own). The RANS runs are expected to miss 10 orders (V-5) and are rerun at once; a
    `none` run is not rerun at all."""
    return r["physics"] == "inviscid" and r["limiter"] == "default"


def pause_at_cap_here(rec, r):
    """Halts before a rerun 4.1 asks for (section 10 item 15): a person looks at the first attempt's history first."""
    res = rec.get("relrms_p") or {}
    floor = ""
    if res.get("lowest") is not None:
        last = f"{res['last']:.3f}" if res.get("last") is not None else "-"
        floor = f"; relrms[P]: lowest {res['lowest']:.3f} at row {res['lowest_row']}, last {last}"
    msg = (f"{rec['name']} reached its cap ({rec['rows']} rows) without SU2's target{floor}; its rerun at cap "
           f"{2 * r['cap']} waits for a person: look at its history (the residual's floor, section 10 item 15), then "
           f"`p14_wing.py run {r['name']}` makes the rerun, or `all --no-pause-at-cap` lets every rerun go on")
    halt(msg)
    raise Stop(msg)


def chain(m, runs, min_free, pause_at_cap=True):
    """One mesh and every run on it, in plan order; the mesh's working folder is deleted after the last run. With
    `pause_at_cap`, a default-limiter inviscid run that reaches its cap without SU2's target is not rerun here: the
    batch halts so that a person looks at it first (a rerun costs twice its cap); `run NAME` makes that rerun."""
    mrec = make_mesh(m, min_free)
    if mrec["failed"]:
        return
    for r in runs:
        rec = solve(r, m, mrec, 1, min_free)
        if needs_rerun(rec, r):
            if pause_at_cap and pauses(r) and not run_record(r["name"] + "-r2"):
                pause_at_cap_here(rec, r)
            solve(r, m, mrec, 2, min_free)
    work = TEMP / "meshes" / m["name"]
    if work.exists():
        remove_work(work, (EVIDENCE / "meshes" / m["name"] / "mesh.su2").exists()
                    and sha256(EVIDENCE / "meshes" / m["name"] / "mesh.su2") == mrec["sha256"], TEMP)


def missing_runs(runs):
    """Planned runs without evidence (on a mesh that did not fail), and reruns 4.1 asks for that have none yet."""
    out = []
    for r in runs:
        if (mesh_record(r["mesh"]) or {}).get("failed"):
            continue
        rec = run_record(r["name"])
        if not rec:
            out.append(r["name"])
        elif needs_rerun(rec, r) and not run_record(r["name"] + "-r2"):
            out.append(r["name"] + "-r2")
    return out


@contextlib.contextmanager
def locked():
    """One p14_wing.py command that meshes or solves at a time (`all`, `mesh`, `run`); a lock left by a process
    that no longer exists is taken over."""
    TEMP.mkdir(parents=True, exist_ok=True)
    reset_halt()
    lock = TEMP / "p14-wing.lock"
    fd = None
    for _ in range(2):
        try:
            fd = os.open(lock, os.O_CREAT | os.O_EXCL | os.O_WRONLY)
            break
        except FileExistsError:
            text = lock.read_text().strip() if lock.exists() else ""
            pid = int(text) if text.isdigit() else 0
            if pid > 0:
                try:
                    os.kill(pid, 0)
                    sys.exit(f"p14-wing: another meshing or solving p14_wing.py command is running (pid {pid}); "
                             f"if it is not, delete {lock}")
                except ProcessLookupError:
                    pass
                except PermissionError:
                    sys.exit(f"p14-wing: the lock {lock} names pid {pid}, which exists; if it is not p14_wing.py, "
                             "delete the lock")
            say(f"took over a stale lock (pid {pid or 'unknown'})")
            lock.unlink()
    if fd is None:
        sys.exit(f"p14-wing: could not take the lock {lock}")
    os.write(fd, str(os.getpid()).encode())
    os.close(fd)
    try:
        yield
    finally:
        if lock.exists():
            lock.unlink()


def supervise(jobs, workers):
    """Runs the jobs ({name: (function, args)}) on a pool of `workers` threads. Ctrl-C (or SIGTERM) in the main thread
    halts: nothing new starts, queued jobs are cancelled and the steps in flight are waited for (the terminal's SIGINT
    reaches their CLIs as well, which stop their engines and exit 130: such a step writes nothing). The caller's lock is
    held until every worker has ended, whatever is pressed meanwhile. Returns (the distinct problems, interrupted)."""
    pool = concurrent.futures.ThreadPoolExecutor(max_workers=workers)
    futures = {}
    interrupted = False
    try:
        for name, (fn, args) in jobs.items():
            futures[pool.submit(fn, *args)] = name
        concurrent.futures.wait(list(futures))
    except KeyboardInterrupt:
        interrupted = True
        halt("interrupted (Ctrl-C or SIGTERM): no step starts; the steps in flight are waited for")
    while True:
        try:
            pool.shutdown(wait=True, cancel_futures=HALT.is_set())
            break
        except KeyboardInterrupt:
            interrupted = True
            halt("interrupted")
            say("still waiting for the steps in flight: killing a CLI or an engine would lose its step")
    problems, seen = [], set()
    for fut, name in futures.items():
        if fut.cancelled():
            continue
        e = fut.exception()
        if e is None or (isinstance(e, Stop) and not e.cause):
            continue
        msg = str(e) if isinstance(e, Stop) else f"{name}: {type(e).__name__}: {e}"
        if msg not in seen:
            seen.add(msg)
            problems.append(msg)
    return problems, interrupted


def run_all(workers, min_free, pause_at_cap=True):
    meshes, runs = plan()
    stage_wing()
    by_mesh = {m["name"]: [r for r in runs if r["mesh"] == m["name"]] for m in meshes}
    jobs = {m["name"]: (chain, (m, by_mesh[m["name"]], min_free, pause_at_cap)) for m in meshes}
    problems, interrupted = supervise(jobs, workers)
    for p in problems:
        say("NOT DONE", p)
    if stop_requested():
        say("all: stopped:", stop_reason())
    missing = missing_runs(runs)
    say(f"all: {len(missing)} planned runs or reruns without evidence" + (f": {missing}" if missing else ""))
    return 130 if interrupted else (1 if problems or missing else 0)


def run_one(cmd, name, min_free):
    """`mesh NAME` or `run NAME` under the same supervision as `all` (Ctrl-C halts and waits for the step)."""
    problems, interrupted = supervise({f"{cmd} {name}": (one, (cmd, name, min_free))}, 1)
    for p in problems:
        say("NOT DONE", p)
    return 130 if interrupted else (1 if problems else 0)


def clean_abandoned():
    """Deletes what `refuse` and `set_aside` left in TEMP/abandoned (attempts that never reached their evidence)."""
    d = abandoned_dir()
    items = sorted(p for p in d.iterdir() if p.is_dir()) if d.exists() else []
    if not items:
        say(f"nothing abandoned in {d}")
        return 0
    for p in items:
        if TEMP.resolve() not in p.resolve().parents:
            say(f"kept {p} (not under {TEMP})")
            continue
        why = (p / "why.txt").read_text().strip()[:300] if (p / "why.txt").exists() else ""
        say(f"deleting {p} ({folder_gb(p):.2f} GB): {why}")
        shutil.rmtree(p)
    return 0


def status():
    meshes, runs = plan()
    for m in meshes:
        rec = mesh_record(m["name"])
        line = f"{m['name']:8s} {m['level']:9s} f {m['f']:<6} "
        line += ("FAILED" if rec and rec["failed"] else f"{rec['cells']} cells" if rec else "no evidence")
        for r in runs:
            if r["mesh"] == m["name"]:
                rr = run_record(r["name"])
                rr2 = run_record(r["name"] + "-r2")
                line += f" | {r['name']}: " + (f"{rr['core_state']}/{'target' if rr['su2_target_reached'] else 'no target'}"
                                               if rr else "-")
                if rr2:
                    line += f" (r2: {rr2['core_state']}/{'target' if rr2['su2_target_reached'] else 'no target'})"
                elif rr and needs_rerun(rr, r):
                    line += " (rerun due)"
        print(line)
    missing = missing_runs(runs)
    print(f"{len(missing)} planned runs or reruns without evidence" + (f": {' '.join(missing)}" if missing else ""))
    size = folder_gb(TEMP)
    print(f"temp folder {TEMP}: {size:.2f} GB; free there {free_gb(TEMP):.1f} GB"
          + ("; STOP file present" if stop_requested() else ""))
    d = abandoned_dir()
    ab = sorted(p.name for p in d.iterdir()) if d.exists() else []
    if ab:
        print(f"{len(ab)} abandoned attempts in {d} ({folder_gb(d):.2f} GB; their why.txt says why): "
              + " ".join(ab) + "; `p14_wing.py clean-abandoned` deletes them")


# ----------------------------------------------------------------------------------------------------- statistics
def mean_s(v):
    n = len(v)
    if n == 0:
        return None, None
    mu = sum(v) / n
    s = math.sqrt(sum((x - mu) ** 2 for x in v) / (n - 1)) if n > 1 else None
    return mu, s


def _betacf(a, b, x):
    """Continued fraction of the incomplete beta function (modified Lentz)."""
    tiny, qab, qap, qam = 1e-300, a + b, a + 1.0, a - 1.0
    c, d = 1.0, 1.0 - qab * x / qap
    d = 1.0 / (d if abs(d) > tiny else tiny)
    h = d
    for m in range(1, 300):
        m2 = 2 * m
        aa = m * (b - m) * x / ((qam + m2) * (a + m2))
        d = 1.0 + aa * d
        d = 1.0 / (d if abs(d) > tiny else tiny)
        c = 1.0 + aa / c
        c = c if abs(c) > tiny else tiny
        h *= d * c
        aa = -(a + m) * (qab + m) * x / ((a + m2) * (qap + m2))
        d = 1.0 + aa * d
        d = 1.0 / (d if abs(d) > tiny else tiny)
        c = 1.0 + aa / c
        c = c if abs(c) > tiny else tiny
        delta = d * c
        h *= delta
        if abs(delta - 1.0) < 1e-15:
            break
    return h


def betai(a, b, x):
    if x <= 0.0:
        return 0.0
    if x >= 1.0:
        return 1.0
    lbt = math.lgamma(a + b) - math.lgamma(a) - math.lgamma(b) + a * math.log(x) + b * math.log(1.0 - x)
    if x < (a + 1.0) / (a + b + 2.0):
        return math.exp(lbt) * _betacf(a, b, x) / a
    return 1.0 - math.exp(lbt) * _betacf(b, a, 1.0 - x) / b


def t_cdf(t, dof):
    x = dof / (dof + t * t)
    tail = 0.5 * betai(dof / 2.0, 0.5, x)
    return 1.0 - tail if t > 0 else tail


def t_quantile(p, dof):
    lo, hi = 0.0, 1e4
    for _ in range(200):
        mid = 0.5 * (lo + hi)
        if t_cdf(mid, dof) < p:
            lo = mid
        else:
            hi = mid
    return 0.5 * (lo + hi)


def celik(h, phi):
    """Celik et al. 2008 for three grids, h[0] < h[1] < h[2] (fine to coarse), phi in the same order:
    observed order by fixed-point iteration, extrapolated value, approximate and extrapolated errors, fine-grid GCI."""
    h1, h2, h3 = h
    p1, p2, p3 = phi
    r21, r32 = h2 / h1, h3 / h2
    e21, e32 = p2 - p1, p3 - p2
    out = {"r21": r21, "r32": r32, "eps21": e21, "eps32": e32}
    if e21 == 0 or e32 == 0:
        out["note"] = "a difference is zero"
        return out
    s = 1.0 if e32 / e21 > 0 else -1.0
    out["oscillatory"] = s < 0
    lnr = abs(math.log(abs(e32 / e21)))
    p = lnr / math.log(r21)
    converged = False
    for _ in range(1000):
        num, den = r21 ** p - s, r32 ** p - s
        if num <= 0 or den <= 0:
            break
        q = math.log(num / den)
        new = abs(math.log(abs(e32 / e21)) + q) / math.log(r21)
        if abs(new - p) < 1e-12:
            p, converged = new, True
            break
        p = new
    out["p"], out["p_converged"] = p, converged
    rp = r21 ** p
    out["extrapolated"] = (rp * p1 - p2) / (rp - 1.0)
    out["e_a21"] = abs((p1 - p2) / p1)
    out["e_ext21"] = abs((out["extrapolated"] - p1) / out["extrapolated"])
    out["gci_fine21"] = 1.25 * out["e_a21"] / (rp - 1.0)
    return out


def wls_line(x, y, se):
    """Weighted least squares y = a + b x with weights 1/se^2 (the standard errors taken as known):
    a, b, their covariance and the chi-square of the fit."""
    w = [1.0 / s ** 2 for s in se]
    sw = sum(w)
    sx = sum(wi * xi for wi, xi in zip(w, x))
    sxx = sum(wi * xi * xi for wi, xi in zip(w, x))
    sy = sum(wi * yi for wi, yi in zip(w, y))
    sxy = sum(wi * xi * yi for wi, xi, yi in zip(w, x, y))
    det = sw * sxx - sx * sx
    a = (sxx * sy - sx * sxy) / det
    b = (sw * sxy - sx * sy) / det
    var_a, var_b, cov = sxx / det, sw / det, -sx / det
    chi2 = sum(wi * (yi - a - b * xi) ** 2 for wi, xi, yi in zip(w, x, y))
    return {"a": a, "b": b, "se_a": math.sqrt(var_a), "se_b": math.sqrt(var_b), "cov_ab": cov, "chi2": chi2,
            "dof_fit": len(x) - 2}


# -------------------------------------------------------------------------------------------- one run's measures
def vtu_point_data(path, names):
    xy, cells, fields = P13.read_vtu(path)
    return {n: fields[n] for n in names if n in fields}, len(xy)


def percentile(sorted_v, q):
    if not sorted_v:
        return None
    k = (len(sorted_v) - 1) * q
    i = int(math.floor(k))
    j = min(i + 1, len(sorted_v) - 1)
    return sorted_v[i] + (sorted_v[j] - sorted_v[i]) * (k - i)


def bernoulli(run_dir):
    """4.5: Cp + |V/V_inf|^2 over the volume nodes (5th and 95th percentiles, share above 1.05); the wall nodes'
    largest |V/V_inf| against sqrt(1 - Cp_min). SU2's velocity is V/V_inf here (INC_NONDIM INITIAL_VALUES, V-3);
    the scale is checked from the nodes' median speed and recorded."""
    f, n = vtu_point_data(run_dir / "flow.vtu", ("Pressure_Coefficient", "Velocity"))
    cp, _ = f["Pressure_Coefficient"]
    v, nv = f["Velocity"]
    speeds = [math.sqrt(sum(v[nv * i + j] ** 2 for j in range(nv))) for i in range(n)]
    med = sorted(speeds)[n // 2]
    scale = SPEED if med > 5.0 else 1.0
    cpt = sorted(cp[i] + (speeds[i] / scale) ** 2 for i in range(n))
    out = {"volume_nodes": n, "velocity_scale": scale, "median_speed": med / scale,
           "cpt_p05": percentile(cpt, 0.05), "cpt_p95": percentile(cpt, 0.95),
           "share_above_1.05": sum(1 for c in cpt if c > 1.05) / n, "cpt_min": cpt[0], "cpt_max": cpt[-1]}
    w, nw = vtu_point_data(run_dir / "surface_flow.vtu", ("Pressure_Coefficient", "Velocity", "Y_Plus"))
    wcp, _ = w["Pressure_Coefficient"]
    wv, wnv = w["Velocity"]
    wspeed = [math.sqrt(sum(wv[wnv * i + j] ** 2 for j in range(wnv))) / scale for i in range(nw)]
    cp_min = min(wcp)
    out.update({"wall_nodes": nw, "wall_max_speed": max(wspeed), "wall_cp_min": cp_min,
                "bernoulli_max_speed": math.sqrt(1.0 - cp_min) if cp_min < 1.0 else None})
    if "Y_Plus" in w:
        yp, _ = w["Y_Plus"]
        out["y_plus_mean"] = sum(yp) / len(yp)
        out["y_plus_max"] = max(yp)
    return out


def converged(rec, hist):
    """4.1 literally: SU2 reached its target and the core's verdict is "converged". Section 10's reading (section 9
    item 10's, for the plate): SU2 ended at its target (its log) with relrms[P] <= -10 on one of the last two rows;
    the core's verdict is shown, not used. Before D-036 it read only the last row; since then it reads the row before
    when SU2 stopped at its target and relrms[P] rose at most 0.1 orders in the last iteration, and it still adds its
    own CL/CD and divergence tests, so the two can differ (section 10, note of 2026-12-14)."""
    literal = rec["su2_target_reached"] and rec["core_state"] == "converged"
    last_two = [h.get("relrms[P]", float("nan")) for h in hist[-2:]]
    reading = rec["su2_target_reached"] and any(x <= -TARGET for x in last_two)
    finite = bool(hist) and all(math.isfinite(x) for x in hist[-1].values())
    return literal, reading and finite, last_two


def literal_difference(ev, run_dir):
    """Why the literal 4.1 test (SU2's target and the core's "converged") classifies a run differently from section
    10's reading, from the core's own status.json, SU2's log and its history. A report line only, never a rule. The
    causes are those the note of 2026-12-14 lists; the CL/CD one is expected on runs that reach the target in 100 to
    200 rows, where the core's 100-row window still holds the start-up transient (note of 2026-12-15)."""
    try:
        st = json.loads((run_dir / "status.json").read_text())
    except (OSError, ValueError):
        st = None
    st = st if isinstance(st, dict) else {}
    log = (run_dir / "solver.log").read_text(errors="replace") if (run_dir / "solver.log").exists() else ""
    state, rise = ev["core_state"], ev.get("relrms_rise_last")
    change = st.get("coefficientChange") if isinstance(st.get("coefficientChange"), dict) else {}
    drop = st.get("residualDrop")
    if not ev["converged"]:
        cause, detail = "reading", ("the core says converged, the reading does not (relrms[P] above the target on "
                                    "both last rows, or a last row that is not finite)")
    elif SU2_INTERRUPT in log:
        cause, detail = "interrupt", f'solver.log has "{SU2_INTERRUPT}": the core then judges the last row only'
    elif state == "diverged":
        cause, detail = "divergence", "the core's divergence rules (a 3-order rise, or a value that is not finite)"
    elif state == "failed":
        cause, detail = "error", "SU2's error block after its convergence sentence"
    elif state == "maxIterations":
        residual_met = ((isinstance(drop, (int, float)) and not isinstance(drop, bool) and drop >= TARGET)
                        or (rise is not None and rise <= STOP_ROW_ALLOWANCE + 1e-12))
        if not residual_met and rise is not None:
            cause, detail = "rise", (f"relrms[P] rose {rise:.3f} orders in the last iteration, more than D-036's "
                                     f"{STOP_ROW_ALLOWANCE}")
        elif change.get("judged"):
            cause, detail = "cl_cd_test", (f"the core's CL/CD test: CL changed by {fmt(change.get('cl'), 3)} and CD by "
                                           f"{fmt(change.get('cd'), 3)} over its last {change.get('window')} rows")
        else:
            cause, detail = "other", "maxIterations, and status.json does not say why"
    else:
        cause, detail = "other", f"the core's verdict is {state}"
    return {"cause": cause, "detail": detail, "core_message": st.get("message")}


def evaluate(run_dir):
    rec = json.loads((run_dir / "run.json").read_text())
    mrec = mesh_record(rec["mesh"])
    hist, history_error = [], None
    if (run_dir / "history.csv").exists():
        try:
            hist = P13.read_history(run_dir / "history.csv")
        except (ValueError, IndexError) as e:   # unreadable: the run counts as not converged
            history_error = f"{type(e).__name__}: {e}"
    literal, reading, last_two = converged(rec, hist) if hist else (False, False, [])
    rise = (last_two[1] - last_two[0]) if len(last_two) == 2 and all(math.isfinite(x) for x in last_two) else None
    out = {"history_error": history_error, "name": rec["name"], "plan_name": rec["plan_name"], "attempt": rec["attempt"], "mesh": rec["mesh"],
           "study": rec["study"], "level": rec["level"], "f": rec["f"], "physics": rec["physics"],
           "limiter": rec["limiter"], "cap": rec["cap"], "rows": rec["rows"], "seconds": rec["seconds"],
           "cells": mrec["cells"] if mrec else None, "core_state": rec["core_state"],
           "su2_target_reached": rec["su2_target_reached"], "relrms_last_two": last_two, "relrms_rise_last": rise,
           "converged_literal": literal, "converged": reading,
           "snapshot_ok": all(rec.get("snapshot_checks", {"missing": False}).values()),
           "binaries_unchanged": rec["binaries_before"] == rec["binaries_after"]}
    if literal != reading:
        out["differs_because"] = literal_difference(out, run_dir)
    if hist:
        last = hist[-1]
        out.update({"CL": last.get("CL"), "CD": last.get("CD"), "CMy": last.get("CMy")})
        n = max(1, len(hist) // 3)
        out["p13_n_third"] = P13.p13_criterion(hist, n=n)
        # counted converged by SU2's target while the coefficients may not have settled (the reading checks only the
        # residual; 10 orders make this unlikely, not impossible): flagged in the report, never used by a rule
        out["unsettled"] = bool(reading and not out["p13_n_third"].get("pass"))
    # A file SU2 left unreadable (a crash while writing) is recorded as such; it never stops the report.
    if (run_dir / "flow.vtu").exists() and (run_dir / "surface_flow.vtu").exists():
        try:
            out["bernoulli"] = bernoulli(run_dir)
        except (ValueError, KeyError, IndexError, AttributeError, struct.error, OverflowError) as e:
            out["bernoulli_error"] = f"{type(e).__name__}: {e}"
    if rec["physics"] != "inviscid" and (run_dir / "forces_breakdown.dat").exists():
        try:
            out["breakdown"] = P13.read_breakdown(run_dir / "forces_breakdown.dat")
        except (ValueError, KeyError, IndexError) as e:
            out["breakdown_error"] = f"{type(e).__name__}: {e}"
    return out


# ------------------------------------------------------------------------------------------------------- report
def level_stats(rows, measures=("CL", "CD", "CMy")):
    """Per level: N, mean, sample s, s relative to |mean|, the values. 4.1: a level with fewer than 2 converged runs
    has no mean (its one value is listed)."""
    out = {}
    for q in measures:
        vals = [r[q] for r in rows]
        mu, s = mean_s(vals) if len(vals) >= 2 else (None, None)
        out[q] = {"n": len(vals), "mean": mu, "s": s, "s_rel": (s / abs(mu)) if (s is not None and mu) else None,
                  "values": vals}
    cells = [r["cells"] for r in rows if r["cells"]]
    out["cells_mean"] = sum(cells) / len(cells) if cells else None
    out["runs"] = [r["name"] for r in rows]
    return out


def mesh_study(chosen):
    """4.2 from the converged default-limiter inviscid runs of D, B, H and F (one per mesh: the rerun if there was one)."""
    levels = {}
    for _, level, _, _ in LEVELS:
        rows = [r for r in chosen if r["study"] == "mesh" and r["level"] == level]
        levels[level] = level_stats(rows)
    out = {"levels": levels, "pooled": {}, "richardson": {}}
    for q in ("CL", "CD", "CMy"):
        ok = [lv for lv in levels if levels[lv][q]["n"] >= 2 and levels[lv][q]["mean"]]
        dof = sum(levels[lv][q]["n"] - 1 for lv in ok)
        if dof < 1:
            out["pooled"][q] = {"note": "fewer than 2 converged runs on every level: no pooled scatter"}
            continue
        s_rel = math.sqrt(sum((levels[lv][q]["n"] - 1) * levels[lv][q]["s_rel"] ** 2 for lv in ok) / dof)
        t = t_quantile(0.975, dof)
        hw = {lv: t * s_rel * abs(levels[lv][q]["mean"]) / math.sqrt(levels[lv][q]["n"]) for lv in ok}
        # Shown beside the rule's relative figures, never used by a rule (section 10): the absolute pooled s, because a
        # relative s is ill-conditioned for a mean near zero (CMy about the quarter chord, V-1: -0.018 to -0.002).
        s_abs = math.sqrt(sum((levels[lv][q]["n"] - 1) * levels[lv][q]["s"] ** 2 for lv in ok) / dof)
        hw_abs = {lv: t * s_abs / math.sqrt(levels[lv][q]["n"]) for lv in ok}
        pooled = {"s_rel": s_rel, "dof": dof, "t": t, "half_width": hw, "levels_used": ok,
                  "s_abs_shown_only": s_abs, "half_width_abs_shown_only": hw_abs,
                  "mean_within_s": [lv for lv in ok if abs(levels[lv][q]["mean"]) < levels[lv][q]["s"]]}
        if "Fine" in ok:
            pooled["vs_fine"] = {lv: {"difference": levels[lv][q]["mean"] - levels["Fine"][q]["mean"],
                                      "relative": levels[lv][q]["mean"] / levels["Fine"][q]["mean"] - 1.0,
                                      "half_width": hw[lv], "half_width_fine": hw["Fine"]}
                                 for lv in ok if lv != "Fine"}
        out["pooled"][q] = pooled
        rich = {"gate": None}
        if all(lv in ok for lv in ("Balanced", "High", "Fine")) and all(levels[lv]["cells_mean"]
                                                                       for lv in ("Balanced", "High", "Fine")):
            phi = [levels[lv][q]["mean"] for lv in ("Fine", "High", "Balanced")]
            h = [levels[lv]["cells_mean"] ** (-1.0 / 3.0) for lv in ("Fine", "High", "Balanced")]
            d21, d32 = abs(phi[1] - phi[0]), abs(phi[2] - phi[1])
            c21 = math.sqrt(hw["High"] ** 2 + hw["Fine"] ** 2)
            c32 = math.sqrt(hw["Balanced"] ** 2 + hw["High"] ** 2)
            rich["differences"] = {"High-Fine": d21, "Balanced-High": d32, "combined_hw_HF": c21, "combined_hw_BH": c32}
            rich["gate"] = d21 > c21 and d32 > c32
            if rich["gate"]:
                rich["celik"] = celik(h, phi)
            else:
                rich["outcome"] = "not mesh-independent beyond the mesher's scatter" if d21 <= c21 or d32 <= c32 \
                    else None
        else:
            rich["outcome"] = "Balanced, High or Fine has fewer than 2 converged runs: no Richardson"
        out["richardson"][q] = rich
    return out


def farfield_study(chosen, balanced):
    """4.3: CL's means at f = 0.125, 0.25, 0.5 and 1 (f = 1 is 4.2's Balanced level); CL = a + b f^-2 by weighted
    least squares on f = 0.25, 0.5 and 1 with their standard errors; f = 0.125 reported only."""
    out = {"f": {}}
    for f, _ in FARFIELD:
        rows = [r for r in chosen if r["study"] == "farfield" and abs(r["f"] - f) < 1e-12]
        out["f"][str(f)] = level_stats(rows)
    out["f"]["1.0"] = balanced
    means = {}
    for key, st in out["f"].items():
        q = st["CL"]
        if q["n"] >= 2:
            means[float(key)] = (q["mean"], q["s"] / math.sqrt(q["n"]), q["n"])
    fit_f = [0.25, 0.5, 1.0]
    if all(f in means for f in fit_f) and all(means[f][1] > 0 for f in fit_f):
        x = [f ** -2 for f in fit_f]
        y = [means[f][0] for f in fit_f]
        se = [means[f][1] for f in fit_f]
        fit = wls_line(x, y, se)
        dof_se = sum(means[f][2] - 1 for f in fit_f)
        t = t_quantile(0.975, dof_se)
        fit.update({"error_at_f1": fit["b"], "relative_error_at_f1": fit["b"] / fit["a"],
                    "interval95_t": [fit["b"] - t * fit["se_b"], fit["b"] + t * fit["se_b"]], "t": t, "t_dof": dof_se,
                    "interval95_z": [fit["b"] - 1.959964 * fit["se_b"], fit["b"] + 1.959964 * fit["se_b"]]})
        out["fit"] = fit
        # beside it: every level weighted by the pooled s of the three levels. A level's own s comes from N = 5 runs
        # and is itself uncertain by about 35 % (1 / sqrt(2 (N - 1))), so the conclusion should not hinge on it.
        s_pool = math.sqrt(sum((means[f][2] - 1) * means[f][1] ** 2 * means[f][2] for f in fit_f) / dof_se)
        fp = wls_line(x, y, [s_pool / math.sqrt(means[f][2]) for f in fit_f])
        fp.update({"s_pooled": s_pool, "relative_error_at_f1": fp["b"] / fp["a"], "t": t, "t_dof": dof_se,
                   "interval95_t": [fp["b"] - t * fp["se_b"], fp["b"] + t * fp["se_b"]]})
        out["fit_pooled_s"] = fp
        out["fit_agree"] = {"b_same_sign": fit["b"] * fp["b"] > 0,
                            "interval_excludes_zero": [not (v["interval95_t"][0] <= 0.0 <= v["interval95_t"][1])
                                                       for v in (fit, fp)]}
        d1 = means[0.25][0] - means[0.5][0]
        d2 = means[0.5][0] - means[1.0][0]
        c1 = 2 * math.sqrt(means[0.25][1] ** 2 + means[0.5][1] ** 2)
        c2 = 2 * math.sqrt(means[0.5][1] ** 2 + means[1.0][1] ** 2)
        pf = {"d_025_05": d1, "d_05_1": d2, "two_se_1": c1, "two_se_2": c2,
              "resolved": [abs(d1) > c1, abs(d2) > c2]}
        if all(pf["resolved"]) and d1 / d2 > 0:
            p = math.log(d1 / d2) / math.log(2.0)
            pf["p"] = p
            pf["reported"] = 1.0 <= p <= 3.0
        else:
            pf["reported"] = False
            pf["note"] = "below resolution" if not all(pf["resolved"]) else "the differences change sign"
        out["fitted_p"] = pf
    else:
        out["fit"] = {"note": "a mean at f = 0.25, 0.5 or 1 is missing (fewer than 2 converged runs): no fit"}
    return out


def limiter_study(evaluated, chosen, mesh):
    """4.4: Balanced meshes, default minus none on the same mesh; shown beside the mesh error (Balanced - Fine, 4.2)."""
    pairs, excluded = [], []
    for k in range(1, 6):
        d = next((r for r in chosen if r["study"] == "mesh" and r["mesh"] == f"B{k}"), None)
        n = next((r for r in evaluated if r["plan_name"] == f"B{k}-none"), None)
        if n is None:
            excluded.append({"mesh": f"B{k}", "why": "no `none` run"})
        elif not n["converged"]:
            excluded.append({"mesh": f"B{k}", "why": "limiter needed (the `none` run "
                             + ("diverged" if n["core_state"] == "diverged" else "missed its target") + ")"})
        elif d is None:
            excluded.append({"mesh": f"B{k}", "why": "the default run did not converge"})
        else:
            pairs.append({"mesh": f"B{k}", "dCL": d["CL"] - n["CL"], "dCD": d["CD"] - n["CD"],
                          "dCMy": d["CMy"] - n["CMy"]})
    out = {"pairs": pairs, "excluded": excluded}
    for q in ("dCL", "dCD", "dCMy"):
        mu, s = mean_s([p[q] for p in pairs])
        out[q] = {"n": len(pairs), "mean": mu, "s": s}
        vf = ((mesh["pooled"].get(q[1:]) or {}).get("vs_fine") or {}).get("Balanced")
        out[q]["mesh_error_balanced_minus_fine"] = vf["difference"] if vf else None
        out[q]["share_of_mesh_error"] = (mu / vf["difference"]) if (vf and mu is not None and vf["difference"]) else None
    return out


def context(levels):
    """4.6-4.7, context only, never a gate, as V-1 has it: Helmbold's CL 0.339 at 5 deg (aspect ratio 4) and the
    induced drag CL^2/(pi AR e) with e 0.97-1.0, from each level's mean CL (VALIDATION.md V-1)."""
    out = {"v1_helmbold_cl": 0.339, "aspect_ratio": SPAN_D ** 2 / (SPAN_D * CHORD_L), "levels": {}}
    for lv, s in levels.items():
        cl = s["CL"]["mean"]
        out["levels"][lv] = {"CL_mean": cl, "CD_mean": s["CD"]["mean"],
                             "induced_drag_e1": cl * cl / (math.pi * out["aspect_ratio"]) if cl is not None else None,
                             "induced_drag_e097": cl * cl / (math.pi * out["aspect_ratio"] * 0.97) if cl is not None
                             else None}
    return out


def binaries_summary():
    """Item 16 (e) in the report: the batch's staged core (binaries.json, else the one set every record shares) and
    every mesh and run whose staged binaries, before or after it, are not that core."""
    recs = []
    for kind, folder, record in (("mesh", "meshes", "mesh.json"), ("run", "runs", "run.json")):
        for p in sorted((EVIDENCE / folder).glob(f"*/{record}")):
            rec = json.loads(p.read_text())
            recs.append((f"{kind} {p.parent.name}", rec.get("binaries_before"), rec.get("binaries_after")))
    path = EVIDENCE / "binaries.json"
    if path.exists():
        ref, source = json.loads(path.read_text())["sha256"], "binaries.json"
    else:
        sets = {json.dumps(x, sort_keys=True) for _, b, a in recs for x in (b, a)}
        ref, source = (json.loads(sets.pop()), "the one set every record shares") if len(sets) == 1 else (None, None)
    differ = [n for n, b, a in recs if ref is None or b != ref or a != ref]
    return {"reference": ref, "source": source, "records": len(recs), "differ": differ}


def report():
    runs_dir = EVIDENCE / "runs"
    evaluated = [evaluate(d) for d in sorted(runs_dir.iterdir()) if (d / "run.json").exists()] if runs_dir.exists() else []
    meshes, plan_runs = plan()
    mrecs = {m["name"]: mesh_record(m["name"]) or {} for m in meshes}
    failed_meshes = [n for n, r in mrecs.items() if r.get("failed")]
    # one result per planned run: the rerun when there is one
    by_plan = {}
    for r in evaluated:
        if r["plan_name"] not in by_plan or r["attempt"] > by_plan[r["plan_name"]]["attempt"]:
            by_plan[r["plan_name"]] = r
    finals = list(by_plan.values())

    def studies(conv_key):
        chosen = [r for r in finals if r["physics"] == "inviscid" and r["limiter"] == "default" and r[conv_key]]
        ms = mesh_study(chosen)
        return {"mesh": ms, "farfield": farfield_study(chosen, ms["levels"]["Balanced"]),
                "limiter": limiter_study([dict(r, converged=r[conv_key]) for r in finals], chosen, ms)}

    main = studies("converged")
    differs = [r["name"] for r in finals if r["converged"] != r["converged_literal"]]
    causes = {}
    for r in finals:
        if r["converged"] != r["converged_literal"]:
            causes.setdefault(r["differs_because"]["cause"], []).append(r["name"])
    doc = {"specification": "Documentation/reports/validation-p14.md, sections 4 and 10", "written": stamp(),
           "planned_runs": len(plan_runs), "evaluated_runs": len(evaluated), "failed_meshes": failed_meshes,
           "failed_meshes_why": {n: mrecs[n].get("failed_because") for n in failed_meshes},
           "poor_meshes_used": {n: r.get("report_issues") for n, r in mrecs.items()
                                if not r.get("failed") and r.get("report_verdict") == "poor"},
           "binaries": binaries_summary(),
           "runs": evaluated, "studies": main, "classification_differs": differs,
           "classification_differs_by_cause": causes,
           "converged_but_unsettled": [r["name"] for r in finals if r["converged"] and r.get("unsettled")],
           "studies_literal": studies("converged_literal") if differs else None,
           "v5": [r for r in finals if r["physics"] == "ransSA"],
           "context": context(main["mesh"]["levels"])}
    for target in (EVIDENCE, PUB):
        target.mkdir(parents=True, exist_ok=True)
        (target / "wing-report.json").write_text(json.dumps(doc, indent=1, default=str) + "\n")
        write_markdown(doc, target / "wing-report.md")
    say(f"report: {len(evaluated)} runs evaluated of {len(plan_runs)} planned; written to {PUB}")
    return doc


def fmt(v, n=5):
    if v is None:
        return "—"
    if isinstance(v, float):
        return f"{v:.{n}g}"
    return str(v)


def studies_md(st, h="##", tag=""):
    """Sections 4.2-4.4 of one set of studies, as markdown lines."""
    md = []
    ms = st["mesh"]
    md += ["", f"{h} 4.2 Mesh study{tag} (converged inviscid runs, default limiter)", "",
           "| Level | N | cells (mean) | CL mean | CL s | CD mean | CD s | CMy mean | CMy s |", "|---|---|---|---|---|---|---|---|---|"]
    for lv, s in ms["levels"].items():
        md.append(f"| {lv} | {s['CL']['n']} | {fmt(s['cells_mean'], 7)} | {fmt(s['CL']['mean'], 6)} | {fmt(s['CL']['s'], 3)} | "
                  f"{fmt(s['CD']['mean'], 6)} | {fmt(s['CD']['s'], 3)} | {fmt(s['CMy']['mean'], 6)} | {fmt(s['CMy']['s'], 3)} |")
    for q in ("CL", "CD", "CMy"):
        p = ms["pooled"].get(q, {})
        md += ["", f"**{q}.** " + (p.get("note") or f"pooled relative s {fmt(p['s_rel'], 3)} ({p['dof']} dof, t {fmt(p['t'], 4)}); "
               "95 % half-widths " + ", ".join(f"{lv} {fmt(v, 3)}" for lv, v in p["half_width"].items()) + ". "
               f"Shown only (section 10): the absolute pooled s {fmt(p['s_abs_shown_only'], 3)}, half-widths "
               + ", ".join(f"{lv} {fmt(v, 3)}" for lv, v in p["half_width_abs_shown_only"].items()) + "."
               + (f" Mean inside its own s on {', '.join(p['mean_within_s'])}: the relative figures are ill-conditioned "
                  "there." if p.get("mean_within_s") else ""))]
        for lv, d in (p.get("vs_fine") or {}).items():
            md.append(f"- {lv} − Fine: {fmt(d['difference'], 4)} ({fmt(100 * d['relative'], 3)} %), half-widths "
                      f"{fmt(d['half_width'], 3)} and {fmt(d['half_width_fine'], 3)}")
        rich = ms["richardson"].get(q, {})
        if rich.get("celik"):
            c = rich["celik"]
            md.append(f"- Richardson (Celik et al. 2008): p {fmt(c.get('p'), 4)}, extrapolated {fmt(c.get('extrapolated'), 6)}, "
                      f"GCI fine {fmt(100 * c['gci_fine21'], 3) if 'gci_fine21' in c else '—'} %"
                      + (", oscillatory" if c.get("oscillatory") else "") + (f" ({c['note']})" if c.get("note") else ""))
        else:
            dd = rich.get("differences")
            md.append(f"- Richardson: {rich.get('outcome') or 'not computed'}"
                      + (f" (High − Fine {fmt(dd['High-Fine'], 3)} against {fmt(dd['combined_hw_HF'], 3)}, Balanced − High "
                         f"{fmt(dd['Balanced-High'], 3)} against {fmt(dd['combined_hw_BH'], 3)})" if dd else ""))
    ff = st["farfield"]
    md += ["", f"{h} 4.3 Far-field distance{tag} (CL)", "", "| f | N | CL mean | CL s | CD mean | CMy mean |",
           "|---|---|---|---|---|---|"]
    for key in sorted(ff["f"], key=float):
        s = ff["f"][key]
        md.append(f"| {key} | {s['CL']['n']} | {fmt(s['CL']['mean'], 6)} | {fmt(s['CL']['s'], 3)} | {fmt(s['CD']['mean'], 6)} | "
                  f"{fmt(s['CMy']['mean'], 6)} |")
    fit = ff.get("fit", {})
    if "b" in fit:
        md += ["", f"CL = a + b f^-2 (weighted, f = 0.25, 0.5, 1): a {fmt(fit['a'], 6)}, b {fmt(fit['b'], 4)} ± {fmt(fit['se_b'], 3)}; "
               f"the default domain's error b = {fmt(100 * fit['relative_error_at_f1'], 3)} % of a; 95 % interval "
               f"[{fmt(fit['interval95_t'][0], 3)}, {fmt(fit['interval95_t'][1], 3)}] (t, {fit['t_dof']} dof; z: "
               f"[{fmt(fit['interval95_z'][0], 3)}, {fmt(fit['interval95_z'][1], 3)}]); chi-square {fmt(fit['chi2'], 3)} (1 dof)."]
        fp = ff.get("fit_pooled_s")
        if fp:
            ag = ff["fit_agree"]
            md.append(f"Beside it, every level weighted by the pooled s ({fmt(fp['s_pooled'], 3)}; a level's own s comes "
                      f"from N = 5 runs and is itself about 35 % uncertain): a {fmt(fp['a'], 6)}, b {fmt(fp['b'], 4)} ± "
                      f"{fmt(fp['se_b'], 3)}, the default domain's error {fmt(100 * fp['relative_error_at_f1'], 3)} %, 95 % "
                      f"interval [{fmt(fp['interval95_t'][0], 3)}, {fmt(fp['interval95_t'][1], 3)}]; b has the same sign: "
                      f"{ag['b_same_sign']}; the interval excludes 0: {ag['interval_excludes_zero'][0]} (per-level s), "
                      f"{ag['interval_excludes_zero'][1]} (pooled s).")
        pf = ff["fitted_p"]
        md.append("Fitted p: " + (f"{fmt(pf['p'], 3)}" if pf.get("reported") else
                                  f"not reported ({pf.get('note') or 'outside [1, 3]: ' + fmt(pf.get('p'), 3)})") + ".")
    else:
        md += ["", fit.get("note", "no fit")]
    lim = st["limiter"]
    md += ["", f"{h} 4.4 The limiter default on the wing{tag} (Balanced meshes, default − none)", "",
           f"Pairs: {len(lim['pairs'])}; ΔCL mean {fmt(lim['dCL']['mean'], 4)} (s {fmt(lim['dCL']['s'], 3)}), ΔCD mean "
           f"{fmt(lim['dCD']['mean'], 4)} (s {fmt(lim['dCD']['s'], 3)}), ΔCMy mean {fmt(lim['dCMy']['mean'], 4)}.", "",
           "Beside the mesh error (Balanced − Fine, 4.2): "
           + "; ".join(f"{q[1:]} {fmt(lim[q]['mesh_error_balanced_minus_fine'], 4)} (the limiter's share "
                       + (f"{fmt(100 * lim[q]['share_of_mesh_error'], 3)} %" if lim[q]['share_of_mesh_error'] is not None
                          else "—") + ")" for q in ("dCL", "dCD", "dCMy")) + "."]
    md += [f"- {e['mesh']}: {e['why']}" for e in lim["excluded"]]
    return md


def write_markdown(doc, path):
    md = ["# P14 Part B — the 3-D wing through the app's path (report)", "",
          "Written by `Validation/tools/p14_wing.py report` from SU2's own files and the core's verdicts; the rules are "
          "`Documentation/reports/validation-p14.md` section 4, registered before any run, with the readings of section "
          "10 (also before any wing run). Converged = SU2 ended at its target with relrms[P] <= -10 on one of the last "
          "two history rows (section 10); the literal 4.1 test (the core's verdict as well) is shown beside it, and P13's "
          "criterion with n = a third of the rows (4.1).", "",
          f"Runs evaluated: {doc['evaluated_runs']} (planned {doc['planned_runs']}); failed meshes: "
          f"{doc['failed_meshes'] or 'none'}; runs classified differently by the literal test: "
          f"{doc['classification_differs'] or 'none'}; runs counted converged by SU2's target while P13's criterion "
          f"with n = rows/3 fails (the coefficients may not have settled): {doc['converged_but_unsettled'] or 'none'}.",
          ""]
    if doc["failed_meshes"]:
        md.append("Failed meshes (4.1; section 10 item 16 (f)): " + "; ".join(
            f"{n}: {doc['failed_meshes_why'].get(n) or 'no reason recorded'}" for n in doc["failed_meshes"]) + ".")
    if doc["poor_meshes_used"]:
        md.append("Meshes the core judged poor, used (cell quality is part of the mesh error the study measures): "
                  + "; ".join(f"{n} ({', '.join(c or '?' for c in codes or []) or 'no issue code'})"
                              for n, codes in doc["poor_meshes_used"].items()) + ".")
    bn = doc["binaries"]
    md.append("Staged core (section 10 item 16 (e)): " + (
        "no reference (no binaries.json, and the records do not share one set)" if bn["reference"] is None else
        ", ".join(f"{k} {str(v)[:12]}…" for k, v in sorted(bn["reference"].items())) + f" ({bn['source']})")
        + (f"; every one of the {bn['records']} meshes and runs used it." if not bn["differ"] else
           f"; NOT used by: {', '.join(bn['differ'])}."))
    if doc["classification_differs"]:
        md += ["", "Why the literal test differs (from the core's status.json and SU2's history; never a rule):", ""]
        md += [f"- {r['name']}: {r['differs_because']['detail']}" for r in doc["runs"]
               if r["name"] in doc["classification_differs"]]
    md += ["", "## Runs", "",
          "| Run | Mesh | Level | f | Physics | Limiter | Cells | Rows | s | SU2 target | Core | Converged | literal | P13 n=rows/3 "
          "| CL | CD | CMy |",
          "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"]
    for r in doc["runs"]:
        p13 = r.get("p13_n_third") or {}
        md.append(f"| {r['name']} | {r['mesh']} | {r['level']} | {r['f']} | {r['physics']} | {r['limiter']} | "
                  f"{r['cells']} | {r['rows']} | {r['seconds']} | {r['su2_target_reached']} | {r['core_state']} | "
                  f"{r['converged']} | {r['converged_literal']} | {p13.get('pass', '—')} | {fmt(r.get('CL'), 6)} | "
                  f"{fmt(r.get('CD'), 6)} | {fmt(r.get('CMy'), 6)} |")
    md += studies_md(doc["studies"])
    md += ["", "## 4.5 Bernoulli (V-3's open check; meaningful for the inviscid runs)", "",
           "| Run | Level | Cp + \\|V\\|² p5 | p95 | share > 1.05 | wall max \\|V\\| | sqrt(1 − Cp_min) |", "|---|---|---|---|---|---|---|"]
    for r in doc["runs"]:
        b = r.get("bernoulli")
        if b:
            md.append(f"| {r['name']} | {r['level']} | {fmt(b['cpt_p05'], 4)} | {fmt(b['cpt_p95'], 4)} | "
                      f"{fmt(b['share_above_1.05'], 3)} | {fmt(b['wall_max_speed'], 4)} | {fmt(b['bernoulli_max_speed'], 4)} |")
    md += ["", "## 4.6 V-5, minimal (ransSA on tetrahedra, no prism layers)", "",
           "| Run | Converged | literal | Core | Rows | CL | CD | CD pressure | CD friction | y+ mean | y+ max |",
           "|---|---|---|---|---|---|---|---|---|---|---|"]
    for r in doc["v5"]:
        bd = r.get("breakdown", {}).get("CD", {})
        b = r.get("bernoulli", {})
        md.append(f"| {r['name']} | {r['converged']} | {r['converged_literal']} | {r['core_state']} | {r['rows']} | "
                  f"{fmt(r.get('CL'), 5)} | {fmt(r.get('CD'), 5)} | {fmt(bd.get('pressure'), 5)} | "
                  f"{fmt(bd.get('friction'), 5)} | {fmt(b.get('y_plus_mean'), 4)} | {fmt(b.get('y_plus_max'), 4)} |")
    cx = doc["context"]
    md += ["", "## Context only, never a gate (4.6, 4.7)", "",
           f"V-1's Helmbold CL {cx['v1_helmbold_cl']} at 5° (aspect ratio {fmt(cx['aspect_ratio'], 3)}); the induced drag "
           "CL²/(π AR e) from each level's mean CL, e 1.0 and 0.97 (as V-1 has it), beside the inviscid mean CD:", "",
           "| Level | CL mean | CD mean | CL²/(π AR) | CL²/(π AR 0.97) |", "|---|---|---|---|---|"]
    md += [f"| {lv} | {fmt(c['CL_mean'], 6)} | {fmt(c['CD_mean'], 5)} | {fmt(c['induced_drag_e1'], 5)} | "
           f"{fmt(c['induced_drag_e097'], 5)} |" for lv, c in cx["levels"].items()]
    md += ["", "V-5's turbulent flat-plate friction estimate is not computed here: section 4.6 wants each formula with a "
           "source fetched before use, so it is part of the write-up."]
    if doc.get("studies_literal"):
        md += ["", "## The studies under the literal 4.1 test (the core's verdict as well)", "",
               f"Runs classified differently: {', '.join(doc['classification_differs'])}."]
        md += studies_md(doc["studies_literal"], "###", " (literal 4.1)")
    path.write_text("\n".join(md) + "\n")


# ------------------------------------------------------------------------------------------------------- selftest
def write_vtu(path, n_points, pdata):
    """A minimal VTU in SU2's layout (appended raw, UInt64 headers) with vertex cells, for the selftest only."""
    blocks, off, decl = [], 0, []

    def add(fmt_, vals):
        nonlocal off
        body = struct.pack("<%d%s" % (len(vals), fmt_), *vals)
        blob = struct.pack("<Q", len(body)) + body
        blocks.append(blob)
        start, off = off, off + len(blob)
        return start

    pts = add("f", [0.0] * (3 * n_points))
    conn = add("i", list(range(n_points)))
    offs = add("i", list(range(1, n_points + 1)))
    types = add("B", [1] * n_points)
    for name, (nc, vals) in pdata.items():
        decl.append(f'<DataArray type="Float32" Name="{name}" NumberOfComponents= "{nc}" offset="{add("f", vals)}" format="appended"/>')
    head = ['<VTKFile type="UnstructuredGrid" version="1.0" byte_order="LittleEndian" header_type="UInt64">',
            "<UnstructuredGrid>", f'<Piece NumberOfPoints="{n_points}" NumberOfCells="{n_points}">', "<Points>",
            f'<DataArray type="Float32" Name="" NumberOfComponents= "3" offset="{pts}" format="appended"/>', "</Points>",
            "<Cells>", f'<DataArray type="Int32" Name="connectivity" NumberOfComponents= "1" offset="{conn}" format="appended"/>',
            f'<DataArray type="Int32" Name="offsets" NumberOfComponents= "1" offset="{offs}" format="appended"/>',
            f'<DataArray type="UInt8" Name="types" NumberOfComponents= "1" offset="{types}" format="appended"/>', "</Cells>",
            "<PointData>", *decl, "</PointData>", "</Piece>", "</UnstructuredGrid>", '<AppendedData encoding="raw">', "_"]
    Path(path).write_bytes("\n".join(head).encode() + b"".join(blocks) + b"\n</AppendedData>\n</VTKFile>\n")


def selftest(scratch):
    global EVIDENCE, PUB, TEMP, STAGE
    scratch = Path(scratch)
    if scratch.exists() and any(scratch.iterdir()):
        sys.exit(f"{scratch} is not empty")
    fails = []

    def check(cond, what):
        print(("ok   " if cond else "FAIL ") + what)
        if not cond:
            fails.append(what)

    # distributions and procedures against published values
    for dof, want in ((1, 12.7062), (4, 2.7764), (12, 2.1788), (30, 2.0423)):
        check(abs(t_quantile(0.975, dof) - want) < 5e-4, f"t(0.975, {dof}) = {t_quantile(0.975, dof):.4f} ({want})")
    c = celik([1.0, 1.5, 2.0], [6.063, 5.972, 5.863])   # Celik et al. 2008, Table 1 (r21 1.5, r32 1.333)
    check(abs(c["p"] - 1.53) < 0.01 and abs(c["extrapolated"] - 6.1685) < 1e-3 and abs(c["gci_fine21"] - 0.022) < 5e-4,
          f"Celik's example: p {c['p']:.3f} (1.53), extrapolated {c['extrapolated']:.4f} (6.1685), GCI {c['gci_fine21']:.4f} (2.2 %)")
    fit = wls_line([16.0, 4.0, 1.0], [0.3 + 0.002 * 16, 0.3 + 0.002 * 4, 0.302], [1e-3, 1e-3, 1e-3])
    check(abs(fit["b"] - 0.002) < 1e-12 and abs(fit["a"] - 0.3) < 1e-12 and fit["chi2"] < 1e-20, "WLS recovers a line exactly")
    check(abs(far_size(0.25) - 1.25) < 1e-12 and abs(far_size(0.125) - 0.625) < 1e-12 and far_size(0.5) == 2.5,
          "far-field sizes 2.5, 1.25, 0.625 (4.3)")
    meshes, runs = plan()
    check(len(meshes) == 31 and len(runs) == 38, f"plan: {len(meshes)} meshes, {len(runs)} runs (31, 38)")
    check(abs(SIZES["fine"]["surfaceSize"] - 0.00707) < 1e-5 and abs(SIZES["fine"]["minSize"] - 0.00177) < 1e-5
          and abs(SIZES["fine"]["wake.size"] - 0.0424) < 1e-4, "Fine is High over sqrt 2 (4.2's figures)")

    # fabricated evidence: CL per level known, the scatter known, the far field b f^-2 known, the limiter's offset known
    EVIDENCE, PUB = scratch / "evidence", scratch / "pub"
    true = {"Draft": 0.294, "Balanced": 0.3040, "High": 0.3080, "Fine": 0.3100}
    dev = [-0.004, -0.002, 0.0, 0.002, 0.004]
    cells = {"Draft": 91000, "Balanced": 300000, "High": 850000, "Fine": 2400000}
    b_far = 0.0004

    def fake_run(name, plan_name, mesh, level, f, study, physics, limiter, cl, target=True, core="converged", rows=1500,
                 attempt=1, sa=False, drift=0.0):
        mdir = EVIDENCE / "meshes" / mesh
        if not (mdir / "mesh.json").exists():
            mdir.mkdir(parents=True)
            (mdir / "mesh.json").write_text(json.dumps({"name": mesh, "failed": False, "cells": cells[level],
                                                        "sha256": "x"}))
        d = EVIDENCE / "runs" / name
        d.mkdir(parents=True)
        cd, cmy = -0.012 + 0.01 * (cl - 0.3), -0.02 - 0.1 * (cl - 0.3)
        lines = ['"Inner_Iter","relrms[P]","CL","CD","CMy"']
        for k in range(rows):
            rel = -10.5 * (k + 1) / rows if target else -8.0 * (k + 1) / rows
            lines.append(f"{k},{rel:.10g},{cl + drift * k / rows:.10g},{cd:.10g},{cmy:.10g}")
        (d / "history.csv").write_text("\n".join(lines) + "\n")
        n = 50
        vel = []
        cps = []
        for i in range(n):
            u = 1.0 + 0.01 * math.sin(i)
            vel += [u, 0.0, 0.0]
            cps.append(1.0 - u * u + (0.08 if i == 0 else 0.0))
        write_vtu(d / "flow.vtu", n, {"Pressure_Coefficient": (1, cps), "Velocity": (3, vel)})
        wv = [0.9, 0.0, 0.0] * 10
        wcp = [-1.25] + [0.1] * 9
        pdata = {"Pressure_Coefficient": (1, wcp), "Velocity": (3, wv)}
        if sa:
            pdata["Y_Plus"] = (1, [2.0 * (i + 1) for i in range(10)])
            (d / "forces_breakdown.dat").write_text(
                f"Total CL:       {cl:.6f} | Pressure (  100%):    {cl:.6f} | Friction (    0%):    0.000000 | Momentum (    0%):    0.000000\n"
                f"Total CD:       0.020000 | Pressure (   40%):    0.008000 | Friction (   60%):    0.012000 | Momentum (    0%):    0.000000\n")
        write_vtu(d / "surface_flow.vtu", 10, pdata)
        (d / "run.json").write_text(json.dumps({"name": name, "plan_name": plan_name, "attempt": attempt, "mesh": mesh,
                                                "physics": physics, "limiter": limiter, "cap": 3000, "study": study,
                                                "level": level, "f": f, "rows": rows, "seconds": 1.0,
                                                "su2_exit_success": True, "su2_target_reached": target,
                                                "core_state": core, "binaries_before": {}, "binaries_after": {}}))

    for tag, level, _, n in LEVELS:
        for k in range(1, n + 1):
            cl = true[level] + dev[k - 1] * (1 if n == 5 else 1)
            if n == 3:
                cl = true[level] + (-0.002, 0.0, 0.002)[k - 1]
            core = "maxIterations" if (tag, k) == ("D", 2) else "converged"   # the core differs (section 10's note)
            fake_run(f"{tag}{k}-inv", f"{tag}{k}-inv", f"{tag}{k}", level, 1.0, "mesh", "inviscid", "default", cl, core=core)
    for f, tag in FARFIELD:
        for k in range(1, 6):
            fake_run(f"{tag}-{k}-inv", f"{tag}-{k}-inv", f"{tag}-{k}", "Balanced", f, "farfield", "inviscid", "default",
                     true["Balanced"] + b_far * (f ** -2 - 1.0) + dev[k - 1])
    for k in range(1, 6):
        if k == 5:
            fake_run("B5-none", "B5-none", "B5", "Balanced", 1.0, "limiter", "inviscid", "none", 0.31, target=False,
                     core="maxIterations")
        else:
            fake_run(f"B{k}-none", f"B{k}-none", f"B{k}", "Balanced", 1.0, "limiter", "inviscid", "none",
                     true["Balanced"] + dev[k - 1] - 0.0015)
    fake_run("D1-sa", "D1-sa", "D1", "Draft", 1.0, "v5", "ransSA", "default", 0.27, target=False, core="maxIterations", sa=True)
    fake_run("D1-sa-r2", "D1-sa", "D1", "Draft", 1.0, "v5", "ransSA", "default", 0.271, target=False, core="maxIterations",
             sa=True, attempt=2)
    fake_run("B1-sa", "B1-sa", "B1", "Balanced", 1.0, "v5", "ransSA", "default", 0.28, sa=True, drift=0.01)
    doc = report()
    ms = doc["studies"]["mesh"]
    for lv in true:
        check(abs(ms["levels"][lv]["CL"]["mean"] - true[lv]) < 1e-9, f"{lv} CL mean {ms['levels'][lv]['CL']['mean']:.6f}")
    check(ms["levels"]["Draft"]["CL"]["n"] == 5, "the run the core calls maxIterations (D2) counts under section 10's reading")
    check(doc["classification_differs"] == ["D2-inv"], f"and is listed as classified differently: {doc['classification_differs']}")
    check(doc["studies_literal"]["mesh"]["levels"]["Draft"]["CL"]["n"] == 4, "the literal test drops it")
    p = ms["pooled"]["CL"]
    s5 = math.sqrt(sum(x * x for x in dev) / 4)
    want = math.sqrt((4 * (s5 / 0.294) ** 2 + 4 * (s5 / 0.304) ** 2 + 2 * (0.002 / 0.308) ** 2 + 2 * (0.002 / 0.31) ** 2) / 12)
    check(abs(p["s_rel"] - want) < 1e-9 and p["dof"] == 12, f"pooled relative s {p['s_rel']:.6g} ({want:.6g}), 12 dof")
    check(abs(p["half_width"]["Fine"] - p["t"] * want * 0.31 / math.sqrt(3)) < 1e-9, "Fine's half-width t s |mean| / sqrt 3")
    rich = ms["richardson"]["CL"]
    check(rich["gate"] is False and rich["outcome"].startswith("not mesh-independent"),
          f"differences inside the half-widths give 'not mesh-independent': {rich.get('differences')}")
    check(doc["converged_but_unsettled"] == ["B1-sa"],
          f"a run counted converged by SU2's target whose CL still drifts is flagged: {doc['converged_but_unsettled']}")
    ff = doc["studies"]["farfield"]
    fp = ff["fit_pooled_s"]
    check(abs(fp["b"] - b_far) < 1e-9 and fp["s_pooled"] > 0 and ff["fit_agree"]["b_same_sign"],
          f"the far-field fit with the pooled s as every weight: b {fp['b']:.6g} ({b_far}), s {fp['s_pooled']:.4g}")
    # the pooled s from the three levels' own: s_f = se_f sqrt(N_f), (N_f - 1) weights
    want_s = math.sqrt(sum(4 * ff["f"][k]["CL"]["s"] ** 2 for k in ("0.25", "0.5", "1.0")) / 12)
    check(abs(fp["s_pooled"] - want_s) < 1e-12, f"pooled s {fp['s_pooled']:.6g} = sqrt(sum (N-1) s^2 / sum (N-1)) ({want_s:.6g})")
    check(abs(ff["fit"]["b"] - b_far) < 1e-9, f"far-field b {ff['fit']['b']:.6g} ({b_far})")
    check(abs(ff["fit"]["a"] - (true["Balanced"] - b_far)) < 1e-9, "far-field a = CL at infinite distance")
    lim = doc["studies"]["limiter"]
    check(len(lim["pairs"]) == 4 and abs(lim["dCL"]["mean"] - 0.0015) < 1e-9,
          f"limiter: 4 pairs, ΔCL {lim['dCL']['mean']:.6g} (0.0015)")
    check(any(e["mesh"] == "B5" and "limiter needed" in e["why"] for e in lim["excluded"]), "B5's none run: limiter needed")
    b = next(r for r in doc["runs"] if r["name"] == "D1-inv")["bernoulli"]
    check(abs(b["share_above_1.05"] - 1 / 50) < 1e-12 and abs(b["wall_max_speed"] - 0.9) < 1e-6
          and abs(b["bernoulli_max_speed"] - 1.5) < 1e-6 and b["velocity_scale"] == 1.0,
          f"Bernoulli measures: share {b['share_above_1.05']}, wall {b['wall_max_speed']:.4f}, sqrt(1-Cp_min) {b['bernoulli_max_speed']:.4f}")
    check(abs(b["cpt_p95"] - 1.0) < 1e-6, f"Cp + |V|^2 p95 {b['cpt_p95']:.6f} (1.0 off the one node)")
    v5 = {r["name"]: r for r in doc["v5"]}
    check(set(v5) == {"D1-sa-r2", "B1-sa"}, f"V-5 shows the rerun of D1-sa and B1-sa: {sorted(v5)}")
    check(abs(v5["B1-sa"]["breakdown"]["CD"]["friction"] - 0.012) < 1e-12 and abs(v5["B1-sa"]["bernoulli"]["y_plus_max"] - 20.0) < 1e-6,
          "V-5: CD's friction part and y+ read")
    check((PUB / "wing-report.md").exists() and (EVIDENCE / "wing-report.json").exists(), "report written to both folders")
    check(abs(p["s_abs_shown_only"] - math.sqrt((4 * s5 ** 2 * 2 + 2 * 0.002 ** 2 * 2) / 12)) < 1e-12,
          f"the absolute pooled s, shown only: {p['s_abs_shown_only']:.6g}")
    mesh_err = ms["pooled"]["CL"]["vs_fine"]["Balanced"]["difference"]
    check(abs(mesh_err - (0.304 - 0.31)) < 1e-9 and abs(lim["dCL"]["share_of_mesh_error"] - 0.0015 / mesh_err) < 1e-9,
          f"the limiter beside the mesh error: Balanced - Fine {mesh_err:.4f}, share {lim['dCL']['share_of_mesh_error']:.3f}")
    cx = doc["context"]["levels"]["Balanced"]
    check(abs(cx["induced_drag_e1"] - 0.304 ** 2 / (4 * math.pi)) < 1e-12, "context: CL^2/(pi AR) with AR 4")
    one = level_stats([{"CL": 0.3, "CD": 0.01, "CMy": -0.01, "cells": 1, "name": "x"}])
    check(one["CL"]["mean"] is None and one["CL"]["values"] == [0.3], "a level with one converged run has no mean (4.1)")
    check(missing_runs(runs) == [], f"every planned run has evidence and none is due a rerun: {missing_runs(runs)}")
    rj = EVIDENCE / "runs" / "F3-inv" / "run.json"
    rj.write_text(json.dumps(dict(json.loads(rj.read_text()), rows=3000, su2_target_reached=False,
                                  core_state="maxIterations")))
    check(missing_runs(runs) == ["F3-inv-r2"], f"a run at its cap without its target asks for its rerun: {missing_runs(runs)}")
    # the gates' other branches: a resolved mesh trend goes to Celik's procedure with h = cells^-1/3, fine to coarse;
    # a resolved far-field trend b f^-2 gives p = 2
    def row(level, cl, cells_, study="mesh", f=1.0):
        return {"study": study, "level": level, "f": f, "CL": cl, "CD": 0.008 * cl / 0.3, "CMy": -0.01 * cl / 0.3,
                "cells": cells_, "name": f"{level}-{cl}"}
    trend = {"Draft": 0.290, "Balanced": 0.300, "High": 0.306, "Fine": 0.309}
    rows_ = [row(lv, trend[lv] + e, cells[lv]) for lv in trend for e in (-1e-5, 0.0, 1e-5)]
    ms2 = mesh_study(rows_)
    want_h = [cells[lv] ** (-1.0 / 3.0) for lv in ("Fine", "High", "Balanced")]
    want_c = celik(want_h, [trend[lv] for lv in ("Fine", "High", "Balanced")])
    got_c = ms2["richardson"]["CL"].get("celik") or {}
    check(ms2["richardson"]["CL"]["gate"] is True and abs(got_c.get("p", 0) - want_c["p"]) < 1e-12
          and abs(got_c["extrapolated"] - want_c["extrapolated"]) < 1e-12,
          f"a resolved trend goes to Celik: p {got_c.get('p', float('nan')):.3f}, extrapolated "
          f"{got_c.get('extrapolated', float('nan')):.5f}")
    far_rows = [row("Balanced", 0.3036 + 0.0004 * f ** -2 + e, cells["Balanced"], "farfield", f)
                for f in (0.125, 0.25, 0.5) for e in (-1e-6, 0.0, 1e-6)]
    bal = level_stats([row("Balanced", 0.3036 + 0.0004 + e, cells["Balanced"]) for e in (-1e-6, 0.0, 1e-6)])
    ff2 = farfield_study(far_rows, bal)
    check(ff2["fitted_p"].get("reported") is True and abs(ff2["fitted_p"]["p"] - 2.0) < 1e-6
          and abs(ff2["fit"]["b"] - 0.0004) < 1e-9, f"a resolved far-field trend b f^-2 gives p {ff2['fitted_p'].get('p')}")
    # the Bernoulli measures on SU2's own files (a real 3-D INC_EULER run, the core's test data)
    real = scratch / "su2-tiny"
    real.mkdir()
    for name in ("flow.vtu", "surface_flow.vtu"):
        shutil.copy2(ROOT / "Source/Core/tests/data/su2-tiny" / name, real / name)
    rb = bernoulli(real)
    check(rb["volume_nodes"] == 1242 and rb["wall_nodes"] == 741 and rb["velocity_scale"] == 1.0
          and all(math.isfinite(rb[k]) for k in ("cpt_p05", "cpt_p95", "wall_max_speed", "bernoulli_max_speed")),
          f"SU2's own VTU: {rb['volume_nodes']} and {rb['wall_nodes']} nodes, V/V_inf (median {rb['median_speed']:.3f})")
    # the file-moving parts, on scratch folders: verified copies never overwrite, deletion only under the temp
    # folder and only when verified, a cleaned mesh restaged with its mesh-inputs.json, the lock
    TEMP = scratch / "temp"
    src = scratch / "copy-src"
    (src / "mesh").mkdir(parents=True)
    (src / "a.txt").write_text("a")
    (src / "mesh" / "b.txt").write_text("b")
    got = copy_verified(src, ["a.txt", "mesh/b.txt", "absent.txt"], scratch / "copy-dst")
    check(got == {"a.txt": sha256(src / "a.txt"), "b.txt": sha256(src / "mesh" / "b.txt")}
          and (scratch / "copy-dst" / "b.txt").read_text() == "b", "copies verified by SHA-256, absent files skipped")
    try:
        copy_verified(src, ["a.txt"], scratch / "copy-dst")
        check(False, "a second copy over evidence is refused")
    except RuntimeError:
        check(True, "a second copy over evidence is refused")
    outside = scratch / "outside"
    outside.mkdir()
    inside = TEMP / "runs" / "x"
    inside.mkdir(parents=True)
    check(not remove_work(outside, True, TEMP) and outside.exists(), "a folder outside the temp folder is never deleted")
    check(not remove_work(inside, False, TEMP) and inside.exists(), "an unverified working folder is kept")
    check(remove_work(inside, True, TEMP) and not inside.exists(), "a verified working folder under the temp folder goes")
    mev = EVIDENCE / "meshes" / "R1"
    mev.mkdir(parents=True)
    (mev / "mesh.su2").write_text("NDIME= 3\n")
    (mev / "mesh-inputs.json").write_text("{}\n")
    mrec_ = {"name": "R1", "sha256": sha256(mev / "mesh.su2"), "files": {"mesh-inputs.json": sha256(mev / "mesh-inputs.json")}}
    staged = staged_mesh(mrec_)
    check(staged == TEMP / "meshes" / "R1" / "mesh" / "mesh.su2" and (staged.parent / "mesh-inputs.json").exists()
          and sha256(staged) == mrec_["sha256"], "a cleaned mesh is restaged with its mesh-inputs.json, verified")
    (staged.parent / "mesh-inputs.json").write_text("changed\n")
    staged_mesh(mrec_)
    check((staged.parent / "mesh-inputs.json").read_text() == "{}\n", "a staged file that does not verify is replaced")
    (mev / "mesh.su2").write_text("NDIME= 2\n")
    staged.unlink()
    try:
        staged_mesh(mrec_)
        check(False, "evidence that changed is refused")
    except RuntimeError:
        check(True, "evidence that changed is refused")
    with locked():
        held = (TEMP / "p14-wing.lock").read_text() == str(os.getpid())
        try:
            with locked():
                pass
            check(False, "a second command is refused while the lock is held")
        except SystemExit:
            check(held, "a second command is refused while the lock is held")
    dead = subprocess.run([sys.executable, "-c", "import os; print(os.getpid())"], capture_output=True, text=True)
    (TEMP / "p14-wing.lock").write_text(dead.stdout.strip())
    with locked():
        check((TEMP / "p14-wing.lock").read_text() == str(os.getpid()), "a stale lock (its process gone) is taken over")
    check(not (TEMP / "p14-wing.lock").exists(), "the lock is released")
    # the exit code is the engine's verdict only on the CLI's allowlist (cli/internal.hpp)
    ok = json.dumps({"exit": 0, "signal": None, "report": {"cells": 5}})
    for kind, rc, text, result in (("mesh", 0, ok, True), ("mesh", 3, ok, True), ("mesh", 4, ok, False),
                                   ("mesh", 130, json.dumps({"stopped": True}), False), ("mesh", 1, "", False),
                                   ("mesh", 2, "", False), ("mesh", 126, "", False), ("mesh", 127, "", False),
                                   ("mesh", 0, "", False), ("mesh", 3, "not json", False),
                                   ("mesh", 3, json.dumps({"exit": None, "signal": 9}), False),
                                   ("mesh", 3, json.dumps({"exit": None, "signal": 15}), False),
                                   ("mesh", 3, json.dumps({"exit": None, "signal": 11}), True),
                                   ("mesh", 3, json.dumps({"exit": None, "signal": 6}), True),
                                   ("mesh", 3, json.dumps({"exit": 1, "signal": None, "stopped": True}), False),
                                   ("solve", 0, ok, True), ("solve", 3, ok, True), ("solve", 4, ok, True),
                                   ("solve", 130, json.dumps({"stopped": True}), False), ("solve", 1, "", False),
                                   ("solve", 2, "", False), ("solve", 127, "", False), ("solve", 5, ok, False),
                                   ("solve", 4, "[]", False)):
        got = engine_outcome(kind, rc, text)[1] is None
        check(got == result, f"{kind} exit {rc} {text[:34]!r}: {'a result' if result else 'not a result'}")
    check(cli_cmd(["x"], "R")[:3] == ["/bin/bash", "-c", CLI_WRAPPER] and CLI_WRAPPER.index("env.sh") < CLI_WRAPPER.index(
        "AEROTRACE_JOBS=4") < CLI_WRAPPER.index("exec"), "the wrapper sources env.sh, then pins AEROTRACE_JOBS=4, then execs")
    # the mesher's own record against the plan (hand-computed for D1: L 1, D 4, f 1, the wing x 0..1, y -2..2, z -0.06..0.06)
    rec_d1 = {"case": {"mesh": {"surfaceSize": 0.04, "minSize": 0.01, "farSize": 3.0, "growthRate": 1.3,
                                "curvatureElements": 12, "wake": {"size": 0.2}},
                       "domain": {"upstream": 5.0, "downstream": 10.0, "lateral": 5.0, "vertical": 5.0}},
              "domain": {"body": {"min": [0.0, -2.0, -0.06], "max": [1.0, 2.0, 0.06], "largestExtent": 4.0},
                         "box": {"min": [-20.0, -22.0, -20.06], "max": [41.0, 22.0, 20.06]},
                         "reference": {"length": 1.0}},
              "plan": {"referenceLength": 1.0, "wallSize": 0.04, "farSize": 3.0, "growthRate": 1.3,
                       "distMin": 0.04 * 2.0 / 3.0, "distMax": 0.04 * 2.0 / 3.0 + (3.0 - 0.04) / 0.3,
                       "box": {"min": [-20.0, -22.0, -20.06], "max": [41.0, 22.0, 20.06]},
                       "wake": {"enabled": True, "size": 0.2, "thickness": 1.5}, "threads": 4}}
    geo = "General.NumThreads = 4;\n"
    m_d1 = next(m for m in plan()[0] if m["name"] == "D1")
    chk, vals = mesh_inputs_checks(rec_d1, geo, m_d1)
    check(all(chk.values()), f"a faithful mesher record passes every check: {[k for k, v in chk.items() if not v]}")
    import copy
    for what, edit, bad in (("8 threads in the plan", lambda r, g: r["plan"].update(threads=8), "threads"),
                            ("8 threads in the script", lambda r, g: None, "script_threads"),
                            ("the wall size", lambda r, g: r["plan"].update(wallSize=0.03), "wall_size"),
                            ("the far-field size in the case", lambda r, g: r["case"]["mesh"].update(farSize=2.5), "case_mesh"),
                            ("a domain distance", lambda r, g: r["case"]["domain"].update(upstream=4.0), "case_domain"),
                            ("the box", lambda r, g: r["domain"]["box"]["min"].__setitem__(0, -19.0), "box"),
                            ("the wake size", lambda r, g: r["plan"]["wake"].update(size=0.1), "wake"),
                            ("the wing's extent", lambda r, g: r["domain"]["body"].update(largestExtent=3.0), "largest_extent"),
                            ("a missing plan", lambda r, g: r.pop("plan"), "threads")):
        r2 = copy.deepcopy(rec_d1)
        edit(r2, geo)
        g2 = "General.NumThreads = 8;\n" if what == "8 threads in the script" else geo
        chk2, _ = mesh_inputs_checks(r2, g2, m_d1)
        check(not chk2[bad], f"the mesher-record check catches {what}")
    check(mesh_inputs_checks({}, "", m_d1)[0]["threads"] is False, "an empty mesher record fails, without an exception")
    # needs_rerun (4.1 as written)
    base = {"attempt": 1, "su2_exit_success": True, "su2_target_reached": False, "rows": 3000, "cap": 3000,
            "core_state": "maxIterations"}
    check(needs_rerun(base, {"rerun": True}), "a run at its cap without its target is rerun")
    check(needs_rerun(dict(base, core_state="diverged"), {"rerun": True}),
          "so is one the core calls diverged (residual risen) that SU2 took to its cap")
    check(not needs_rerun(dict(base, su2_target_reached=True, rows=2100), {"rerun": True}),
          "a run SU2 ended at its target is never rerun (whatever the core's verdict)")
    check(not needs_rerun(base, {"rerun": False}), "a `none` run is never rerun (4.4)")
    check(not needs_rerun(dict(base, su2_exit_success=False, rows=812, core_state="diverged"), {"rerun": True}),
          "a run SU2 stopped before its cap is not rerun")
    check(not needs_rerun(dict(base, attempt=2), {"rerun": True}), "a rerun is not rerun")
    # section 10 item 15: the first attempt's floor, read from its history, in run.json and in the pause's message
    rs = residual_summary([{"relrms[P]": -3.0}, {"relrms[P]": -10.2}, {"relrms[P]": -10.4}, {"relrms[P]": -10.1}])
    check(rs == {"last": -10.1, "lowest": -10.4, "lowest_row": 2, "first_row_at_target": 1},
          f"relrms[P]'s last, lowest (its row) and first row at the target: {rs}")
    rs = residual_summary([{"relrms[P]": -5.0}, {"relrms[P]": float("nan")}])
    check(rs == {"last": None, "lowest": -5.0, "lowest_row": 0, "first_row_at_target": None},
          f"a last row that is not finite has no last value; the lowest is the finite one: {rs}")
    check(residual_summary([]) == {"last": None, "lowest": None, "lowest_row": None, "first_row_at_target": None},
          "an empty history has no floor")
    try:
        pause_at_cap_here({"name": "H1-inv", "rows": 3000,
                           "relrms_p": {"last": -9.1, "lowest": -9.3, "lowest_row": 2950, "first_row_at_target": None}},
                          {"name": "H1-inv", "cap": 3000})
        check(False, "a pause at the cap stops the step")
    except Stop as e:
        check(HALT.is_set() and "lowest -9.300 at row 2950, last -9.100" in str(e) and "rerun at cap 6000" in str(e)
              and "`p14_wing.py run H1-inv`" in str(e), f"a pause at the cap halts and names the floor: {e}")
    reset_halt()
    # section 10 item 16 (e): one staged core for the whole batch, recorded by the first step that starts
    EVIDENCE, STAGE = scratch / "evidence-core", scratch / "stage"
    why = core_differs(staged_hashes())
    check(why is not None and why.startswith("the staged SU2_CFD, aerotrace, libAeroCore are missing")
          and not (EVIDENCE / "binaries.json").exists(), f"a missing staged binary: not started ({why})")
    for rel, body in (("bin/aerotrace", "cli 1"), ("lib/libAeroCore.0.dylib", "core 1"), ("su2/SU2_CFD", "su2 1")):
        (STAGE / rel).parent.mkdir(parents=True, exist_ok=True)
        (STAGE / rel).write_text(body)
    h1 = staged_hashes()
    check(core_differs(h1) is None and json.loads((EVIDENCE / "binaries.json").read_text())["sha256"] == h1,
          "the first step records the staged core in binaries.json")
    check(core_differs(h1) is None, "a later step on the same staged core starts")
    (STAGE / "su2" / "SU2_CFD").write_text("su2 2")
    h2 = staged_hashes()
    why = core_differs(h2)
    check(why is not None and why.startswith("the staged SU2_CFD differs from the batch's core"),
          f"a step on another staged SU2_CFD is not started: {why}")
    check(core_changed(h1, dict(h1)) is None and (core_changed(h1, h2) or "").startswith("the staged SU2_CFD changed"),
          f"a core restaged while a step ran: {core_changed(h1, h2)}")
    (EVIDENCE / "binaries.json").unlink()
    old = EVIDENCE / "runs" / "X1-inv"
    old.mkdir(parents=True)
    (old / "run.json").write_text(json.dumps({"binaries_before": h1, "binaries_after": h1}))
    why = core_differs(h2)
    check(why is not None and why.startswith("evidence made before binaries.json existed")
          and not (EVIDENCE / "binaries.json").exists(),
          "evidence made before binaries.json on another core: refused, nothing recorded")
    check(core_differs(h1) is None and json.loads((EVIDENCE / "binaries.json").read_text())["sha256"] == h1,
          "evidence made before binaries.json on the core staged now: that core is recorded")
    (EVIDENCE / "meshes" / "M1").mkdir(parents=True)
    (EVIDENCE / "meshes" / "M1" / "mesh.json").write_text(json.dumps({"binaries_before": h1, "binaries_after": h2}))
    bs = binaries_summary()
    check(bs["reference"] == h1 and bs["source"] == "binaries.json" and bs["records"] == 2 and bs["differ"] == ["mesh M1"],
          f"the report names every mesh and run not made on the batch's core: {bs['differ']}")
    # why the literal 4.1 test differs from the reading, from the core's status.json (a report line, never a rule)
    lit = scratch / "literal"
    lit.mkdir()

    def differs(ev, status=None, log=""):
        for n in ("status.json", "solver.log"):
            if (lit / n).exists():
                (lit / n).unlink()
        if status is not None:
            (lit / "status.json").write_text(json.dumps(status))
        (lit / "solver.log").write_text(log)
        return literal_difference(dict({"converged": True, "core_state": "maxIterations", "relrms_rise_last": -0.096},
                                       **ev), lit)

    judged = {"judged": True, "cl": 0.192, "cd": 0.182, "window": 100}
    d = differs({}, {"residualDrop": 10.12, "coefficientChange": judged, "message": "NOT converged"})
    check(d["cause"] == "cl_cd_test" and "CL changed by 0.192 and CD by 0.182 over its last 100 rows" in d["detail"]
          and d["core_message"] == "NOT converged", f"the core's CL/CD window: {d['detail']}")
    d = differs({"relrms_rise_last": 0.15}, {"residualDrop": 9.93, "coefficientChange": dict(judged, cl=1e-7, cd=1e-8)})
    check(d["cause"] == "rise" and "rose 0.150 orders" in d["detail"], f"a last-iteration rise over 0.1: {d['detail']}")
    d = differs({"relrms_rise_last": 0.05}, {"residualDrop": 9.97, "coefficientChange": judged})
    check(d["cause"] == "cl_cd_test", f"a rise inside D-036's 0.1 with the CL/CD test failing: {d['cause']}")
    check(differs({"core_state": "diverged"}, {})["cause"] == "divergence", "the core's divergence rules")
    check(differs({"core_state": "failed"}, {})["cause"] == "error", "SU2's error block")
    check(differs({"converged": False, "core_state": "converged"}, {})["cause"] == "reading",
          "the core says converged and the reading does not")
    check(differs({}, {}, "Interrupt signal (15) received")["cause"] == "interrupt", "an interrupted run")
    check(differs({}, None)["cause"] == "other", "no status.json: the cause is not known")
    print(f"{len(fails)} failures")
    return 1 if fails else 0


def one(cmd, name, min_free):
    """`mesh NAME` or `run NAME` (its mesh first when the mesh has no evidence; its rerun when 4.1 asks for one). An
    inviscid default-limiter run that this command takes to its cap pauses before the rerun, as in `all` (section 10
    item 15: `run H1-inv` is the look at High's floor, and its rerun is twice the cost); `run NAME` again, once its
    first attempt has evidence, makes the rerun."""
    meshes, runs = plan()
    if cmd == "mesh":
        m = next((m for m in meshes if m["name"] == name), None)
        if not m:
            sys.exit(f"p14-wing: no mesh {name} in the plan")
        make_mesh(m, min_free)
        return 0
    r = next((r for r in runs if r["name"] == name), None)
    if not r:
        sys.exit(f"p14-wing: no run {name} in the plan")
    m = next(m for m in meshes if m["name"] == r["mesh"])
    mrec = make_mesh(m, min_free)
    if mrec["failed"]:
        raise Stop(f"mesh {m['name']} failed; its runs are not made")
    made_now = run_record(r["name"]) is None
    rec = solve(r, m, mrec, 1, min_free)
    if needs_rerun(rec, r):
        if made_now and pauses(r) and not run_record(r["name"] + "-r2"):
            pause_at_cap_here(rec, r)
        solve(r, m, mrec, 2, min_free)
    return 0


def _sigterm(signum, frame):
    raise KeyboardInterrupt


def main(argv):
    if not argv:
        print(__doc__)
        return 2
    cmd, rest = argv[0], argv[1:]

    def opt(k, default):
        return type(default)(rest[rest.index(k) + 1]) if k in rest else default

    if cmd == "plan":
        meshes, runs = plan()
        for m in meshes:
            print(json.dumps({"mesh": m["name"], "level": m["level"], "f": m["f"], "preset": m["preset"],
                              "sizes": mesh_settings(m), "domain": {k: v * m["f"] for k, v in DEFAULT_DOMAIN.items()},
                              "runs": [r["name"] for r in runs if r["mesh"] == m["name"]]}))
        return 0
    if cmd == "status":
        status()
        return 0
    if cmd in ("all", "mesh", "run", "clean-abandoned") and not TEMP.is_absolute():
        sys.exit("p14-wing: no internal-disk temp folder (getconf DARWIN_USER_TEMP_DIR answered nothing): this runs on "
                 "the Mac")
    if cmd in ("all", "mesh", "run"):
        if os.environ.get("AEROTRACE_TOOLS"):
            sys.exit("p14-wing: AEROTRACE_TOOLS is set in this shell, and aerotrace.sh would use it instead of its own "
                     "default (Gmsh with 4 threads, D-019): run `unset AEROTRACE_TOOLS` and start again")
        if os.environ.get("AEROTRACE_CLI_STAGE"):
            sys.exit("p14-wing: AEROTRACE_CLI_STAGE is set in this shell, and aerotrace.sh would run the CLI and SU2 "
                     f"from that folder while this tool records the binaries in {STAGE}: run `unset "
                     "AEROTRACE_CLI_STAGE` and start again")
        signal.signal(signal.SIGTERM, _sigterm)   # `kill PID` halts like Ctrl-C: nothing new starts, steps in flight end
    try:
        if cmd == "all":
            with locked():
                return run_all(opt("--workers", 1), opt("--min-free-gb", 3.0), "--no-pause-at-cap" not in rest)
        if cmd in ("mesh", "run") and rest:
            meshes, runs = plan()
            if rest[0] not in {x["name"] for x in (meshes if cmd == "mesh" else runs)}:
                sys.exit(f"p14-wing: no {cmd} {rest[0]} in the plan")
            with locked():
                return run_one(cmd, rest[0], opt("--min-free-gb", 3.0))
        if cmd == "clean-abandoned":
            with locked():
                return clean_abandoned()
    except Stop as e:
        say(f"stopped: {e}")
        return 1
    if cmd == "report":
        report()
        return 0
    if cmd == "selftest" and rest:
        return selftest(rest[0])
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
