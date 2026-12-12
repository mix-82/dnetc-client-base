#!/bin/bash
# Test only (not for a pull request).
#
# Compares two builds of Mesa's OpenCL library on a Raspberry Pi GPU:
#   mesa-stock/  Mesa as packaged for Raspberry Pi OS, rebuilt unchanged
#   mesa-timer/  the same source plus one line: the V3D driver reports a
#                timer resolution, so profiling queues are accepted
#                (see v3d-timer.diff)
#
# Usage:  ./run.sh /path/to/dnetc
#
# Nothing is installed and nothing outside this directory is changed. The
# libraries are used only by the commands started here, through the
# OCL_ICD_VENDORS environment variable. Do not run this with sudo.
#
# Result: one archive, results-<host>-<date>.tar.gz, next to this script.

DNETC_SHA256=52d5eab4e54e823fbfdae23c438ed36208f2148ef0ca641b6922790fcc349e5f

KIT=$(cd "$(dirname "$0")" && pwd -P)
DNETC=${1:-}
MODE=${2:-}
DRY=0; [ "$MODE" = "--dry-run" ] && DRY=1
DEVICE=v3d; EXPECT=V3D
[ $DRY = 1 ] && { DEVICE=llvmpipe; EXPECT=llvmpipe; }

STAMP=$(date +%Y%m%d-%H%M%S)
OUT="$KIT/results-$(hostname)-$STAMP"
mkdir -p "$OUT" || exit 2
SUM="$OUT/summary.txt"
say()  { echo "$*" | tee -a "$SUM"; }
stop() {
  say "STOP: $*"
  say "Nothing was changed on this system."
  ( cd "$KIT" && tar czf "$(basename "$OUT").tar.gz" "$(basename "$OUT")" )
  echo "Results archive: $OUT.tar.gz"
  exit 2
}

say "# V3D profiling test kit results"
say "date: $(date)"
say "host: $(hostname)"
say "kit: $(cat "$KIT/BUILD-INFO.txt" 2>/dev/null | head -1)"
[ $DRY = 1 ] && say "mode: DRY RUN on $DEVICE (no Raspberry Pi GPU)"

# ---------------------------------------------------------------- pre-flight
say ""
say "## Pre-flight"
[ "$(id -u)" = 0 ] && [ $DRY = 0 ] && stop "do not run this as root or with sudo"
[ -n "$DNETC" ] || stop "usage: ./run.sh /path/to/dnetc"
MODEL=$( { tr -d '\0' < /proc/device-tree/model; } 2>/dev/null )
say "model: ${MODEL:-unknown}"
say "kernel: $(uname -srm)"
say "os: $(. /etc/os-release 2>/dev/null; echo "$PRETTY_NAME")"
say "mesa-opencl-icd: $(dpkg-query -W -f='${Version}' mesa-opencl-icd 2>/dev/null || echo 'not installed')"
if [ $DRY = 0 ]; then
  [ "$(uname -m)" = aarch64 ] || stop "this kit needs a 64-bit ARM system (uname -m says $(uname -m))"
  case "$MODEL" in
    *"Raspberry Pi 4"*|*"Raspberry Pi 5"*|*"Raspberry Pi 400"*|*"Raspberry Pi 500"*|*"Compute Module 4"*|*"Compute Module 5"*) ;;
    *) stop "this kit is for a Raspberry Pi 4 or 5" ;;
  esac
  grep -q trixie /etc/os-release || stop "this kit was built for Raspberry Pi OS based on Debian 13 (trixie)"
  ls /dev/dri/renderD* >/dev/null 2>&1 || stop "no /dev/dri/renderD* device"
  for n in /dev/dri/renderD*; do [ -r "$n" ] && [ -w "$n" ] && RENDER_OK=1; done
  [ "${RENDER_OK:-0}" = 1 ] || stop "no access to /dev/dri/renderD* (is the user in the 'render' group?)"
fi

( cd "$KIT" && sha256sum -c SHA256SUMS ) > "$OUT/kit-sha256-check.txt" 2>&1 ||
  stop "the kit files do not match SHA256SUMS (see kit-sha256-check.txt)"
say "kit files: match SHA256SUMS"

