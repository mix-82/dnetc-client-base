#!/bin/bash
# Offline Apple GPU code for the rc5-72 kernels with and without the multiply-add path. No GPU needed:
# the kernels' Metal translations (cl2metal.py) go through metal to AIR and through metal-tt, whose
# applegpu translator writes one code body per GPU family. metal_slices.py splits them out and, for the
# M1/M2 families, disassembles them with github.com/dougallj/applegpu. summarize.py makes the table.
#
# usage: metal/run.sh <out-dir>     (from the branch root, on macOS with Xcode)
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=${1:-$ROOT/metal-out}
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
echo "translators: $(ls "$(dirname "$(cat "$OUT/metal-tt-path.txt")")" | grep -E 'nt$' | tr '\n' ' ')"
if [ ! -d "$OUT/applegpu" ]; then
  git clone -q --depth 1 https://github.com/dougallj/applegpu "$OUT/applegpu"
  echo "applegpu clone: exit $?, commit $(git -C "$OUT/applegpu" rev-parse --short HEAD 2>/dev/null)"
fi
for p in 1 2 4; do
  python3 -I metal/cl2metal.py kernels/diag-${p}pipe.cl "$OUT/rc5-${p}pipe.metal" $p || exit 1
  R1=""
  [ $p != 1 ] && R1="-DROUND1_OPT=1"
  for v in cur lit tpg arg enc ton m1; do
    case $v in
      cur) D="" ;;
      lit) D="-DMULADD_OPT=1 -DONE_LITERAL=1" ;;
      tpg) D="-DMULADD_OPT=1" ;;
      arg) D="-DMULADD_OPT=1 -DPROBE_ONE_ARG=1" ;;
      enc) D="-DMULADD_OPT=1 -DPROBE_ONE_ARG=1 -DPROBE_MULADD_ENC=1" ;;
      ton) D="-DMULADD_OPT=1 -DPROBE_ONE_ARG=1 -DPROBE_MULADD_T=1" ;;
      m1)  D="-DPROBE_MASK=1" ;;
    esac
    n=${p}p-$v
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
echo
python3 -I metal/summarize.py "$OUT" | tee "$OUT/summary.txt"
rm -rf "$OUT/applegpu/.git"
exit 0
