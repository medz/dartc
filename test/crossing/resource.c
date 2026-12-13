#include <pthread.h>
#include <stdint.h>
#include <unistd.h>

static int64_t released[5];

void dispose(void *token) {
  intptr_t n = (intptr_t)token;
  ++released[n];
  char c = '0' + n;
  write(2, &c, 1);
}

int64_t count(int64_t n) { return released[n]; }

int64_t invoke(int64_t (*callback)(int64_t), int64_t n) {
  return callback(n);
}

struct message {
  void (*send)(int64_t);
  int64_t n;
};

static void *notify(void *argument) {
  struct message *message = argument;
  message->send(message->n);
  return NULL;
}

int64_t publish(void (*send)(int64_t), int64_t n) {
  struct message message = {send, n};
  pthread_t thread;
  if (pthread_create(&thread, NULL, notify, &message)) return -1;
  return pthread_join(thread, NULL);
}
