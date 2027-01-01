#!/bin/bash
# Runs the cases in parallel processes. Rebuilds the test program only when it changed.
cd "$(dirname "$0")/.." || exit 1
out=${TMPDIR:-/tmp}/mkay-tests; n=6
mkdir -p "$out"; rm -f "$out/port"
policy="Mkay/Web/RedirectPolicy.swift"
if [ ! -x "$out/rbtest" ] || [ Tests/main.swift -nt "$out/rbtest" ] || [ "$policy" -nt "$out/rbtest" ]; then
  swiftc Tests/main.swift "$policy" -o "$out/rbtest" || exit 1
fi
python3 Tests/server.py > "$out/port" & server=$!
trap 'kill $server' EXIT
until [ -s "$out/port" ]; do sleep 0.1; done
export PORT=$(cat "$out/port")
pids=()
for ((i = 0; i < n; i++)); do "$out/rbtest" "$PWD/Blocker" $i $n > "$out/$i.log" 2>&1 & pids+=($!); done
status=0
for p in "${pids[@]}"; do wait "$p" || status=1; done
for ((i = 0; i < n; i++)); do cat "$out/$i.log"; done | grep -vE '^(start|Navigation API)'
exit $status
