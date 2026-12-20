#include <stdint.h>
#include <stddef.h>
#include <errno.h>
#include <poll.h>
#ifdef __APPLE__
#include <unistd.h>
#include <err.h>
#else
long raw_write(int fd, const char *s, size_t len);
long raw_wait(struct pollfd *wait, size_t len, void *timeout, void *mask, size_t size);
long raw_ignore(int sig, void *action, void *old, size_t bytes);
#endif
int parse(const unsigned char *s, uint64_t *result);

static int emit(int fd, char *s, size_t len) {
  while (len) {
#ifdef __APPLE__
    long done = write(fd,s,len);
    if (done < 0) done = -errno;
#else
    long done = raw_write(fd,s,len);
#endif
    if (done > 0) {
      len -= done;
      s += done;
      continue;
    }
    if (done == -EINTR) continue;
    if (done != -EAGAIN) return done ? (int)-done : EIO;
    struct pollfd wait = {.fd = fd, .events = POLLOUT};
#ifdef __APPLE__
    if (poll(&wait,1,-1) < 0) done = -errno;
    else done = 0;
#else
    done = raw_wait(&wait,1,NULL,NULL,8);
#endif
    if (done < 0 && done != -EINTR && done != -EAGAIN) return (int)-done;
  }
  return 0;
}

static char *decimal(char *end, uint64_t value) {
  do { *--end = '0' + value % 10; value /= 10; } while (value);
  return end;
}

static int line(uint64_t n) {
  char buf[32], *end = buf + sizeof buf;
  end[-1] = '\n';
  const int negative = n >> 63;
  char *s = decimal(end - 1, negative ? 0 - n : n);
  if (negative) *--s = '-';
  int err = emit(1,s,end-s);
  if (!err) return 0;
#ifdef __APPLE__
  errc(1,err,NULL);
#else
  if (err == EPIPE) return 0;
  s = decimal(end-1,err) - 8;
  for (unsigned i = 0; i < 8; ++i) s[i] = "errno = "[i];
  emit(2,s,end-s);
  return 1;
#endif
}

int main(int argc, char **argv) {
#ifndef __APPLE__
  unsigned long action[] = {1,0,0,0};
  raw_ignore(13,action,NULL,8);
#endif
  if (line(1)) return 1;
  if (argc < 2) return line(-2);
  uint64_t rounds;
  if (!parse((const unsigned char*)argv[1],&rounds)) return line(-1);
#ifdef PAIR
  int exercise(int64_t);
  if (exercise((int64_t)rounds)) return 1;
  return line(rounds >> 63 ? 0 : rounds);
#else
  uint64_t sum=0;
  if (!(rounds >> 63)) {
    for(uint64_t j=0; j<rounds; ++j) {
      for(int i=2; i<argc; ++i) {
        uint64_t value;
        if(!parse((const unsigned char*)argv[i],&value)) return line(-1);
        sum += value;
      }
    }
  }
  return line(sum);
#endif
}
