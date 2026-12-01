// clbindump: build OpenCL kernel files on every GPU device and save the compiled binaries the driver returns,
// so the machine code can be examined offline. No network access, no installation; writes only into ./results.
//
// usage: clbindump [options]      (default options: -cl-std=CL1.1, as the dnetc client passes them)
//
// Reads the .cl files listed in KERNEL_FILES from ./kernels and writes, per GPU device:
//   results/devN/info.txt                  platform, device, driver, build logs, binary sizes, kernel info
//   results/devN/<file>.bin                the program binary from clGetProgramInfo(CL_PROGRAM_BINARIES)
//
// OpenCL is loaded at run time (OpenCL.dll / libOpenCL.so.1), so no OpenCL library is needed to build it.

#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
  #include <windows.h>
  #include <direct.h>
  #define MAKEDIR(p) _mkdir(p)
#else
  #include <dlfcn.h>
  #include <sys/stat.h>
  #define MAKEDIR(p) mkdir(p, 0755)
#endif

static const char *KERNEL_FILES[] = { "probe.cl", "rc5-1pipe.cl", "rc5-2pipe.cl", "rc5-4pipe.cl", "rc5-ref.cl" };

typedef cl_int (CL_API_CALL *t_clGetPlatformIDs)(cl_uint, cl_platform_id *, cl_uint *);
typedef cl_int (CL_API_CALL *t_clGetPlatformInfo)(cl_platform_id, cl_platform_info, size_t, void *, size_t *);
typedef cl_int (CL_API_CALL *t_clGetDeviceIDs)(cl_platform_id, cl_device_type, cl_uint, cl_device_id *, cl_uint *);
typedef cl_int (CL_API_CALL *t_clGetDeviceInfo)(cl_device_id, cl_device_info, size_t, void *, size_t *);
typedef cl_context (CL_API_CALL *t_clCreateContext)(const cl_context_properties *, cl_uint, const cl_device_id *,
                                                     void (CL_CALLBACK *)(const char *, const void *, size_t, void *),
                                                     void *, cl_int *);
typedef cl_program (CL_API_CALL *t_clCreateProgramWithSource)(cl_context, cl_uint, const char **, const size_t *, cl_int *);
typedef cl_int (CL_API_CALL *t_clBuildProgram)(cl_program, cl_uint, const cl_device_id *, const char *,
                                               void (CL_CALLBACK *)(cl_program, void *), void *);
typedef cl_int (CL_API_CALL *t_clGetProgramBuildInfo)(cl_program, cl_device_id, cl_program_build_info, size_t, void *, size_t *);
typedef cl_int (CL_API_CALL *t_clGetProgramInfo)(cl_program, cl_program_info, size_t, void *, size_t *);
typedef cl_int (CL_API_CALL *t_clCreateKernelsInProgram)(cl_program, cl_uint, cl_kernel *, cl_uint *);
typedef cl_int (CL_API_CALL *t_clGetKernelInfo)(cl_kernel, cl_kernel_info, size_t, void *, size_t *);
typedef cl_int (CL_API_CALL *t_clGetKernelWorkGroupInfo)(cl_kernel, cl_device_id, cl_kernel_work_group_info, size_t, void *, size_t *);
typedef cl_int (CL_API_CALL *t_clReleaseKernel)(cl_kernel);
typedef cl_int (CL_API_CALL *t_clReleaseProgram)(cl_program);
typedef cl_int (CL_API_CALL *t_clReleaseContext)(cl_context);

static t_clGetPlatformIDs p_clGetPlatformIDs;
static t_clGetPlatformInfo p_clGetPlatformInfo;
static t_clGetDeviceIDs p_clGetDeviceIDs;
static t_clGetDeviceInfo p_clGetDeviceInfo;
static t_clCreateContext p_clCreateContext;
static t_clCreateProgramWithSource p_clCreateProgramWithSource;
static t_clBuildProgram p_clBuildProgram;
static t_clGetProgramBuildInfo p_clGetProgramBuildInfo;
static t_clGetProgramInfo p_clGetProgramInfo;
static t_clCreateKernelsInProgram p_clCreateKernelsInProgram;
static t_clGetKernelInfo p_clGetKernelInfo;
static t_clGetKernelWorkGroupInfo p_clGetKernelWorkGroupInfo;
static t_clReleaseKernel p_clReleaseKernel;
static t_clReleaseProgram p_clReleaseProgram;
static t_clReleaseContext p_clReleaseContext;

