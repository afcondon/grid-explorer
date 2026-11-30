#!/usr/bin/env bash
# Write down which purepy built the API: bin/purepy-revision.sh PYTHIA OUT
#
# purepy does not say what it was built from (`purepy --version` prints a
# fixed "0.0.2"), so this records the Pythia checkout's HEAD, which is the
# SOURCE, and then says whether the binary stack would run is older than
# that commit. If it is, the line `stale-binary` is added and a warning
# printed: the output was made by an older compiler than the revision named.
# The same test as devices/bin/build.sh.
#
#   line 1   the checkout's HEAD, or "unknown"
#   line 2   binary <path> built <ISO time>, or "binary not found"
#   line 3   stale-binary, only when the binary predates HEAD's commit
set -euo pipefail
pythia="$1"
out="$2"
git -C "$pythia" rev-parse HEAD > "$out" 2>/dev/null || echo unknown > "$out"
binary="$(ls -t "$pythia"/.stack-work/install/*/*/*/bin/purepy 2>/dev/null | head -1 || true)"
if [[ -z "$binary" ]]; then
  echo "binary not found" >> "$out"
  exit 0
fi
built="$(python3 -c 'import os, sys; print(int(os.stat(sys.argv[1]).st_mtime))' "$binary")"
echo "binary $binary built $(python3 -c 'import datetime, sys; print(datetime.datetime.fromtimestamp(int(sys.argv[1]), datetime.timezone.utc).isoformat())' "$built")" >> "$out"
committed="$(git -C "$pythia" log -1 --format=%ct 2>/dev/null || echo 0)"
if [[ "$built" -lt "$committed" ]]; then
  echo "stale-binary" >> "$out"
  echo "WARNING: $binary predates $pythia's HEAD; run 'stack build' there. PUREPY_REVISION names the source, not this binary." >&2
fi
