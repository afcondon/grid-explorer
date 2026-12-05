# A ready-to-run bundle, checked two ways.
#
#   python3 bundle/check.py python|julia ARCHIVE
#
# 1. It is what the source builds. The program is compiled again from the
#    source, into a fresh directory (purepy or purejl over `spago build`'s
#    output), and so are the pages' two bundles (`spago bundle`); every
#    generated file in the archive must be byte for byte that. Every other
#    file must be the repository's file it was copied from (the Stepper's
#    recording: what `make stepper-data` wrote, which `make check-stepper`
#    holds to Python's answers), `requirements.txt` must be uv.lock's, and
#    the archive must hold nothing else. A stale bundle fails here.
#
# 2. It runs standing alone. Unpacked into a fresh temporary directory
#    outside the repository and set up with only what its README says
#    (Python: `python run.py`, which makes its own venv and installs
#    requirements.txt, under each supported Python in turn; Julia: a new,
#    empty Julia depot and `julia run.jl`), it is started on a spare port and
#    must answer: the network, an N-1 sweep, the metrics, two protection runs
#    and a refusal, each the same status and the same text as the
#    repository's own build answers, and it says which backend it is; the
#    whole site as published (the hub at /, the two doors /py/ and /jl/, the
#    Lab and The Relays) with their bundles and the opening recording, byte
#    for byte the archive's, and /lab, /py, /jl, /how sent on to their pages;
#    then check/page.mjs drives the Lab in a headless browser against the
#    bundle's URL. Python's run.py must also refuse, in one sentence and
#    before installing anything, a Python it does not support.
#
# Environment: PUREPY / PUREJL (the compiler command, as the Makefile has
# it), JULIA, BUNDLE_PYTHONS (the versions to run the Python bundle under;
# default every one run.py supports) and BUNDLE_UNSUPPORTED_PYTHON (one it
# must refuse; default 3.11), each found as `python3.X` on PATH or by
# `uv python find`. BUNDLE_JULIA_DEPOT=shared
# uses your own Julia depot instead of an empty one (quicker, less honest).
# BUNDLE_KEEP=1 keeps the temporary directory.
#
# Standard library only.

import json
import os
import shlex
import shutil
import signal
import socket
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.error
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pack  # noqa: E402

ROOT = pack.ROOT
failures = 0


def check(name, ok, detail=""):
    global failures
    print(f"{'PASS' if ok else 'FAIL'}  {name}" + (f"  ({detail})" if detail else ""), flush=True)
    if not ok:
        failures += 1


def run(cmd, cwd=ROOT, env=None, quiet=True):
    done = subprocess.run(cmd, cwd=cwd, env=env, shell=isinstance(cmd, str),
                          capture_output=quiet, text=True)
    if done.returncode != 0:
        if quiet:
            sys.stdout.write(done.stdout[-4000:])
            sys.stdout.write(done.stderr[-4000:])
        raise SystemExit(f"FAIL  `{cmd if isinstance(cmd, str) else shlex.join(cmd)}` exited {done.returncode}")
    return done.stdout if quiet else ""


def spare_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


# ---------------------------------------------------------------------------
# 1. The archive is what the source builds.

