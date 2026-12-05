# Grid Explorer, ready to run (Python)

N-1 contingency analysis and a simulation of protection relays over
pandapower's `case30`, written in PureScript and compiled to Python by
[Pythia](https://github.com/afcondon/Pythia), with
[pandapower](https://www.pandapower.org/) doing the power flows. This archive
is the program already compiled, with its pages already built: you need
**Python 3.12, 3.13 or 3.14** and nothing else (no Node, no PureScript, no
Haskell). Those are the versions it is checked on; on any other, `run.py`
says so and stops (3.15 lacks wheels for the pinned NumPy and pandas, and
3.11 is older than SciPy's pin allows).

## Run it

macOS or Linux:

```bash
python3 run.py
```

Windows (not tested): `py -3.13 run.py`.

The first run makes a virtual environment in `.venv`, beside `run.py`, and
installs `requirements.txt` into it; later runs start at once. If you would
rather make the environment yourself:

```bash
python3 -m venv .venv
.venv/bin/pip install --only-binary :all: -r requirements.txt
.venv/bin/python run.py
```

The install fetches pandapower, Flask and their dependencies from PyPI, at
the versions in `requirements.txt` (checked against their hashes): about
50 MB to download, 300 MB installed. Then open **http://localhost:3034/**: the front page, the **Lab** at
`/lab/` (the demo itself: every answer is asked of pandapower, live) and
**The Relays** at `/py/stepper/` (a replay that runs in your browser). The
front page is the whole site's: it introduces this demo at `/py/` and its
Julia sibling at `/jl/`. The API answers under `/api/` on the same port.
`GE_PORT=8000 python3 run.py` takes another port. Ctrl-C stops it.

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
