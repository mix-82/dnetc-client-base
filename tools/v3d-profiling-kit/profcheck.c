/*
 * Test only (not for a pull request): does the OpenCL device accept a
 * profiling queue, and do the event times look sane?
 *
 * Runs one kernel three times with growing work and prints the four
 * profiling times of each run next to the host clock.
 *
 * Environment:
 *   PROFCHECK_EXPECT=<text>   stop unless the device name contains <text>
 * Exit: 0 passed, 1 a check failed, 2 OpenCL error, 3 wrong device,
 *       4 the device refused the profiling queue.
 */
#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <time.h>

#define ITEMS 65536
#define RUNS 3

static const char *source =
  "__kernel void spin(__global uint *out, uint n)\n"
  "{\n"
  "  uint x = (uint)get_global_id(0);\n"
  "  for (uint i = 0; i < n; i++)\n"
  "    x = x * 1664525u + 1013904223u;\n"
  "  out[get_global_id(0)] = x;\n"
  "}\n";

#define CHK(e) do { cl_int _e = (e); if (_e != CL_SUCCESS) { \
  printf("OPENCL ERROR %d at %s\n", (int)_e, #e); return 2; } } while (0)

static uint64_t host_ns(void)
{
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec;
}

static void show_library(void)
{
  FILE *f = fopen("/proc/self/maps", "r");
  char line[1024], last[1024] = "";
  if (!f) return;
  while (fgets(line, sizeof(line), f)) {
    char *p = strstr(line, "/");
    if (p && strstr(p, "Rusticl") && strcmp(p, last)) {
      printf("library: %s", p);
      strncpy(last, p, sizeof(last) - 1);
    }
  }
  fclose(f);
}

int main(void)
{
  static uint32_t out[ITEMS];
  const cl_uint work[RUNS] = { 64, 256, 1024 };
  uint64_t dur[RUNS];
  const char *expect = getenv("PROFCHECK_EXPECT");
  char name[256] = "", pname[256] = "", pver[256] = "", dver[256] = "", log[4096] = "";
  cl_platform_id plat;
  cl_device_id dev;
  cl_command_queue_properties props = 0;
  size_t res = 0;
  size_t gws = ITEMS;
  cl_int err;
  int bad = 0;
  int r;

  setvbuf(stdout, NULL, _IOLBF, 0);
  CHK(clGetPlatformIDs(1, &plat, NULL));
  CHK(clGetDeviceIDs(plat, CL_DEVICE_TYPE_ALL, 1, &dev, NULL));
  clGetPlatformInfo(plat, CL_PLATFORM_NAME, sizeof(pname), pname, NULL);
  clGetPlatformInfo(plat, CL_PLATFORM_VERSION, sizeof(pver), pver, NULL);
  clGetDeviceInfo(dev, CL_DEVICE_NAME, sizeof(name), name, NULL);
  clGetDeviceInfo(dev, CL_DRIVER_VERSION, sizeof(dver), dver, NULL);
  clGetDeviceInfo(dev, CL_DEVICE_PROFILING_TIMER_RESOLUTION, sizeof(res), &res, NULL);
  clGetDeviceInfo(dev, CL_DEVICE_QUEUE_PROPERTIES, sizeof(props), &props, NULL);
  printf("platform: %s (%s)\ndevice: %s\ndriver version: %s\n", pname, pver, name, dver);
  show_library();
  printf("timer resolution: %lu ns\n", (unsigned long)res);
  printf("device says profiling is supported: %s\n", (props & CL_QUEUE_PROFILING_ENABLE) ? "yes" : "no");
  if (expect && !strstr(name, expect)) {
    printf("PROFCHECK STOPPED: the device is not %s\n", expect);
    return 3;
  }

  cl_context ctx = clCreateContext(NULL, 1, &dev, NULL, NULL, &err);
  CHK(err);
  cl_command_queue q = clCreateCommandQueue(ctx, dev, CL_QUEUE_PROFILING_ENABLE, &err);
  if (err == CL_INVALID_QUEUE_PROPERTIES) {
    printf("profiling queue: refused (%d)\n", (int)err);
    printf("PROFCHECK REFUSED: the device does not accept a profiling queue\n");
    return 4;
  }
  CHK(err);
  printf("profiling queue: created\n");

  cl_program prog = clCreateProgramWithSource(ctx, 1, &source, NULL, &err);
  CHK(err);
  err = clBuildProgram(prog, 1, &dev, "", NULL, NULL);
  if (err != CL_SUCCESS) {
    clGetProgramBuildInfo(prog, dev, CL_PROGRAM_BUILD_LOG, sizeof(log) - 1, log, NULL);
    printf("OPENCL ERROR %d building the kernel\n%s\n", (int)err, log);
    return 2;
  }
  cl_kernel k = clCreateKernel(prog, "spin", &err);
  CHK(err);
  cl_mem buf = clCreateBuffer(ctx, CL_MEM_WRITE_ONLY, sizeof(out), NULL, &err);
  CHK(err);
  CHK(clSetKernelArg(k, 0, sizeof(buf), &buf));

  printf("times are in ns; queued/submit/start/end are relative to the host clock before the call\n");
  for (r = 0; r < RUNS; r++) {
    cl_event ev;
    cl_ulong tq = 0, ts = 0, tb = 0, te = 0;
    uint64_t h0, h1;
    int i;
    int wrong = 0;

    CHK(clSetKernelArg(k, 1, sizeof(cl_uint), &work[r]));
    h0 = host_ns();
    CHK(clEnqueueNDRangeKernel(q, k, 1, NULL, &gws, NULL, 0, NULL, &ev));
    CHK(clFinish(q));
    h1 = host_ns();
    CHK(clGetEventProfilingInfo(ev, CL_PROFILING_COMMAND_QUEUED, sizeof(tq), &tq, NULL));
    CHK(clGetEventProfilingInfo(ev, CL_PROFILING_COMMAND_SUBMIT, sizeof(ts), &ts, NULL));
    CHK(clGetEventProfilingInfo(ev, CL_PROFILING_COMMAND_START, sizeof(tb), &tb, NULL));
    CHK(clGetEventProfilingInfo(ev, CL_PROFILING_COMMAND_END, sizeof(te), &te, NULL));
    clReleaseEvent(ev);
    CHK(clEnqueueReadBuffer(q, buf, CL_TRUE, 0, sizeof(out), out, 0, NULL, NULL));
    for (i = 0; i < ITEMS; i += ITEMS / 16) {
      uint32_t x = (uint32_t)i;
      cl_uint n;
      for (n = 0; n < work[r]; n++)
        x = x * 1664525u + 1013904223u;
      if (out[i] != x)
        wrong++;
    }

    dur[r] = (uint64_t)(te - tb);
    printf("run %d: loop count %u, host elapsed %llu\n", r + 1, (unsigned)work[r], (unsigned long long)(h1 - h0));
    printf("  queued %lld  submit %lld  start %lld  end %lld  end-start %llu\n",
           (long long)(tq - h0), (long long)(ts - h0), (long long)(tb - h0), (long long)(te - h0),
           (unsigned long long)dur[r]);
    if (wrong) { printf("  FAIL: %d of 16 checked results are wrong\n", wrong); bad = 1; }
    if (!(tq <= ts && ts <= tb && tb <= te)) { printf("  FAIL: times are out of order\n"); bad = 1; }
    if (te == tb) { printf("  FAIL: end equals start\n"); bad = 1; }
    if (dur[r] > (h1 - h0) + 1000000ull) { printf("  FAIL: end-start is longer than the host saw\n"); bad = 1; }
    printf("  start and end inside the host window: %s\n", (tb >= h0 && te <= h1) ? "yes" : "no");
  }
  if (dur[RUNS - 1] <= dur[0]) {
    printf("FAIL: 16 times the work did not take longer (%llu ns against %llu ns)\n",
           (unsigned long long)dur[RUNS - 1], (unsigned long long)dur[0]);
    bad = 1;
  }
  printf(bad ? "PROFCHECK FAILED\n" : "PROFCHECK PASSED\n");
  return bad;
}
