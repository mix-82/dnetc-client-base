// muladd_probe: does writing the RC5-72 kernels' two-input adds as multiply-adds help on this GPU?
//
// Build and run on macOS, from the folder that holds this file and kernels/:
//   cc -O2 -o muladd_probe muladd_probe.c -framework OpenCL
//   ./muladd_probe | tee result.txt
// (Linux: cc -O2 -o muladd_probe muladd_probe.c -lOpenCL)
//
// It only runs the distributed.net RC5-72 OpenCL kernels on fixed test keys. It needs no network, writes
// no files and does no project work. One run takes about two minutes.
//
// usage: muladd_probe [rounds [launch_ms]]      default 300 rounds of 10 ms launches
// Launches are sized with the host clock. Rates use the GPU's event timestamps when they agree with the
// host clock and the host clock otherwise.
// environment: PROBE_DEVICE=n      use the n-th GPU found (default 0)
//              APPLE_M=n           build with -D APPLE_M=n instead of the value taken from the device name
//              PROBE_HOST_CLOCK=1  time with the host clock only (no profiling queue)
//              PROBE_DEVICE_TYPE=all  also accept OpenCL devices that are not GPUs (for checking the program)
//
// Probe 4. The kernels are the proposed ones (ADD2/ADD3, a multiply-add path that is on only for NVIDIA).
// For each of the 1-, 2- and 4-pipe kernels it builds these variants, with the build options the client
// uses on an Apple GPU (-cl-std=CL1.1 -D APPLE_M=<generation>). "one" is always get_local_size(1), as in
// the proposal; a multiply-add is x * one + y.
//   current           the proposed kernel as the client would run it on Apple (plain adds)
//   all (ADD2)        every two-input add as a multiply-add: t = S + L, L + t and the encryption adds
//   all + ADD3        the same, plus the odd S steps of rounds 2 and 3 as (S[a] + S[b]) * one + L[c]
//   enc only          only the encryption adds
//   t only            only t = S + L of the key schedule
//   L only            only L + t of the key schedule
//   enc + t           the encryption adds and t = S + L
// The 2- and 4-pipe kernels are built with ROUND1_OPT on ("r1 on", today's setting on Apple) and off
// ("r1 off"). Every variant is compared with "current" of the same kernel with ROUND1_OPT on.
// A second build of the 1-pipe "current" kernel shows the noise.
// Every variant is checked first: the three known-answer cases of the client's self test with one work
// item each, then one full-size launch that must find a planted key at the right position.
// It also prints the Mac model and macOS version, the device's compute units, and for every variant what the
// driver reports about the kernel (largest work-group size, SIMD multiple, private and local memory) and a
// fingerprint of the program binary (size, first bytes, hash, format, Apple GPU subtype if one is inside).
// Then every round launches each variant once, in an order that rotates from round to round, and the
// median rate of each variant is printed beside its ratio to "current".

#ifdef __APPLE__
  #define CL_SILENCE_DEPRECATION
  #include <OpenCL/opencl.h>
  #include <sys/sysctl.h>
#else
  #define CL_TARGET_OPENCL_VERSION 120
  #include <CL/cl.h>
#endif
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <sys/utsname.h>

#define SWAP32(x) (((((x) >> 24) | ((x) << 24)) | (((x) & 0x00ff0000) >> 8)) | (((x) & 0x0000ff00) << 8))
#define ROTL(x, s) ((cl_uint)(((x) << ((s) & 31)) | ((x) >> ((32 - ((s) & 31)) & 31))))
#define OUT_WORDS 64
#define NVAR 36

typedef struct
{
  cl_uint hi;
  cl_uint mid;
  cl_uint lo;
  cl_uint plain_lo;
  cl_uint plain_hi;
  cl_uint cypher_lo;
  cl_uint cypher_hi;
} unit_t;

typedef struct
{
  const char *label;
  const char *file;
  const char *extra;   // options added to the client's
  int pipes;
  int base;            // index of the "current" variant this one is compared with
  int ok;
  cl_program prog;
  cl_kernel kern;
  size_t items;
  double *rate;        // by the GPU's event timestamps when the driver gives them, else by the host clock
  double *rate_host;   // by the host clock
} variant_t;

