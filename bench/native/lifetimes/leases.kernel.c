#include "leases.h"

static void publish(Manager *m, Lease *target, Lease *key, Obligation *e,
                    void *token, uint64_t bytes) {
  *e = (Obligation){2, target, key, m, m->release, token, bytes};
  *m->end++ = e;
  m->bytes += bytes;
}

static void detach(Manager *m, Lease *key) {
  Obligation **out = m->keyed, **boundary = out;
  for (Obligation **at = out; at != m->end; ++at) {
    Obligation *e = *at;
    if (e->key == key && e->owner == m) {
      m->bytes -= e->bytes;
      e->release = NULL;
      e->target = NULL;
      e->bytes = 0;
    } else if (e->key) {
      *out++ = e;
    } else {
      *out++ = *boundary;
      *boundary++ = e;
    }
  }
  m->end = out;
  m->keyed = boundary;
}

int64_t exercise(Manager *m, Lot *lot, int64_t id) {
  Lease *lease = &lot->resource;
  *lease = (Lease){1, id};
  void *first = malloc(32), *second = malloc(48);
  publish(m, lease, lease, &lot->entries[0], first, 32);
  publish(m, lease, NULL,  &lot->entries[1], malloc(16), 16);
  publish(m, lease, lease, &lot->entries[2], second, 48);
  detach(m, lease);
  free(first);
  free(second);
  return lease->id;
}
