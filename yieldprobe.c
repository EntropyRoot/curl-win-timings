/* One known number of yields for comparison with the Windows Perl runner.
   Also supplies a sleeping native child to its parent (signalprobe.pl). */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

int main(int argc, char **argv)
{
  LARGE_INTEGER freq, start, end;
  unsigned long n, i;

  if(argc != 2)
    return 2;
  if(!strcmp(argv[1], "child")) {
    /* Allow the MSYS exec stub to finish switching to its native child. */
    Sleep(200);
    puts("ready");
    fflush(stdout);
    Sleep(20000);
    return 23;
  }
  n = strtoul(argv[1], NULL, 10);
  if(n > 10000)
    return 2;
  QueryPerformanceFrequency(&freq);
  puts("ready");
  fflush(stdout);
  if(getchar() == EOF)
    return 3;
  QueryPerformanceCounter(&start);
  for(i = 0; i < n; ++i)
    Sleep(0);
  QueryPerformanceCounter(&end);
  printf("done %.9f 1\n", (double)(end.QuadPart - start.QuadPart) /
         (double)freq.QuadPart);
  fflush(stdout);
  return getchar() == EOF ? 4 : 0;
}
