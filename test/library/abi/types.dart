import 'dart:ffi';

final class Point() extends Struct {
  @Int64()
  external int x;
  @Int64()
  external int y;
}

final class Bits() extends Union {
  @Int64()
  external int word;
  @Double()
  external double number;
}

final class Packet() extends Struct {
  external Bits bits;
  @Double()
  external double factor;
}

final class Triple() extends Struct {
  external Point pos;
  @Int64()
  external int weight;
}

final class Vec() extends Struct {
  @Double()
  external double x;
  @Double()
  external double y;
}

final class Floats() extends Struct {
  @Float()
  external double x;
  @Float()
  external double y;
  @Float()
  external double z;
}

@Packed(1)
final class Stamp() extends Struct {
  @Uint8()
  external int tag;
  @Int64()
  external int value;
}

typedef Overflow = Int64 Function(
  Int64,
  Int64,
  Int64,
  Int64,
  Int64,
  Int64,
  Int64,
  Int64,
  Uint8,
  Stamp,
  Int16,
  Point,
);
