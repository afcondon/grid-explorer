#!/usr/bin/env bash
# The differential test: the same compiled source (test/Main.purs and
# Test.Devices.*, over the FFI-free simulation in src/) run on Node and on
# Python (purepy), and the two outputs compared byte for byte, every line,
# TEST lines and others alike. JavaScript is the reference.
#
# Usage: ./check-differential.sh [--skip-build] [--keep DIR]
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$HERE"
skip=""; keep=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-build) skip=1; shift ;;
    --keep) keep="$2"; shift 2 ;;
    *) echo "unknown argument $1"; exit 2 ;;
  esac
done
[[ -n "$skip" ]] || bin/build.sh

work="${keep:-$(mktemp -d)}"; mkdir -p "$work"
[[ -n "$keep" ]] || trap 'rm -rf "$work"' EXIT
node bin/node-main.mjs test machines > "$work/node.txt"
python3 output-py test machines > "$work/python.txt"

lines="$(wc -l < "$work/node.txt" | tr -d ' ')"
tests="$(grep -c '^TEST ' "$work/node.txt" || true)"
[[ "$tests" -gt 0 ]] || { echo "NOT RUN — Node printed no TEST lines"; exit 1; }
if cmp -s "$work/node.txt" "$work/python.txt"; then
  echo "identical: $lines lines ($tests TEST lines) on Node and Python"
else
  echo "DIFFERENT: Node and Python disagree"
  diff "$work/node.txt" "$work/python.txt" | head -40
  exit 1
fi
