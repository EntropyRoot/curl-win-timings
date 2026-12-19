/* Read public Windows counters outside the job. Missing samples are explicit. */
#include <pdh.h>
#include <pdhmsg.h>
#pragma comment(lib, "pdh.lib")

static LONGLONG ticks(FILETIME ft) {
  ULARGE_INTEGER t;
  t.LowPart = ft.dwLowDateTime;
  t.HighPart = ft.dwHighDateTime;
  return (LONGLONG)t.QuadPart;
}
static LONGLONG raw(PDH_HCOUNTER c) {
  PDH_RAW_COUNTER r;
  if(!c || PdhGetRawCounterValue(c, NULL, &r) ||
     (r.CStatus != PDH_CSTATUS_VALID_DATA && r.CStatus != PDH_CSTATUS_NEW_DATA))
    return -1;
  return r.FirstValue;
}
static HANDLE done, sampler;
static FILE *samples;
static PDH_HQUERY query;
static PDH_HCOUNTER procid, engine_cpu, reads, writes;
static void sample(void) {
  LONGLONG tm = -1;
  FILETIME idle, kernel, user, utc;
  double t = now();
  int ok = query && !PdhCollectQueryDataWithTime(query, &tm);
  GetSystemTimePreciseAsFileTime(&utc);
  if(!GetSystemTimes(&idle, &kernel, &user)) return;
  fprintf(samples,"%.6f,%lld,%lld,%lld,%lld,%lld,%lld,%lld,%lld,%lld,%.6f\n",
          t, ticks(utc), ok ? tm : -1, ok ? raw(procid) : -1, ok ? raw(engine_cpu) : -1,
          ok ? raw(reads) : -1, ok ? raw(writes) : -1, ticks(idle), ticks(kernel), ticks(user), now());
}
static DWORD WINAPI poll_cpu(void *ignored) {
  (void)ignored;
  while(WaitForSingleObject(done, 500) == WAIT_TIMEOUT)
    sample();
  return 0;
}
static int prepare_counters(void) {
  const char *path = getenv("CPU_LOG");
  if(!path) return 1;
  if(fopen_s(&samples, path, "wb")) return 0;
  fprintf(samples, "before_s,utc,collection,pid,cpu,read_bytes,write_bytes,idle,kernel,user,after_s\n");
  done = CreateEventW(NULL, TRUE, FALSE, NULL);
  if(!done) return 0;
  if(!PdhOpenQueryW(NULL, 0, &query)) {
    PdhAddEnglishCounterW(query,L"\\Process(MsMpEng)\\ID Process",0,&procid);
    PdhAddEnglishCounterW(query,L"\\Process(MsMpEng)\\% Processor Time",0,&engine_cpu);
    PdhAddEnglishCounterW(query,L"\\Process(MsMpEng)\\IO Read Bytes/sec",0,&reads);
    PdhAddEnglishCounterW(query,L"\\Process(MsMpEng)\\IO Write Bytes/sec",0,&writes);
    PdhCollectQueryData(query);
  }
  return 1;
}
static void finish_counters(void) {
  if(!samples) return;
  SetEvent(done);
  WaitForSingleObject(sampler, INFINITE);
  sample();
  if(query) PdhCloseQuery(query);
  CloseHandle(sampler);
  CloseHandle(done);
  fclose(samples);
}
