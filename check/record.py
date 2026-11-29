# Record the scenarios against pandapower, for the JavaScript test to replay.
#
#   .venv/bin/python check/record.py <transcript.json>      (or `make check-js`)
#
# Runs `Grid.Scenarios.answers` (the generated Python of `columns/python`'s
# `Check.Entry` module) with a recording solver and writes the transcript: every
# call to pandapower with its answer, and the analysis's own answers.
# `columns/node` then runs the same source, compiled to JavaScript, against
# the recorded calls and must produce the same answers, byte for byte.

import os
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "columns", "python", "output-py"))

try:
    import Check_Entry as Entry  # noqa: E402
except ImportError as e:
    sys.exit(f"Generated PureScript not importable ({e}); run `make api` first")

if len(sys.argv) != 2:
    sys.exit("usage: record.py <transcript.json>")

t = time.perf_counter()
text = Entry.transcriptText(os.path.join(ROOT, "devices", "machines"))()
with open(sys.argv[1], "w", encoding="utf-8") as f:
    f.write(text)
print(f"recorded {len(text):,} characters in {time.perf_counter() - t:.1f} s: {sys.argv[1]}")