for v in stock timer; do
  lib="$KIT/mesa-$v/libRusticlOpenCL.so.1"
  ldd "$lib" > "$OUT/ldd-$v.txt" 2>&1
  if grep -q "not found" "$OUT/ldd-$v.txt"; then
    say "missing libraries for mesa-$v:"; grep "not found" "$OUT/ldd-$v.txt" | tee -a "$SUM"
    stop "a library the kit needs is not installed (they come with the mesa-opencl-icd package)"
  fi
  mkdir -p "$OUT/icd-$v"
  echo "$lib" > "$OUT/icd-$v/rusticl.icd"
done
say "kit libraries: all dependencies found"

[ -x "$DNETC" ] || stop "$DNETC is not an executable file"
DNETC=$(cd "$(dirname "$DNETC")" && pwd)/$(basename "$DNETC")
GOT=$(sha256sum "$DNETC" | cut -d' ' -f1)
say "dnetc: $DNETC"
say "dnetc sha256: $GOT"
if [ "$GOT" != "$DNETC_SHA256" ] && [ $DRY = 0 ] && [ "${ALLOW_OTHER_DNETC:-0}" != 1 ]; then
  stop "this is not the dnetc binary of the 22 Nov test (expected sha256 $DNETC_SHA256)"
fi

temp() {
  if command -v vcgencmd >/dev/null 2>&1; then
    echo "$(vcgencmd measure_temp 2>/dev/null) $(vcgencmd get_throttled 2>/dev/null)"
  else
    echo "temp=$(awk '{printf "%.1f", $1/1000}' /sys/class/thermal/thermal_zone0/temp 2>/dev/null)"
  fi
}

# run <label> <mesa: system|stock|timer> <timeout seconds> <command...>
run() {
  local label=$1 mesa=$2 limit=$3; shift 3
  local log="$OUT/$label.txt"
  {
    echo "## $label"
    echo "## mesa: $mesa   command: $*"
    echo "## start: $(date)   $(temp)"
  } > "$log"
  if [ "$mesa" = system ]; then
    env -u OCL_ICD_VENDORS RUSTICL_ENABLE=$DEVICE MESA_SHADER_CACHE_DISABLE=true \
      timeout --signal=INT --kill-after=15 "$limit" "$@" >> "$log" 2>&1
  else
    env OCL_ICD_VENDORS="$OUT/icd-$mesa" RUSTICL_ENABLE=$DEVICE MESA_SHADER_CACHE_DISABLE=true \
      timeout --signal=INT --kill-after=15 "$limit" "$@" >> "$log" 2>&1
  fi
  RC=$?
  echo "## end: $(date)   exit=$RC   $(temp)" >> "$log"
  return $RC
}

# ---------------------------------------------------------- profiling queue
say ""
say "## Profiling queue check (exit 0 = passed, 4 = queue refused)"
for mesa in system stock timer; do
  PROFCHECK_EXPECT=$EXPECT run "profcheck-$mesa" $mesa 600 "$KIT/profcheck"
  rc=$RC
  [ $mesa = timer ] && PROF_RC=$rc
  [ $mesa = stock ] && STOCK_RC=$rc
  line=$(grep -E "^PROFCHECK|^OPENCL ERROR" "$OUT/profcheck-$mesa.txt" | tail -1)
  res=$(grep "^timer resolution:" "$OUT/profcheck-$mesa.txt" | head -1)
  lib=$(grep "^library:" "$OUT/profcheck-$mesa.txt" | head -1)
  say "$mesa: exit $rc; ${line:-no result line}; ${res:-resolution unknown}; ${lib:-library unknown}"
done
if grep -q "^library: $KIT/mesa-stock/" "$OUT/profcheck-stock.txt" &&
   grep -q "^library: $KIT/mesa-timer/" "$OUT/profcheck-timer.txt"; then
  say "library selection: OK (each run loaded the kit library it was meant to)"
else
  say "library selection: NOT CONFIRMED"
  stop "the kit libraries were not the ones loaded; results would be meaningless"
fi
if [ "$PROF_RC" = 4 ]; then
  say "NOTE: the changed library reports a timer resolution but still refuses the queue. The driver"
  say "      offers timestamps only when the kernel has the V3D CPU job queue and multisync, so this"
  say "      kernel does not seem to have them."
fi
grep -E "^extra work|^part of end-start" "$OUT/profcheck-timer.txt" | sed 's/^/timer: /' | tee -a "$SUM"

