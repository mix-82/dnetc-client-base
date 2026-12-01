// Small kernels with one operation each, so the compiled code shows how each is encoded.
// Every input comes from memory per work item, so nothing can be folded at compile time.

__kernel void p_add(__global uint *o, __global const uint *a, __global const uint *b)
{
  uint i = (uint)get_global_id(0);
  o[i] = a[i] + b[i];
}

__kernel void p_add3(__global uint *o, __global const uint *a, __global const uint *b, __global const uint *c)
{
  uint i = (uint)get_global_id(0);
  o[i] = a[i] + b[i] + c[i];
}

__kernel void p_rotl_var(__global uint *o, __global const uint *a, __global const uint *b)
{
  uint i = (uint)get_global_id(0);
  o[i] = rotate(a[i], b[i]);
}

__kernel void p_rotl3(__global uint *o, __global const uint *a)
{
  uint i = (uint)get_global_id(0);
  o[i] = rotate(a[i], 3u);
}

__kernel void p_rotr_var_shifts(__global uint *o, __global const uint *a, __global const uint *b)
{
  uint i = (uint)get_global_id(0);
  uint x = a[i];
  uint s = b[i] & 31u;
  o[i] = (x >> s) | (x << ((32u - s) & 31u));
}

__kernel void p_encrypt_half(__global uint *o, __global const uint *a, __global const uint *b, __global const uint *s)
{
  uint i = (uint)get_global_id(0);
  o[i] = rotate(a[i] ^ b[i], b[i]) + s[i];
}

__kernel void p_ks_step(__global uint *o, __global const uint *sv, __global const uint *l, __global const uint *av, __global const uint *bv)
{
  uint i = (uint)get_global_id(0);
  uint A = rotate(sv[i] + av[i] + bv[i], 3u);
  uint t = A + bv[i];
  uint B = rotate(l[i] + t, t);
  o[2 * i] = A;
  o[2 * i + 1] = B;
}
