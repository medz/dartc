// Fields of packed structs that C passes by value, at any offset in a word.
import 'dart:ffi';

@Packed(1)
final class Mixed() extends Struct {
  @Int8()
  external int first;
  @Int32()
  external int second;
  @Int16()
  external int third;
}

final class Halves() extends Struct {
  @Uint32()
  external int low;
  @Uint32()
  external int high;
}

@Packed(1)
final class Middle() extends Struct {
  @Uint16()
  external int first;
  @Uint8()
  external int second;
  @Uint16()
  external int third;
}

@Packed(1)
final class Late() extends Struct {
  @Uint16()
  external int first;
  @Uint32()
  external int second;
}

final class Shared() extends Union {
  external Halves halves;
  external Middle middle;
  external Late late;
}

int second(Mixed it) => it.second;
int sum(Mixed it) => it.first + it.second + it.third;
int change(Mixed it) => ++it.second;

int writeMiddle(Shared it, int value) {
  it.halves.low = it.halves.high = 0x11223344;
  it.middle.third = value;
  return it.halves.high << 32 | it.halves.low;
}

int writeLate(Shared it, int value) {
  it.halves.low = it.halves.high = 0x11223344;
  it.late.second = value;
  return it.halves.high << 32 | it.halves.low;
}

int readMiddle(Shared it, int value) {
  it.halves.low = it.halves.high = value;
  return it.middle.third << 32 | it.late.second;
}

void main() {
  final mixed = Struct.create<Mixed>()
    ..first = 1
    ..second = 0x12345678
    ..third = 3;
  for (final function in [
    Pointer.fromFunction<Int64 Function(Mixed)>(second, 0),
    Pointer.fromFunction<Int64 Function(Mixed)>(sum, 0),
    Pointer.fromFunction<Int64 Function(Mixed)>(change, 0),
  ]) {
    print(function.asFunction<int Function(Mixed)>()(mixed).toRadixString(16));
  }
  for (final function in [
    Pointer.fromFunction<Int64 Function(Shared, Uint32)>(writeMiddle, 0),
    Pointer.fromFunction<Int64 Function(Shared, Uint32)>(writeLate, 0),
    Pointer.fromFunction<Int64 Function(Shared, Uint32)>(readMiddle, 0),
  ]) {
    final call = function.asFunction<int Function(Shared, int)>();
    print(call(Union.create<Shared>(), 0x5a6b7c8d).toRadixString(16));
  }
}
