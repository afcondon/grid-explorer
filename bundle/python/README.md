# Grid Explorer, ready to run (Python)

N-1 contingency analysis and a simulation of protection relays over
pandapower's `case30`, written in PureScript and compiled to Python by
[Pythia](https://github.com/afcondon/Pythia), with
[pandapower](https://www.pandapower.org/) doing the power flows. This archive
is the program already compiled, with its pages already built: you need
**Python 3.12** and nothing else (no Node, no PureScript, no Haskell).
It must be 3.12: the pins have wheels for 3.12 only, and with 3.13 pip
tries to compile SciPy from source and stops for want of a Fortran
compiler.

## Run it

macOS or Linux:

```bash
python3.12 -m venv .venv
.venv/bin/pip install -r requirements.txt
.venv/bin/python run.py
```

Windows (PowerShell; not tested):

```powershell
py -3.12 -m venv .venv
.venv\Scripts\pip install -r requirements.txt
.venv\Scripts\python run.py
```

The install fetches pandapower, Flask and their dependencies from PyPI, at
the versions in `requirements.txt` (checked against their hashes): about
50 MB to download, 300 MB installed. Then open **http://localhost:3034/**: the front page, the **Lab** at
`/lab/` (the demo itself: every answer is asked of pandapower, live) and
**The Relays** at `/stepper/` (a replay that runs in your browser). The
front page is the whole site's: it introduces this demo at `/py/` and its
Julia sibling at `/jl/`. The API
answers under `/api/` on the same port. `GE_PORT=8000 .venv/bin/python
run.py` takes another port. Ctrl-C stops it.

It listens on 127.0.0.1 only. `GE_API_HOST=0.0.0.0` opens it to your
network; the API has no authentication, so do that only where you trust the
network.

## What is here

```
run.py                    starts the program below, pages and API in one process
requirements.txt          the Python packages, pinned, with hashes
columns/python/output-py/ the program: PureScript compiled to Python by Pythia
                            (the *_foreign.py files are the hand-written bindings
                            to pandapower, Flask and the file system)
columns/web/public/       the pages, built: the Lab, The Relays (with its recorded
                            power flows), the front page
devices/machines/         the two protection relays, as Glassbox state machines
BUILD-INFO                the source commit and the Pythia commit that built it
```

Nothing here was edited by hand after compiling. The source, and how to
build all of this from it, is https://github.com/afcondon/grid-explorer;
`BUILD-INFO` names the commit. MIT licence (`LICENSE`).
