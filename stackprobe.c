// stackprobe: does a core with a 6968-byte frame, written lowest address first, fault on a Windows thread created
// the way the dnetc client creates its crunch threads (_beginthread with an 8192-byte stack size)?
//
// The parent sweeps how much stack the thread uses before the call and runs each case in a child process, because
// a fault that skips the guard page cannot be caught in-process (there is no committed stack left to deliver it).
//
//   stackprobe                 sweep all targets, print one line per case
//   stackprobe child T X       one case: target T, use X bytes of stack first, then call it

#include <windows.h>
#include <intrin.h>
#include <malloc.h>
#include <process.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct
{
  unsigned int plainhi;
  unsigned int plainlo;
  unsigned int cipherhi;
  unsigned int cipherlo;
  unsigned int L0hi;
  unsigned int L0mid;
  unsigned int L0lo;
  unsigned int CMCcount;
  unsigned int CMChi;
  unsigned int CMCmid;
  unsigned int CMClo;
} unitwork;

extern int frame_bad(void);
extern int frame_good(void);
extern int frame_bad_16k(void);
extern int frame_bad_64k(void);
extern int frame_bad_256k(void);
extern int below_rsp_4k(void);
extern int below_rsp_16k(void);
extern int frame_n(unsigned long long size);
static unsigned long long g_size = 0;
extern int rc5_72_unit_func_avx512z(unitwork *w, unsigned int *iterations, void *mem);
extern int rc5_72_unit_func_avx2m(unitwork *w, unsigned int *iterations, void *mem);

static const char *TARGETS[] = { "standin_bad", "standin_good", "avx512z", "avx2m", "bad_16k", "bad_64k", "bad_256k", "below_rsp_8k", "below_rsp_20k" };

static int g_target = 0;
static int g_use = 0;
static unsigned long long g_commit_start = 0;
static unsigned long long g_depth = 0;

static int has_avx512(void)
{
  int r[4];
  __cpuid(r, 0);
  if (r[0] < 7)
    return 0;
  __cpuid(r, 1);
  if (!(r[2] & (1 << 27)))
    return 0;
  if ((_xgetbv(0) & 0xE6) != 0xE6)
    return 0;
  __cpuidex(r, 7, 0);
  return (r[1] & (1 << 16)) != 0;
}

static int has_avx2(void)
{
  int r[4];
  __cpuid(r, 0);
  if (r[0] < 7)
    return 0;
  __cpuid(r, 1);
  if (!(r[2] & (1 << 27)))
    return 0;
  if ((_xgetbv(0) & 0x06) != 0x06)
    return 0;
  __cpuidex(r, 7, 0);
  return (r[1] & (1 << 5)) != 0;
}

static __declspec(noinline) void call_target(void)
{
  char marker = 0;
  NT_TIB *tib = (NT_TIB *)NtCurrentTeb();
  g_depth = (unsigned long long)((char *)tib->StackBase - &marker);
  printf("depth at call %llu, committed %llu\n", g_depth,
         (unsigned long long)((char *)tib->StackBase - (char *)tib->StackLimit));
  fflush(stdout);
  if (g_target == 0)
  {
    frame_bad();
  }
  else if (g_target == 1)
  {
    frame_good();
  }
  else if (g_target == 4)
  {
    frame_bad_16k();
  }
  else if (g_target == 5)
  {
    frame_bad_64k();
  }
  else if (g_target == 6)
  {
    frame_bad_256k();
  }
  else if (g_target == 7)
  {
    below_rsp_4k();
  }
  else if (g_target == 8)
  {
    below_rsp_16k();
  }
  else if (g_target == 9)
  {
    frame_n(g_size);
  }
  else
  {
    unitwork w;
    unsigned int iter = 192;
    memset(&w, 0, sizeof(w));
    w.plainhi = 0x12345678;
    w.cipherhi = 0x9abcdef0;
    if (g_target == 2)
      rc5_72_unit_func_avx512z(&w, &iter, NULL);
    else
      rc5_72_unit_func_avx2m(&w, &iter, NULL);
  }
  marker = 1;
}

static __declspec(noinline) void use_stack(int bytes)
{
  if (bytes > 0)
  {
    volatile char *p = (volatile char *)_alloca(bytes);
    memset((void *)p, 1, bytes);
    call_target();
    p[0] = 2;
  }
  else
  {
    call_target();
  }
}

static unsigned __stdcall thread_main(void *arg)
{
  NT_TIB *tib = (NT_TIB *)NtCurrentTeb();
  (void)arg;
  g_commit_start = (unsigned long long)((char *)tib->StackBase - (char *)tib->StackLimit);
  printf("thread start: committed %llu\n", g_commit_start);
  fflush(stdout);
  use_stack(g_use);
  printf("returned ok\n");
  fflush(stdout);
  return 0;
}