# ------------------------------------------------ OpenCL conformance tests
say ""
say "## OpenCL conformance tests (Khronos): profiling, device timer, queue tests of test_api"
say "## (a test the device cannot run, such as the image tests on V3D, is skipped and not counted)"
API_TESTS="queue_properties queue_properties_queries get_command_queue_info get_command_queue_info_compatibility set_command_queue_property"
CTS_RC=0
CTS_LIMIT=${CTS_LIMIT:-3600}
for t in test_profiling test_device_timer test_api; do
  for mesa in stock timer; do
    if [ $t = test_api ]; then
      run "cts-$t-$mesa" $mesa "$CTS_LIMIT" "$KIT/cts/$t" $API_TESTS
    else
      run "cts-$t-$mesa" $mesa "$CTS_LIMIT" "$KIT/cts/$t"
    fi
    rc=$RC
    [ $mesa = timer ] && [ $rc != 0 ] && CTS_RC=1
    last=$(grep -E "PASSED|FAILED|passed|failed" "$OUT/cts-$t-$mesa.txt" | tail -1)
    skipped=$(grep -c " test not supported$" "$OUT/cts-$t-$mesa.txt")
    say "$t, $mesa: exit $rc; ${last:-no result line}; skipped: $skipped"
  done
done
grep " test not supported$" "$OUT/cts-test_profiling-timer.txt" | sed 's/ test not supported$//' | tr '\n' ' ' |
  sed 's/^/test_profiling, timer, skipped: /; s/$/\n/' | tee -a "$SUM"

# -------------------------------------------------------------------- dnetc
say ""
say "## dnetc -test rc5-72 (all four OpenCL cores)"
cd "$(dirname "$DNETC")" || stop "cannot enter the dnetc directory"
for mesa in stock timer; do
  run "dnetc-test-$mesa" $mesa 900 "$DNETC" -test rc5-72
  cores=$(grep -c "using core" "$OUT/dnetc-test-$mesa.txt")
  passed=$(grep -c "32/32 Tests Passed" "$OUT/dnetc-test-$mesa.txt")
  failed=$(grep -c -i "FAILED" "$OUT/dnetc-test-$mesa.txt")
  say "$mesa: $passed of $cores cores passed 32/32; lines with FAILED: $failed"
  [ $mesa = timer ] && { DNETC_OK=0; [ "$cores" != 0 ] && [ "$passed" = "$cores" ] && [ "$failed" = 0 ] && DNETC_OK=1; }
done

say ""
say "## dnetc -bench rc5-72 1 (CL 1-pipe), stock and changed alternating"
if [ "$PROF_RC" = 0 ]; then
  say "## (stock: the client times its batches with the host clock; changed: with the event times."
  say "##  The rates should match within a few percent.)"
else
  say "## (the changed library did not give a working profiling queue, so both may use the host clock)"
fi
for round in 1 2 3; do
  for mesa in stock timer; do
    run "dnetc-bench1-$mesa-$round" $mesa 300 "$DNETC" -bench rc5-72 1
    rate=$(grep -o "\[[0-9,]* keys/sec\]" "$OUT/dnetc-bench1-$mesa-$round.txt" | tail -1)
    say "round $round $mesa: ${rate:-no rate}   $(temp)"
  done
done

say ""
say "## Result"
FAIL=0
if [ $DRY = 1 ]; then
  say "stock library: profiling queue check exit $STOCK_RC (the CPU driver accepts the queue without the change)"
elif [ "$STOCK_RC" = 4 ]; then
  say "stock library: refused the profiling queue, as expected"
else
  say "stock library: did NOT refuse the profiling queue (exit $STOCK_RC); the comparison shows nothing"
  FAIL=1
fi
say "changed library: profiling queue check exit $PROF_RC"
[ "$PROF_RC" = 0 ] || FAIL=1
if [ "$CTS_RC" = 0 ]; then say "changed library: the three conformance programs exited 0 (see the skipped counts above)"
else say "changed library: at least one conformance program did not exit 0"; FAIL=1; fi
if [ "${DNETC_OK:-0}" = 1 ]; then say "changed library: dnetc -test passed on all cores"
else say "changed library: dnetc -test did not pass on all cores"; FAIL=1; fi
if [ $FAIL = 0 ]; then say "RESULT: all checks passed with the changed library."
else say "RESULT: NOT all checks passed with the changed library."; fi

cd "$KIT" || exit 2
tar czf "$(basename "$OUT").tar.gz" "$(basename "$OUT")"
echo
echo "Results archive: $KIT/$(basename "$OUT").tar.gz"
echo "sha256: $(sha256sum "$(basename "$OUT").tar.gz" | cut -d' ' -f1)"
exit $FAIL
