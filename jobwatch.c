/* Local Windows benchmark launcher. Only accounts for its own new child job.
   Usage: jobwatch mask process.csv command arg...
   mask is a logical-processor affinity mask or 0 for unrestricted.
   Wrap the test command in a single Windows Job and measure its descendants.
   Process times are in seconds. Missed short processes remain in job totals. */
#define WIN32_LEAN_AND_MEAN
#define _WIN32_WINNT 0x0602
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static LARGE_INTEGER freq, origin;
static double now(void) {
  LARGE_INTEGER t;
  QueryPerformanceCounter(&t);
  return (double)(t.QuadPart-origin.QuadPart)/freq.QuadPart;
}
static double sec(FILETIME t) {
  return ((double)t.dwHighDateTime*4294967296.0+t.dwLowDateTime)*1e-7;
}
typedef struct {
  DWORD id;
  HANDLE proc;
  double start;
  char name[MAX_PATH];
} entry;
static entry tree[2048];
static DWORD missed, seen;
static void record(FILE *f, HANDLE job, DWORD pid, int create) {
  int i;
  if(create) {
    char path[2048];
    DWORD size = sizeof(path);
    HANDLE p = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    BOOL member = FALSE;
    if(!p || !IsProcessInJob(p,job,&member) || !member) {
      if(p) CloseHandle(p);
      missed++;
      return;
    }
    for(i=0;i<2048;i++) if(!tree[i].proc) {
      entry *e=tree+i;
      e->id=pid;
      e->start=now();
      e->proc=p;
      strcpy_s(e->name,sizeof(e->name),"?");
      if(QueryFullProcessImageNameA(p,0,path,&size)) {
        char *base=strrchr(path,'\\');
        if(base) strncpy_s(e->name,sizeof(e->name),base+1,_TRUNCATE);
      }
      return;
    }
    CloseHandle(p);
    missed++;
  }
  else {
    for(i=0;i<2048;i++) if(tree[i].proc && tree[i].id==pid) {
      FILETIME birth,exit,k,u;
      DWORD ret;
      entry *e=tree+i;
      double wall=now();
      if(GetProcessTimes(e->proc,&birth,&exit,&k,&u)) {
        GetExitCodeProcess(e->proc,&ret);
        fprintf(f,"%lu,%s,%.6f,%.6f,%.6f,%.6f,%.6f,%lu\n",pid,e->name,e->start,wall,
                sec(exit)-sec(birth),sec(u),sec(k),ret);
        seen++;
      }
      else missed++;
      CloseHandle(e->proc);
      e->proc=NULL;
      return;
    }
  }
}
#include "counters.h"
#define CHECK(x) do {if(!(x)) {fprintf(stderr,"jobwatch failure line %d err %lu\n",__LINE__,GetLastError());return 254;}} while(0)
int main(int argc, char **argv) {
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = {0};
  JOBOBJECT_ASSOCIATE_COMPLETION_PORT link;
  JOBOBJECT_BASIC_ACCOUNTING_INFORMATION cpu;
  STARTUPINFOA si={0};
  PROCESS_INFORMATION pi;
  HANDLE job,port;
  DWORD mask,code=255;
  FILE *out=NULL;
  char *cmd=GetCommandLineA();
  int i;
  double end=-1;
  if(argc<4) return 2;
  for(i=0;i<3;i++) {
    int quote=0;
    while(*cmd && (*cmd==' '||*cmd=='\t')) cmd++;
    while(*cmd) {
      if(*cmd=='"') quote=!quote;
      if(!quote && (*cmd==' '||*cmd=='\t')) break;
      cmd++;
    }
  }
  while(*cmd==' '||*cmd=='\t') cmd++;
  CHECK(!fopen_s(&out,argv[2],"wb"));
  fprintf(out,"pid,name,start_s,end_s,lifetime_s,user_s,kernel_s,status\n");
  mask=strtoul(argv[1],NULL,0);
  job=CreateJobObjectA(NULL,NULL);
  CHECK(job);
  limits.BasicLimitInformation.LimitFlags=JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
  if(mask) {
    limits.BasicLimitInformation.LimitFlags|=JOB_OBJECT_LIMIT_AFFINITY;
    limits.BasicLimitInformation.Affinity=mask;
  }
  CHECK(SetInformationJobObject(job,JobObjectExtendedLimitInformation,&limits,sizeof(limits)));
  port=CreateIoCompletionPort(INVALID_HANDLE_VALUE,NULL,0,1);
  CHECK(port);
  link.CompletionKey=job; link.CompletionPort=port;
  CHECK(SetInformationJobObject(job,JobObjectAssociateCompletionPortInformation,&link,sizeof(link)));
  si.cb=sizeof(si);
  QueryPerformanceFrequency(&freq);
  CHECK(prepare_counters());
  QueryPerformanceCounter(&origin);
  if(samples) {
    sample();
    sampler = CreateThread(NULL,0,poll_cpu,NULL,0,NULL);
    CHECK(sampler);
  }
  CHECK(CreateProcessA(NULL,cmd,NULL,NULL,TRUE,CREATE_SUSPENDED,NULL,NULL,&si,&pi));
  if(!AssignProcessToJobObject(job,pi.hProcess)) {
    TerminateProcess(pi.hProcess,253);
    return 253;
  }
  CHECK(ResumeThread(pi.hThread)!=(DWORD)-1);
  CloseHandle(pi.hThread);
  for(;;) {
    DWORD msg;
    ULONG_PTR key;
    LPOVERLAPPED val;
    if(GetQueuedCompletionStatus(port,&msg,&key,&val,1000)) {
      DWORD pid=(DWORD)(ULONG_PTR)val;
      if(msg==JOB_OBJECT_MSG_NEW_PROCESS) record(out,job,pid,1);
      if(msg==JOB_OBJECT_MSG_EXIT_PROCESS || msg==JOB_OBJECT_MSG_ABNORMAL_EXIT_PROCESS) {
        record(out,job,pid,0);
        if(pid==pi.dwProcessId) end=now();
      }
      if(msg==JOB_OBJECT_MSG_ACTIVE_PROCESS_ZERO) break;
    }
    else {
      CHECK(QueryInformationJobObject(job,JobObjectBasicAccountingInformation,&cpu,sizeof(cpu),NULL));
      if(!cpu.ActiveProcesses) break;
    }
    if((end>=0 && now()-end>12) || now()>3600) break;
  }
  CHECK(QueryInformationJobObject(job,JobObjectBasicAccountingInformation,&cpu,sizeof(cpu),NULL));
  finish_counters();
  GetExitCodeProcess(pi.hProcess,&code);
  if(cpu.ActiveProcesses) {
    for(i=0;i<2048;i++) {
      entry *e=&tree[i];
      DWORD status;
      if(e->proc && GetExitCodeProcess(e->proc,&status) && status==STILL_ACTIVE)
        fprintf(stderr,"\nPENDING %s start=%.3f age=%.3f\n",e->name,e->start,now()-e->start);
    }
  }
  fprintf(stderr,"\nJOBWATCH wall=%.6f drained=%.6f user=%.6f kernel=%.6f count=%lu seen=%lu missed=%lu active=%lu mask=%lu exit=%lu\n",
          end>=0?end:now(),now(),cpu.TotalUserTime.QuadPart*1e-7,cpu.TotalKernelTime.QuadPart*1e-7,
          cpu.TotalProcesses,seen,missed,cpu.ActiveProcesses,mask,code);
  fclose(out);
  CloseHandle(pi.hProcess); CloseHandle(port); CloseHandle(job);
  return cpu.ActiveProcesses?252:(int)code;
}