static void *load_symbol(void *lib, const char *name)
{
#ifdef _WIN32
  return (void *)GetProcAddress((HMODULE)lib, name);
#else
  return dlsym(lib, name);
#endif
}

static int load_opencl(void)
{
  void *lib = NULL;
#ifdef _WIN32
  lib = (void *)LoadLibraryA("OpenCL.dll");
#else
  lib = dlopen("libOpenCL.so.1", RTLD_NOW);
  if (lib == NULL)
    lib = dlopen("libOpenCL.so", RTLD_NOW);
#endif
  if (lib == NULL)
  {
    printf("cannot load the OpenCL library\n");
    return 0;
  }
  p_clGetPlatformIDs = (t_clGetPlatformIDs)load_symbol(lib, "clGetPlatformIDs");
  p_clGetPlatformInfo = (t_clGetPlatformInfo)load_symbol(lib, "clGetPlatformInfo");
  p_clGetDeviceIDs = (t_clGetDeviceIDs)load_symbol(lib, "clGetDeviceIDs");
  p_clGetDeviceInfo = (t_clGetDeviceInfo)load_symbol(lib, "clGetDeviceInfo");
  p_clCreateContext = (t_clCreateContext)load_symbol(lib, "clCreateContext");
  p_clCreateProgramWithSource = (t_clCreateProgramWithSource)load_symbol(lib, "clCreateProgramWithSource");
  p_clBuildProgram = (t_clBuildProgram)load_symbol(lib, "clBuildProgram");
  p_clGetProgramBuildInfo = (t_clGetProgramBuildInfo)load_symbol(lib, "clGetProgramBuildInfo");
  p_clGetProgramInfo = (t_clGetProgramInfo)load_symbol(lib, "clGetProgramInfo");
  p_clCreateKernelsInProgram = (t_clCreateKernelsInProgram)load_symbol(lib, "clCreateKernelsInProgram");
  p_clGetKernelInfo = (t_clGetKernelInfo)load_symbol(lib, "clGetKernelInfo");
  p_clGetKernelWorkGroupInfo = (t_clGetKernelWorkGroupInfo)load_symbol(lib, "clGetKernelWorkGroupInfo");
  p_clReleaseKernel = (t_clReleaseKernel)load_symbol(lib, "clReleaseKernel");
  p_clReleaseProgram = (t_clReleaseProgram)load_symbol(lib, "clReleaseProgram");
  p_clReleaseContext = (t_clReleaseContext)load_symbol(lib, "clReleaseContext");
  if (!p_clGetPlatformIDs || !p_clGetPlatformInfo || !p_clGetDeviceIDs || !p_clGetDeviceInfo || !p_clCreateContext ||
      !p_clCreateProgramWithSource || !p_clBuildProgram || !p_clGetProgramBuildInfo || !p_clGetProgramInfo ||
      !p_clCreateKernelsInProgram || !p_clGetKernelInfo || !p_clGetKernelWorkGroupInfo || !p_clReleaseKernel ||
      !p_clReleaseProgram || !p_clReleaseContext)
  {
    printf("the OpenCL library lacks a needed function\n");
    return 0;
  }
  return 1;
}

static char *read_file(const char *path, size_t *len)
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
  if (len != NULL)
    *len = (size_t)n;
  return buf;
}

static void platform_string(FILE *out, cl_platform_id p, cl_platform_info what, const char *label)
{
  char buf[4096] = {0};
  if (p_clGetPlatformInfo(p, what, sizeof(buf) - 1, buf, NULL) == CL_SUCCESS)
    fprintf(out, "%s: %s\n", label, buf);
}

static void device_string(FILE *out, cl_device_id d, cl_device_info what, const char *label)
{
  char buf[16384] = {0};
  if (p_clGetDeviceInfo(d, what, sizeof(buf) - 1, buf, NULL) == CL_SUCCESS)
    fprintf(out, "%s: %s\n", label, buf);
}

static void device_uint(FILE *out, cl_device_id d, cl_device_info what, const char *label)
{
  cl_uint v = 0;
  if (p_clGetDeviceInfo(d, what, sizeof(v), &v, NULL) == CL_SUCCESS)
    fprintf(out, "%s: %u\n", label, (unsigned)v);
}

static void device_ulong(FILE *out, cl_device_id d, cl_device_info what, const char *label)
{
  cl_ulong v = 0;
  if (p_clGetDeviceInfo(d, what, sizeof(v), &v, NULL) == CL_SUCCESS)
    fprintf(out, "%s: %llu\n", label, (unsigned long long)v);
}

