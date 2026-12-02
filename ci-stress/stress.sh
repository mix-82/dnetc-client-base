#!/bin/bash
# stress.sh <client binary> <label> : -cpuinfo, then -stress rc5-72 on every core number the client knows, one
# core at a time (core N not available on this CPU is recorded as such). -stress exits 0 even when a test fails,
# so the result is read from the log. Writes stress-out/<label>/ and prints a summary.
B=$1
LABEL=$2
OUT=stress-out/$LABEL
mkdir -p "$OUT"
"$B" -cpuinfo > "$OUT/cpuinfo.txt" 2>&1
SUM="$OUT/summary.txt"
{
  echo "label: $LABEL"
  grep -a -m1 -i -E "model name|brand" /proc/cpuinfo 2>/dev/null
  sysctl -n machdep.cpu.brand_string 2>/dev/null
  grep -a -i -E "processor name|detected as|features|identification" "$OUT/cpuinfo.txt" | tr -d '\r' | head -6
  "$B" -version 2>&1 | tr -d '\r' | head -2
} > "$SUM"
# 30-minute limit per core; macOS has no timeout command, so perl's alarm (kept across exec) stands in there
limit()
{
  if command -v timeout > /dev/null
  then
    timeout 1800 "$@"
  else
    perl -e 'alarm 1800; exec @ARGV or exit 127' -- "$@"
  fi
}
for n in $(seq 0 24)
do
  limit "$B" -l "$OUT/core$n.txt" -stress rc5-72 $n > "$OUT/core$n-console.txt" 2>&1 < /dev/null
  rc=$?
  c=$(tr -d '\r' < "$OUT/core$n-console.txt")
  if echo "$c" | grep -q "doesn't exist"
  then
    rm -f "$OUT/core$n.txt" "$OUT/core$n-console.txt"
    break
  fi
  if echo "$c" | grep -q "not available on this machine"
  then
    echo "core $n: not available on this CPU" >> "$SUM"
    continue
  fi
  log=$(tr -d '\r' < "$OUT/core$n.txt" 2>/dev/null)
  name=$(echo "$log" | grep -a -m1 -o "using core #$n ([^)]*)" | sed 's/using core //')
  passed=$(echo "$log" | grep -a -c "Stress-test [0-9] passed")
  failed=$(echo "$log" | grep -a -o "Stress-test [0-9] FAILED" | tr '\n' ' ')
  echo "core $n $name: $passed of 4 stress tests passed ${failed:+ -- $failed}(exit $rc)" >> "$SUM"
done
cat "$SUM"