static variant_t v[NVAR] =
{
  { "1-pipe current",              "kernels/cur-1pipe.cl",  "",                                              1,  0, 0, 0, 0, 0, 0, 0 },
  { "1-pipe current again",        "kernels/cur-1pipe.cl",  "",                                              1,  0, 0, 0, 0, 0, 0, 0 },
  { "1-pipe all (ADD2)",           "kernels/p4-1pipe.cl",   " -D PROBE_T -D PROBE_L -D PROBE_E",             1,  0, 0, 0, 0, 0, 0, 0 },
  { "1-pipe all + ADD3",           "kernels/p4-1pipe.cl",   " -D PROBE_T -D PROBE_L -D PROBE_E -D PROBE_S",  1,  0, 0, 0, 0, 0, 0, 0 },
  { "1-pipe enc only",             "kernels/p4-1pipe.cl",   " -D PROBE_E",                                   1,  0, 0, 0, 0, 0, 0, 0 },
  { "1-pipe t only",               "kernels/p4-1pipe.cl",   " -D PROBE_T",                                   1,  0, 0, 0, 0, 0, 0, 0 },
  { "1-pipe L only",               "kernels/p4-1pipe.cl",   " -D PROBE_L",                                   1,  0, 0, 0, 0, 0, 0, 0 },
  { "1-pipe enc + t",              "kernels/p4-1pipe.cl",   " -D PROBE_E -D PROBE_T",                        1,  0, 0, 0, 0, 0, 0, 0 },
  { "2-pipe r1 on  current",       "kernels/cur-2pipe.cl",  "",                                              2,  8, 0, 0, 0, 0, 0, 0 },
  { "2-pipe r1 on  all (ADD2)",    "kernels/p4-2pipe.cl",   " -D PROBE_T -D PROBE_L -D PROBE_E",             2,  8, 0, 0, 0, 0, 0, 0 },
  { "2-pipe r1 on  all + ADD3",    "kernels/p4-2pipe.cl",   " -D PROBE_T -D PROBE_L -D PROBE_E -D PROBE_S",  2,  8, 0, 0, 0, 0, 0, 0 },
  { "2-pipe r1 on  enc only",      "kernels/p4-2pipe.cl",   " -D PROBE_E",                                   2,  8, 0, 0, 0, 0, 0, 0 },
  { "2-pipe r1 on  t only",        "kernels/p4-2pipe.cl",   " -D PROBE_T",                                   2,  8, 0, 0, 0, 0, 0, 0 },
  { "2-pipe r1 on  L only",        "kernels/p4-2pipe.cl",   " -D PROBE_L",                                   2,  8, 0, 0, 0, 0, 0, 0 },
  { "2-pipe r1 on  enc + t",       "kernels/p4-2pipe.cl",   " -D PROBE_E -D PROBE_T",                        2,  8, 0, 0, 0, 0, 0, 0 },
  { "2-pipe r1 off current",       "kernels/p4-2pipe.cl",   " -D PROBE_NO_ROUND1",                           2,  8, 0, 0, 0, 0, 0, 0 },
  { "2-pipe r1 off all (ADD2)",    "kernels/p4-2pipe.cl",   " -D PROBE_NO_ROUND1 -D PROBE_T -D PROBE_L -D PROBE_E", 2,  8, 0, 0, 0, 0, 0, 0 },
  { "2-pipe r1 off all + ADD3",    "kernels/p4-2pipe.cl",   " -D PROBE_NO_ROUND1 -D PROBE_T -D PROBE_L -D PROBE_E -D PROBE_S", 2,  8, 0, 0, 0, 0, 0, 0 },
  { "2-pipe r1 off enc only",      "kernels/p4-2pipe.cl",   " -D PROBE_NO_ROUND1 -D PROBE_E",                2,  8, 0, 0, 0, 0, 0, 0 },
  { "2-pipe r1 off t only",        "kernels/p4-2pipe.cl",   " -D PROBE_NO_ROUND1 -D PROBE_T",                2,  8, 0, 0, 0, 0, 0, 0 },
  { "2-pipe r1 off L only",        "kernels/p4-2pipe.cl",   " -D PROBE_NO_ROUND1 -D PROBE_L",                2,  8, 0, 0, 0, 0, 0, 0 },
  { "2-pipe r1 off enc + t",       "kernels/p4-2pipe.cl",   " -D PROBE_NO_ROUND1 -D PROBE_E -D PROBE_T",     2,  8, 0, 0, 0, 0, 0, 0 },
  { "4-pipe r1 on  current",       "kernels/cur-4pipe.cl",  "",                                              4, 22, 0, 0, 0, 0, 0, 0 },
  { "4-pipe r1 on  all (ADD2)",    "kernels/p4-4pipe.cl",   " -D PROBE_T -D PROBE_L -D PROBE_E",             4, 22, 0, 0, 0, 0, 0, 0 },
  { "4-pipe r1 on  all + ADD3",    "kernels/p4-4pipe.cl",   " -D PROBE_T -D PROBE_L -D PROBE_E -D PROBE_S",  4, 22, 0, 0, 0, 0, 0, 0 },
  { "4-pipe r1 on  enc only",      "kernels/p4-4pipe.cl",   " -D PROBE_E",                                   4, 22, 0, 0, 0, 0, 0, 0 },
  { "4-pipe r1 on  t only",        "kernels/p4-4pipe.cl",   " -D PROBE_T",                                   4, 22, 0, 0, 0, 0, 0, 0 },
  { "4-pipe r1 on  L only",        "kernels/p4-4pipe.cl",   " -D PROBE_L",                                   4, 22, 0, 0, 0, 0, 0, 0 },
  { "4-pipe r1 on  enc + t",       "kernels/p4-4pipe.cl",   " -D PROBE_E -D PROBE_T",                        4, 22, 0, 0, 0, 0, 0, 0 },
  { "4-pipe r1 off current",       "kernels/p4-4pipe.cl",   " -D PROBE_NO_ROUND1",                           4, 22, 0, 0, 0, 0, 0, 0 },
  { "4-pipe r1 off all (ADD2)",    "kernels/p4-4pipe.cl",   " -D PROBE_NO_ROUND1 -D PROBE_T -D PROBE_L -D PROBE_E", 4, 22, 0, 0, 0, 0, 0, 0 },
  { "4-pipe r1 off all + ADD3",    "kernels/p4-4pipe.cl",   " -D PROBE_NO_ROUND1 -D PROBE_T -D PROBE_L -D PROBE_E -D PROBE_S", 4, 22, 0, 0, 0, 0, 0, 0 },
  { "4-pipe r1 off enc only",      "kernels/p4-4pipe.cl",   " -D PROBE_NO_ROUND1 -D PROBE_E",                4, 22, 0, 0, 0, 0, 0, 0 },
  { "4-pipe r1 off t only",        "kernels/p4-4pipe.cl",   " -D PROBE_NO_ROUND1 -D PROBE_T",                4, 22, 0, 0, 0, 0, 0, 0 },
  { "4-pipe r1 off L only",        "kernels/p4-4pipe.cl",   " -D PROBE_NO_ROUND1 -D PROBE_L",                4, 22, 0, 0, 0, 0, 0, 0 },
  { "4-pipe r1 off enc + t",       "kernels/p4-4pipe.cl",   " -D PROBE_NO_ROUND1 -D PROBE_E -D PROBE_T",     4, 22, 0, 0, 0, 0, 0, 0 },
};