static void device_size(FILE *out, cl_device_id d, cl_device_info what, const char *label)
{
  size_t v = 0;
  if (p_clGetDeviceInfo(d, what, sizeof(v), &v, NULL) == CL_SUCCESS)
    fprintf(out, "%s: %llu\n", label, (unsigned long long)v);
}

static void kernel_info(FILE *out, cl_program prog, cl_device_id dev)
{
  cl_kernel kernels[32];
  cl_uint n = 0;
  if (p_clCreateKernelsInProgram(prog, 32, kernels, &n) != CL_SUCCESS)
  {
    fprintf(out, "  clCreateKernelsInProgram failed\n");
    return;
  }
  for (cl_uint i = 0; i < n; i++)
  {
    char name[256] = {0};
    size_t wg = 0;
    size_t mult = 0;
    cl_ulong priv = 0;
    cl_ulong local = 0;
    p_clGetKernelInfo(kernels[i], CL_KERNEL_FUNCTION_NAME, sizeof(name) - 1, name, NULL);
    p_clGetKernelWorkGroupInfo(kernels[i], dev, CL_KERNEL_WORK_GROUP_SIZE, sizeof(wg), &wg, NULL);
    p_clGetKernelWorkGroupInfo(kernels[i], dev, CL_KERNEL_PREFERRED_WORK_GROUP_SIZE_MULTIPLE, sizeof(mult), &mult, NULL);
    p_clGetKernelWorkGroupInfo(kernels[i], dev, CL_KERNEL_PRIVATE_MEM_SIZE, sizeof(priv), &priv, NULL);
    p_clGetKernelWorkGroupInfo(kernels[i], dev, CL_KERNEL_LOCAL_MEM_SIZE, sizeof(local), &local, NULL);
    fprintf(out, "  kernel %s: work-group size %llu, preferred multiple %llu, private mem %llu, local mem %llu\n",
            name, (unsigned long long)wg, (unsigned long long)mult, (unsigned long long)priv, (unsigned long long)local);
    p_clReleaseKernel(kernels[i]);
  }
}

static void build_one(FILE *out, const char *dir, cl_context ctx, cl_device_id dev, const char *file, const char *options)
{
  char path[512];
  snprintf(path, sizeof(path), "kernels/%s", file);
  size_t len = 0;
  char *src = read_file(path, &len);
  fprintf(out, "\n== %s (%llu bytes), options \"%s\"\n", file, (unsigned long long)len, options);
  if (src == NULL)
  {
    fprintf(out, "  cannot read %s\n", path);
    printf("  %s: cannot read\n", file);
    return;
  }
  cl_int err = CL_SUCCESS;
  const char *srcs[1];
  srcs[0] = src;
  cl_program prog = p_clCreateProgramWithSource(ctx, 1, srcs, NULL, &err);
  if (err != CL_SUCCESS)
  {
    fprintf(out, "  clCreateProgramWithSource: %d\n", (int)err);
    free(src);
    return;
  }
  err = p_clBuildProgram(prog, 1, &dev, options, NULL, NULL);
  fprintf(out, "  clBuildProgram: %d\n", (int)err);
  size_t loglen = 0;
  p_clGetProgramBuildInfo(prog, dev, CL_PROGRAM_BUILD_LOG, 0, NULL, &loglen);
  if (loglen > 1)
  {
    char *log = (char *)calloc(loglen + 1, 1);
    if (log != NULL)
    {
      p_clGetProgramBuildInfo(prog, dev, CL_PROGRAM_BUILD_LOG, loglen, log, NULL);
      fprintf(out, "  build log:\n%s\n", log);
      free(log);
    }
  }
  if (err == CL_SUCCESS)
  {
    size_t binsize = 0;
    p_clGetProgramInfo(prog, CL_PROGRAM_BINARY_SIZES, sizeof(binsize), &binsize, NULL);
    unsigned char *bin = (unsigned char *)malloc(binsize + 1);
    unsigned char *bins[1];
    bins[0] = bin;
    if (bin != NULL && binsize > 0 && p_clGetProgramInfo(prog, CL_PROGRAM_BINARIES, sizeof(bins), bins, NULL) == CL_SUCCESS)
    {
      char binpath[512];
      snprintf(binpath, sizeof(binpath), "%s/%s.bin", dir, file);
      FILE *bf = fopen(binpath, "wb");
      if (bf != NULL)
      {
        fwrite(bin, 1, binsize, bf);
        fclose(bf);
      }
      fprintf(out, "  binary: %llu bytes -> %s\n", (unsigned long long)binsize, binpath);
      printf("  %s: built, binary %llu bytes\n", file, (unsigned long long)binsize);
    }
    else
    {
      fprintf(out, "  no binary returned (size %llu)\n", (unsigned long long)binsize);
      printf("  %s: built, but no binary returned\n", file);
    }
    free(bin);
    kernel_info(out, prog, dev);
  }
  else
  {
    printf("  %s: build FAILED (%d), see info.txt\n", file, (int)err);
  }
  p_clReleaseProgram(prog);
  free(src);
}