static int child(int target, int use)
{
  g_target = target;
  g_use = use;
  // Same stack size argument as common/clirun.cpp (_beginthread( Go_mt, 8192, ... )); _beginthreadex so the
  // thread can be waited for.
  HANDLE h = (HANDLE)_beginthreadex(NULL, 8192, thread_main, NULL, 0, NULL);
  if (h == NULL)
  {
    printf("thread creation failed\n");
    return 2;
  }
  WaitForSingleObject(h, INFINITE);
  CloseHandle(h);
  return 0;
}

int main(int argc, char **argv)
{
  if (argc == 5 && strcmp(argv[1], "child") == 0)
  {
    g_size = strtoull(argv[4], NULL, 10);
    return child(atoi(argv[2]), atoi(argv[3]));
  }

  int avx512 = has_avx512();
  int avx2 = has_avx2();
  char brand[49] = {0};
  int r[4];
  for (int i = 0; i < 3; i++)
  {
    __cpuid(r, 0x80000002 + i);
    memcpy(brand + 16 * i, r, 16);
  }
  printf("CPU: %s\nAVX-512F with OS support: %d, AVX2: %d\n", brand, avx512, avx2);
  printf("target         stack used before call   exit code   result\n");
  char self[MAX_PATH];
  GetModuleFileNameA(NULL, self, MAX_PATH);
  for (int t = 0; t < 9; t++)
  {
    if (t == 2 && !avx512)
    {
      printf("%-14s skipped (no AVX-512F)\n", TARGETS[t]);
      continue;
    }
    if (t == 3 && !avx2)
    {
      printf("%-14s skipped (no AVX2)\n", TARGETS[t]);
      continue;
    }
    int step = 256;
    if (t >= 4)
      step = 2048;
    for (int use = 0; use <= 8192; use += step)
    {
      char cmd[2 * MAX_PATH];
      snprintf(cmd, sizeof(cmd), "\"%s\" child %d %d 0", self, t, use);
      STARTUPINFOA si;
      PROCESS_INFORMATION pi;
      memset(&si, 0, sizeof(si));
      si.cb = sizeof(si);
      memset(&pi, 0, sizeof(pi));
      if (!CreateProcessA(NULL, cmd, NULL, NULL, FALSE, 0, NULL, NULL, &si, &pi))
      {
        printf("%-14s %6d  CreateProcess failed %lu\n", TARGETS[t], use, GetLastError());
        continue;
      }
      WaitForSingleObject(pi.hProcess, 60000);
      DWORD code = 0;
      GetExitCodeProcess(pi.hProcess, &code);
      CloseHandle(pi.hThread);
      CloseHandle(pi.hProcess);
      const char *res = "ok";
      if (code == 0xC0000005)
        res = "ACCESS VIOLATION";
      else if (code == 0xC00000FD)
        res = "STACK OVERFLOW";
      else if (code != 0)
        res = "other failure";
      printf("%-14s %6d                   0x%08lX  %s\n", TARGETS[t], use, code, res);
      fflush(stdout);
    }
  }
  printf("frame size sweep (frame written lowest address first)\n");
  static const unsigned long long sizes[] = { 6968, 7176, 7688, 8200, 8712, 9224, 9736, 10248, 11272, 12296, 14344, 16392 };
  for (int k = 0; k < (int)(sizeof(sizes) / sizeof(sizes[0])); k++)
  {
    int faults = 0;
    int cases = 0;
    int first_fault_use = -1;
    for (int use = 0; use <= 12288; use += 512)
    {
      char cmd[2 * MAX_PATH];
      snprintf(cmd, sizeof(cmd), "\"%s\" child 9 %d %llu", self, use, sizes[k]);
      STARTUPINFOA si;
      PROCESS_INFORMATION pi;
      memset(&si, 0, sizeof(si));
      si.cb = sizeof(si);
      memset(&pi, 0, sizeof(pi));
      if (!CreateProcessA(NULL, cmd, NULL, NULL, FALSE, CREATE_NO_WINDOW, NULL, NULL, &si, &pi))
        continue;
      WaitForSingleObject(pi.hProcess, 60000);
      DWORD code = 0;
      GetExitCodeProcess(pi.hProcess, &code);
      CloseHandle(pi.hThread);
      CloseHandle(pi.hProcess);
      cases++;
      if (code != 0)
      {
        faults++;
        if (first_fault_use < 0)
          first_fault_use = use;
      }
    }
    printf("SWEEP frame %6llu bytes: %d of %d cases faulted, first at stack use %d\n", sizes[k], faults, cases, first_fault_use);
    fflush(stdout);
  }
  return 0;
}
