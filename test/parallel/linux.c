// Observe only the child launched here. A static PIE has no dynamic loader
// and no pthread interposition points. Follow its real clone, thread exit,
// kernel TID clear and successful unmap. No timing gate runs in a test.
#define _GNU_SOURCE
#include <elf.h>
#include <errno.h>
#include <inttypes.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ptrace.h>
#include <linux/ptrace.h>
#include <sys/syscall.h>
#include <sys/sysinfo.h>
#include <sys/uio.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#ifdef __aarch64__
#include <asm/ptrace.h>
#else
#include <sys/user.h>
#endif

static _Noreturn void fail(const char *what) {
  perror(what);
  exit(125);
}

static uint64_t nanos(void) {
  struct timespec t;
  if (clock_gettime(CLOCK_MONOTONIC, &t)) fail("clock");
  return t.tv_sec * 1000000000ULL + t.tv_nsec;
}

// The first word is CPU time scheduled on this particular thread, in ns.
static uint64_t cpu(pid_t tid) {
  char path[64];
  snprintf(path, sizeof path, "/proc/%d/schedstat", tid);
  FILE *file = fopen(path, "r");
  uint64_t time;
  if (!file || fscanf(file, "%" SCNu64, &time) != 1 || fclose(file))
    fail("schedstat");
  return time;
}

struct worker {
  pid_t tid;
  uint64_t address, caller, start, used;
  int joining;
  struct worker *next;
};
static struct worker *workers;
static pid_t owner;
static struct ptrace_syscall_info call;
static int attempts, refused;
static uint64_t before_clone;

static void created(void) {
  unsigned long tid;
  if (ptrace(PTRACE_GETEVENTMSG, owner, 0, &tid)) fail("clone event");
  struct worker *w = calloc(1, sizeof *w);
  if (!w) fail("worker");
  w->tid = tid;
  w->address = call.entry.args[2]; // parent_tid
  // Include even the time between clone entry and the initial child stop.
  // Worker CPU covers its entire lifetime, so the wall interval must too.
  w->start = before_clone;
  w->caller = cpu(owner);
  w->next = workers;
  workers = w;
}

// At this stop a thread still has the memory of the process, also where all of
// it ends. The thread of an isolate has no owner to join it and has unmapped
// its own stack by now.
static void exiting(pid_t tid) {
  for (struct worker **at = &workers; *at; at = &(*at)->next) {
    struct worker *w = *at;
    if (w->tid != tid) continue;
    w->used = cpu(tid);
    if (!w->used) fail("no worker CPU");
    uint32_t word;
    struct iovec here = {&word, sizeof word};
    struct iovec there = {(void *)w->address, sizeof word};
    if (process_vm_readv(tid, &here, 1, &there, 1, 0) >= 0) return;
    if (errno != EFAULT) fail("read stack");
    *at = w->next;
    free(w);
    return;
  }
  fail("unobserved worker");
}

static void release(int completed) {
  uint64_t base = call.entry.args[0], size = call.entry.args[1];
  for (struct worker **at = &workers; *at; at = &(*at)->next) {
    struct worker *w = *at;
    if (w->address < base || w->address - base >= size) continue;
    if (!completed) {
      if (!w->used || (uint32_t)ptrace(PTRACE_PEEKDATA, owner, w->address, 0))
        fail("stack released before child exit");
      w->joining = 1;
      return;
    }
    fprintf(stderr, "joined %" PRIu64 " %" PRIu64 " %" PRIu64 "\n",
            cpu(owner) - w->caller, w->used, nanos() - w->start);
    *at = w->next;
    free(w);
    return;
  }
}

