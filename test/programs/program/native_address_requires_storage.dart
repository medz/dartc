import 'dart:ffi';

final class S extends Struct {
  @Uint8()
  external int field;
}

@Native<Void Function(Pointer<Uint8>)>(isLeaf: true)
external void leaf(Pointer<Uint8> p);

void main() {
  final s = Struct.create<S>();
  final copy = s.field;
  leaf((copy).address); // error 15: The receiver of '.address' must be a concrete 'TypedData', a concrete 'TypedData' '[]', an 'Array', an 'Array' '[]', a Struct field, or a Union field.
  print(s.field.address); // error 17: The '.address' expression can only be used as argument to a leaf native external call.
}
