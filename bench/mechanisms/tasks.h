/* The queue of what runs next, for the C of the notes on asynchronous code.
   A task is part of what it goes on with. */
#include "control.h"
#include <stdlib.h>
#define INLINE __attribute__((always_inline)) static inline

typedef struct Task { void (*run)(struct Task *); } Task;

/* A ring, whose capacity is a power of two and doubles when it is full. */
static Task **queue;
static uint64_t queue_head, queue_tail, queue_capacity;

static inline void *allocate(size_t bytes) {
  void *memory = malloc(bytes);
  if (!memory) exhausted();
  return memory;
}

static inline void enqueue(Task *task) {
  if (queue_tail - queue_head == queue_capacity) {
    uint64_t capacity = queue_capacity ? 2 * queue_capacity : 16;
    Task **wider = allocate(capacity * sizeof(Task *));
    for (uint64_t i = queue_head; i != queue_tail; i++)
      wider[i & (capacity - 1)] = queue[i & (queue_capacity - 1)];
    free(queue);
    queue = wider;
    queue_capacity = capacity;
  }
  queue[queue_tail++ & (queue_capacity - 1)] = task;
}

/* Runs what is in the queue until nothing is. */
static inline void drain(void) {
  while (queue_head != queue_tail) {
    Task *task = queue[queue_head++ & (queue_capacity - 1)];
    task->run(task);
  }
}
