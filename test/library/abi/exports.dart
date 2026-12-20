import 'dart:ffi';

import 'package:dartc/interop.dart';

import 'types.dart';

@Export<Int64 Function(Int64, Int64)>(symbol: 'math_add')
int add(int x, int y) => x + y;

@Export<Point Function(Point, Int64, Int64)>(symbol: 'point_move')
Point move(Point p, int x, int y) {
  p.x += x;
  p.y += y;
  return p;
}

@Export<Pointer<Int64> Function(Pointer<Int64>, Int64)>(symbol: 'buffer_step')
Pointer<Int64> step(Pointer<Int64> data, int delta) {
  data[1] = data[0] + delta;
  return data;
}

@Export<Packet Function(Packet, Int64, Double)>(symbol: 'edit_packet')
Packet edit(Packet p, int x, double n) {
  p.bits.word += x;
  p.factor = n;
  return p;
}

@Export<Triple Function(Triple, Int64)>()
Triple translate(Triple t, int n) {
  t.pos.x += n;
  t.weight += t.pos.y;
  return t;
}

@Export<Vec Function(Vec, Double)>()
Vec replace(Vec v, double x) {
  v.y = x;
  return v;
}

@Export<Stamp Function(Stamp, Int8)>()
Stamp update(Stamp s, int amount) {
  s.value += s.tag + amount;
  return s;
}

@Export<Floats Function(Floats, Float)>()
Floats change(Floats f, double v) {
  f.z = f.x;
  f.x = v;
  return f;
}

@Export<Float Function(Float)>()
double echo(double v) => v;

@Export<
  Int64 Function(
    Int64,
    Int64,
    Int64,
    Int64,
    Int64,
    Int64,
    Int64,
    Int64,
    Uint8,
    Int16,
    Point,
  )
>()
int overflow(
  int a,
  int b,
  int c,
  int d,
  int e,
  int f,
  int g,
  int h,
  int i,
  int j,
  Point p,
) => a + b + c + d + e + f + g + h + i + j + p.x - p.y;

// A Dart caller of this entry must see the full int even when C
// would receive only its low 32 bits.
@Export<Int32 Function(Int32)>()
int increment(int value) => value + 1;

@Export<Void Function(Pointer<Int64>, Uint32)>()
void store(Pointer<Int64> p, int value) {
  p.value = increment(value);
}

@Export<Int64 Function(Pointer<Uint32>, Int8)>()
int narrow(Pointer<Uint32> p, int n) {
  p.value = n;
  return p.value;
}
