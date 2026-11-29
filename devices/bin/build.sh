#!/usr/bin/env bash
# Build the devices package for both runtimes from one compile:
#   output/     JavaScript (for Node) and CoreFn (for purepy), from one purs run
#   output-py/  the same modules as Python, from purepy
#
# PYTHIA   a Pythia checkout with purepy built   (default: the sibling one)
# PUREPY   the purepy command                    (default: stack inside PYTHIA's Nix shell)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BACKENDS="$HERE/../../../purescript-backends"
if [[ -z "${PYTHIA:-}" ]]; then
  if [[ -d "$BACKENDS/wt-pythia-main" ]]; then PYTHIA="$BACKENDS/wt-pythia-main"; else PYTHIA="$BACKENDS/purescript-python"; fi
fi
PUREPY="${PUREPY:-direnv exec $PYTHIA stack exec --stack-yaml $PYTHIA/stack.yaml purepy --}"
cd "$HERE"
log="$(mktemp)"; trap 'rm -f "$log"' EXIT
quietly() { "$@" > "$log" 2>&1 || { cat "$log"; echo "FAILED: $*" >&2; exit 1; }; }

# spago fetches the pinned dependencies and type-checks; it will not forward
# --codegen, so purs is then driven directly over the same sources.
quietly spago build
rm -rf output output-py
# The globs are purs's to expand (bash's ** is not recursive), hence set -f.
set -f
# shellcheck disable=SC2046
quietly purs compile --codegen corefn,js $(spago sources 2>/dev/null)
set +f
# shellcheck disable=SC2086
quietly $PUREPY output output-py
# The checkout's HEAD says what purepy's SOURCE is, not what the binary was
# built from. A binary older than HEAD's commit is stale (29 Nov 2026: the
# purescript-python checkout sat at the ADR-0005 merge with a binary from
# before it, and the output failed to import Foreign_Object_ST_foreign).
git -C "$PYTHIA" rev-parse HEAD > output-py/PUREPY_REVISION 2>/dev/null || echo unknown > output-py/PUREPY_REVISION
binary="$(ls -t "$PYTHIA"/.stack-work/install/*/*/*/bin/purepy 2>/dev/null | head -1 || true)"
if [[ -n "$binary" ]]; then
  built="$(python3 -c 'import os, sys; print(int(os.stat(sys.argv[1]).st_mtime))' "$binary")"
  committed="$(git -C "$PYTHIA" log -1 --format=%ct 2>/dev/null || echo 0)"
  if [[ "$built" -lt "$committed" ]]; then
    echo "WARNING: $binary predates $PYTHIA's HEAD; run 'stack build' there. PUREPY_REVISION names the source, not this binary." >&2
    echo "stale-binary" >> output-py/PUREPY_REVISION
  fi
fi
echo "built: output/ (JS + CoreFn), output-py/ (purepy source $(head -1 output-py/PUREPY_REVISION | cut -c1-7)$(grep -q stale-binary output-py/PUREPY_REVISION && echo ", STALE BINARY"))"
