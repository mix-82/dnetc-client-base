// check3: run the probe 3 kernels (probe.cl) on every OpenCL GPU and compare each result with a CPU reference.
// Built three times per GPU: with the dnetc client's option (-cl-std=CL1.1), with -cl-opt-disable added, and with
// no options. For a kernel with wrong results it prints the first few items (input, GPU result, expected).
//
// usage: check3 [probe.cl] [any]       "any" also accepts CPU devices (for testing on a PC with PoCL)
// exit code: 0 all results correct, 1 some results wrong, 2 no OpenCL, no device or an OpenCL error
//
// OpenCL is loaded at run time (OpenCL.dll / libOpenCL.so.1), so no OpenCL library is needed to build it.

#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
  #include <windows.h>
#else
  #include <dlfcn.h>
#endif

#define CLFN(ret, name, args) typedef ret (CL_API_CALL *t_##name) args; static t_##name p_##name;
CLFN(cl_int, clGetPlatformIDs, (cl_uint, cl_platform_id *, cl_uint *))
CLFN(cl_int, clGetPlatformInfo, (cl_platform_id, cl_platform_info, size_t, void *, size_t *))
CLFN(cl_int, clGetDeviceIDs, (cl_platform_id, cl_device_type, cl_uint, cl_device_id *, cl_uint *))
CLFN(cl_int, clGetDeviceInfo, (cl_device_id, cl_device_info, size_t, void *, size_t *))
CLFN(cl_context, clCreateContext, (const cl_context_properties *, cl_uint, const cl_device_id *,
                                   void (CL_CALLBACK *)(const char *, const void *, size_t, void *), void *, cl_int *))
CLFN(cl_command_queue, clCreateCommandQueue, (cl_context, cl_device_id, cl_command_queue_properties, cl_int *))
CLFN(cl_program, clCreateProgramWithSource, (cl_context, cl_uint, const char **, const size_t *, cl_int *))
CLFN(cl_int, clBuildProgram, (cl_program, cl_uint, const cl_device_id *, const char *,
                              void (CL_CALLBACK *)(cl_program, void *), void *))
CLFN(cl_int, clGetProgramBuildInfo, (cl_program, cl_device_id, cl_program_build_info, size_t, void *, size_t *))
CLFN(cl_kernel, clCreateKernel, (cl_program, const char *, cl_int *))
CLFN(cl_int, clSetKernelArg, (cl_kernel, cl_uint, size_t, const void *))
CLFN(cl_mem, clCreateBuffer, (cl_context, cl_mem_flags, size_t, void *, cl_int *))
CLFN(cl_int, clEnqueueNDRangeKernel, (cl_command_queue, cl_kernel, cl_uint, const size_t *, const size_t *,
                                      const size_t *, cl_uint, const cl_event *, cl_event *))
CLFN(cl_int, clEnqueueReadBuffer, (cl_command_queue, cl_mem, cl_bool, size_t, size_t, void *, cl_uint,
                                   const cl_event *, cl_event *))
CLFN(cl_int, clEnqueueWriteBuffer, (cl_command_queue, cl_mem, cl_bool, size_t, size_t, const void *, cl_uint,
                                    const cl_event *, cl_event *))
CLFN(cl_int, clReleaseKernel, (cl_kernel))
CLFN(cl_int, clReleaseProgram, (cl_program))
CLFN(cl_int, clReleaseMemObject, (cl_mem))
CLFN(cl_int, clReleaseCommandQueue, (cl_command_queue))
CLFN(cl_int, clReleaseContext, (cl_context))

static int load_opencl(void)
{
  void *lib = NULL;
#ifdef _WIN32
  lib = (void *)LoadLibraryA("OpenCL.dll");
  #define LOADFN(name) p_##name = (t_##name)GetProcAddress((HMODULE)lib, #name); if (p_##name == NULL) missing = #name;
#else
  lib = dlopen("libOpenCL.so.1", RTLD_NOW);
  if (lib == NULL)
    lib = dlopen("libOpenCL.so", RTLD_NOW);
  #define LOADFN(name) p_##name = (t_##name)dlsym(lib, #name); if (p_##name == NULL) missing = #name;
#endif
  if (lib == NULL)
  {
    printf("cannot load the OpenCL library\n");
    return 0;
  }
  const char *missing = NULL;
  LOADFN(clGetPlatformIDs) LOADFN(clGetPlatformInfo) LOADFN(clGetDeviceIDs) LOADFN(clGetDeviceInfo)
  LOADFN(clCreateContext) LOADFN(clCreateCommandQueue) LOADFN(clCreateProgramWithSource) LOADFN(clBuildProgram)
  LOADFN(clGetProgramBuildInfo) LOADFN(clCreateKernel) LOADFN(clSetKernelArg) LOADFN(clCreateBuffer)
  LOADFN(clEnqueueNDRangeKernel) LOADFN(clEnqueueReadBuffer) LOADFN(clEnqueueWriteBuffer) LOADFN(clReleaseKernel)
  LOADFN(clReleaseProgram) LOADFN(clReleaseMemObject) LOADFN(clReleaseCommandQueue) LOADFN(clReleaseContext)
  if (missing != NULL)
  {
    printf("the OpenCL library lacks %s\n", missing);
    return 0;
  }
  return 1;
}