def fresh_build(column, scratch):
    """The generated files, built again from the source: {bundle path: bytes}."""
    made = {}
    if column == "python":
        compiler, source, target = os.environ.get("PUREPY", "purepy"), "columns/python", "columns/python/output-py"
    else:
        compiler, source, target = os.environ.get("PUREJL", "purejl"), "columns/julia", "columns/julia/output-jl"
    run(["spago", "build"], cwd=os.path.join(ROOT, source))
    out = os.path.join(scratch, "generated")
    run(f"{compiler} output {shlex.quote(out)}", cwd=os.path.join(ROOT, source))
    for base, dirs, files in os.walk(out):
        dirs[:] = [d for d in dirs if d != "__pycache__"]
        for f in files:
            if f in pack.LEFT_OUT or f.endswith(".pyc"):
                continue
            full = os.path.join(base, f)
            with open(full, "rb") as fh:
                made[f"{target}/{os.path.relpath(full, out)}"] = fh.read()
    web = os.path.join(ROOT, "columns/web")
    run(["spago", "build"], cwd=web)
    for page, module in (("lab", "GE.Main"), ("py/stepper", "GE.Stepper.Main")):
        bundle = os.path.join(scratch, f"{page.replace('/', '-')}.js")
        run(["spago", "bundle", "-p", "grid-explorer-web", "--module", module, "--outfile", bundle, "--minify"], cwd=web)
        with open(bundle, "rb") as fh:
            made[f"columns/web/public/{page}/bundle.js"] = fh.read()
    with open(os.path.join(web, "style/ge.css"), "rb") as fh:
        css = fh.read()
    made["columns/web/public/lab/ge.css"] = css
    return made, target


def check_source(column, archive, scratch):
    with tarfile.open(archive) as tar:
        members = [m for m in tar.getmembers() if m.isfile()]
        top = members[0].name.split("/")[0]
        held = {m.name[len(top) + 1:]: tar.extractfile(m).read() for m in members}
    version = top[len(f"grid-explorer-{column}-"):]
    check(f"the archive is one directory, {top}/", all(m.name.startswith(top + "/") for m in members) and version != "")

    made, target = fresh_build(column, scratch)
    expected = {}
    for path, src in pack.contents(column).items():
        if path in made:
            expected[path] = made[path]
        elif not path.startswith(target + "/"):
            with open(os.path.join(ROOT, src), "rb") as fh:
                expected[path] = fh.read()
    for path in made:
        expected.setdefault(path, made[path])
    expected.update(pack.generated_text(column, version))

    generated = [p for p in made if p.startswith(target + "/")]
    stale = sorted(p for p in generated if held.get(p) != made[p])
    check(f"its {len(generated)} generated program files are a fresh compile's, byte for byte",
          not stale, f"{len(stale)} differ or are missing, first {stale[0]}" if stale else "")
    pages = [p for p in made if not p.startswith(target + "/")]
    stale_pages = sorted(p for p in pages if held.get(p) != made[p])
    check("the pages' bundles and stylesheets are a fresh build's, byte for byte",
          not stale_pages, ", ".join(stale_pages))
    copied = [p for p in expected if p not in made]
    differ = sorted(p for p in copied if held.get(p) != expected[p])
    check(f"its other {len(copied)} files are the repository's" + (" (requirements.txt is uv.lock's)" if column == "python" else ""),
          not differ, f"{len(differ)} differ, first {differ[0]}" if differ else "")
    extra = sorted(set(held) - set(expected))
    check("it holds nothing else", not extra, ", ".join(extra[:5]))
    return held, top


# ---------------------------------------------------------------------------
# 2. It runs standing alone.

def clean_env(**extra):
    """The environment a visitor's shell has: none of this repository's."""
    env = {k: v for k, v in os.environ.items()
           if not k.startswith(("GE_", "VIRTUAL_ENV", "PYTHON", "JULIA_", "UV_", "CONDA"))}
    env.update(extra)
    return env


# What bundle/python/run.py supports, and one Python it must refuse.
PYTHONS = os.environ.get("BUNDLE_PYTHONS", "3.12 3.13 3.14").split()
UNSUPPORTED_PYTHON = os.environ.get("BUNDLE_UNSUPPORTED_PYTHON", "3.11")


