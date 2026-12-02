#!/bin/bash
# Offline Apple GPU code for probe 4's kernels (probe4/kernels/p4-<n>pipe.cl): every multiply-add pattern,
# ROUND1_OPT on and off, for every GPU target metal-tt knows. No GPU needed: cl2metal4.py makes Metal source,
# metal makes AIR, metal-tt translates it for every target, metal/metal_slices.py splits the targets out
# (and disassembles the M1/M2 families with github.com/dougallj/applegpu), analyze4.py compares them.
#
# usage: metal4/run4.sh <out-dir>     (from the branch root, on macOS with Xcode; DEVELOPER_DIR picks the Xcode)
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=${1:-$ROOT/metal4-out}
mkdir -p "$OUT"
cd "$ROOT" || exit 1
echo "$(sw_vers -productVersion) on $(uname -m), $(xcodebuild -version 2>/dev/null | tr '\n' ' ')" | tee "$OUT/system.txt"
if ! xcrun -sdk macosx -f metal > /dev/null 2>&1; then
  echo "downloading the Metal toolchain component"
  xcodebuild -downloadComponent MetalToolchain > "$OUT/metal-toolchain-download.txt" 2>&1
  echo "exit $?"
fi
if ! xcrun -sdk macosx -f metal-tt > "$OUT/metal-tt-path.txt" 2>&1; then
  echo "metal-tt not available; stopping"
  exit 1
fi
TTDIR=$(dirname "$(cat "$OUT/metal-tt-path.txt")")
echo "translators: $(ls "$TTDIR" | grep -E 'nt$' | tr '\n' ' ')" | tee -a "$OUT/system.txt"
xcrun -sdk macosx metal-tt -help > "$OUT/metal-tt-help.txt" 2>&1
xcrun -sdk macosx metal -v > "$OUT/metal-version.txt" 2>&1
if [ ! -d "$OUT/applegpu" ]; then
  git clone -q --depth 1 https://github.com/dougallj/applegpu "$OUT/applegpu"
  echo "applegpu clone: exit $?, commit $(git -C "$OUT/applegpu" rev-parse --short HEAD 2>/dev/null)"
fi
PATS="cur lit all all3 enc t L et"
for p in 1 2 4; do
  python3 -I metal4/cl2metal4.py probe4/kernels/p4-${p}pipe.cl "$OUT/rc5-${p}pipe.metal" $p || exit 1
  if [ $p = 1 ]; then SETS="x"; else SETS="r1 r0"; fi
  for s in $SETS; do
    R1=""
    [ $s = r1 ] && R1="-DROUND1_OPT=1"
    for v in $PATS; do
      case $v in
        cur)  D="" ;;
        lit)  D="-DPROBE_T=1 -DPROBE_L=1 -DPROBE_E=1 -DPROBE_S=1 -DONE_LITERAL=1" ;;
        all)  D="-DPROBE_T=1 -DPROBE_L=1 -DPROBE_E=1" ;;
        all3) D="-DPROBE_T=1 -DPROBE_L=1 -DPROBE_E=1 -DPROBE_S=1" ;;
        enc)  D="-DPROBE_E=1" ;;
        t)    D="-DPROBE_T=1" ;;
        L)    D="-DPROBE_L=1" ;;
        et)   D="-DPROBE_E=1 -DPROBE_T=1" ;;
      esac
      [ $s = r0 ] && [ $v = lit ] && continue
      n=${p}p-$s-$v
      echo "== $n: metal -O3 $R1 $D"
      if ! xcrun -sdk macosx metal -O3 $R1 $D -o "$OUT/$n.metallib" "$OUT/rc5-${p}pipe.metal" > "$OUT/metal-$n.txt" 2>&1; then
        echo "metal failed:"; head -40 "$OUT/metal-$n.txt"; continue
      fi
      [ -s "$OUT/metal-$n.txt" ] && head -20 "$OUT/metal-$n.txt"
      cat > "$OUT/$n.mtlp-json" <<JSON
{ "libraries": { "paths": [ { "path": "$OUT/$n.metallib", "label": "rc5" } ] },
  "pipelines": { "compute_pipelines": [ { "compute_function": "ocl_rc572_${p}pipe" } ] } }
JSON
      if ! xcrun -sdk macosx metal-tt -verbose "$OUT/$n.metallib" "$OUT/$n.mtlp-json" -o "$OUT/$n-gpu.metallib" > "$OUT/metal-tt-$n.txt" 2>&1; then
        echo "metal-tt failed:"; tail -20 "$OUT/metal-tt-$n.txt"; continue
      fi
      python3 -I metal/metal_slices.py "$OUT/$n-gpu.metallib" "$OUT/$n" "" "" "$OUT/applegpu" > "$OUT/slices-$n.txt" 2>&1
      grep -c "main body" "$OUT/slices-$n.txt" | sed 's/^/   Apple GPU bodies: /'
    done
  done
done
echo
python3 -I metal4/analyze4.py "$OUT" | tee "$OUT/analysis.txt"
