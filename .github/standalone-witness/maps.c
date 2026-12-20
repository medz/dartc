// Inspect only the fixture launched here, at exec, writes and process exit.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <grp.h>
#include <string.h>
#include <sys/resource.h>
#include <elf.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/ptrace.h>
#include <linux/ptrace.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>
static void fail(const char *why) {perror(why);_exit(125);}
// The final zero-filled extent in the command is the native slot table.
// Derive its actual address independently of section or debugger names.
static void slots(pid_t pid, const char *why) {
  char path[64];
  snprintf(path,sizeof path,"/proc/%d/auxv",pid);
  FILE *f=fopen(path,"rb"); if(!f) fail("auxv");
  Elf64_auxv_t item;
  unsigned long entry=0;
  while(fread(&item,sizeof item,1,f))
    if(item.a_type==AT_ENTRY) entry=item.a_un.a_val;
  if(!entry||ferror(f)||fclose(f)) fail("entry");
  snprintf(path,sizeof path,"/proc/%d/exe",pid);
  f=fopen(path,"rb"); if(!f) fail("exe");
  Elf64_Ehdr h;
  if(!fread(&h,sizeof h,1,f)||fseek(f,h.e_phoff,SEEK_SET)) fail("header");
  unsigned long end=0;
  for(unsigned i=0; i<h.e_phnum; ++i){
    Elf64_Phdr p;
    if(!fread(&p,sizeof p,1,f)) fail("segment");
    if(p.p_type==PT_LOAD && (p.p_flags&PF_W) && p.p_memsz>=p.p_filesz+4112)
      end=p.p_vaddr+p.p_memsz;
  }
  if(!end||fclose(f)) fail("no slot table");
  unsigned long address=entry-h.e_entry+end-4112;
  errno=0;
  unsigned long mask=ptrace(PTRACE_PEEKDATA,pid,address,0);
  if(errno) fail("slots");
  fprintf(stderr,"slots %s %#lx %016lx\n",why,address,mask);
}

// Keep procfs visible to the observer only. Drop supplementary groups and
// both user and group privileges before creating the observed child.
static int proc = -1;
static void isolate(const char *dir) {
  struct rlimit limit;
  proc = open("/proc",O_DIRECTORY|O_RDONLY|O_CLOEXEC);
  if(proc<0 || chroot(dir) || chdir("/") || setgroups(0,NULL) ||
     setgid(65534) || setuid(65534) || getrlimit(RLIMIT_STACK,&limit))
    fail("isolate");
  fprintf(stderr,"# isolated uid=%d gid=%d stack=%llu\n",
          (int)getuid(),(int)getgid(),(unsigned long long)limit.rlim_cur);
}
static void snapshot(pid_t pid,const char *why) {
  if (getenv("OBSERVE_SLOTS")) slots(pid,why);
  char path[64],line[4096];
  snprintf(path,sizeof path,"%d/maps",pid);
  int fd = proc >= 0 ? openat(proc,path,O_RDONLY) : -1;
  if(proc < 0) {
    snprintf(path,sizeof path,"/proc/%d/maps",pid);
    fd = open(path,O_RDONLY);
  }
  if (fd < 0) fail("maps");
  FILE *f=fdopen(fd,"r"); if (!f) fail("maps stream");
  fprintf(stderr,"# %s\n",why);
  while(fgets(line,sizeof line,f)) fputs(line,stderr);
  if(ferror(f)||fclose(f)) fail("read");
}
// Trace only the callback command's own system calls. Terminate the held
// case at the first actual unbounded sleep after its answer has been written.
static void held(pid_t pid, struct ptrace_syscall_info *info) {
  const char *kind = getenv("WAIT_FOR_OWNER");
  if (!kind) return;
  __u64 *p = info->entry.args;
  if (info->entry.nr == SYS_gettid) fputs("# gettid\n", stderr);
  if (info->entry.nr == SYS_ppoll && !p[1] && !p[2])
    snapshot(pid,"ppoll");
  else if (info->entry.nr == SYS_futex && p[1] == 128 && !p[3])
    snapshot(pid,"futex");
  else
    return;
  if (kill(pid,SIGTERM)) fail("stop held callback");
}