int main(int argc, char **argv)
{
  const char *options = "-cl-std=CL1.1";
  if (argc > 1)
    options = argv[1];
  if (!load_opencl())
    return 1;
  cl_platform_id plats[16];
  cl_uint np = 0;
  if (p_clGetPlatformIDs(16, plats, &np) != CL_SUCCESS || np == 0)
  {
    printf("no OpenCL platform\n");
    return 1;
  }
  MAKEDIR("results");
  int devno = 0;
  for (cl_uint pi = 0; pi < np; pi++)
  {
    cl_device_id devs[16];
    cl_uint nd = 0;
    if (p_clGetDeviceIDs(plats[pi], CL_DEVICE_TYPE_GPU, 16, devs, &nd) != CL_SUCCESS)
      continue;
    for (cl_uint di = 0; di < nd; di++)
    {
      char dir[64];
      snprintf(dir, sizeof(dir), "results/dev%d", devno);
      devno++;
      MAKEDIR(dir);
      char infopath[128];
      snprintf(infopath, sizeof(infopath), "%s/info.txt", dir);
      FILE *out = fopen(infopath, "w");
      if (out == NULL)
      {
        printf("cannot write %s\n", infopath);
        return 1;
      }
      platform_string(out, plats[pi], CL_PLATFORM_NAME, "platform name");
      platform_string(out, plats[pi], CL_PLATFORM_VENDOR, "platform vendor");
      platform_string(out, plats[pi], CL_PLATFORM_VERSION, "platform version");
      device_string(out, devs[di], CL_DEVICE_NAME, "device name");
      device_string(out, devs[di], CL_DEVICE_VENDOR, "device vendor");
      device_uint(out, devs[di], CL_DEVICE_VENDOR_ID, "vendor id");
      device_string(out, devs[di], CL_DEVICE_VERSION, "device version");
      device_string(out, devs[di], CL_DRIVER_VERSION, "driver version");
      device_string(out, devs[di], CL_DEVICE_OPENCL_C_VERSION, "OpenCL C version");
      device_uint(out, devs[di], CL_DEVICE_MAX_COMPUTE_UNITS, "compute units");
      device_uint(out, devs[di], CL_DEVICE_MAX_CLOCK_FREQUENCY, "max clock MHz");
      device_size(out, devs[di], CL_DEVICE_MAX_WORK_GROUP_SIZE, "max work-group size");
      device_ulong(out, devs[di], CL_DEVICE_LOCAL_MEM_SIZE, "local mem size");
      device_ulong(out, devs[di], CL_DEVICE_MAX_CONSTANT_BUFFER_SIZE, "max constant buffer size");
      device_string(out, devs[di], CL_DEVICE_EXTENSIONS, "extensions");
      char dname[256] = {0};
      p_clGetDeviceInfo(devs[di], CL_DEVICE_NAME, sizeof(dname) - 1, dname, NULL);
      printf("%s: %s\n", dir, dname);
      cl_int err = CL_SUCCESS;
      cl_context ctx = p_clCreateContext(NULL, 1, &devs[di], NULL, NULL, &err);
      if (err != CL_SUCCESS)
      {
        fprintf(out, "clCreateContext: %d\n", (int)err);
        fclose(out);
        continue;
      }
      for (size_t k = 0; k < sizeof(KERNEL_FILES) / sizeof(KERNEL_FILES[0]); k++)
      {
        build_one(out, dir, ctx, devs[di], KERNEL_FILES[k], options);
        fflush(out);
      }
      p_clReleaseContext(ctx);
      fclose(out);
    }
  }
  if (devno == 0)
  {
    printf("no OpenCL GPU device found\n");
    return 1;
  }
  printf("done: results are in the results folder\n");
  return 0;
}
