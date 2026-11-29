#!/usr/bin/env bash
# Build the devices package for both runtimes from one compile:
#   output/     JavaScript (for Node) and CoreFn (for purepy), from one purs run
#   output-py/  the same modules as Python, from purepy
#
# PYTHIA   a Pythia checkout with purepy built   (default: the sibling one)
# PUREPY   the purepy command                    (default: stack inside PYTHIA's Nix shell)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PYTHIA="${PYTHIA:-$HERE/../../../purescript-backends/purescript-python}"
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
git -C "$PYTHIA" rev-parse HEAD > output-py/PUREPY_REVISION 2>/dev/null || echo unknown > output-py/PUREPY_REVISION
echo "built: output/ (JS + CoreFn), output-py/ (purepy $(cut -c1-7 output-py/PUREPY_REVISION))"
