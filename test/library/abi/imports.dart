import 'dart:ffi';

import 'types.dart';

typedef Overflowing = int Function(
  int,
  int,
  int,
  int,
  int,
  int,
  int,
  int,
  int,
  Stamp,
  int,
  Point,
);

/// Only this frame has the words on the stack, so it lasts until C is done.
@pragma('vm:never-inline')
int overflowLast(Overflowing f, int n, Stamp s, Point p) =>
    f(n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7, 250, s, -1000, p);

void main() {
  final lib = DynamicLibrary.open('./fixture');
  final borrow = lib
      .lookupFunction<Pointer<Int64> Function(), Pointer<Int64> Function()>(
        'borrow',
      );
  final origin = lib
      .lookupFunction<Point Function(Int64, Int64), Point Function(int, int)>(
        'origin',
      );
  final move = lib
      .lookupFunction<Point Function(Point, Int64), Point Function(Point, int)>(
        'move',
      );
  final packet = lib
      .lookupFunction<
        Packet Function(Point, Double),
        Packet Function(Point, double)
      >('packet');
  final triple = lib
      .lookupFunction<
        Triple Function(Point, Int64),
        Triple Function(Point, int)
      >('triple');
  final consume = lib
      .lookupFunction<
        Int64 Function(Triple, Packet, Pointer<Int64>),
        int Function(Triple, Packet, Pointer<Int64>)
      >('consume');
  final data = borrow();
  final p = origin(4, 8);
  final q = move(p, 3);
  final a = packet(q, 3.5);
  final t = triple(p, 9);
  data[1] = data[0] + data[2];
  print(consume(t, a, data));
  print(data[1] + q.x - p.x);
  final stamp = lib
      .lookupFunction<Stamp Function(Uint8, Int64), Stamp Function(int, int)>(
        'make_stamp',
      );
  final floats = lib
      .lookupFunction<
        Floats Function(Float, Float, Float),
        Floats Function(double, double, double)
      >('make_floats');
  final getY = lib
      .lookupFunction<Float Function(Floats), double Function(Floats)>('get_y');
  final inspect = lib
      .lookupFunction<
        Int64 Function(Stamp, Floats, Float),
        int Function(Stamp, Floats, double)
      >('inspect');
  final overflow = lib.lookupFunction<Overflow, Overflowing>('overflow');
  final s = stamp(250, 100);
  s.value += 201;
  final f = floats(1.5, -7.5, 5.0);
  print(inspect(s, f, getY(f)));
  print(overflow(1, 2, 3, 4, 5, 6, 7, 8, 250, s, -1000, p));
  final leaf = lib.lookupFunction<Overflow, Overflowing>(
    'overflow',
    isLeaf: true,
  );
  print(overflowLast(leaf, 1, s, p));
  var current = q;
  for (var i = 1; i <= 3; i++) {
    current = move(current, i);
  }
  print(current.x - current.y);
  lib.close();
}
