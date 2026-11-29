#!/usr/bin/env python3
# Convert one of the probe's rc5-72 OpenCL kernels (kernels/diag-<n>pipe.cl) to Metal Shading Language, to
# see offline what Apple's GPU compiler makes of it (after tools/ci-bench/cl2metal.py of the archived
# ci-platforms work). The kernel body is kept verbatim. Replaced: the vendor macro block above "#define P"
# (the rotates are given in the form the client uses on Apple GPUs), the kernel signature, get_global_id(),
# atomic_add() and the lines that fetch the run-time 1 of the multiply-add path. Compile-time switches:
#   -DMULADD_OPT=1         the multiply-add path (the vendor block that would select it is not kept)
#   -DROUND1_OPT=1         as the client has it on Apple GPUs for the 2- and 4-pipe kernels
#   -DPROBE_MULADD_ENC=1   multiply-adds only for the encryption adds;  -DPROBE_MULADD_T=1 only for t = S + L
#   where the 1 comes from: default the thread-group size in the second dimension (Metal's
#     get_local_size(1)); -DPROBE_ONE_ARG=1 a one-word buffer of its own; -DPROBE_ONE_BUF=1 word 10 of the
#     constants; -DONE_LITERAL=1 the literal 1 (control: must give the same code as without MULADD_OPT)
#   -DPROBE_MASK=1|2|3     the rotate amount as in the same switch of the .cl
#
# usage: cl2metal.py kernels/diag-<n>pipe.cl out.metal pipes
import re
import sys

src_path, dst_path, pipes = sys.argv[1], sys.argv[2], int(sys.argv[3])
src = open(src_path).read()
V = "uint" if pipes == 1 else "uint%d" % pipes
LV = "ulong" if pipes == 1 else "ulong%d" % pipes
SV = "ushort" if pipes == 1 else "ushort%d" % pipes
CV = "uchar" if pipes == 1 else "uchar%d" % pipes
pair = {1: "uint2((uint)(x), (uint)(x))", 2: "((uint2)(x)).xxyy", 4: "((uint4)(x)).xxyyzzww"}[pipes]
head = "%s(as_type<%s>(%s) >> " % (V, LV, pair)

header = """#include <metal_stdlib>
using namespace metal;

#define SWAP(x) (((uint)(x) << 24) | (((uint)(x) & 0x0000FF00u) << 8) | (((uint)(x) >> 8) & 0x0000FF00u) | ((uint)(x) >> 24))

// rotate as a funnel shift of the value paired with itself (the APPLE_M path of the .cl)
#if defined(PROBE_MASK) && (PROBE_MASK == 1)
#define ROTL(x, s)  %(head)s%(LV)s(%(SV)s((%(V)s)(0u) - (%(V)s)(s)) & %(SV)s(31)))
#elif defined(PROBE_MASK) && (PROBE_MASK == 2)
#define ROTL(x, s)  %(head)s%(LV)s((%(SV)s(0) - %(SV)s((%(V)s)(s))) & %(SV)s(31)))
#elif defined(PROBE_MASK) && (PROBE_MASK == 3)
#define ROTL(x, s)  %(head)s%(LV)s(%(CV)s((%(V)s)(0u) - (%(V)s)(s)) & %(CV)s(31)))
#else
#define ROTL(x, s)  %(head)s%(LV)s(((%(V)s)(0u) - (%(V)s)(s)) & (%(V)s)(31u)))
#endif
#define ROTL3(x)    %(head)s%(LV)s(29u))
#define ROTL1(x, s) ((uint)(as_type<ulong>(uint2((uint)(x), (uint)(x))) >> ((0u - (uint)(s)) & 31u)))

""" % {"head": head, "V": V, "LV": LV, "SV": SV, "CV": CV}

body = src[src.index("#define P "):]
body, n = re.subn(
    r"__kernel void (\w+)\(\s*__constant const uint \*rc5_72unitwork,\s*volatile __global uint \*outbuf\n"
    r"#if defined\(PROBE_ONE_ARG\)\n  , const uint one\n#endif\n\)",
    r"kernel void \1(constant uint *rc5_72unitwork [[buffer(0)]],\n"
    r"                            device uint *outbuf [[buffer(1)]],\n"
    r"                            constant uint &one_arg [[buffer(2)]],\n"
    r"                            uint3 tpg [[threads_per_threadgroup]],\n"
    r"                            uint3 gid3 [[thread_position_in_grid]])",
    body)
assert n == 1
one_old = ("#if defined(PROBE_ONE_BUF)\n  const uint one = rc5_72unitwork[10];\n"
           "#elif !defined(PROBE_ONE_ARG)\n  const uint one = (uint)get_local_size(1);\n#endif\n")
one_new = ("  #if defined(ONE_LITERAL)\n  const uint one = 1u;\n"
           "  #elif defined(PROBE_ONE_BUF)\n  const uint one = rc5_72unitwork[10];\n"
           "  #elif defined(PROBE_ONE_ARG)\n  const uint one = one_arg;\n"
           "  #else\n  const uint one = tpg.y;\n  #endif\n")
assert body.count(one_old) == 1
body = body.replace(one_old, one_new)
# Metal wants the position and the group size as vectors of the same length
body = body.replace("(uint)get_global_id(0)", "gid3.x").replace("get_global_id(0)", "gid3.x")
body = body.replace("atomic_add(&outbuf[0], 1)",
                    "atomic_fetch_add_explicit((device atomic_uint *)outbuf, 1u, memory_order_relaxed)")
assert "get_global_id" not in body and "atomic_add(" not in body and "__kernel" not in body and "get_local_size" not in body
open(dst_path, "w").write(header + body)
print("wrote", dst_path)