// At clone entry, omitting CLONE_SIGHAND makes the kernel reject
// CLONE_THREAD. At read exit, report the exact size of a test CPU list.
static void adjust(int reject, size_t bytes) {
#ifdef __aarch64__
  struct user_pt_regs r;
#else
  struct user_regs_struct r;
#endif
  struct iovec view = {&r, sizeof r};
  if (ptrace(PTRACE_GETREGSET, owner, NT_PRSTATUS, &view)) fail("get registers");
#ifdef __aarch64__
  if (reject) r.regs[0] &= ~(uint64_t)CLONE_SIGHAND;
  else r.regs[0] = bytes;
#else
  if (reject) r.rdi &= ~(uint64_t)CLONE_SIGHAND;
  else r.rax = bytes;
#endif
  if (ptrace(PTRACE_SETREGSET, owner, NT_PRSTATUS, &view)) fail("set registers");
  refused = reject;
}

static void store(uint64_t address, uint64_t value) {
  if (ptrace(PTRACE_POKEDATA, owner, address, value)) fail("sample");
}

// The library of the kernel reads clocks without a call that a tracer sees.
// Hide its address, the pair of type AT_SYSINFO_EHDR after the arguments and
// the environment on the initial stack.
static void hide(void) {
#ifdef __aarch64__
  struct user_pt_regs r;
#define STACK r.sp
#else
  struct user_regs_struct r;
#define STACK r.rsp
#endif
  struct iovec view = {&r, sizeof r};
  if (ptrace(PTRACE_GETREGSET, owner, NT_PRSTATUS, &view)) fail("get registers");
  uint64_t at = STACK;
#define WORD ptrace(PTRACE_PEEKDATA, owner, at, 0)
  for (at += 8 * (WORD + 2); WORD; at += 8) {}
  for (at += 8; WORD != AT_NULL; at += 16)
    if (WORD == AT_SYSINFO_EHDR) store(at, AT_IGNORE);
}

// Supply only the online list. The loader and any C fixture retain their
// own file contents. Split the sample after three bytes to exercise ranges
// that cross reads, even when the host list fits in one read.
static void online(int64_t result, unsigned cpus) {
  static int fd = -1;
  static char list[64];
  static unsigned at;
  if (call.entry.nr == SYS_openat) {
    const char path[] = "/sys/devices/system/cpu/online";
    char name[sizeof path];
    struct iovec local = {name, sizeof name};
    struct iovec remote = {(void *)call.entry.args[1], sizeof name};
    if (process_vm_readv(owner, &local, 1, &remote, 1, 0) != sizeof name ||
        memcmp(name, path, sizeof name)) return;
    fd = result;
    at = 0;
    const char *sample = getenv("TEST_ONLINE");
    if (sample) snprintf(list, sizeof list, "%s\n", sample);
    else snprintf(list, sizeof list, "0-%u\n", cpus - 1);
  } else if (fd >= 0 && call.entry.args[0] == (unsigned)fd) {
    if (call.entry.nr == SYS_close) fd = -1;
    if (call.entry.nr != SYS_read) return;
    size_t n = strlen(list + at);
    if (n > 3) n = 3;
    uint64_t word = 0;
    if (call.entry.args[2] < sizeof word) fail("short CPU list buffer");
    memcpy(&word, list + at, n);
    store(call.entry.args[1], word);
    adjust(0, n);
    at += n;
  }
}

// Supply deterministic successful kernel samples for the capacity tests.
// A measurement without TEST_CPUS always uses the actual host samples.
static void sample(int64_t result) {
  const char *limit = getenv("TEST_CPUS");
  if (!limit || result < 0) return;
  const unsigned cpus = atoi(limit);
  online(result, cpus);
  if (call.entry.nr == SYS_sched_getaffinity) {
    // Return sparse sets, including bits beyond the low 32.
    if (2 * cpus > 8 * result) fail("short affinity mask");
    for (int i = 0; i < result; i += 8) {
      uint64_t mask = 0;
      for (unsigned j = 0; j < 64; j += 2)
        if (8 * i + j < 2 * cpus) mask |= 1ULL << j;
      store(call.entry.args[2] + i, mask);
    }
  } else if (call.entry.nr == SYS_sysinfo) {
    static const char *next;
    if (!next) next = getenv("TEST_LOAD");
    unsigned load = 0;
    if (next) {
      char *end;
      load = strtoul(next, &end, 10);
      if (*end == ',') next = end + 1;
    }
    store(call.entry.args[0] + __builtin_offsetof(struct sysinfo, loads),
          (uint64_t)load << 16);
  } else if (call.entry.nr == SYS_clock_gettime &&
             call.entry.args[0] == CLOCK_MONOTONIC) {
    static unsigned ticks;
    store(call.entry.args[1], 1 + ticks++ / 32);
    store(call.entry.args[1] + 8, workers && getenv("TEST_LAG") ? 1000000 : 0);
  }
}

