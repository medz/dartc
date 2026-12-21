#define _POSIX_C_SOURCE 200809L
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

int main(int argc, char **argv) {
  if (argc != 3) return 2;
  pid_t child = fork();
  if (child < 0) return 3;
  if (child == 0) {
    sigset_t only;
    if (sigemptyset(&only) || sigaddset(&only, SIGABRT)) _exit(4);
    if (sigprocmask(strcmp(argv[2], "block") == 0 ? SIG_BLOCK : SIG_UNBLOCK,
                    &only, NULL)) _exit(5);
    execl(argv[1], argv[1], "wrong", NULL);
    _exit(6);
  }
  int status;
  if (waitpid(child, &status, 0) != child) return 7;
  if (WIFSIGNALED(status)) printf("signal %d\n", WTERMSIG(status));
  else if (WIFEXITED(status)) printf("exit %d\n", WEXITSTATUS(status));
  else return 8;
  return 0;
}
