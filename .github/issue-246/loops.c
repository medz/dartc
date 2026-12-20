#include "hot.h"
#include <errno.h>
#include <pthread.h>

extern int64_t runSum(int64_t seed, int64_t n);

typedef struct { int64_t n, result; } Job;

static void *fold(void *arg) {
  Job *job = arg;
  job->result = runSum(53, job->n);
  return NULL;
}

static int64_t number(char *arg) {
  char *end;
  errno = 0;
  int64_t n = strtoll(arg, &end, 10);
  if (errno || end == arg || *end) exit(1);
  return n;
}

int main(int argc, char **argv) {
  if (argc < 2) return 1;
  int64_t n = number(argv[1]), m = number(argv[argc - 1]), result;
#ifdef HOT
  write_integer(1);
#endif
  if (argc == 3) {
    Job job = {m, 0};
    pthread_t worker;
    int started = HELPER && n >= 250000 && m >= 250000 &&
        pthread_create(&worker, NULL, fold, &job) == 0;
    int64_t first = runSum(37, n);
    if (started) {
      if (pthread_join(worker, NULL)) return 1;
    } else {
      fold(&job);
    }
    result = first + job.result;
  } else {
    result = runSum(runSum(53, m), n);
  }
  write_integer(result);
  return 0;
}