// Stop a kept-alive callback at the first unbounded kernel wait. A process
// still running after a delay could just be spinning or not yet scheduled.
static void held(void) {
  const __u64 *args = call.entry.args;
  if (call.entry.nr != SYS_epoll_pwait || (int)args[3] != -1) return;
  fputs("waiting for an event\n", stderr);
  if (kill(owner, SIGTERM)) fail("stop waiting owner");
}

static void stop(void) {
  struct ptrace_syscall_info info;
  if (ptrace(PTRACE_GET_SYSCALL_INFO, owner, sizeof info, &info) < 0)
    fail("syscall");
  if (info.op == PTRACE_SYSCALL_INFO_ENTRY) {
    call = info;
    if (getenv("TEST_OWNER_WAIT")) held();
    if (call.entry.nr == SYS_munmap) release(0);
    if (call.entry.nr == SYS_clone) {
      const char *failure = getenv("FAIL_CREATE");
      if (failure && ++attempts == atoi(failure)) adjust(1, 0);
      before_clone = nanos();
    }
  } else if (info.op == PTRACE_SYSCALL_INFO_EXIT) {
    if (call.entry.nr == SYS_munmap && !info.exit.rval) release(1);
    if (call.entry.nr == SYS_clone && refused) {
      if (info.exit.rval != -EINVAL) fail("expected clone failure");
      fprintf(stderr, "create failed\n");
      refused = 0;
    }
    sample(info.exit.rval);
  }
}

int main(int argc, char **argv) {
  if (argc < 2) return 64;
  owner = fork();
  if (owner < 0) fail("fork");
  if (!owner) {
    const char *library = getenv("TEST_LIBRARY");
    if (library && setenv("LD_PRELOAD", library, 1)) fail("foreign symbols");
    if (ptrace(PTRACE_TRACEME, 0, 0, 0) || raise(SIGSTOP)) fail("trace");
    // Concurrent tests may still have a write descriptor across a fork.
    do execv(argv[1], argv + 1); while (errno == ETXTBSY);
    fail("exec");
  }
  int state;
  if (waitpid(owner, &state, 0) != owner || !WIFSTOPPED(state)) fail("start");
  const long options = PTRACE_O_TRACESYSGOOD | PTRACE_O_TRACECLONE |
      PTRACE_O_TRACEEXIT | PTRACE_O_TRACEEXEC | PTRACE_O_EXITKILL;
  if (ptrace(PTRACE_SETOPTIONS, owner, 0, options) ||
      ptrace(PTRACE_SYSCALL, owner, 0, 0)) fail("options");
  for (;;) {
    pid_t tid = waitpid(-1, &state, __WALL);
    if (tid < 0) fail("wait");
    if (WIFSIGNALED(state)) return 128 + WTERMSIG(state);
    if (WIFEXITED(state)) {
      if (tid != owner) continue;
      if (workers || refused) fail("missing join");
      return WEXITSTATUS(state);
    }
    int sig = WSTOPSIG(state), event = state >> 16;
    if (event == PTRACE_EVENT_EXEC && getenv("TEST_CPUS")) hide();
    if (event == PTRACE_EVENT_CLONE) created();
    if (event == PTRACE_EVENT_EXIT && tid != owner) exiting(tid);
    if (sig == (SIGTRAP | 0x80)) stop();
    if (event || sig == SIGSTOP || sig == (SIGTRAP | 0x80)) sig = 0;
    // Workers run freely between their initial stop and exit.
    if (ptrace(tid == owner ? PTRACE_SYSCALL : PTRACE_CONT, tid, 0, sig))
      fail("resume");
  }
}
