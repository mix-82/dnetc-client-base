/*
 * retprobe: does a CRT-less console program that returns from its entry point exit cleanly?
 * Built like dnetc.com (plat/win/w32cuis.c): cl -Ox -Zl -GS-, link /NODEFAULTLIB /entry:main /SUBSYSTEM:CONSOLE,3.10.
 * One-off test, not for merge. MODE (set with -DMODE=n) picks what runs before main() ends:
 *   1  kernel32 only, then return 7
 *   2  also calls user32 (GetSystemMetrics), so user32.dll is loaded, then return 7
 *   3  as 2, plus SetProcessShutdownParameters and SetConsoleCtrlHandler as dnetc.com's main() does, then return 7
 *   4  as 3, but ExitProcess(7) instead of returning
 * The exit code should be 7 in every mode.
*/

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#pragma comment(linker, "/entry:main")

#if MODE >= 3
static BOOL WINAPI Handler(DWORD dwCtrlType)
{
  dwCtrlType = dwCtrlType;
  return FALSE;
}
#endif

int main(void)
{
  DWORD written;
  HANDLE hOut = GetStdHandle(STD_OUTPUT_HANDLE);

  WriteFile(hOut, "retprobe ran\r\n", 14, &written, NULL);
#if MODE >= 2
  if (GetSystemMetrics(SM_CXSCREEN) < 0)
  {
    WriteFile(hOut, "?\r\n", 3, &written, NULL);
  }
#endif
#if MODE >= 3
  SetProcessShutdownParameters(0x100, SHUTDOWN_NORETRY);
  SetConsoleCtrlHandler(Handler, TRUE);
#endif
#if MODE == 4
  ExitProcess(7);
#endif
  return 7;
}
