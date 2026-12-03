// probe v3: small kernels for Qualcomm's OpenCL compiler, compile only (clbindump saves the binaries).
// Every kernel takes (o, a, b): a = values, b = amounts or a second value. OpenCL C reduces 32-bit shift
// amounts modulo 32, so a shift by 35 equals a shift by 3 and a shift by (0u - 29u) equals a shift by 3.

#define SWAP(x) (((x) >> 24) | (((x) >> 8) & 0x0000ff00u) | (((x) << 8) & 0x00ff0000u) | ((x) << 24))

// ---- constant shift amounts (spelling B broke the client's key-carry branch) ----

__kernel void p3_const_b29(__global uint *o, __global const uint *a, __global const uint *b)
{
  uint i = (uint)get_global_id(0);
  uint x = a[i];
  o[i] = (x << 29u) | (x >> (0u - 29u));
}

__kernel void p3_const_new2_29(__global uint *o, __global const uint *a, __global const uint *b)
{
  uint i = (uint)get_global_id(0);
  uint x = a[i];
  o[i] = (x << (29u & 31u)) | (x >> ((0u - 29u) & 31u));
}

__kernel void p3_const_rotate29(__global uint *o, __global const uint *a, __global const uint *b)
{
  uint i = (uint)get_global_id(0);
  o[i] = rotate(a[i], 29u);
}

__kernel void p3_const_b3(__global uint *o, __global const uint *a, __global const uint *b)
{
  uint i = (uint)get_global_id(0);
  uint x = a[i];
  o[i] = (x << 3u) | (x >> (0u - 3u));
}

__kernel void p3_shr_neg3(__global uint *o, __global const uint *a, __global const uint *b)
{
  uint i = (uint)get_global_id(0);
  o[i] = a[i] >> (0u - 3u);
}

__kernel void p3_shr_35(__global uint *o, __global const uint *a, __global const uint *b)
{
  uint i = (uint)get_global_id(0);
  o[i] = a[i] >> 35u;
}

__kernel void p3_shl_32(__global uint *o, __global const uint *a, __global const uint *b)
{
  uint i = (uint)get_global_id(0);
  o[i] = a[i] << 32u;
}

// The client's key-carry branch (rc5-1pipe.cl), with each spelling: L0 = ROTL(K + SWAP(w), 29), S1 = ROTL(L0 + K + K2, 3).
__kernel void p3_carry_b(__global uint *o, __global const uint *a, __global const uint *b)
{
  uint i = (uint)get_global_id(0);
  uint w = SWAP(a[i]) + 1u;
  uint v = 0xBF0A8B1Du + SWAP(w);
  uint l0 = (v << 0x1du) | (v >> (0u - 0x1du));
  uint u = l0 + 0xBF0A8B1Du + 0x5618cb1cu;
  uint s1 = (u << 3u) | (u >> (0u - 3u));
  o[2 * i] = l0;
  o[2 * i + 1] = s1;
}

__kernel void p3_carry_new2(__global uint *o, __global const uint *a, __global const uint *b)
{
  uint i = (uint)get_global_id(0);
  uint w = SWAP(a[i]) + 1u;
  uint v = 0xBF0A8B1Du + SWAP(w);
  uint l0 = (v << (0x1du & 31u)) | (v >> ((0u - 0x1du) & 31u));
  uint u = l0 + 0xBF0A8B1Du + 0x5618cb1cu;
  uint s1 = (u << (3u & 31u)) | (u >> ((0u - 3u) & 31u));
  o[2 * i] = l0;
  o[2 * i + 1] = s1;
}

__kernel void p3_carry_rotate(__global uint *o, __global const uint *a, __global const uint *b)
{
  uint i = (uint)get_global_id(0);
  uint w = SWAP(a[i]) + 1u;
  uint v = 0xBF0A8B1Du + SWAP(w);
  uint l0 = rotate(v, 0x1du);
  uint s1 = rotate(l0 + 0xBF0A8B1Du + 0x5618cb1cu, 3u);
  o[2 * i] = l0;
  o[2 * i + 1] = s1;
}

// ---- variable rotate spellings not tried before ----

__kernel void p3_rotate_masked(__global uint *o, __global const uint *a, __global const uint *b)
{
  uint i = (uint)get_global_id(0);
  o[i] = rotate(a[i], b[i] & 31u);
}

__kernel void p3_funnel64(__global uint *o, __global const uint *a, __global const uint *b)
{
  uint i = (uint)get_global_id(0);
  uint x = a[i];
  o[i] = (uint)(as_ulong((uint2)(x, x)) >> ((0u - b[i]) & 31u));
}

__kernel void p3_rotl3_shifts(__global uint *o, __global const uint *a, __global const uint *b)
{
  uint i = (uint)get_global_id(0);
  uint x = a[i];
  o[i] = (x << 3u) | (x >> 29u);
}

// ---- one key-schedule step and one encryption half-round with the new2 spelling ----

__kernel void p3_ks_step_new2(__global uint *o, __global const uint *a, __global const uint *b)
{
  uint i = (uint)get_global_id(0);
  uint s = a[2 * i];
  uint l = a[2 * i + 1];
  uint av = b[2 * i];
  uint bv = b[2 * i + 1];
  uint A = rotate(s + av + bv, 3u);
  uint t = A + bv;
  uint v = l + t;
  uint B = (v << (t & 31u)) | (v >> ((0u - t) & 31u));
  o[2 * i] = A;
  o[2 * i + 1] = B;
}

__kernel void p3_encrypt_half_new2(__global uint *o, __global const uint *a, __global const uint *b)
{
  uint i = (uint)get_global_id(0);
  uint x = a[2 * i] ^ b[i];
  uint n = b[i];
  o[i] = ((x << (n & 31u)) | (x >> ((0u - n) & 31u))) + a[2 * i + 1];
}