static unsigned rotl(unsigned x, unsigned s)
{
  s &= 31u;
  if (s == 0)
    return x;
  return (x << s) | (x >> (32u - s));
}

static unsigned swap32(unsigned x)
{
  return (x >> 24) | ((x >> 8) & 0x0000ff00u) | ((x << 8) & 0x00ff0000u) | (x << 24);
}

static const char *names[] = { "p3_const_b29", "p3_const_new2_29", "p3_const_rotate29", "p3_const_b3", "p3_shr_neg3",
  "p3_shr_35", "p3_shl_32", "p3_carry_b", "p3_carry_new2", "p3_carry_rotate", "p3_rotate_masked", "p3_funnel64",
  "p3_rotl3_shifts", "p3_ks_step_new2", "p3_encrypt_half_new2" };
#define NKERNELS ((int)(sizeof(names) / sizeof(names[0])))

// Expected output for kernel k at item i; two = 1 for kernels that write two words per item.
static void want(int k, unsigned i, const unsigned *a, const unsigned *b, unsigned *w, int *two)
{
  unsigned x = a[i];
  *two = 0;
  switch (k)
  {
    case 0: case 1: case 2: w[0] = rotl(x, 29); break;
    case 3: case 12: w[0] = rotl(x, 3); break;
    case 4: w[0] = x >> 29; break;
    case 5: w[0] = x >> 3; break;
    case 6: w[0] = x; break;
    case 7: case 8: case 9:
    {
      unsigned v = 0xBF0A8B1Du + swap32(swap32(x) + 1u);
      unsigned l0 = rotl(v, 29);
      w[0] = l0;
      w[1] = rotl(l0 + 0xBF0A8B1Du + 0x5618cb1cu, 3);
      *two = 1;
      break;
    }
    case 10: case 11: w[0] = rotl(x, b[i]); break;
    case 13:
    {
      unsigned A = rotl(a[2 * i] + b[2 * i] + b[2 * i + 1], 3);
      unsigned t = A + b[2 * i + 1];
      w[0] = A;
      w[1] = rotl(a[2 * i + 1] + t, t);
      *two = 1;
      break;
    }
    case 14: w[0] = rotl(a[2 * i] ^ b[i], b[i]) + a[2 * i + 1]; break;
  }
}

static char *read_file(const char *path)
{
  FILE *f = fopen(path, "rb");
  if (f == NULL)
    return NULL;
  fseek(f, 0, SEEK_END);
  long n = ftell(f);
  fseek(f, 0, SEEK_SET);
  char *buf = (char *)calloc((size_t)n + 1, 1);
  if (buf != NULL && fread(buf, 1, (size_t)n, f) != (size_t)n)
  {
    free(buf);
    buf = NULL;
  }
  fclose(f);
  return buf;
}

static void platform_string(cl_platform_id p, cl_platform_info what, const char *label)
{
  char buf[1024] = {0};
  if (p_clGetPlatformInfo(p, what, sizeof(buf) - 1, buf, NULL) == CL_SUCCESS)
    printf("%s: %s\n", label, buf);
}

static void device_string(cl_device_id d, cl_device_info what, const char *label)
{
  char buf[1024] = {0};
  if (p_clGetDeviceInfo(d, what, sizeof(buf) - 1, buf, NULL) == CL_SUCCESS)
    printf("%s: %s\n", label, buf);
}

#define N (1u << 20)

