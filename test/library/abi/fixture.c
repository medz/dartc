#include <pthread.h>
#include <stdint.h>

// Independent C declarations for the reverse direction.
struct Point { int64_t x, y; };
union Bits { int64_t word; double number; };
struct Packet { union Bits bits; double factor; };
struct Triple { struct Point pos; int64_t weight; };
struct __attribute__((packed)) Stamp { uint8_t tag; int64_t value; };
struct Floats { float x, y, z; };

static pthread_t owner;
static int64_t buffer[] = {3, 4, 5};
int64_t *borrow(void) {
  owner = pthread_self();
  return buffer;
}

struct Point origin(int64_t x, int64_t y) {
  return (struct Point){x, y};
}

struct Point move(struct Point p, int64_t dx) {
  p.x += dx;
  p.y -= dx;
  return p;
}

struct Packet packet(struct Point p, double f) {
  return (struct Packet){{.word = p.x + p.y}, f};
}

struct Triple triple(struct Point p, int64_t w) {
  return (struct Triple){p, w};
}

int64_t consume(struct Triple t, struct Packet a, int64_t *ptr) {
  if (ptr != buffer || !pthread_equal(owner, pthread_self()) ||
      a.factor != 3.5 || ptr[0] != 3 || ptr[2] != 5) return -999;
  ptr[1] += t.pos.x + t.pos.y + t.weight + a.bits.word;
  return ptr[1];
}

struct Stamp make_stamp(uint8_t tag, int64_t value) {
  return (struct Stamp){tag, value};
}

struct Floats make_floats(float x, float y, float z) {
  return (struct Floats){x, y, z};
}

float get_y(struct Floats v) { return v.y; }

int64_t inspect(struct Stamp s, struct Floats f, float n) {
  return s.tag == 250 && s.value == 301 && f.x == 1.5f && f.y == -7.5f &&
         f.z == 5.0f && n == -7.5f ? -89 : -999;
}

int64_t overflow(int64_t a, int64_t b, int64_t c, int64_t d, int64_t e,
                 int64_t f, int64_t g, int64_t h, uint8_t i, struct Stamp s,
                 int16_t j, struct Point p) {
  return a + b + c + d + e + f + g + h + i + s.tag - s.value + j + p.x - p.y;
}
