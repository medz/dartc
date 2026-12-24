// Members run for the structs and unions that a program never constructs: those
// in its memory, and those that C passes and gives by value.
import 'dart:ffi';

final class Point extends Struct {
  @Int32()
  external int x;
  @Int32()
  external int y;
  int get sum => x + y;
}

final class Either extends Union {
  @Int32()
  external int whole;
  @Uint8()
  external int part;
  bool get isOdd => part & 1 == 1;
}

final class Outer extends Struct {
  external Inside inside;
}

final class Inside extends Struct {
  @Int64()
  external int value;
  int get next => value + 1;
}

final class Passed extends Struct {
  @Int32()
  external int a;
  @Int32()
  external int b;
  int get product => a * b;
}

final class Given extends Struct {
  @Int64()
  external int value;
  String get text => 'given $value';
}

Given give(Passed p) => Struct.create<Given>()..value = p.product;

void main() {
  final point = Struct.create<Point>()
    ..x = 3
    ..y = 4;
  print(point.sum);
  print((Union.create<Either>()..whole = 5).isOdd);
  print((Struct.create<Outer>()..inside.value = 8).inside.next);
  final callable = NativeCallable<Given Function(Passed)>.isolateLocal(give);
  final viaC = callable.nativeFunction.asFunction<Given Function(Passed)>();
  print(
    viaC(
      Struct.create<Passed>()
        ..a = 6
        ..b = 7,
    ).text,
  );
  callable.close();
}
