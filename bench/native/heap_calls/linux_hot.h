// Stop our child only at stdout writes. The same two boundaries apply to
// direct system calls, libc calls and the independent assembly controls.
// No stop on allocation, scheduling or other calls in the measured body.
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <signal.h>
#include <stddef.h>
#include <sys/prctl.h>
#include <sys/ptrace.h>
#include <linux/ptrace.h>
#include <sys/syscall.h>
#include <sys/uio.h>

static void trace_writes(void) {
  struct sock_filter instructions[] = {
    BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr)),
    BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, SYS_write, 0, 3),
    BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, args)),
    BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, STDOUT_FILENO, 0, 1),
    BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_TRACE),
    BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
  };
  struct sock_fprog filter = {
    .len = sizeof instructions / sizeof *instructions, .filter = instructions,
  };
  if (ptrace(PTRACE_TRACEME, 0, 0, 0) || raise(SIGSTOP) ||
      prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) ||
      prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &filter)) _exit(1);
}

static int line(pid_t child, uint64_t address, size_t size, int marker) {
  if (!size || (marker && size != 2)) return 0;
  while (size) {
    char bytes[128];
    size_t count = size < sizeof bytes ? size : sizeof bytes;
    struct iovec to = {bytes, count}, from = {(void *)address, count};
    if (process_vm_readv(child, &to, 1, &from, 1, 0) != (ssize_t)count) return 0;
    if (marker && bytes[0] != '1') return 0;
    const char *lf = memchr(bytes, '\n', count);
    if (lf != (size == count ? bytes + count - 1 : NULL)) return 0;
    address += count;
    size -= count;
  }
  return 1;
}

static int64_t time_writes(pid_t child, int *state, struct rusage *use) {
  const long options = PTRACE_O_TRACESYSGOOD | PTRACE_O_TRACESECCOMP |
      PTRACE_O_TRACEEXEC | PTRACE_O_EXITKILL;
  if (waitpid(child, state, 0) != child || !WIFSTOPPED(*state) ||
      ptrace(PTRACE_SETOPTIONS, child, 0, options)) return -1;
  int lines = 0, sig = 0;
  int64_t start = 0, end = 0, pending = 0;
  for (;;) {
    if (ptrace(pending ? PTRACE_SYSCALL : PTRACE_CONT, child, 0, sig) ||
        wait4(child, state, 0, use) != child) return -1;
    if (!WIFSTOPPED(*state)) return lines == 2 ? end - start : -1;
    const int event = *state >> 16;
    sig = 0;
    if (event == PTRACE_EVENT_EXEC) continue;
    struct ptrace_syscall_info info;
    if (event == PTRACE_EVENT_SECCOMP) {
      if (lines == 2) continue;
      if (lines == 1) end = now();
      if (ptrace(PTRACE_GET_SYSCALL_INFO, child, sizeof info, &info) < 0 ||
          info.op != PTRACE_SYSCALL_INFO_SECCOMP) return -1;
      pending = info.seccomp.args[2];
      if (!line(child, info.seccomp.args[1], pending, lines == 0)) return -1;
    } else if (WSTOPSIG(*state) == (SIGTRAP | 0x80)) {
      if (ptrace(PTRACE_GET_SYSCALL_INFO, child, sizeof info, &info) < 0 ||
          info.op != PTRACE_SYSCALL_INFO_EXIT || info.exit.rval != pending)
        return -1;
      pending = 0;
      if (lines++ == 0) start = now();
    } else {
      sig = WSTOPSIG(*state);
    }
  }
}
