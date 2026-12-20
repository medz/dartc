import 'dart:ffi';

import 'types.dart';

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
  final overflow = lib
      .lookupFunction<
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
        ),
        int Function(int, int, int, int, int, int, int, int, int, int, Point)
      >('overflow');
  final s = stamp(250, 100);
  s.value += 201;
  final f = floats(1.5, -7.5, 5.0);
  print(inspect(s, f, getY(f)));
  print(overflow(1, 2, 3, 4, 5, 6, 7, 8, 250, -1000, p));
  var current = q;
  for (var i = 1; i <= 3; i++) {
    current = move(current, i);
  }
  print(current.x - current.y);
  lib.close();
}
