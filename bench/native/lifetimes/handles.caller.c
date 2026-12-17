#include "handles.h"
#include <stdio.h>

#if defined(PROPERTIES)
static Key *readAt(Binding *map, Key *key) {
  Binding *slot = lookup(map, key);
  return slot ? slot->value : NULL;
}

static void put(Binding **map, Key *key, Key *value, Binding *space) {
  Binding *slot = lookup(*map, key);
  if (!slot) {
    if (!value) return;
    slot = space;
    slot->next = *map;
    *map = slot;
  }
  slot->key = value ? key : NULL;
  slot->value = value;
}

static int64_t readId(const Key *x) { return x ? x->id : -1; }

static int64_t exercise(int64_t i) {
  Key a = {i+3}, b = {a.id}, middle = {17}, value = {40};
  Key transient = {61}, replacement = {23};
  Binding *first = NULL, *last = NULL;
  Binding atA, atMiddle, temporary;
  put(&last, &middle, &value, &atMiddle);
  put(&first, &a, &middle, &atA);
  Key *watch = &value;
  if (readAt(first, &b)) return 1;
  if (readAt(last, &a)) return 2;
  put(&first, &b, &transient, &temporary);
  put(&first, &b, NULL, NULL);
  if (readAt(first, &b)) return 6;
  Key *held = &a, *live = readAt(first, held);
  if (!live) return 3;
  Key *found = readAt(last, live);
  if (!found) return 4;
  found->id = 41;
  int64_t observed = readId(watch);
  put(&first, &a, &replacement, NULL);
#ifdef REUSE
  put(&first, &b, found, NULL);
#else
  Binding atB;
  put(&first, &b, found, &atB);
#endif
  Key *alias = &b;
  int64_t other = readId(readAt(first, &a));
  put(&first, &a, NULL, NULL);
  if (readAt(first, held)) return 5;
  return observed*10000 + other*100 + readId(readAt(first, alias));
}
#elif defined(EVENTS)
static int64_t exercise(int64_t i) {
  Key item = {3}, key = {7}, live = {5};
  Key a = {11}, ticket = {20}, b = {12}, c = {13};
  Event first = {&key, NULL, &item, &a};
  Event second = {&item, &first, &item, &ticket};
  Event third = {&key, &second, &item, &b};
  Event *remaining = detach(&third, &key);
  Event fourth = {&key, remaining, &live, &c};
  int64_t result = respond(6 + (i & 7));
  detach(&fourth, &key);
  ticket.id += 1;
  return key.id + live.id + result;
}
#else
static int64_t exercise(int64_t i) {
  Key input = {11 + (i & 7)};
  return respond(input.id);
}
#endif

int main(void) {
  int64_t total = 0;
  for (int64_t i = 0; i < REPEATS; ++i) total += exercise(i);
  printf("%lld\n", (long long)total);
  return 0;
}
