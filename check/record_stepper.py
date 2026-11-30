# Record the stepper's scenarios against pandapower, for the page to replay.
#
#   .venv/bin/python check/record_stepper.py <data directory> <expected directory>
#
# (or `make stepper-data`). For each of the stepper's load factors
# (`Grid.Stepper.stepperLoadFactors`), runs every scenario of the recorded
# space (`Grid.Stepper.scenariosAt`: each branch out alone, shedding off and
# on, each preset) through the generated Python of `Grid.Stepper.recordAt`,
# with a solver that writes every call to pandapower down. Writes:
#
#   <data directory>/lf-NNN.json       the recording the page loads, one per
#                                      load factor (each question once)
#   <expected directory>/lf-NNN.json.gz  every scenario's answer as the API
#                                        would give it, for check/stepper-replay.mjs
#                                        (gzipped: about 20 MB a load factor)
#
# and prints the sizes, raw and gzipped. Nothing here is committed: it is a
# build product, and it needs pandapower to rebuild.

import gzip
import os
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "columns", "python", "output-py"))

try:
    import Check_Entry as Entry  # noqa: E402
except ImportError as e:
    sys.exit(f"Generated PureScript not importable ({e}); run `make api` first")

if len(sys.argv) != 3:
    sys.exit("usage: record_stepper.py <data directory> <expected directory>")

data_dir, expected_dir = sys.argv[1], sys.argv[2]
os.makedirs(data_dir, exist_ok=True)
os.makedirs(expected_dir, exist_ok=True)
machines = os.path.join(ROOT, "devices", "machines")

total_raw = total_gz = 0
started = time.perf_counter()
for name in Entry.stepperLoadFactorNames:
    t = time.perf_counter()
    recorded = Entry.stepperRecording(machines)(name)()
    file, text, expected = recorded["file"], recorded["recording"], recorded["expected"]
    body = text.encode("utf-8")
    with open(os.path.join(data_dir, file), "wb") as f:
        f.write(body)
    with gzip.open(os.path.join(expected_dir, file + ".gz"), "wt", encoding="utf-8", compresslevel=6) as f:
        f.write(expected)
    zipped = len(gzip.compress(body, compresslevel=9))
    total_raw += len(body)
    total_gz += zipped
    print(f"recorded {file}: {len(body):,} bytes, {zipped:,} gzipped, in {time.perf_counter() - t:.1f} s")
print(f"recorded {len(Entry.stepperLoadFactorNames)} load factors: {total_raw:,} bytes, "
      f"{total_gz:,} gzipped, in {time.perf_counter() - started:.1f} s")
