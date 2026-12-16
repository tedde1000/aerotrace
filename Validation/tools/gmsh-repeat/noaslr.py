# noaslr.py PROGRAM ARGS...: posix_spawn with _POSIX_SPAWN_DISABLE_ASLR (0x100), wait, return its exit code.
import ctypes, os, sys
libc = ctypes.CDLL(None, use_errno=True)
attr = ctypes.c_void_p()
assert libc.posix_spawnattr_init(ctypes.byref(attr)) == 0
assert libc.posix_spawnattr_setflags(ctypes.byref(attr), ctypes.c_short(0x100)) == 0
args = sys.argv[1:]
argv = (ctypes.c_char_p * (len(args) + 1))(*[a.encode() for a in args], None)
env = [f"{k}={v}".encode() for k, v in os.environ.items()]
envp = (ctypes.c_char_p * (len(env) + 1))(*env, None)
pid = ctypes.c_int()
rc = libc.posix_spawn(ctypes.byref(pid), args[0].encode(), None, ctypes.byref(attr), argv, envp)
if rc != 0: print("posix_spawn failed:", os.strerror(rc), file=sys.stderr); sys.exit(127)
_, status = os.waitpid(pid.value, 0)
sys.exit(os.waitstatus_to_exitcode(status))