static cl_context ctx;
static cl_command_queue q;
static cl_device_id dev;
static cl_mem cbuf;
static cl_mem obuf;
static long n_event_time = 0;   // launches timed by the GPU's event timestamps
static long n_host_time = 0;    // launches where those were missing and the host clock was used
static double last_host = 0;    // host-clock time of the last launch
static double last_event = 0;   // event-timestamp time of the last launch, 0 if the driver gave none
static int use_host = 0;        // 1 = the event timestamps disagree with the host clock; do not use them

static double now(void)
{
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

// 72-bit key in the client's L0 format: value = SWAP32(lo) * 2^40 + SWAP32(mid) * 2^8 + hi
static void key_add(unit_t *u, long long d)
{
  unsigned __int128 k = ((unsigned __int128)SWAP32(u->lo) << 40) | ((unsigned __int128)SWAP32(u->mid) << 8) | (u->hi & 0xff);
  if (d >= 0)
    k += (unsigned __int128)d;
  else
    k -= (unsigned __int128)(-d);
  u->hi = (cl_uint)(k & 0xff);
  cl_uint m = (cl_uint)((k >> 8) & 0xffffffffu);
  cl_uint l = (cl_uint)((k >> 40) & 0xffffffffu);
  u->mid = SWAP32(m);
  u->lo = SWAP32(l);
}

// as FillConstantBuffer() in the client's ocl_1pipe.cpp
static void fill(const unit_t *u, cl_uint iter_offset)
{
  cl_uint c[16];
  memset(c, 0, sizeof(c));
  c[0] = u->hi;
  c[1] = SWAP32(u->mid);
  c[2] = u->lo;
  c[3] = iter_offset;
  c[4] = u->plain_lo;
  c[5] = u->plain_hi;
  c[6] = u->cypher_lo;
  c[7] = u->cypher_hi;
  cl_uint l0 = ROTL(0xBF0A8B1Du + u->lo, 0x1d);
  c[8] = l0;
  c[9] = ROTL(l0 + 0xBF0A8B1Du + 0x5618cb1cu, 3);
  c[10] = 1;   // not read by the kernels of this probe
  clEnqueueWriteBuffer(q, cbuf, CL_TRUE, 0, sizeof(c), c, 0, NULL, NULL);
}

static void clear_out(void)
{
  cl_uint z[OUT_WORDS];
  memset(z, 0, sizeof(z));
  clEnqueueWriteBuffer(q, obuf, CL_TRUE, 0, sizeof(z), z, 0, NULL, NULL);
}

// as ReadResults() in the client: returns -1 error, 0 no full match, 1 full match
static int read_out(cl_uint *cmc, cl_uint *iters_done)
{
  cl_uint o[OUT_WORDS];
  clEnqueueReadBuffer(q, obuf, CL_TRUE, 0, sizeof(o), o, 0, NULL, NULL);
  *cmc = 0;
  *iters_done = 0xffffffffu;
  cl_uint found = o[0];
  if (found == 0)
    return 0;
  if (found >= OUT_WORDS / 2)
    return -1;
  cl_uint fullidx = 0xffffffffu;
  int full = 0;
  for (cl_uint i = 0; i < found; i++)
  {
    if (o[i * 2 + 1] & 0x80000000u)
    {
      fullidx = o[i * 2 + 2];
      full = 1;
      break;
    }
  }
  for (cl_uint i = 1; i <= found; i++)
  {
    cl_uint d = o[i * 2];
    if (d <= fullidx)
    {
      (*cmc)++;
      if ((d > *iters_done) || (d == fullidx) || (*iters_done == 0xffffffffu))
        *iters_done = d;
    }
  }
  return full;
}

// one launch with no local size given, as the client does; returns seconds
static double launch(variant_t *x, size_t items, cl_int *err)
{
  cl_event e;
  double h0 = now();
  *err = clEnqueueNDRangeKernel(q, x->kern, 1, NULL, &items, NULL, 0, NULL, &e);
  if (*err != CL_SUCCESS)
    return -1;
  *err = clWaitForEvents(1, &e);
  last_host = now() - h0;
  cl_ulong t0 = 0;
  cl_ulong t1 = 0;
  cl_int p0 = clGetEventProfilingInfo(e, CL_PROFILING_COMMAND_START, sizeof(t0), &t0, NULL);
  cl_int p1 = clGetEventProfilingInfo(e, CL_PROFILING_COMMAND_END, sizeof(t1), &t1, NULL);
  clReleaseEvent(e);
  if (*err != CL_SUCCESS)
    return -1;
  last_event = 0;
  if (p0 == CL_SUCCESS && p1 == CL_SUCCESS && t1 > t0)
  {
    last_event = (double)(t1 - t0) * 1e-9;
#ifdef PROBE_TEST_EVENT_DIV
    last_event /= PROBE_TEST_EVENT_DIV;   // test only: pretend the driver's timestamps are not nanoseconds
#endif
    if (!use_host)
    {
      n_event_time++;
      return last_event;
    }
  }
  n_host_time++;
  return last_host;
}

static void set_args(variant_t *x)
{
  cl_uint nargs = 0;
  cl_uint one_arg = 1;
  clSetKernelArg(x->kern, 0, sizeof(cbuf), &cbuf);
  clSetKernelArg(x->kern, 1, sizeof(obuf), &obuf);
  clGetKernelInfo(x->kern, CL_KERNEL_NUM_ARGS, sizeof(nargs), &nargs, NULL);
  if (nargs > 2)
    clSetKernelArg(x->kern, 2, sizeof(one_arg), &one_arg);
}

static int check(variant_t *x)
{
  // the three cases from selftest() in the client's ocl_1pipe.cpp, one work item each
  unit_t a = { 0xcc, 0x55555555, 0xaaaaaaaa, 0x21436587, 0xa9cbed0f, 0x12345678, 0x9abcdef0 };
  unit_t b = { 0xb6, 0xb843b603, 0x825d8bd0, 0x6cf2bd15, 0x989e1475, 0xbefcafe7, 0xa6ec745f };
  unit_t c = { 0x2a, 0x47634, 0xba6196cc, 0xc13fb62, 0x7e370fcb, 0x4da0ae1c, 0xd1c60cfb };
  cl_uint cmc;
  cl_uint it;
  cl_int err;
  int r;
  set_args(x);
  clear_out();
  fill(&a, 0);
  launch(x, 1, &err);
  r = read_out(&cmc, &it);
  if (err != CL_SUCCESS || r != 0 || cmc != 0)
  {
    printf("  %-26s case 1 (no match) FAILED (err=%d r=%d cmc=%u)\n", x->label, err, r, cmc);
    return 0;
  }
  clear_out();
  fill(&b, 0);
  launch(x, 1, &err);
  r = read_out(&cmc, &it);
  if (err != CL_SUCCESS || r != 0 || cmc != 1)
  {
    printf("  %-26s case 2 (partial match) FAILED (err=%d r=%d cmc=%u)\n", x->label, err, r, cmc);
    return 0;
  }
  clear_out();
  fill(&c, 0);
  launch(x, 1, &err);
  r = read_out(&cmc, &it);
  if (err != CL_SUCCESS || r != 1 || cmc != 1 || it != 0)
  {
    printf("  %-26s case 3 (full match) FAILED (err=%d r=%d cmc=%u iters=%u)\n", x->label, err, r, cmc, it);
    return 0;
  }
  // full-size launch: start K keys before the full-match key, expect the match at index K
  size_t items = x->items;
  long long K = (long long)(items * (size_t)x->pipes) * 7 / 10 + 13;
  unit_t s = c;
  key_add(&s, -K);
  clear_out();
  fill(&s, 0);
  launch(x, items, &err);
  r = read_out(&cmc, &it);
  if (err != CL_SUCCESS || r != 1 || (long long)it != K)
  {
    printf("  %-26s full-size launch FAILED (err=%d r=%d cmc=%u found at %u, expected %lld)\n", x->label, err, r, cmc, it, K);
    return 0;
  }
  printf("  %-26s passed: cases 1-3, and the planted key found at %lld of %zu keys in one launch\n",
         x->label, K, items * (size_t)x->pipes);
  return 1;
}

static int cmpd(const void *x, const void *y)
{
  double a = *(const double *)x;
  double b = *(const double *)y;
  if (a < b)
    return -1;
  if (a > b)
    return 1;
  return 0;
}

static double median(const double *a, int n)
{
  double *t = malloc(sizeof(double) * (size_t)n);
  memcpy(t, a, sizeof(double) * (size_t)n);
  qsort(t, (size_t)n, sizeof(double), cmpd);
  double m = t[n / 2];
  free(t);
  return m;
}

static char *slurp(const char *path)
{
  FILE *f = fopen(path, "rb");
  if (!f)
    return NULL;
  fseek(f, 0, SEEK_END);
  long n = ftell(f);
  rewind(f);
  char *s = calloc((size_t)n + 1, 1);
  if (fread(s, 1, (size_t)n, f) != (size_t)n)
  {
    fclose(f);
    free(s);
    return NULL;
  }
  fclose(f);
  return s;
}

// What the driver says about a built kernel, and a fingerprint of the program binary it returns: size, first
// bytes, FNV-1a 64-bit hash, the format if the first bytes show it, and the subtype of any Apple GPU Mach-O
// image inside (cputype 0x01000013). Nothing is written to disk.
static void kernel_info(variant_t *x)
{
  size_t wg = 0;
  size_t mult = 0;
  cl_ulong priv = 0;
  cl_ulong loc = 0;
  clGetKernelWorkGroupInfo(x->kern, dev, CL_KERNEL_WORK_GROUP_SIZE, sizeof(wg), &wg, NULL);
  clGetKernelWorkGroupInfo(x->kern, dev, CL_KERNEL_PREFERRED_WORK_GROUP_SIZE_MULTIPLE, sizeof(mult), &mult, NULL);
  clGetKernelWorkGroupInfo(x->kern, dev, CL_KERNEL_PRIVATE_MEM_SIZE, sizeof(priv), &priv, NULL);
  clGetKernelWorkGroupInfo(x->kern, dev, CL_KERNEL_LOCAL_MEM_SIZE, sizeof(loc), &loc, NULL);
  printf("  %-26s kernel: work-group max %zu, multiple %zu, private %llu bytes, local %llu bytes\n",
         "", wg, mult, (unsigned long long)priv, (unsigned long long)loc);

  size_t bsize = 0;
  if (clGetProgramInfo(x->prog, CL_PROGRAM_BINARY_SIZES, sizeof(bsize), &bsize, NULL) != CL_SUCCESS || bsize == 0)
  {
    printf("  %-26s binary: none returned\n", "");
    return;
  }
  unsigned char *b = malloc(bsize);
  if (!b)
    return;
  unsigned char *bp[1];
  bp[0] = b;
  if (clGetProgramInfo(x->prog, CL_PROGRAM_BINARIES, sizeof(bp), bp, NULL) != CL_SUCCESS)
  {
    printf("  %-26s binary: %zu bytes, could not be read\n", "", bsize);
    free(b);
    return;
  }
  unsigned long long h = 0xcbf29ce484222325ULL;
  for (size_t k = 0; k < bsize; k++)
  {
    h ^= b[k];
    h *= 0x100000001b3ULL;
  }
  char head[40] = {0};
  for (size_t k = 0; k < 16 && k < bsize; k++)
    snprintf(head + 2 * k, 3, "%02x", b[k]);
  const char *fmt = "unknown format";
  if (bsize >= 4 && b[0] == 0xcf && b[1] == 0xfa && b[2] == 0xed && b[3] == 0xfe)
    fmt = "Mach-O 64-bit";
  else if (bsize >= 4 && b[0] == 0xca && b[1] == 0xfe && b[2] == 0xba && b[3] == 0xbe)
    fmt = "fat Mach-O";
  else if (bsize >= 4 && b[0] == 0xde && b[1] == 0xc0 && b[2] == 0x17 && b[3] == 0x0b)
    fmt = "LLVM bitcode wrapper";
  else if (bsize >= 4 && b[0] == 'B' && b[1] == 'C' && b[2] == 0xc0 && b[3] == 0xde)
    fmt = "LLVM bitcode";
  else if (bsize >= 4 && b[0] == 0x7f && b[1] == 'E' && b[2] == 'L' && b[3] == 'F')
    fmt = "ELF";
  else if (bsize >= 4 && b[0] == 'M' && b[1] == 'T' && b[2] == 'L' && b[3] == 'B')
    fmt = "Metal library";
  else if (bsize >= 8 && memcmp(b, "bplist00", 8) == 0)
    fmt = "binary property list";
  else if (bsize >= 2 && b[0] == '/' && b[1] == '/')
    fmt = "text";
  printf("  %-26s binary: %zu bytes, starts %s, fnv1a64 %016llx, %s\n", "", bsize, head, h, fmt);
  // a small property list holds names, not code: print its text strings (runs of 4 or more printable bytes)
  if (bsize <= 4096 && bsize >= 8 && memcmp(b, "bplist00", 8) == 0)
  {
    char strs[1024] = {0};
    size_t used = 0;
    size_t run = 0;
    for (size_t k = 8; k <= bsize; k++)
    {
      if (k < bsize && b[k] >= 0x20 && b[k] < 0x7f)
      {
        run++;
        continue;
      }
      if (run >= 4 && used + run + 3 < sizeof(strs))
      {
        if (used > 0)
        {
          strs[used++] = ' ';
          strs[used++] = '|';
          strs[used++] = ' ';
        }
        memcpy(strs + used, b + k - run, run);
        used += run;
      }
      run = 0;
    }
    printf("  %-26s binary: strings: %s\n", "", strs);
  }
  // Apple GPU Mach-O images anywhere in it: thin header (magic cffaedfe, cputype 13 00 00 01, subtype after it)
  int found = 0;
  for (size_t k = 0; k + 12 <= bsize && found < 4; k++)
  {
    if (b[k] == 0xcf && b[k + 1] == 0xfa && b[k + 2] == 0xed && b[k + 3] == 0xfe &&
        b[k + 4] == 0x13 && b[k + 5] == 0x00 && b[k + 6] == 0x00 && b[k + 7] == 0x01)
    {
      unsigned sub = b[k + 8] | (b[k + 9] << 8) | (b[k + 10] << 16) | ((unsigned)b[k + 11] << 24);
      printf("  %-26s binary: Apple GPU Mach-O image at offset %zu, subtype %#x\n", "", k, sub);
      found++;
    }
  }
  free(b);
}

int main(int argc, char **argv)
{
  int rounds = 300;
  double target = 10e-3;
  if (argc > 1)
    rounds = atoi(argv[1]);
  if (argc > 2)
    target = atof(argv[2]) * 1e-3;
  if (rounds < 1 || target <= 0)
  {
    fprintf(stderr, "usage: muladd_probe [rounds [launch_ms]]\n");
    return 2;
  }
  setvbuf(stdout, NULL, _IOLBF, 0);
  printf("muladd_probe 4.1 (proposed ADD2/ADD3 kernels; multiply-add patterns and ROUND1_OPT on/off)\n");
  struct utsname un;
  if (uname(&un) == 0)
    printf("system: %s %s %s\n", un.sysname, un.release, un.machine);
#ifdef __APPLE__
  {
    char model[64] = {0};
    char osver[32] = {0};
    char osbuild[32] = {0};
    size_t len = sizeof(model) - 1;
    sysctlbyname("hw.model", model, &len, NULL, 0);
    len = sizeof(osver) - 1;
    sysctlbyname("kern.osproductversion", osver, &len, NULL, 0);
    len = sizeof(osbuild) - 1;
    sysctlbyname("kern.osversion", osbuild, &len, NULL, 0);
    printf("mac: model %s, macOS %s (%s)\n", model, osver, osbuild);
  }
#endif

  // the first GPU, or the PROBE_DEVICE-th
  int want = 0;
  if (getenv("PROBE_DEVICE"))
    want = atoi(getenv("PROBE_DEVICE"));
  cl_device_type dtype = CL_DEVICE_TYPE_GPU;
  if (getenv("PROBE_DEVICE_TYPE") && strcmp(getenv("PROBE_DEVICE_TYPE"), "all") == 0)
    dtype = CL_DEVICE_TYPE_ALL;
  cl_platform_id plats[8];
  cl_uint np = 0;
  clGetPlatformIDs(8, plats, &np);
  dev = 0;
  cl_platform_id plat = 0;
  int seen = 0;
  for (cl_uint i = 0; i < np && !dev; i++)
  {
    cl_device_id d[8];
    cl_uint nd = 0;
    if (clGetDeviceIDs(plats[i], dtype, 8, d, &nd) != CL_SUCCESS)
      continue;
    for (cl_uint j = 0; j < nd && !dev; j++)
    {
      if (seen == want)
      {
        dev = d[j];
        plat = plats[i];
      }
      seen++;
    }
  }
  if (!dev)
  {
    printf("no OpenCL %s device found (%u platforms, %d devices)\n", (dtype == CL_DEVICE_TYPE_GPU) ? "GPU" : "", np, seen);
    return 1;
  }
  char pname[256] = {0};
  char dname[256] = {0};
  char dvendor[256] = {0};
  char dver[256] = {0};
  char drv[256] = {0};
  clGetPlatformInfo(plat, CL_PLATFORM_NAME, sizeof(pname), pname, NULL);
  clGetDeviceInfo(dev, CL_DEVICE_NAME, sizeof(dname), dname, NULL);
  clGetDeviceInfo(dev, CL_DEVICE_VENDOR, sizeof(dvendor), dvendor, NULL);
  clGetDeviceInfo(dev, CL_DEVICE_VERSION, sizeof(dver), dver, NULL);
  clGetDeviceInfo(dev, CL_DRIVER_VERSION, sizeof(drv), drv, NULL);
  printf("platform: %s\ndevice: %s (%s), %s, driver %s\n", pname, dname, dvendor, dver, drv);
  cl_uint cus = 0;
  cl_uint mhz = 0;
  size_t dwg = 0;
  clGetDeviceInfo(dev, CL_DEVICE_MAX_COMPUTE_UNITS, sizeof(cus), &cus, NULL);
  clGetDeviceInfo(dev, CL_DEVICE_MAX_CLOCK_FREQUENCY, sizeof(mhz), &mhz, NULL);
  clGetDeviceInfo(dev, CL_DEVICE_MAX_WORK_GROUP_SIZE, sizeof(dwg), &dwg, NULL);
  printf("compute units: %u, max clock %u MHz, max work-group size %zu\n", cus, mhz, dwg);

  // the chip generation as the client's GetAppleComputeCapability() takes it from the device name
  int apple_m = 0;
  char *m_ptr = strstr(dname, "Apple M");
  if (m_ptr != NULL)
  {
    char *end_ptr = NULL;
    long parsed = strtol(m_ptr + 7, &end_ptr, 10);
    if (parsed > 0 && end_ptr != (m_ptr + 7))
      apple_m = (int)parsed;
  }
  if (getenv("APPLE_M"))
  {
    apple_m = atoi(getenv("APPLE_M"));
    printf("APPLE_M set from the environment\n");
  }
  else if (strcmp(pname, "Apple") != 0 || strncmp(dvendor, "Apple", 5) != 0)
    printf("note: not an Apple GPU on Apple's OpenCL; the client would not use -D APPLE_M here\n");
  if (apple_m < 1)
  {
    printf("note: no chip generation in the device name; using -D APPLE_M=1 so that the Apple path is on\n");
    apple_m = 1;
  }
  char base_opts[64];
  snprintf(base_opts, sizeof(base_opts), "-cl-std=CL1.1 -D APPLE_M=%d", apple_m);
  printf("build options: \"%s\"\n", base_opts);
  printf("%d rounds, launches of about %.1f ms\n", rounds, target * 1e3);

  cl_int st;
  ctx = clCreateContext(NULL, 1, &dev, NULL, NULL, &st);
  if (st != CL_SUCCESS)
  {
    printf("clCreateContext failed %d\n", st);
    return 1;
  }
  q = 0;
  st = CL_INVALID_VALUE;
  if (!getenv("PROBE_HOST_CLOCK"))
    q = clCreateCommandQueue(ctx, dev, CL_QUEUE_PROFILING_ENABLE, &st);
  if (st != CL_SUCCESS)
  {
    printf("no profiling queue; using a plain queue and the host clock\n");
    q = clCreateCommandQueue(ctx, dev, 0, &st);
    if (st != CL_SUCCESS)
    {
      printf("clCreateCommandQueue failed %d\n", st);
      return 1;
    }
  }
  cbuf = clCreateBuffer(ctx, CL_MEM_READ_ONLY, sizeof(cl_uint) * 16, NULL, &st);
  obuf = clCreateBuffer(ctx, CL_MEM_READ_WRITE, sizeof(cl_uint) * OUT_WORDS, NULL, &st);

  printf("\nbuilding and sizing:\n");
  double round_host = 0;        // host-clock time of one launch of every variant
  double clock_ratio_sum = 0;   // event-timestamp time / host-clock time, summed over the variants
  int clock_ratio_n = 0;
  unit_t nomatch = { 0xcc, 0x55555555, 0xaaaaaaaa, 0x21436587, 0xa9cbed0f, 0x12345678, 0x9abcdef0 };
  for (int i = 0; i < NVAR; i++)
  {
    char opts[160];
    snprintf(opts, sizeof(opts), "%s%s", base_opts, v[i].extra);
    char *src = slurp(v[i].file);
    if (!src)
    {
      printf("  %-26s cannot read %s (run from the folder that holds kernels/)\n", v[i].label, v[i].file);
      continue;
    }
    const char *s = src;
    v[i].prog = clCreateProgramWithSource(ctx, 1, &s, NULL, &st);
    double b0 = now();
    st = clBuildProgram(v[i].prog, 1, &dev, opts, NULL, NULL);
    double btime = now() - b0;
    free(src);
    if (st != CL_SUCCESS)
    {
      static char log[16384];
      memset(log, 0, sizeof(log));
      clGetProgramBuildInfo(v[i].prog, dev, CL_PROGRAM_BUILD_LOG, sizeof(log) - 1, log, NULL);
      printf("  %-26s BUILD FAILED %d with \"%s\"\n%s\n", v[i].label, st, opts, log);
      continue;
    }
    char kname[64];
    snprintf(kname, sizeof(kname), "ocl_rc572_%dpipe", v[i].pipes);
    v[i].kern = clCreateKernel(v[i].prog, kname, &st);
    if (st != CL_SUCCESS)
    {
      printf("  %-26s no kernel %s (%d)\n", v[i].label, kname, st);
      continue;
    }
    set_args(&v[i]);
    // size the launch: a "no match" unit, grown until one launch takes about the target time by the
    // host clock (not by the event timestamps: some drivers do not report those in nanoseconds)
    fill(&nomatch, 0);
    size_t items = 1 << 14;
    cl_int err = CL_SUCCESS;
    int bad = 0;
    for (int k = 0; k < 10; k++)
    {
      double t = launch(&v[i], items, &err);
      if (err != CL_SUCCESS || t <= 0 || last_host <= 0)
      {
        bad = 1;
        break;
      }
      double wanted = (double)items * target / last_host;
      if (wanted > (double)items * 16.0)
        wanted = (double)items * 16.0;
      items = ((size_t)wanted + 1023) / 1024 * 1024;
      if (items < 1024)
        items = 1024;
    }
    if (!bad)
    {
      // one launch of the final size: its time is used for the estimate and to compare the two clocks
      double t = launch(&v[i], items, &err);
      if (err != CL_SUCCESS || t <= 0 || last_host <= 0)
        bad = 1;
    }
    if (bad)
    {
      printf("  %-26s launch failed while sizing (%d)\n", v[i].label, err);
      continue;
    }
    round_host += last_host;
    if (last_event > 0)
    {
      clock_ratio_sum += last_event / last_host;
      clock_ratio_n++;
    }
    v[i].items = items;
    v[i].rate = calloc((size_t)rounds, sizeof(double));
    v[i].rate_host = calloc((size_t)rounds, sizeof(double));
    v[i].ok = 1;
    printf("  %-26s %s \"%s\": built in %.2f s, %zu work items (%zu keys) per launch\n",
           v[i].label, v[i].file, opts, btime, items, items * (size_t)v[i].pipes);
    kernel_info(&v[i]);
  }

  if (clock_ratio_n > 0)
  {
    double clock_ratio = clock_ratio_sum / clock_ratio_n;
    printf("one launch by the event timestamps / by the host clock: %.4f\n", clock_ratio);
    if (clock_ratio < 0.5 || clock_ratio > 1.1)
    {
      printf("note: the event timestamps do not agree with the host clock; every rate below uses the host clock\n");
      use_host = 1;
    }
  }

  printf("\ncorrectness:\n");
  for (int i = 0; i < NVAR; i++)
  {
    if (v[i].ok && !check(&v[i]))
      v[i].ok = 0;
  }

  // timed rounds; the order rotates every round
  n_event_time = 0;
  n_host_time = 0;
  unit_t a = nomatch;
  int step = rounds / 10;
  if (step < 1)
    step = 1;
  printf("\ntimed part: %d rounds, about %.0f s in all; a line is printed every %d rounds\n",
         rounds, round_host * rounds, step);
  double started = now();
  for (int r = 0; r < rounds; r++)
  {
    for (int j = 0; j < NVAR; j++)
    {
      variant_t *x = &v[(j + r) % NVAR];
      if (!x->ok)
        continue;
      fill(&a, 0);
      cl_int err;
      double t = launch(x, x->items, &err);
      if (err != CL_SUCCESS || t <= 0)
      {
        printf("launch of %s failed in round %d (%d); dropped\n", x->label, r, err);
        x->ok = 0;
        continue;
      }
      x->rate[r] = (double)(x->items * (size_t)x->pipes) / t;
      x->rate_host[r] = (double)(x->items * (size_t)x->pipes) / last_host;
    }
    key_add(&a, 0x1234567);
    if ((r + 1) % step == 0 && r + 1 < rounds)
      printf("  round %d of %d done, %.0f s\n", r + 1, rounds, now() - started);
  }
  printf("\ntimed part took %.1f s; launches timed by the GPU's event timestamps: %ld, by the host clock: %ld\n",
         now() - started, n_event_time, n_host_time);
  printf("\nresults, Mkeys/s (median of %d rounds)\n", rounds);
  printf("%-26s %10s %10s %10s %12s %12s\n", "variant", "median", "best", "worst", "vs current", "host clock");
  double *ratio = malloc(sizeof(double) * (size_t)rounds);
  for (int i = 0; i < NVAR; i++)
  {
    if (!v[i].ok)
    {
      printf("%-26s %10s\n", v[i].label, "failed");
      continue;
    }
    double best = 0;
    double worst = 1e30;
    for (int r = 0; r < rounds; r++)
    {
      if (v[i].rate[r] > best)
        best = v[i].rate[r];
      if (v[i].rate[r] < worst)
        worst = v[i].rate[r];
      if (v[v[i].base].ok)
        ratio[r] = v[i].rate[r] / v[v[i].base].rate[r];
    }
    char vs[32] = "";
    if (v[v[i].base].ok && v[i].base != i)
      snprintf(vs, sizeof(vs), "%+.2f%%", (median(ratio, rounds) - 1.0) * 100.0);
    printf("%-26s %10.2f %10.2f %10.2f %12s %12.2f\n", v[i].label, median(v[i].rate, rounds) * 1e-6, best * 1e-6,
           worst * 1e-6, vs, median(v[i].rate_host, rounds) * 1e-6);
  }
  free(ratio);
  printf("\n\"vs current\" is the median over the rounds of this variant's rate divided by the rate of the\n"
         "\"current\" kernel (ROUND1_OPT on) with the same number of pipes in the same round. \"1-pipe current\n"
         "again\" is the same code built twice, so its figure shows the noise.\n");
  return 0;
}
