#!/usr/bin/python3 -I
"""AEROTRACE wrapper: run Gmsh exactly like the `gmsh` command-line app, but
inside the Apple-signed system Python process via the official SDK API
(gmsh.py + libgmsh.dylib from R/MeshingTools/gmsh/lib).

Why: on this machine F-Secure DeepGuard blocks every program it does not know
(the SDK's bin/gmsh, anything built locally with clang): it gets EPERM when it
open()s any file on the external SSD, including its own libgmsh dylib (D-023).
Apple's binaries are trusted, and /usr/bin/python3 can dlopen libgmsh and do
the file I/O.

Usage: /usr/bin/python3 -I R/MeshingTools/gmsh-run.py <normal gmsh arguments>
e.g.   gmsh-run.py wing_domain.geo -3 -nt 8 -log run.log
Exit code: 0 on success, 1 if Gmsh reported any error (or raised), 2 on usage.

Two copies: the tracked master is R/Scripts/gmsh-run.py; the app, the CLI launcher
and the validation tools start the installed copy R/MeshingTools/gmsh-run.py
(MeshingTools/ is not versioned). Scripts/setup-workspace.sh installs the master
when no copy is installed and never replaces one; Scripts/doctor.sh says whether
the two are the same. Change the master, then copy it over the installed one.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
# The SDK's Python module sits beside the installed wrapper (MeshingTools/gmsh/lib).
# Run from Scripts/ (the tracked master, see above) there is none beside it, and the
# SDK is found through the workspace root instead.
sys.path.insert(0, os.path.join(HERE, "gmsh", "lib"))
if not os.path.isfile(os.path.join(HERE, "gmsh", "lib", "gmsh.py")):
    sys.path.insert(1, os.path.join(os.path.dirname(HERE), "MeshingTools",
                                    "gmsh", "lib"))

# Storage rule: keep Gmsh's home-directory files (.gmshrc etc.) and temp
# files on the SSD.
_tmp = os.environ.get("AEROTRACE_TMP")
if _tmp:
    _home = os.path.join(_tmp, "gmsh-home")
    os.makedirs(_home, exist_ok=True)
    os.environ["HOME"] = _home
    os.environ.setdefault("TMPDIR", _home)

import gmsh  # noqa: E402


def main():
    args = sys.argv[1:]
    if not args:
        print("usage: gmsh-run.py <gmsh command-line arguments>", file=sys.stderr)
        return 2
    rc = 0
    # The plain gmsh app keeps going (exit code 0) after script/meshing
    # errors. General.AbortOnError = 3 turns the first Error into an
    # exception, which we map to exit code 1. Set AEROTRACE_GMSH_KEEPGOING=1
    # to get the app's original behaviour.
    pre = []
    if os.environ.get("AEROTRACE_GMSH_KEEPGOING") != "1":
        pre = ["-setnumber", "General.AbortOnError", "3"]
    try:
        # run=True: behave like the standalone app (batch mode with -2/-3/-0,
        # -info, -version, ...). readConfigFiles=False: ignore ~/.gmshrc.
        gmsh.initialize(["gmsh"] + pre + args, readConfigFiles=False,
                        run=True)
    except Exception as exc:  # gmsh raises on errors when AbortOnError is set
        print("gmsh-run: Gmsh raised: %s" % exc, file=sys.stderr)
        rc = 1
    try:
        gmsh.finalize()  # also flushes and closes the -log file
    except Exception:
        pass
    # Belt and braces: any "Error" line in the -log file means failure.
    if "-log" in args:
        i = args.index("-log")
        if i + 1 < len(args):
            try:
                with open(args[i + 1], errors="replace") as f:
                    if any(ln.startswith("Error") for ln in f):
                        rc = 1
            except OSError:
                pass
    return rc


if __name__ == "__main__":
    sys.exit(main())
