#!/bin/sh
# check3 on a Qualcomm Device Cloud Linux board: runs the probe 3 kernels on the GPU and compares every result
# with a CPU reference, with three sets of build options. Takes a few seconds; nothing is fetched or sent anywhere.
#   sh run.sh
cd "$(dirname "$0")" || exit 1
HERE=$(pwd)

# Two files go where the device cloud collects them, or next to this script.
LOG=/qdc/logs/check3
mkdir -p "$LOG" 2>/dev/null || LOG=$HERE/logs
mkdir -p "$LOG" || exit 1
echo "Writing logs to $LOG"

{
  date
  uname -srvmo
  cat /etc/os-release
  echo "--- OpenCL and Adreno libraries"
  ls -l /usr/lib/libOpenCL* /usr/lib64/libOpenCL* /usr/lib/aarch64-linux-gnu/libOpenCL* /vendor/lib64/libOpenCL* 2>&1
  for f in /usr/lib/libOpenCL* /usr/lib64/libOpenCL* /usr/lib/aarch64-linux-gnu/libOpenCL* /usr/lib/libOpenCL_adreno* /usr/lib/libllvm-qcom* /usr/lib/libllvm-qgl*; do
    [ -f "$f" ] && sha256sum "$(readlink -f "$f")"
  done
  echo "--- GPU device nodes"
  ls -l /dev/kgsl-3d0 /dev/dri 2>&1
} > "$LOG/00-system.txt" 2>&1

tar xzf check3-linux-arm64.tar.gz || exit 1
cd check3-linux-arm64 || exit 1
chmod +x check3

CON="$LOG/10-check3.txt"
./check3 probe.cl > "$CON" 2>&1
echo "check3 exit code $?" >> "$CON"
cat "$CON"
echo
echo "Finished. Results are in $LOG"