#ifdef __aarch64__
#include <asm/ptrace.h>
#include <sys/uio.h>
// Exercise the mandatory ARMv8.0 route on capable hardware too. A control
// may withhold HWCAP_ATOMICS. It must never advertise an extra instruction.
static unsigned long word(pid_t pid, unsigned long addr) {
  errno = 0;
  long value = ptrace(PTRACE_PEEKDATA,pid,addr,0);
  if(errno) fail("read initial stack");
  return value;
}
static unsigned long features, entry;
// Decode the ticket's ADRP and ADD from the relocated process, then read the
// feature word before the first drain without stepping through any LL/SC pair.
static void ticket(pid_t pid) {
  const char *offset=getenv("TICKET_OFFSET");
  if(!offset) return;
  unsigned long pc=entry+strtoul(offset,NULL,0);
  unsigned long pair=word(pid,pc);
  unsigned page=pair, add=pair>>32;
  if((page&0x9f00001f)!=0x90000003 || (add&0xffc003ff)!=0x91000063 ||
     word(pid,pc+8)!=0x92780063f9400063UL) fail("ticket address");
  long pages=((page>>29)&3)|(((page>>5)&0x7ffff)<<2);
  if(pages&(1<<20)) pages-=(1<<21);
  unsigned long at=(pc&~4095UL)+pages*4096+((add>>10)&4095);
  unsigned long flags=word(pid,at);
  fprintf(stderr,"# stored %#lx at %#lx selects %s\n",flags,at,
          flags&(1UL<<8)?"ldaddal":"ldaxr");
  if(flags!=features) fail("capability word");
}
static void capabilities(pid_t pid) {
  struct user_pt_regs regs;
  struct iovec iov={&regs,sizeof regs};
  if(ptrace(PTRACE_GETREGSET,pid,NT_PRSTATUS,&iov)) fail("Registers");
  unsigned long p=regs.sp+8*(word(pid,regs.sp)+2);
  while(word(pid,p)) p+=8;
  for(p+=8;word(pid,p);p+=16){
    if(word(pid,p)==AT_ENTRY) entry=word(pid,p+8);
    if(word(pid,p)!=AT_HWCAP) continue;
    unsigned long flags=word(pid,p+8);
    fprintf(stderr,"# AT_HWCAP %#lx\n",flags);
    if(getenv("WITHHOLD_ATOMICS")){
      flags &= ~(1UL<<8);
      if(ptrace(PTRACE_POKEDATA,pid,p+8,flags)) fail("withhold atomics");
      fprintf(stderr,"# mask %#lx\n",word(pid,p+8));
    }
    features=flags;
  }
  if(!entry) fail("missing AT_ENTRY");
}
#endif

int main(int argc,char **argv) {
  if (argc<2) return 64;
  if(!strcmp(argv[1],"--empty")) {
    if(argc<3) return 64;
    isolate(argv[2]);
    ++argv; argv[1]="/app";
  }
  pid_t pid=fork();if (pid<0) fail("fork");
  if (!pid) {
    if(proc>=0 && close(proc)) fail("close proc");
    const char *lib=getenv("TEST_LIBRARY");
    if (lib && setenv("LD_PRELOAD",lib,1)) fail("preload");
    if (ptrace(PTRACE_TRACEME,0,0,0)||raise(SIGSTOP)) fail("stop");
    execv(argv[1],argv+1); fail("exec");
  }
  int status;
  if (waitpid(pid,&status,0)!=pid || !WIFSTOPPED(status)) fail("start");
  if(ptrace(PTRACE_SETOPTIONS,pid,0,PTRACE_O_TRACESYSGOOD|PTRACE_O_TRACEEXEC|PTRACE_O_EXITKILL)) fail("options");
  int signal=0, cloning=0;
  for(;;) {
    if(ptrace(PTRACE_SYSCALL,pid,0,signal)||waitpid(pid,&status,0)!=pid) fail("run");
    if(WIFEXITED(status)) return WEXITSTATUS(status);
    if(WIFSIGNALED(status)) return 128+WTERMSIG(status);
    signal=WSTOPSIG(status);
    if((status>>16)==PTRACE_EVENT_EXEC) {
      snapshot(pid,"exec");
#ifdef __aarch64__
      if (getenv("TICKET_OFFSET")) capabilities(pid);
#endif
      signal=0;
    }
    if(signal==SIGSEGV) {
      siginfo_t fault;
      struct ptrace_syscall_info info;
      if(ptrace(PTRACE_GETSIGINFO,pid,0,&fault)<0) fail("signal");
      if(ptrace(PTRACE_GET_SYSCALL_INFO,pid,sizeof info,&info)<0) fail("regs");
      fprintf(stderr,"fault %p code %d ip %#llx sp %#llx\n",fault.si_addr,
              fault.si_code,(unsigned long long)info.instruction_pointer,
              (unsigned long long)info.stack_pointer);
      snapshot(pid,"fault");
    }
    if(signal==(SIGTRAP|0x80)) {
      struct ptrace_syscall_info info;
      if(ptrace(PTRACE_GET_SYSCALL_INFO,pid,sizeof info,&info)<0) fail("syscall");
      if(info.op==PTRACE_SYSCALL_INFO_ENTRY) {
        held(pid,&info);
        cloning=info.entry.nr==SYS_clone && proc>=0;
        if(info.entry.nr==SYS_exit_group) snapshot(pid,"exit");
        if(info.entry.nr==SYS_write||info.entry.nr==SYS_writev) {
          snapshot(pid,"write");
#ifdef __aarch64__
          if(info.entry.args[0]==1) ticket(pid);
#endif
        }
      } else if(cloning && info.op==PTRACE_SYSCALL_INFO_EXIT) {
        fprintf(stderr,"# clone %lld\n",(long long)info.exit.rval);
        cloning=0;
      }
      signal=0;
    }
  }
}