// Build probe.cl with the given options and run every kernel; 0 = all correct, 1 = some wrong, 2 = OpenCL error.
static int check_options(cl_context ctx, cl_command_queue q, cl_device_id dev, const char *src, const char *opt,
                         const unsigned *a, const unsigned *b, unsigned *o, cl_mem ba, cl_mem bb, cl_mem bo)
{
  cl_int err;
  printf("--- build options \"%s\"\n", opt);
  cl_program prog = p_clCreateProgramWithSource(ctx, 1, &src, NULL, &err);
  if (err != CL_SUCCESS)
  {
    printf("clCreateProgramWithSource error %d\n", err);
    return 2;
  }
  err = p_clBuildProgram(prog, 1, &dev, opt, NULL, NULL);
  char *log = (char *)calloc(65536, 1);
  if (log != NULL && p_clGetProgramBuildInfo(prog, dev, CL_PROGRAM_BUILD_LOG, 65535, log, NULL) == CL_SUCCESS &&
      log[0] != 0 && strcmp(log, "\n") != 0)
    printf("build log:\n%s\n", log);
  free(log);
  if (err != CL_SUCCESS)
  {
    printf("clBuildProgram error %d\n", err);
    p_clReleaseProgram(prog);
    return 2;
  }
  int result = 0;
  for (int k = 0; k < NKERNELS; k++)
  {
    cl_kernel kern = p_clCreateKernel(prog, names[k], &err);
    if (err != CL_SUCCESS)
    {
      printf("%-22s clCreateKernel error %d\n", names[k], err);
      result = 2;
      continue;
    }
    // Fill the output with a pattern first, so an item the kernel did not write cannot pass by accident.
    memset(o, 0xa5, 2 * N * 4);
    size_t gws = N;
    err = p_clEnqueueWriteBuffer(q, bo, CL_TRUE, 0, 2 * N * 4, o, 0, NULL, NULL);
    if (err == CL_SUCCESS)
      err = p_clSetKernelArg(kern, 0, sizeof(cl_mem), &bo);
    if (err == CL_SUCCESS)
      err = p_clSetKernelArg(kern, 1, sizeof(cl_mem), &ba);
    if (err == CL_SUCCESS)
      err = p_clSetKernelArg(kern, 2, sizeof(cl_mem), &bb);
    if (err == CL_SUCCESS)
      err = p_clEnqueueNDRangeKernel(q, kern, 1, NULL, &gws, NULL, 0, NULL, NULL);
    if (err == CL_SUCCESS)
      err = p_clEnqueueReadBuffer(q, bo, CL_TRUE, 0, 2 * N * 4, o, 0, NULL, NULL);
    p_clReleaseKernel(kern);
    if (err != CL_SUCCESS)
    {
      printf("%-22s OpenCL error %d\n", names[k], err);
      result = 2;
      continue;
    }
    unsigned bad = 0;
    for (unsigned i = 0; i < N; i++)
    {
      unsigned w[2];
      int two;
      int wrong;
      want(k, i, a, b, w, &two);
      if (two)
        wrong = (o[2 * i] != w[0] || o[2 * i + 1] != w[1]);
      else
        wrong = (o[i] != w[0]);
      if (!wrong)
        continue;
      bad++;
      if (bad > 3)
        continue;
      if (bad == 1)
        printf("%-22s wrong:\n", names[k]);
      // The inputs this kernel reads for item i
      if (k == 13)
        printf("    item %u: a %08x %08x b %08x %08x", i, a[2 * i], a[2 * i + 1], b[2 * i], b[2 * i + 1]);
      else if (k == 14)
        printf("    item %u: a %08x %08x b %08x", i, a[2 * i], a[2 * i + 1], b[i]);
      else if (k == 10 || k == 11)
        printf("    item %u: a %08x b %08x", i, a[i], b[i]);
      else
        printf("    item %u: a %08x", i, a[i]);
      if (two)
        printf(" -> GPU %08x %08x, expected %08x %08x\n", o[2 * i], o[2 * i + 1], w[0], w[1]);
      else
        printf(" -> GPU %08x, expected %08x\n", o[i], w[0]);
    }
    if (bad != 0 && result == 0)
      result = 1;
    printf("%-22s %u of %u wrong\n", names[k], bad, N);
  }
  p_clReleaseProgram(prog);
  return result;
}

