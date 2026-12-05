#!/usr/bin/env bash
# Tamper test: change one saved value in a copy of a run and confirm the
# checker catches it. Usage: bash scripts/tamper_test.sh [results/run-X]
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUN="${1:-$(ls -d "$ROOT"/results/run-* | tail -1)}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
pass=0; total=0

try() {  # $1 = label, $2 = file inside the run, $3 = python expression that edits text t
  rm -rf "$TMP/run" && cp -r "$RUN" "$TMP/run"
  if ! python3 -I - "$TMP/run/$2" "$3" <<'PY'
import sys
p, expr = sys.argv[1], sys.argv[2]
try:
    t = open(p).read()
    n = eval(expr)
except Exception:
    sys.exit(3)
if n == t:
    sys.exit(3)
open(p, "w").write(n)
PY
  then
    echo "  N/A         $1  (that value is not in this run)"
    return
  fi
  total=$((total+1))
  if python3 -I "$ROOT/scripts/check_results.py" "$TMP/run" > "$TMP/out.txt" 2>&1; then
    echo "  NOT CAUGHT  $1"
  else
    echo "  CAUGHT      $1  ($(grep -m1 -E '^  FAIL' "$TMP/out.txt" | sed -E 's/^  FAIL +//' | cut -c1-60))"
    pass=$((pass+1))
  fi
}

echo "Tamper test on $(basename "$RUN")"
try "public supply after T5 changed 110 -> 111"   results.env "t.replace('T5_mirror_total_supply=110000000000000000000','T5_mirror_total_supply=111000000000000000000')"
try "one Sovereign tx reported found on public"   results.env "t.replace('T7_found_on_public=0','T7_found_on_public=1')"
try "T4 failed tx edited to succeed"              T4-unregistered-tx.json "t.replace('\"status\":\"0x0\"','\"status\":\"0x1\"',1)"
try "T2 gas price edited to non-zero"             T2-gasless-tx.json "t.replace('\"effectiveGasPrice\":\"0x0\"','\"effectiveGasPrice\":\"0x1\"',1)"
try "T6 burn amount edited 4 -> 5"                T6-return-tx.json "t.replace('3782dace9d900000','4563918244f40000',1)"
try "one saved Sovereign tx hash removed"         T7-sovereign-tx-hashes.txt "t.split(chr(10),1)[1]"
if [ -f "$RUN/SHA256SUMS" ]; then
  try "one byte changed in a raw log (manifest)"  steps.log "t.replace('done','Done',1)"
fi
echo "$pass of $total edits caught"
[ "$pass" = "$total" ]
