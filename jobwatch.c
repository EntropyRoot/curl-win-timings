/* Local Windows benchmark launcher. Only accounts for its own new child job.
   Usage: jobwatch mask process.csv command arg...
   mask is a logical-processor affinity mask or 0 for unrestricted.
   Wrap the test command in a single Windows Job and measure its descendants.
   Process times are in seconds. Missed short processes remain in job totals.
   birth_epoch and exit_epoch are Windows' own process times as Unix time, to
   line up with Time::HiRes::time() in Perl. cmd is kept for the TLS chain
   and the servers only. */
#define WIN32_LEAN_AND_MEAN
#define _WIN32_WINNT 0x0a00
#include <windows.h>
#include <winternl.h>
#pragma comment(lib, "ntdll.lib")
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static LARGE_INTEGER freq, origin;
static FILETIME wallorigin;
static double now(void) {
  LARGE_INTEGER t;
  QueryPerformanceCounter(&t);
  return (double)(t.QuadPart-origin.QuadPart)/freq.QuadPart;
}
static double sec(FILETIME t) {
  return ((double)t.dwHighDateTime*4294967296.0+t.dwLowDateTime)*1e-7;
}
/* Seconds between 1601-01-01 and 1970-01-01. */
static double epoch(FILETIME t) {
  return sec(t)-11644473600.0;
}
/* The documented part of PROCESS_BASIC_INFORMATION, with the padding spelt
   out so the same layout works for 32 and 64 bit. */
typedef struct {
  LONG_PTR status;
  PVOID peb;
  ULONG_PTR affinity;
  LONG_PTR priority;
  ULONG_PTR pid;
  ULONG_PTR ppid;
} basic_info;
typedef LONG (WINAPI *query_fn)(HANDLE, int, PVOID, ULONG, PULONG);
static query_fn query;
typedef struct {
  DWORD id;
  DWORD ppid;
  HANDLE proc;
  double start;
  char name[MAX_PATH];
  char cmd[1024];
} entry;
static void info(entry *e) {
  basic_info b;
  ULONG got = 0;
  union {
    struct {
      USHORT length;
      USHORT capacity;
      PWSTR buffer;
    } s;
    BYTE raw[16384];
  } u;
  size_t i, n;
  e->ppid=0;
  e->cmd[0]=0;
  if(!query) return;
  if(query(e->proc,0,&b,sizeof(b),&got)>=0) e->ppid=(DWORD)b.ppid;
  if(_stricmp(e->name,"tstunnel.exe") && _stricmp(e->name,"servers.exe") &&
     _strnicmp(e->name,"getprocaddr",11) && _stricmp(e->name,"perl.exe") &&
     _stricmp(e->name,"sh.exe"))
    return;
  /* 60 is ProcessCommandLineInformation, Windows 8.1 and later. */
  if(query(e->proc,60,&u,sizeof(u),&got)<0 || !u.s.buffer) return;
  n=u.s.length/sizeof(WCHAR);
  if(n>sizeof(e->cmd)-1) n=sizeof(e->cmd)-1;
  for(i=0;i<n;i++) {
    WCHAR w=u.s.buffer[i];
    e->cmd[i]=(char)(w<32 || w>126 || w=='"' || w==',' ? '\'' : w);
  }
  e->cmd[n]=0;
  /* Perl and sh run for every test: keep only the TLS wrappers. */
  if((!_stricmp(e->name,"perl.exe") || !_stricmp(e->name,"sh.exe")) &&
     !strstr(e->cmd,"secureserver") && !strstr(e->cmd,"stunnel"))
    e->cmd[0]=0;
}
static entry tree[2048];
static DWORD missed, seen;
/* Has the helper started exit without the child handle becoming signaled? */
static int exiting(DWORD parent) {
  int i;
  DWORD code;
  for(i=0;i<2048;i++) {
    entry *e=tree+i;
    if(e->proc && e->ppid==parent && !_stricmp(e->name,"tstunnel.exe") &&
       GetExitCodeProcess(e->proc,&code) && code==143 &&
       WaitForSingleObject(e->proc,0)==WAIT_TIMEOUT)
      return 1;
  }
  return 0;
}
/* Sample only the TLS pairs in this job. In N, put the per-day thread
   back at normal priority before shutdown. */
