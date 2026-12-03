# Grid Explorer, ready to run: the API and the pages from one Python process.
#
#   python run.py            then open http://localhost:3034/
#   GE_PORT=8000 python run.py
#
# Run it with the Python of the environment the README makes
# (.venv/bin/python run.py). It starts the program in columns/python/output-py,
# which is PureScript compiled to Python by Pythia, exactly as the repository
# builds it, with the pages (columns/web/public) served by the same process.

import os
import runpy
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
os.chdir(HERE)

port = os.environ.get("GE_PORT", "3034")
os.environ["GE_API_PORT"] = port
os.environ.setdefault("GE_STATIC_DIR", os.path.join("columns", "web", "public"))
os.environ.setdefault("GE_MACHINES_DIR", os.path.join("devices", "machines"))
host = os.environ.setdefault("GE_API_HOST", "127.0.0.1")

shown = "localhost" if host in ("127.0.0.1", "0.0.0.0") else host
print(f"Grid Explorer: once it says 'Serving on', open http://{shown}:{port}/", flush=True)
print(f"  the Lab:        http://{shown}:{port}/lab/", flush=True)
print(f"  The Relays:     http://{shown}:{port}/stepper/", flush=True)
print("  Ctrl-C stops it.", flush=True)

sys.argv = ["output-py"]
runpy.run_path(os.path.join("columns", "python", "output-py"), run_name="__main__")
