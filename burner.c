/* Keep cores busy the way an idle stock sockfilt does: SleepEx(0) in a loop.
   Usage: burner threads normal|idle stopfile
   Runs until stopfile exists, then prints its own CPU time. */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static volatile LONG stop;

static DWORD WINAPI spin(void *arg)
{
  unsigned long long n = 0;
  while(!InterlockedCompareExchange(&stop, 0, 0)) {
    SleepEx(0, FALSE);
    ++n;
  }
  *(unsigned long long *)arg = n;
  return 0;
}

static double sec(FILETIME t)
{
  return ((double)t.dwHighDateTime * 4294967296.0 + t.dwLowDateTime) * 1e-7;
}

int main(int argc, char **argv)
{
  HANDLE threads[64];
  unsigned long long loops[64], total = 0;
  FILETIME created, exited, kernel, user;
  int i, n;

  if(argc != 4)
    return 2;
  n = atoi(argv[1]);
  if(n < 1 || n > 64)
    return 2;
  if(!strcmp(argv[2], "idle")) {
    if(!SetPriorityClass(GetCurrentProcess(), IDLE_PRIORITY_CLASS))
      return 3;
  }
  else if(strcmp(argv[2], "normal"))
    return 2;
  for(i = 0; i < n; i++) {
    loops[i] = 0;
    threads[i] = CreateThread(NULL, 0, spin, &loops[i], 0, NULL);
    if(!threads[i])
      return 4;
  }
  while(GetFileAttributesA(argv[3]) == INVALID_FILE_ATTRIBUTES)
    Sleep(100);
  InterlockedExchange(&stop, 1);
  if(WaitForMultipleObjects((DWORD)n, threads, TRUE, INFINITE) == WAIT_FAILED)
    return 5;
  for(i = 0; i < n; i++)
    total += loops[i];
  if(!GetProcessTimes(GetCurrentProcess(), &created, &exited, &kernel, &user))
    return 6;
  printf("BURNER threads=%d priority=%s user=%.3f kernel=%.3f loops=%llu\n",
         n, argv[2], sec(user), sec(kernel), total);
  return 0;
}