static void sample(FILE *out, int normal, int idle) {
  static ULONGLONG buf[1024 * 1024];
  SYSTEM_PROCESS_INFORMATION *p;
  double at = now();
  ULONG i, j;
  if(NtQuerySystemInformation(SystemProcessInformation, buf, sizeof(buf), NULL) < 0)
    return;
  for(i=0;i<2048;i++) {
    entry *e=tree+i;
    SYSTEM_THREAD_INFORMATION *t;
    DWORD code;
    int tls, waiting;
    if(!e->proc || !strstr(e->cmd,"_stunnel.conf")) continue;
    tls=!_stricmp(e->name,"tstunnel.exe");
    if((!tls && _stricmp(e->name,"sh.exe")) ||
       !GetExitCodeProcess(e->proc,&code))
      continue;
    waiting=!tls && exiting(e->id);
    /* tid 0 records the process wait result, even if no threads remain. */
    fprintf(out,"%.6f,%lu,0,%lu,0,0,%lu,0,0,-1\n",at,e->id,code,
            WaitForSingleObject(e->proc,0));
    p=(SYSTEM_PROCESS_INFORMATION *)buf;
    while((DWORD)(ULONG_PTR)p->UniqueProcessId!=e->id && p->NextEntryOffset)
      p=(SYSTEM_PROCESS_INFORMATION *)((BYTE *)p+p->NextEntryOffset);
    if((DWORD)(ULONG_PTR)p->UniqueProcessId==e->id) {
      t=(SYSTEM_THREAD_INFORMATION *)(p+1);
      for(j=0;j<p->NumberOfThreads;j++,t++) {
        DWORD id=(DWORD)(ULONG_PTR)t->ClientId.UniqueThread;
        int changed=0;
        double cpu=-1;
        if(normal && tls &&
           t->BasePriority==p->BasePriority+THREAD_PRIORITY_LOWEST) {
          HANDLE h=OpenThread(THREAD_QUERY_INFORMATION | THREAD_SET_INFORMATION,
                              FALSE,id);
          if(h && GetProcessIdOfThread(h)==e->id &&
             WaitForSingleObject(e->proc,0)==WAIT_TIMEOUT &&
             GetThreadPriority(h)==THREAD_PRIORITY_LOWEST)
            changed=SetThreadPriority(h,THREAD_PRIORITY_NORMAL) ? 1 : -1;
          if(h) CloseHandle(h);
        }
        if(waiting) {
          HANDLE h=OpenThread(THREAD_QUERY_INFORMATION | THREAD_SET_INFORMATION,
                              FALSE,id);
          PWSTR name=NULL;
          if(h && GetProcessIdOfThread(h)==e->id &&
             WaitForSingleObject(e->proc,0)==WAIT_TIMEOUT &&
             SUCCEEDED(GetThreadDescription(h,&name)) && name) {
            if(!wcscmp(name,L"sig")) {
              FILETIME a,b,k,u;
              if(GetThreadTimes(h,&a,&b,&k,&u)) cpu=sec(k)+sec(u);
              if(idle && GetThreadPriority(h)==THREAD_PRIORITY_NORMAL)
                changed=SetThreadPriority(h,THREAD_PRIORITY_IDLE) ? 1 : -1;
            }
            LocalFree(name);
          }
          if(h) CloseHandle(h);
        }
        fprintf(out,"%.6f,%lu,%lu,%lu,%ld,%ld,%lu,%lu,%d,%.6f\n",at,e->id,id,
                code,t->BasePriority,t->Priority,t->ThreadState,t->WaitReason,
                changed,cpu);
      }
    }
  }
}

static void record(FILE *f, HANDLE job, DWORD pid, int create) {
  int i;
  if(create) {
    char path[2048];
    DWORD size = sizeof(path);
    HANDLE p = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE,
                           FALSE, pid);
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
      info(e);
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
        fprintf(f,"%lu,%s,%.6f,%.6f,%.6f,%.6f,%.6f,%lu,%lu,%.6f,%.6f,%s\n",pid,e->name,e->start,wall,
                sec(exit)-sec(birth),sec(u),sec(k),ret,e->ppid,epoch(birth),epoch(exit),e->cmd);
        seen++;
      }
      else missed++;
      CloseHandle(e->proc);
      e->proc=NULL;
      return;
    }
  }
}
#define CHECK(x) do {if(!(x)) {fprintf(stderr,"jobwatch failure line %d err %lu\n",__LINE__,GetLastError());return 254;}} while(0)
int main(int argc, char **argv) {
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = {0};
  JOBOBJECT_ASSOCIATE_COMPLETION_PORT link;
  JOBOBJECT_BASIC_ACCOUNTING_INFORMATION cpu;
  STARTUPINFOA si={0};
  PROCESS_INFORMATION pi;
  HANDLE job,port;
  DWORD mask,code=255;
  FILE *out=NULL, *threads=NULL;
  char *path=getenv("TLS_THREADS");
  int normal=getenv("TLS_NORMAL")!=NULL;
  int idle=getenv("TLS_IDLE_SIG")!=NULL;
  double next=0;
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
  if(path) {
    CHECK(!fopen_s(&threads,path,"wb"));
    fprintf(threads,"time,pid,tid,code,base,priority,state,reason,changed,sig_cpu\n");
  }
  fprintf(out,"pid,name,start_s,end_s,lifetime_s,user_s,kernel_s,status,ppid,birth_epoch,exit_epoch,cmd\n");
  query=(query_fn)(void (*)(void))GetProcAddress(GetModuleHandleA("ntdll.dll"),"NtQueryInformationProcess");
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
  QueryPerformanceCounter(&origin);
  GetSystemTimePreciseAsFileTime(&wallorigin);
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
    if(threads && now()>=next) {
      sample(threads,normal,idle);
      next=now()+0.25;
    }
    if((end>=0 && now()-end>12) || now()>3600) break;
  }
  CHECK(QueryInformationJobObject(job,JobObjectBasicAccountingInformation,&cpu,sizeof(cpu),NULL));
  GetExitCodeProcess(pi.hProcess,&code);
  if(cpu.ActiveProcesses) {
    for(i=0;i<2048;i++) {
      entry *e=&tree[i];
      DWORD status;
      if(e->proc && GetExitCodeProcess(e->proc,&status) && status==STILL_ACTIVE)
        fprintf(stderr,"\nPENDING %s start=%.3f age=%.3f\n",e->name,e->start,now()-e->start);
    }
  }
  fprintf(stderr,"\nJOBWATCH wall=%.6f drained=%.6f user=%.6f kernel=%.6f count=%lu seen=%lu missed=%lu active=%lu mask=%lu exit=%lu origin=%.6f\n",
          end>=0?end:now(),now(),cpu.TotalUserTime.QuadPart*1e-7,cpu.TotalKernelTime.QuadPart*1e-7,
          cpu.TotalProcesses,seen,missed,cpu.ActiveProcesses,mask,code,epoch(wallorigin));
  if(threads) fclose(threads);
  fclose(out);
  CloseHandle(pi.hProcess); CloseHandle(port); CloseHandle(job);
  return cpu.ActiveProcesses?252:(int)code;
}
