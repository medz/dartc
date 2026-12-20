// Run only the stack fixture launched here. Emulate a pre-6.11 kernel
// and force its own real /proc/self/maps reads through every byte boundary.
#define _GNU_SOURCE
#include <elf.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/ptrace.h>
#include <linux/ptrace.h>
#include <sys/syscall.h>
#include <sys/uio.h>
#include <sys/wait.h>
#include <unistd.h>
#ifdef __aarch64__
#include <asm/ptrace.h>
#else
#include <sys/user.h>
#endif

int main(int argc, char **argv) {
  if (argc != 2) return 64;
  pid_t child = fork();
  if (child < 0) return 1;
  if (!child) {
    if (ptrace(PTRACE_TRACEME, 0, 0, 0) || raise(SIGSTOP)) _exit(126);
    execv(argv[1], argv+1);
    _exit(127);
  }
  int status, descriptor = -1, reads = 0;
  if (waitpid(child, &status, 0) != child || !WIFSTOPPED(status)) return 1;
  const long opts = PTRACE_O_TRACESYSGOOD | PTRACE_O_EXITKILL | PTRACE_O_TRACEEXEC;
  if (ptrace(PTRACE_SETOPTIONS, child, 0, opts)) return 1;
  for (;;) {
    if (ptrace(PTRACE_SYSCALL, child, 0, 0) ||
        waitpid(child, &status, 0) != child) return 1;
    if (WIFEXITED(status)) {
      fprintf(stderr, "one-byte reads: %d\n", reads);
      return reads > 1024 ? WEXITSTATUS(status) : 1;
    }
    if (!WIFSTOPPED(status)) return 1;
    if ((status >> 16) == PTRACE_EVENT_EXEC) continue;
    if (WSTOPSIG(status) != (SIGTRAP | 0x80)) return 1;
    struct ptrace_syscall_info info;
    if (ptrace(PTRACE_GET_SYSCALL_INFO, child, sizeof info, &info) < 0) return 1;
    if (info.op != PTRACE_SYSCALL_INFO_ENTRY) continue;
    const int fd = info.entry.args[0];
    int query = info.entry.nr == SYS_ioctl && info.entry.args[1] == 0xc0686611;
    if (query) descriptor = fd;
    else if (info.entry.nr == SYS_close && fd == descriptor) descriptor = -1;
    if (!query && (descriptor < 0 || fd != descriptor || info.entry.nr != SYS_read))
      continue;
#ifdef __aarch64__
    struct user_pt_regs r;
#else
    struct user_regs_struct r;
#endif
    struct iovec view = {&r, sizeof r};
    if (ptrace(PTRACE_GETREGSET, child, NT_PRSTATUS, &view)) return 1;
#ifdef __aarch64__
    if (query) r.regs[1] = 0;
    else r.regs[2] = 1;
#else
    if (query) r.rsi = 0;
    else r.rdx = 1;
#endif
    if (!query) ++reads;
    if (ptrace(PTRACE_SETREGSET, child, NT_PRSTATUS, &view)) return 1;
  }
}
