// A struct or union that is abstract or sealed has objects all the same: those
// that the fields and elements of its type are.
import 'dart:ffi';

sealed class Either extends Union {
  @Int32()
  external int whole;
  @Uint8()
  external int part;
}

abstract base class Single extends Struct {
  @Int32()
  external int value;
}

final class Outer extends Struct {
  @Int8()
  external int kind;
  external Either either;
  external Single single;
  @Array(2)
  external Array<Either> all;
}

@Native<Pointer<Void> Function(Size)>()
external Pointer<Void> malloc(int size);

@Native<Void Function(Pointer<Void>)>()
external void free(Pointer<Void> memory);

List<Object> kindsOf(Object o) => [
  o is Either,
  o is Union,
  o is Single,
  o is Struct,
  o.runtimeType,
  '$o',
];

void main() {
  final at = malloc(sizeOf<Outer>()).cast<Outer>(), outer = at.ref;
  outer.either.whole = 258;
  outer.single.value = 7;
  outer.all[1].whole = 5;
  print([outer.either.part, outer.single.value, outer.all[1].part]);
  print(sizeOf<Outer>());
  print(kindsOf(outer.either));
  print(kindsOf(outer.single));
  print(kindsOf(outer.all[1]));
  free(at.cast());
}
