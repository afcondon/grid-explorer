#!/usr/bin/env bash
# Write down which purejl built the Julia API: bin/purejl-revision.sh JURIST OUT
#
# The Julia twin of bin/purepy-revision.sh. purejl does not say what it was
# built from, so this records the Jurist checkout's HEAD and branch (the
# SOURCE), and then says whether the binary stack would run is older than
# that commit. If it is, the line `stale-binary` is added and a warning
# printed: the output was made by an older compiler than the revision named.
# The same test as devices/bin/build.sh.
#
#   line 1   the checkout's HEAD, or "unknown"
#   line 2   binary <path> built <ISO time>, or "binary not found"
#   line 3   stale-binary, only when the binary predates HEAD's commit
set -euo pipefail
jurist="$1"
out="$2"
echo "$(git -C "$jurist" rev-parse HEAD 2>/dev/null || echo unknown) $(git -C "$jurist" rev-parse --abbrev-ref HEAD 2>/dev/null)" > "$out"
binary="$(ls -t "$jurist"/.stack-work/install/*/*/*/bin/purejl 2>/dev/null | head -1 || true)"
if [[ -z "$binary" ]]; then
  echo "binary not found" >> "$out"
  exit 0
fi
built="$(python3 -c 'import os, sys; print(int(os.stat(sys.argv[1]).st_mtime))' "$binary")"
echo "binary $binary built $(python3 -c 'import datetime, sys; print(datetime.datetime.fromtimestamp(int(sys.argv[1]), datetime.timezone.utc).isoformat())' "$built")" >> "$out"
committed="$(git -C "$jurist" log -1 --format=%ct 2>/dev/null || echo 0)"
if [[ "$built" -lt "$committed" ]]; then
  echo "stale-binary" >> "$out"
  echo "WARNING: $binary predates $jurist's HEAD; run 'stack build' there. PUREJL_REVISION names the source, not this binary." >&2
fi
