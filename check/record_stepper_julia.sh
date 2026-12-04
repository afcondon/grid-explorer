#!/usr/bin/env bash
# Record The Relays' runs against PowerModels, for the Julia page to replay.
#
#   check/record_stepper_julia.sh <data directory> <expected directory>
#   (or `make stepper-data-julia`; JULIA names the julia to run)
#
# The Julia counterpart of check/record_stepper.py: the same runs
# (`Grid.Stepper.scenariosAt`), through the Julia purejl generated
# (`main.jl record-stepper`), with a solver that writes every call to
# PowerModels down. One process a load factor, side by side. Writes:
#
#   <data directory>/lf-NNN.json           the recording the Julia page loads
#   <expected directory>/lf-NNN.json.gz    every run's answer on Julia, for
#                                          check/stepper-replay.mjs
#
# Nothing here is committed: it is a build product, and it needs Julia and
# PowerModels to rebuild.
set -euo pipefail

if [ $# -ne 2 ]; then
  echo "usage: record_stepper_julia.sh <data directory> <expected directory>" >&2
  exit 2
fi
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
JULIA="${JULIA:-julia}"
mkdir -p "$1" "$2"
DATA="$(cd "$1" && pwd)"
EXPECTED="$(cd "$2" && pwd)"

cd "$ROOT"
run() { "$JULIA" --project=columns/julia columns/julia/main.jl "$@"; }

names="$(run stepper-load-factors)"
[ -n "$names" ] || { echo "no load factors: is the Julia column built (make julia)?" >&2; exit 1; }

started=$SECONDS
pids=()
for name in $names; do
  run record-stepper devices/machines "$name" "$DATA" "$EXPECTED" &
  pids+=($!)
done
failed=0
for pid in "${pids[@]}"; do wait "$pid" || failed=1; done
[ "$failed" -eq 0 ] || { echo "recording failed" >&2; exit 1; }

total=0
for name in $names; do
  file="lf-$name.json"
  gzip -6 -f "$EXPECTED/$file"
  total=$((total + $(wc -c < "$DATA/$file")))
done
echo "recorded $(echo "$names" | wc -w | tr -d ' ') load factors against PowerModels: $total bytes, in $((SECONDS - started)) s"
