#!/usr/bin/env python3
# Convert one of probe 4's rc5-72 OpenCL kernels (probe4/kernels/p4-<n>pipe.cl) to Metal Shading Language, to
# see offline what Apple's GPU compiler makes of each multiply-add pattern on every GPU target. The kernel
# body from "#define P" on is kept verbatim. Replaced: the macro block above it (rotates in the form the
# client uses on Apple GPUs, ADD2/ADD3 as plain adds as on Apple, the probe's P4_* switches), the kernel
# signature, get_global_id(), get_local_size(1) and atomic_add(). Compile-time switches (metal -D):
#   -DPROBE_T=1 -DPROBE_L=1 -DPROBE_E=1 -DPROBE_S=1   the add sites as multiply-adds, as in the .cl
#   -DROUND1_OPT=1     ROUND1_OPT on (the client has it on for Apple GPUs in the 2- and 4-pipe kernels)
#   -DONE_LITERAL=1    the multiplier is the literal 1 (control: must give the same code as no switch)
# usage: cl2metal4.py probe4/kernels/p4-<n>pipe.cl out.metal pipes
import sys

src_path, dst_path, pipes = sys.argv[1], sys.argv[2], int(sys.argv[3])
src = open(src_path).read()
V = "uint" if pipes == 1 else "uint%d" % pipes
LV = "ulong" if pipes == 1 else "ulong%d" % pipes
pair = {1: "uint2((uint)(x), (uint)(x))", 2: "((uint2)(x)).xxyy", 4: "((uint4)(x)).xxyyzzww"}[pipes]
head = "%s(as_type<%s>(%s) >> " % (V, LV, pair)

header = """#include <metal_stdlib>
using namespace metal;

#define SWAP(x) (((uint)(x) << 24) | (((uint)(x) & 0x0000FF00u) << 8) | (((uint)(x) >> 8) & 0x0000FF00u) | ((uint)(x) >> 24))

// rotate as a funnel shift of the value paired with itself (the APPLE_M path of the .cl)
#define ROTL(x, s)  %(head)s%(LV)s(((%(V)s)(0u) - (%(V)s)(s)) & (%(V)s)(31u)))
#define ROTL3(x)    %(head)s%(LV)s(29u))
#define ROTL1(x, s) ((uint)(as_type<ulong>(uint2((uint)(x), (uint)(x))) >> ((0u - (uint)(s)) & 31u)))

// ADD2/ADD3 as on Apple GPUs (plain adds); the probe's switches as in the .cl
#define ADD2(x, y) ((x) + (y))
#define ADD3(x, y, z) ((x) + (y) + (z))
#if defined(PROBE_T)
  #define P4_T(x, y) ((x) * one + (y))
#else
  #define P4_T(x, y) ADD2(x, y)
#endif
#if defined(PROBE_L)
  #define P4_L(x, y) ((x) * one + (y))
#else
  #define P4_L(x, y) ADD2(x, y)
#endif
#if defined(PROBE_E)
  #define P4_E(x, y) ((x) * one + (y))
#else
  #define P4_E(x, y) ADD2(x, y)
#endif
#if defined(PROBE_S)
  #define P4_S(x, y, z) (((x) + (y)) * one + (z))
#else
  #define P4_S(x, y, z) ADD3(x, y, z)
#endif

""" % {"head": head, "V": V, "LV": LV}

body = src[src.index("#define P "):]
sig_old = "__kernel void ocl_rc572_%dpipe( __constant const uint *rc5_72unitwork, volatile __global uint *outbuf)" % pipes
sig_new = ("kernel void ocl_rc572_%dpipe(constant uint *rc5_72unitwork [[buffer(0)]],\n"
           "                            device uint *outbuf [[buffer(1)]],\n"
           "                            uint3 tpg [[threads_per_threadgroup]],\n"
           "                            uint3 gid3 [[thread_position_in_grid]])") % pipes
assert body.count(sig_old) == 1
body = body.replace(sig_old, sig_new)
one_old = "  const uint one = (uint)get_local_size(1);\n"
one_new = "  #if defined(ONE_LITERAL)\n  const uint one = 1u;\n  #else\n  const uint one = tpg.y;\n  #endif\n"
assert body.count(one_old) == 1
body = body.replace(one_old, one_new)
body = body.replace("(uint)get_global_id(0)", "gid3.x").replace("get_global_id(0)", "gid3.x")
body = body.replace("atomic_add(&outbuf[0], 1)",
                    "atomic_fetch_add_explicit((device atomic_uint *)outbuf, 1u, memory_order_relaxed)")
for bad in ("get_global_id", "atomic_add(", "__kernel", "get_local_size", "__global", "__constant"):
    assert bad not in body, bad
open(dst_path, "w").write(header + body)
print("wrote", dst_path)
