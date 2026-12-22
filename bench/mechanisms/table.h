/* A map from words to words that keeps the order of insertion, for the C of
   these notes. The entries are in an array, and slots of twice their capacity
   find them by the high bits of a multiplicative hash and linear probing. */
#include "control.h"
#include <string.h>
#define INLINE __attribute__((always_inline)) static inline

/* What a type of key means by its hash and by equality. Known where a table
   is used, so that the calls are compiled in. */
typedef struct Keys {
  uint64_t (*hash)(int64_t);
  bool (*same)(int64_t, int64_t);
} Keys;
INLINE uint64_t word_hash(int64_t key) { return key; }
INLINE bool word_same(int64_t a, int64_t b) { return a == b; }
static const Keys words = {word_hash, word_same};

typedef struct Entry { int64_t key, value; } Entry;
/* A slot holds the number of an entry counted from one, or zero. */
typedef struct Table {
  Entry *entries;
  uint32_t *slots;
  int64_t length, capacity;
  int shift;
} Table;

INLINE uint32_t *clear_slots(Heap *heap, int64_t capacity) {
  size_t bytes = 2 * capacity * sizeof(uint32_t);
  return memset(take(heap, bytes), 0, bytes);
}

INLINE Table new_table(Heap *heap) {
  Entry *entries = take(heap, 8 * sizeof(Entry));
  return (Table){entries, clear_slots(heap, 8), 0, 8, 60};
}

INLINE uint32_t *find_slot(const Table *table, int64_t key, Keys keys) {
  uint64_t mask = 2 * table->capacity - 1;
  uint64_t start = keys.hash(key) * 0x9e3779b97f4a7c15 >> table->shift;
  for (uint64_t i = start;; i++) {
    uint32_t *slot = &table->slots[i & mask];
    if (*slot == 0 || keys.same(table->entries[*slot - 1].key, key)) return slot;
  }
}

/* The entry of `key`, or null. */
INLINE Entry *lookup(const Table *table, int64_t key, Keys keys) {
  uint32_t entry = *find_slot(table, key, keys);
  return entry == 0 ? NULL : &table->entries[entry - 1];
}

INLINE void insert(Heap *heap, Table *table, int64_t key, int64_t value,
                   Keys keys) {
  uint32_t *slot = find_slot(table, key, keys);
  if (*slot != 0) {
    table->entries[*slot - 1].value = value;
    return;
  }
  if (table->length == table->capacity) {
    table->entries =
        widen(heap, table->entries, table->capacity * sizeof(Entry));
    table->capacity *= 2;
    table->shift--;
    table->slots = clear_slots(heap, table->capacity);
    for (int64_t i = 0; i < table->length; i++)
      *find_slot(table, table->entries[i].key, keys) = i + 1;
    slot = find_slot(table, key, keys);
  }
  table->entries[table->length++] = (Entry){key, value};
  *slot = table->length;
}
