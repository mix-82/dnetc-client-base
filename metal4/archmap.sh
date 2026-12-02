#!/bin/bash
# Which Apple GPU architecture name (applegpu_g13g, ...) is which Mach-O subtype in metal-tt's output, and which code
# family it compiles to. Builds probe 4's 1-pipe kernel (pattern cur) once per architecture with metal-tt -arch, then
# tries metal-tt -gpu-family with a few spellings. No GPU needed.
#
# usage: metal4/archmap.sh <out-dir>     (from the branch root, on macOS with Xcode; DEVELOPER_DIR picks the Xcode)
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=${1:-$ROOT/archmap-out}
mkdir -p "$OUT"
cd "$ROOT" || exit 1
echo "$(sw_vers -productVersion) on $(uname -m), $(xcodebuild -version 2>/dev/null | tr '\n' ' ')" | tee "$OUT/system.txt"
if ! xcrun -sdk macosx -f metal > /dev/null 2>&1; then
  echo "downloading the Metal toolchain component"
  xcodebuild -downloadComponent MetalToolchain > "$OUT/metal-toolchain-download.txt" 2>&1
  echo "exit $?"
fi
xcrun -sdk macosx metal -v 2>&1 | head -1 | tee -a "$OUT/system.txt"

python3 -I metal4/cl2metal4.py probe4/kernels/p4-1pipe.cl "$OUT/rc5-1pipe.metal" 1 || exit 1
xcrun -sdk macosx metal -O3 -o "$OUT/k.metallib" "$OUT/rc5-1pipe.metal" > "$OUT/metal.txt" 2>&1 || { cat "$OUT/metal.txt"; exit 1; }
cat > "$OUT/k.mtlp-json" <<JSON
{ "libraries": { "paths": [ { "path": "$OUT/k.metallib", "label": "rc5" } ] },
  "pipelines": { "compute_pipelines": [ { "compute_function": "ocl_rc572_1pipe" } ] } }
JSON

# subtypes of the Apple GPU slices in an archive: fat_arch entries are big-endian (cputype 0x01000013, subtype)
subtypes() {
  python3 -I -c '
import sys, struct
b = open(sys.argv[1], "rb").read()
s, i = [], b.find(b"\x01\x00\x00\x13")
while i >= 0:
    s.append("%#x" % struct.unpack(">I", b[i + 4:i + 8])[0])
    i = b.find(b"\x01\x00\x00\x13", i + 4)
print(" ".join(sorted(set(s))) if s else "none")' "$1"
}

# all architectures: the verbose log names them
xcrun -sdk macosx metal-tt -verbose "$OUT/k.metallib" "$OUT/k.mtlp-json" -o "$OUT/all.metallib" > "$OUT/metal-tt-all.txt" 2>&1
echo "all targets: exit $?, Apple subtypes $(subtypes "$OUT/all.metallib")" | tee -a "$OUT/archmap.txt"
python3 -I metal/metal_slices.py "$OUT/all.metallib" "$OUT/all" > "$OUT/slices-all.txt" 2>&1
ARCHS=$(grep -o 'applegpu-nt -arch applegpu_[a-z0-9]*' "$OUT/metal-tt-all.txt" | awk '{print $3}')
echo "architectures metal-tt builds for macOS: $(echo $ARCHS)" | tee -a "$OUT/archmap.txt"
echo "all architectures it knows: $(grep -o 'impls applegpu_[a-z0-9]*' "$OUT/metal-tt-all.txt" | awk '{print $2}' | sort -u | tr '\n' ' ')" | tee -a "$OUT/archmap.txt"
echo | tee -a "$OUT/archmap.txt"

# one architecture at a time
for a in $ARCHS; do
  xcrun -sdk macosx metal-tt -arch "$a" "$OUT/k.metallib" "$OUT/k.mtlp-json" -o "$OUT/$a.metallib" > "$OUT/metal-tt-$a.txt" 2>&1
  rc=$?
  st=$(subtypes "$OUT/$a.metallib" 2>/dev/null)
  python3 -I metal/metal_slices.py "$OUT/$a.metallib" "$OUT/$a" > "$OUT/slices-$a.txt" 2>&1
  body=$(grep -o 'main body [0-9]* bytes, sha [0-9a-f]*' "$OUT/slices-$a.txt" | head -1)
  echo "$a: exit $rc, subtype $st, $body" | tee -a "$OUT/archmap.txt"
done
echo | tee -a "$OUT/archmap.txt"

# GPU family filter: spellings are not documented, so try several and keep the messages
for f in apple7 apple8 apple9 apple10 apple11 Apple7 Apple9 Apple10 MTLGPUFamilyApple7 MTLGPUFamilyApple9 metal3 metal4 mac2 common3; do
  xcrun -sdk macosx metal-tt -gpu-family "$f" "$OUT/k.metallib" "$OUT/k.mtlp-json" -o "$OUT/fam-$f.metallib" > "$OUT/metal-tt-fam-$f.txt" 2>&1
  rc=$?
  if [ $rc = 0 ]; then
    echo "-gpu-family $f: exit 0, Apple subtypes $(subtypes "$OUT/fam-$f.metallib")" | tee -a "$OUT/archmap.txt"
  else
    echo "-gpu-family $f: exit $rc: $(head -3 "$OUT/metal-tt-fam-$f.txt" | tr '\n' ' ')" | tee -a "$OUT/archmap.txt"
  fi
done
