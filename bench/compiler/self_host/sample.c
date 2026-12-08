#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <link.h>
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/time.h>
#include <ucontext.h>
#include <unistd.h>

static uintptr_t image_base, text_start, text_end;
static int samples;

// The first ELF object is the benchmark executable. Keep PIE-relative PCs.
static int main_image(struct dl_phdr_info *info, size_t size, void *data) {
  (void)size;
  (void)data;
  image_base = info->dlpi_addr;
  for (int i = 0; i < info->dlpi_phnum; ++i) {
    const ElfW(Phdr) *ph = info->dlpi_phdr + i;
    if (ph->p_type == PT_LOAD && (ph->p_flags & PF_X)) {
      text_start = image_base + ph->p_vaddr;
      text_end = text_start + ph->p_memsz;
      break;
    }
  }
  return 1;
}

static void sample(int sig, siginfo_t *info, void *context) {
  (void)sig;
  (void)info;
  int saved_errno = errno;
  ucontext_t *ctx = context;
  uintptr_t ip = (uintptr_t)ctx->uc_mcontext.gregs[REG_RIP];
  uint64_t relative = ip >= text_start && ip < text_end ? ip - image_base : UINT64_MAX;
  if (write(samples, &relative, sizeof relative) != sizeof relative) _exit(90);
  errno = saved_errno;
}

__attribute__((constructor)) static void start_profile(void) {
  const char *path = getenv("DARTC_PROFILE_PCS");
  if (!path) return;
  samples = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
  if (samples < 0) _exit(91);
  dl_iterate_phdr(main_image, NULL);
  if (!text_end) _exit(92);
  struct sigaction action = {0};
  action.sa_sigaction = sample;
  action.sa_flags = SA_SIGINFO | SA_RESTART;
  sigemptyset(&action.sa_mask);
  struct itimerval timer = {{0, 10000}, {0, 10000}};
  if (sigaction(SIGPROF, &action, NULL) || setitimer(ITIMER_PROF, &timer, NULL)) _exit(93);
}
