# What goes into a ready-to-run bundle, and the archive itself.
#
#   python3 bundle/pack.py python|julia VERSION OUT_DIR
#
# Writes OUT_DIR/grid-explorer-<column>-<VERSION>.tar.gz from what `make` has
# built: the generated program, the device artifacts, the built pages, and
# the bundle's own README and start script (bundle/<column>/). Nothing is
# built here; a file that is missing stops it with the target that makes it.
# `bundle/check.py` holds the archive to a fresh build of the source.
#
# The archive is reproducible: entries sorted, owner root, mode 644 or 755,
# every time the source commit's time, gzip without a timestamp. The same
# inputs give the same bytes.
#
# Standard library only. Also imported by bundle/check.py for `contents`.

import gzip
import io
import os
import subprocess
import sys
import tarfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
COLUMNS = ("python", "julia")

# Generated directories, and the files in them left out: the revision files
# carry the builder's paths and times (bundle/BUILD-INFO says what built it).
GENERATED = {
    "python": "columns/python/output-py",
    "julia": "columns/julia/output-jl",
}
LEFT_OUT = {"PUREPY_REVISION", "PUREJL_REVISION", ".DS_Store"}

# The pages' build products, beside the committed files of columns/web/public.
PAGE_PRODUCTS = [
    "columns/web/public/lab/bundle.js",
    "columns/web/public/lab/ge.css",
    "columns/web/public/stepper/bundle.js",
    "columns/web/public/stepper/ge.css",
]
# The two replays' recordings: pandapower's, and PowerModels' where Julia
# recorded it (a build without Julia has none, and its Julia replay says so).
RECORDINGS = ["columns/web/public/stepper/data", "columns/web/public/jl/stepper/data"]


def name(column, version):
    return f"grid-explorer-{column}-{version}"


def git(*args):
    return subprocess.run(["git", "-C", ROOT, *args], check=True, capture_output=True, text=True).stdout


def walk(directory):
    """Every file under a directory of the repository, as repository paths."""
    found = []
    for base, dirs, files in os.walk(os.path.join(ROOT, directory)):
        dirs[:] = [d for d in dirs if d != "__pycache__"]
        for f in files:
            if f not in LEFT_OUT and not f.endswith(".pyc"):
                found.append(os.path.relpath(os.path.join(base, f), ROOT))
    return found


def contents(column):
    """The bundle's files: {path in the bundle: path in the repository}."""
    files = {}
    # The pages: the committed ones, their build products, and the recordings.
    for path in git("ls-files", "columns/web/public").splitlines():
        files[path] = path
    for path in PAGE_PRODUCTS + [f for recording in RECORDINGS for f in walk(recording)]:
        files[path] = path
    for path in git("ls-files", "devices/machines").splitlines():
        if path.endswith(".json"):
            files[path] = path
    for path in walk(GENERATED[column]):
        files[path] = path
    if column == "julia":
        for path in ["columns/julia/Project.toml", "columns/julia/Manifest.toml",
                     "columns/julia/main.jl", "columns/julia/src/GridExplorerJulia.jl",
                     "columns/julia/case/case30.m"]:
            files[path] = path
    files["LICENSE"] = "LICENSE"
    files["README.md"] = f"bundle/{column}/README.md"
    start = "run.py" if column == "python" else "run.jl"
    files[start] = f"bundle/{column}/{start}"
    return files


def requirements():
    """The Python column's packages, pinned with their hashes, from uv.lock."""
    return subprocess.run(
        ["uv", "export", "--frozen", "--no-dev", "--no-emit-project", "--no-header",
         "--format", "requirements-txt"],
        cwd=ROOT, check=True, capture_output=True, text=True).stdout


def build_info(column, version):
    """Which source, and which compiler's source, the bundle was built from."""
    lines = [f"grid-explorer {version}", f"source {git('rev-parse', 'HEAD').strip()}"]
    revision = os.path.join(ROOT, GENERATED[column],
                            "PUREPY_REVISION" if column == "python" else "PUREJL_REVISION")
    compiler = "pythia" if column == "python" else "jurist"
    with open(revision) as f:
        lines.append(f"{compiler} {f.readline().split()[0]}")
    return "\n".join(lines) + "\n"


def generated_text(column, version):
    """The files made for the bundle rather than copied: {path: bytes}."""
    made = {"BUILD-INFO": build_info(column, version).encode()}
    if column == "python":
        made["requirements.txt"] = requirements().encode()
    return made


def pack(column, version, out_dir):
    files = contents(column)
    missing = [src for src in files.values() if not os.path.isfile(os.path.join(ROOT, src))]
    if missing:
        sys.exit(f"bundle: {len(missing)} file(s) missing, first {missing[0]}: run `make` first")
    top = name(column, version)
    when = int(git("log", "-1", "--format=%ct").strip())
    entries = {path: open(os.path.join(ROOT, src), "rb").read() for path, src in files.items()}
    entries.update(generated_text(column, version))
    executable = {"run.py", "run.jl"}

    os.makedirs(out_dir, exist_ok=True)
    archive = os.path.join(out_dir, f"{top}.tar.gz")
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode="w", format=tarfile.PAX_FORMAT) as tar:
        for path in sorted(entries):
            data = entries[path]
            info = tarfile.TarInfo(f"{top}/{path}")
            info.size = len(data)
            info.mtime = when
            info.mode = 0o755 if path in executable else 0o644
            info.uid = info.gid = 0
            info.uname = info.gname = ""
            tar.addfile(info, io.BytesIO(data))
    with open(archive, "wb") as f:
        with gzip.GzipFile(filename="", mode="wb", fileobj=f, mtime=0, compresslevel=9) as gz:
            gz.write(raw.getvalue())
    size = os.path.getsize(archive)
    print(f"bundle: {archive}  {len(entries)} files, {size:,} bytes")
    return archive


if __name__ == "__main__":
    if len(sys.argv) != 4 or sys.argv[1] not in COLUMNS:
        sys.exit("usage: bundle/pack.py python|julia VERSION OUT_DIR")
    pack(sys.argv[1], sys.argv[2], sys.argv[3])