def find_python(version):
    """A Python of this version, as a visitor would have it: on PATH, else uv's."""
    found = shutil.which(f"python{version}")
    if not found and shutil.which("uv"):
        # --system: never a virtual environment (the repository's own .venv
        # would otherwise be found, with every package already in it).
        done = subprocess.run(["uv", "python", "find", "--system", "--no-project", version],
                              capture_output=True, text=True, cwd=tempfile.gettempdir())
        found = done.stdout.strip() if done.returncode == 0 else None
    if not found:
        raise SystemExit(f"FAIL  no Python {version} here: `uv python install {version}`, or set BUNDLE_PYTHONS")
    plain = subprocess.run([found, "-c", "import sys; print(sys.prefix == sys.base_prefix)"],
                           capture_output=True, text=True).stdout.strip()
    if plain != "True":
        raise SystemExit(f"FAIL  {found} is inside a virtual environment; the bundle needs a plain Python {version}")
    return found


def unpack(archive, top, place):
    os.makedirs(place)
    with tarfile.open(archive) as tar:
        tar.extractall(place, filter="data")
    return os.path.join(place, top)


def refuses(archive, top, scratch):
    """run.py under a Python it does not support: one sentence, and nothing installed."""
    python = find_python(UNSUPPORTED_PYTHON)
    home = unpack(archive, top, os.path.join(scratch, "unsupported"))
    done = subprocess.run([python, "run.py"], cwd=home, env=clean_env(), capture_output=True, text=True, timeout=120)
    said = done.stderr.strip()
    check(f"under Python {UNSUPPORTED_PYTHON}, `python run.py` stops at once with one sentence and installs nothing",
          done.returncode != 0 and said.startswith("Grid Explorer runs on Python ") and "\n" not in said
          and not os.path.exists(os.path.join(home, ".venv")), said[:300])


class Server:
    def __init__(self, cmd, cwd, env, log):
        self.log = log
        self.handle = open(log, "w")
        self.process = subprocess.Popen(cmd, cwd=cwd, env=env, stdout=self.handle,
                                        stderr=subprocess.STDOUT, start_new_session=True)

    def wait(self, url, seconds):
        deadline = time.time() + seconds
        while time.time() < deadline:
            if self.process.poll() is not None:
                break
            try:
                with urllib.request.urlopen(url, timeout=5):
                    return True
            except Exception:
                time.sleep(1)
        return False

    def tail(self):
        self.handle.flush()
        with open(self.log) as f:
            return f.read()[-3000:]

    def stop(self):
        if self.process.poll() is None:
            os.killpg(self.process.pid, signal.SIGTERM)
            try:
                self.process.wait(30)
            except subprocess.TimeoutExpired:
                os.killpg(self.process.pid, signal.SIGKILL)
        self.handle.close()


def ask(base, method, path, body=None):
    request = urllib.request.Request(base + path, method=method, data=body,
                                     headers={"Content-Type": "application/json"} if body else {})
    try:
        with urllib.request.urlopen(request, timeout=300) as answer:
            return answer.status, answer.read()
    except urllib.error.HTTPError as err:
        return err.code, err.read()


QUESTIONS = [
    ("GET", "/api/network?loadFactor=0.7", None, "the network at 0.7"),
    ("GET", "/api/contingency?loadFactor=0.9", None, "N-1 at 0.9"),
    ("GET", "/api/metrics?loadFactor=1.0", None, "the metrics at 1.0"),
    ("POST", "/api/protection", b'{"forcedOut": [9], "loadFactor": 0.7}', "the protection run, line 9 out at 0.7"),
    ("POST", "/api/protection", b'{"forcedOut": [27], "loadFactor": 1.0, "underVoltage": true}',
     "the protection run, line 27 out at 1.0 with shedding"),
    ("GET", "/api/network?loadFactor=9", None, "a load factor out of range, refused"),
    ("GET", "/api/backend", None, "which backend answers"),
]

# Which backend each bundle must say it is (Grid.Api.backendPath).
BACKEND = {
    "python": {"language": "Python", "compiler": "Pythia", "solver": "pandapower"},
    "julia": {"language": "Julia", "compiler": "Jurist", "solver": "PowerModels.jl"},
}


