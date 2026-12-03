#!/usr/bin/env bash
# The device machines on Julia (Jurist's purejl), a third runtime beside Node
# and Python: each machine's conformance vectors generated on Julia and
# compared byte for byte with the committed ones (which Node generated), and
# the scenario differential (`test`), Julia against Node, line for line. No
# tolerance: it is all text and integers.
#
# JULIA    the julia command                       (default: julia)
# PUREJL   the purejl command                      (default: stack in JURIST)
# JURIST   a Jurist checkout with purejl built     (default: the sibling one)
#
# Usage: ./check-julia.sh   (after bin/build.sh, which check-vectors.sh runs)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$HERE"
JULIA="${JULIA:-julia}"
JURIST="${JURIST:-$HERE/../../../purescript-backends/purescript-julia}"
PUREJL="${PUREJL:-stack exec --stack-yaml $JURIST/stack.yaml purejl --}"
[[ -d output/Main ]] || bin/build.sh
rm -rf output-jl
# shellcheck disable=SC2086
$PUREJL output output-jl > /dev/null

work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
mkdir "$work/julia"
"$JULIA" output-jl/main.jl vectors machines "$work/julia" > /dev/null

bad=0; same=0
for f in machines/*.json; do
  n="$(basename "$f")"
  if [[ -f "$work/julia/$n" ]] && cmp -s "vectors/$n" "$work/julia/$n"; then
    echo "identical  $n  (committed = Julia)"; same=$((same + 1))
  else
    echo "DIFFERENT  $n  committed vs Julia"; bad=$((bad + 1))
  fi
done
echo "$same vector files byte-identical on Julia, $bad not"

node bin/node-main.mjs test machines > "$work/node.txt"
"$JULIA" output-jl/main.jl test machines > "$work/julia.txt"
lines="$(wc -l < "$work/node.txt" | tr -d ' ')"
tests="$(grep -c '^TEST ' "$work/node.txt" || true)"
if [[ "$tests" -gt 0 ]] && cmp -s "$work/node.txt" "$work/julia.txt"; then
  echo "identical: $lines lines ($tests TEST lines) on Node and Julia"
else
  echo "DIFFERENT: Node and Julia disagree"; diff "$work/node.txt" "$work/julia.txt" | head -20; bad=$((bad + 1))
fi
[[ "$bad" -eq 0 && "$same" -gt 0 ]]
