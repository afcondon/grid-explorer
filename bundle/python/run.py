# Grid Explorer, ready to run: the API and the pages from one Python process.
#
#   python3 run.py            then open http://localhost:3034/
#   GE_PORT=8000 python3 run.py
#
# Run with Python 3.12, 3.13 or 3.14. The first time, it makes a virtual
# environment in .venv beside this file and installs requirements.txt into
# it (pinned, hash-checked, wheels only); after that it starts at once. It
# then runs the program in columns/python/output-py, which is PureScript
# compiled to Python by Pythia, exactly as the repository builds it, with the
# pages (columns/web/public) served by the same process.
#
# Started from inside a virtual environment (yours, with requirements.txt
# installed), it uses that one and installs nothing.

import os
import runpy
import subprocess
import sys

# The versions every pinned package has a wheel for, and that this bundle's
# check has run (bundle/check.py). requirements.txt is uv.lock's.
SUPPORTED = ((3, 12), (3, 13), (3, 14))

if sys.version_info[:2] not in SUPPORTED:
    names = ", ".join(f"{a}.{b}" for a, b in SUPPORTED[:-1]) + f" or {SUPPORTED[-1][0]}.{SUPPORTED[-1][1]}"
    sys.exit(f"Grid Explorer runs on Python {names}, and this is Python "
             f"{sys.version_info[0]}.{sys.version_info[1]}: start it with one of those, "
             f"for example `python3.13 run.py`.")

HERE = os.path.dirname(os.path.abspath(__file__))
os.chdir(HERE)

if sys.prefix == sys.base_prefix:
    # Not in a virtual environment: make ours, once, and run in it.
    venv = os.path.join(HERE, ".venv")
    python = os.path.join(venv, "Scripts", "python.exe") if os.name == "nt" else os.path.join(venv, "bin", "python")
    if not os.path.exists(python):
        print("Grid Explorer: first run, installing its Python packages into .venv (about 50 MB to download)", flush=True)
        # `python -m venv` in a process of its own: venv.create() called in
        # this one leaves ensurepip aborting (SIGABRT) under uv's standalone
        # Python 3.12 on macOS, while the same command from a shell works.
        done = subprocess.run([sys.executable, "-m", "venv", venv])
        if done.returncode == 0:
            done = subprocess.run([python, "-m", "pip", "install", "--disable-pip-version-check", "--quiet",
                                   "--only-binary", ":all:", "-r", "requirements.txt"])
        if done.returncode != 0:
            import shutil
            shutil.rmtree(venv, ignore_errors=True)
            sys.exit("Grid Explorer: making .venv or installing requirements.txt failed (above); nothing was started.")
    # Become the program in .venv (POSIX), so a signal to this process
    # reaches it; Windows has no exec, so there it is a child.
    if os.name == "nt":
        sys.exit(subprocess.run([python, os.path.abspath(__file__), *sys.argv[1:]]).returncode)
    os.execv(python, [python, os.path.abspath(__file__), *sys.argv[1:]])

port = os.environ.get("GE_PORT", "3034")
os.environ["GE_API_PORT"] = port
os.environ.setdefault("GE_STATIC_DIR", os.path.join("columns", "web", "public"))
os.environ.setdefault("GE_MACHINES_DIR", os.path.join("devices", "machines"))
host = os.environ.setdefault("GE_API_HOST", "127.0.0.1")

shown = "localhost" if host in ("127.0.0.1", "0.0.0.0") else host
print(f"Grid Explorer: once it says 'Serving on', open http://{shown}:{port}/", flush=True)
print(f"  the Lab:        http://{shown}:{port}/lab/", flush=True)
print(f"  The Relays:     http://{shown}:{port}/py/stepper/", flush=True)
print("  Ctrl-C stops it.", flush=True)

sys.argv = ["output-py"]
runpy.run_path(os.path.join("columns", "python", "output-py"), run_name="__main__")