def repository_api(column, scratch):
    """The repository's own build of the same column, for the answers to compare with."""
    port = spare_port()
    env = dict(os.environ, GE_API_PORT=str(port))
    if column == "python":
        cmd = [os.path.join(ROOT, ".venv/bin/python"), "columns/python/output-py"]
    else:
        cmd = [os.environ.get("JULIA", "julia"), "--project=columns/julia", "columns/julia/main.jl"]
    server = Server(cmd, ROOT, env, os.path.join(scratch, "repository-api.log"))
    if not server.wait(f"http://127.0.0.1:{port}/", 300):
        server.stop()
        raise SystemExit(f"FAIL  the repository's API did not start:\n{server.tail()}")
    return server, f"http://127.0.0.1:{port}"


def standalone(column, archive, held, top, scratch, python=None):
    home = unpack(archive, top, os.path.join(scratch, f"unpacked-{python or column}"))
    check(f"unpacked outside the repository, in {home}", not os.path.realpath(home).startswith(os.path.realpath(ROOT)))
    port = spare_port()
    base = f"http://127.0.0.1:{port}"

    if column == "python":
        interpreter = find_python(python)
        version = run([interpreter, "--version"]).strip()
        # The README's one line: run.py makes .venv and installs into it.
        print(f"      {version}: the first run makes .venv and installs requirements.txt", flush=True)
        cmd, wait = [interpreter, "run.py"], 600
    else:
        julia = os.environ.get("JULIA", "julia")
        version = run([julia, "--version"]).strip()
        extra = {}
        if os.environ.get("BUNDLE_JULIA_DEPOT") != "shared":
            extra["JULIA_DEPOT_PATH"] = os.path.join(scratch, "depot")
        env = clean_env(**extra)
        print(f"      {version}, {'an empty depot' if extra else 'your own depot'}: the first run installs and precompiles", flush=True)
        cmd, wait = [julia, "run.jl"], 1800
    env = clean_env(GE_PORT=str(port), **({} if column == "python" else extra))

    started = time.time()
    server = Server(cmd, home, env, os.path.join(scratch, "bundle.log"))
    repository = None
    try:
        up = server.wait(f"{base}/", wait)
        check(f"`{' '.join(['python' + python if python else cmd[0], *cmd[1:]])}` answers at {base}/ ({time.time() - started:.0f} s after starting)", up,
              "" if up else server.tail())
        if not up:
            return
        repository, theirs = repository_api(column, scratch)
        for method, path, body, what in QUESTIONS:
            mine_status, mine = ask(base, method, path, body)
            their_status, their = ask(theirs, method, path, body)
            same = mine_status == their_status and mine == their
            check(f"{what}: {mine_status}, the same text as the repository's build ({len(mine):,} bytes)", same,
                  "" if same else f"bundle {mine_status} {mine[:80]!r}, repository {their_status} {their[:80]!r}")
        status, said = ask(base, "GET", "/api/backend")
        check(f"it says it is the {column} backend", status == 200 and json.loads(said).get("data") == BACKEND[column],
              said[:120].decode(errors="replace"))
        # The whole site, as it is published: the hub at /, the two doors,
        # the Lab and The Relays.
        for path, held_as in (("/", "columns/web/public/index.html"),
                              ("/py/", "columns/web/public/py/index.html"),
                              ("/jl/", "columns/web/public/jl/index.html"),
                              ("/landing.css", "columns/web/public/landing.css"),
                              ("/video/lab-loop-julia.mp4", "columns/web/public/video/lab-loop-julia.mp4"),
                              ("/lab/", "columns/web/public/lab/index.html"),
                              ("/lab/bundle.js", "columns/web/public/lab/bundle.js"),
                              ("/py/stepper/", "columns/web/public/py/stepper/index.html"),
                              ("/py/stepper/bundle.js", "columns/web/public/py/stepper/bundle.js"),
                              ("/py/stepper/data/lf-070.json", "columns/web/public/py/stepper/data/lf-070.json"),
                              ("/py/stepper/data/machines/overcurrent-relay.json",
                               "columns/web/public/py/stepper/data/machines/overcurrent-relay.json")):
            status, got = ask(base, "GET", path)
            check(f"{path} is served, the archive's file", status == 200 and got == held[held_as], f"{status}")
        # The Julia replay: its page always, and its recording where the
        # archive was made with Julia (a build without Julia records none).
        julia_replay = [("/jl/stepper/", "columns/web/public/jl/stepper/index.html")]
        if "columns/web/public/jl/stepper/data/lf-070.json" in held:
            julia_replay += [("/jl/stepper/data/lf-070.json", "columns/web/public/jl/stepper/data/lf-070.json"),
                             ("/jl/stepper/data/machines/overcurrent-relay.json",
                              "columns/web/public/jl/stepper/data/machines/overcurrent-relay.json")]
        else:
            print("SKIP  /jl/stepper/data/: this archive was made without Julia, so it has no PowerModels recording")
        check("the Julia bundle carries the Julia replay's recording",
              column != "julia" or len(julia_replay) == 3)
        for path, held_as in julia_replay:
            status, got = ask(base, "GET", path)
            check(f"{path} is served, the archive's file", status == 200 and got == held[held_as], f"{status}")
        for bare, landing in (("/lab", "columns/web/public/lab/index.html"), ("/py", "columns/web/public/py/index.html"),
                              ("/jl", "columns/web/public/jl/index.html"), ("/how", "columns/web/public/how/index.html"),
                              ("/jl/stepper", "columns/web/public/jl/stepper/index.html"),
                              ("/py/stepper", "columns/web/public/py/stepper/index.html"),
                              ("/stepper", "columns/web/public/stepper/index.html")):
            status, got = ask(base, "GET", bare)
            check(f"{bare} is sent to {bare}/ and answers with its page", status == 200 and got == held[landing], f"{status}")
        page = subprocess.run(["node", "check/page.mjs"], cwd=ROOT, env=dict(os.environ, PAGE_URL=base),
                              capture_output=True, text=True)
        lines = page.stdout.splitlines()
        passed = sum(1 for l in lines if l.startswith("PASS"))
        failed = [l for l in lines if l.startswith("FAIL")]
        check(f"check/page.mjs drives the Lab against the bundle: {passed} passed, {len(failed)} failed",
              page.returncode == 0 and passed > 0, " | ".join(failed[:5]) or page.stderr[-500:])
        if page.returncode != 0:
            print(page.stdout[-3000:] + page.stderr[-2000:])
    finally:
        server.stop()
        if repository:
            repository.stop()


def main():
    if len(sys.argv) != 3 or sys.argv[1] not in pack.COLUMNS:
        raise SystemExit("usage: bundle/check.py python|julia ARCHIVE")
    column, archive = sys.argv[1], os.path.abspath(sys.argv[2])
    scratch = tempfile.mkdtemp(prefix=f"grid-explorer-bundle-{column}-")
    try:
        print(f"the {column} bundle, {os.path.basename(archive)} ({os.path.getsize(archive):,} bytes)", flush=True)
        held, top = check_source(column, archive, scratch)
        if column == "python":
            for python in PYTHONS:
                print(f"\nunder Python {python}", flush=True)
                standalone(column, archive, held, top, scratch, python)
            refuses(archive, top, scratch)
        else:
            standalone(column, archive, held, top, scratch)
    finally:
        if os.environ.get("BUNDLE_KEEP"):
            print(f"kept {scratch}")
        else:
            shutil.rmtree(scratch, ignore_errors=True)
    print(f"\n{column} bundle: {'all passed' if failures == 0 else f'{failures} failed'}")
    sys.exit(0 if failures == 0 else 1)


if __name__ == "__main__":
    main()