int main(int argc, char **argv)
{
  const char *path = "probe.cl";
  cl_device_type type = CL_DEVICE_TYPE_GPU;
  for (int i = 1; i < argc; i++)
  {
    if (strcmp(argv[i], "any") == 0)
      type = CL_DEVICE_TYPE_ALL;
    else
      path = argv[i];
  }
  char *src = read_file(path);
  if (src == NULL)
  {
    printf("cannot read %s\n", path);
    return 2;
  }
  if (!load_opencl())
    return 2;

  // Inputs: a = random words; b = every amount 0..255 for the first 65536 items (so shift amounts of 32 and more
  // are covered), random words after that.
  unsigned *a = (unsigned *)malloc(2 * N * 4);
  unsigned *b = (unsigned *)malloc(2 * N * 4);
  unsigned *o = (unsigned *)malloc(2 * N * 4);
  if (a == NULL || b == NULL || o == NULL)
  {
    printf("out of memory\n");
    return 2;
  }
  unsigned seed = 12345;
  for (unsigned i = 0; i < 2 * N; i++)
  {
    seed = seed * 1664525u + 1013904223u;
    a[i] = seed;
    seed = seed * 1664525u + 1013904223u;
    if (i < 65536)
      b[i] = i & 255u;
    else
      b[i] = seed;
  }

  cl_platform_id plats[16];
  cl_uint np = 0;
  if (p_clGetPlatformIDs(16, plats, &np) != CL_SUCCESS || np == 0)
  {
    printf("no OpenCL platform\n");
    return 2;
  }
  if (np > 16)
    np = 16;
  const char *opts[] = { "-cl-std=CL1.1", "-cl-std=CL1.1 -cl-opt-disable", "" };
  int result = 0;
  int devices = 0;
  for (cl_uint p = 0; p < np; p++)
  {
    cl_device_id devs[16];
    cl_uint nd = 0;
    if (p_clGetDeviceIDs(plats[p], type, 16, devs, &nd) != CL_SUCCESS || nd == 0)
      continue;
    if (nd > 16)
      nd = 16;
    for (cl_uint d = 0; d < nd; d++)
    {
      cl_device_id dev = devs[d];
      cl_int err;
      printf("=== device %d\n", devices);
      devices++;
      platform_string(plats[p], CL_PLATFORM_NAME, "platform name");
      platform_string(plats[p], CL_PLATFORM_VENDOR, "platform vendor");
      platform_string(plats[p], CL_PLATFORM_VERSION, "platform version");
      device_string(dev, CL_DEVICE_NAME, "device name");
      device_string(dev, CL_DEVICE_VERSION, "device version");
      device_string(dev, CL_DRIVER_VERSION, "driver version");
      device_string(dev, CL_DEVICE_OPENCL_C_VERSION, "OpenCL C version");
      cl_context ctx = p_clCreateContext(NULL, 1, &dev, NULL, NULL, &err);
      if (err != CL_SUCCESS)
      {
        printf("clCreateContext error %d\n", err);
        result = 2;
        continue;
      }
      cl_command_queue q = p_clCreateCommandQueue(ctx, dev, 0, &err);
      if (err != CL_SUCCESS)
      {
        printf("clCreateCommandQueue error %d\n", err);
        p_clReleaseContext(ctx);
        result = 2;
        continue;
      }
      cl_int e1, e2, e3;
      cl_mem ba = p_clCreateBuffer(ctx, CL_MEM_READ_ONLY | CL_MEM_COPY_HOST_PTR, 2 * N * 4, a, &e1);
      cl_mem bb = p_clCreateBuffer(ctx, CL_MEM_READ_ONLY | CL_MEM_COPY_HOST_PTR, 2 * N * 4, b, &e2);
      cl_mem bo = p_clCreateBuffer(ctx, CL_MEM_READ_WRITE, 2 * N * 4, NULL, &e3);
      if (e1 != CL_SUCCESS || e2 != CL_SUCCESS || e3 != CL_SUCCESS)
      {
        printf("clCreateBuffer error %d %d %d\n", e1, e2, e3);
        result = 2;
      }
      else
      {
        for (int s = 0; s < (int)(sizeof(opts) / sizeof(opts[0])); s++)
        {
          int r = check_options(ctx, q, dev, src, opts[s], a, b, o, ba, bb, bo);
          if (r > result)
            result = r;
        }
      }
      if (e1 == CL_SUCCESS)
        p_clReleaseMemObject(ba);
      if (e2 == CL_SUCCESS)
        p_clReleaseMemObject(bb);
      if (e3 == CL_SUCCESS)
        p_clReleaseMemObject(bo);
      p_clReleaseCommandQueue(q);
      p_clReleaseContext(ctx);
    }
  }
  if (devices == 0)
  {
    printf("no OpenCL GPU (%u platforms)\n", np);
    return 2;
  }
  printf("check3 result %d (0 all correct, 1 some results wrong, 2 OpenCL error)\n", result);
  return result;
}
