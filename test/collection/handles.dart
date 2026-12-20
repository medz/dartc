import 'dart:ffi';

// A closed alias must fail at lookup. The other handle can still release
// the allocation even when both handles denote the same process.
void main() {
  final first = DynamicLibrary.process();
  final other = DynamicLibrary.process();
  final alias = first;
  alias.close();
  final allocate = other
      .lookupFunction<
        Pointer<Uint8> Function(Size),
        Pointer<Uint8> Function(int)
      >('malloc');
  final bytes = allocate(32);
  try {
    final drop = first
        .lookupFunction<
          Void Function(Pointer<Uint8>),
          void Function(Pointer<Uint8>)
        >('free');
    drop(bytes);
    print(0);
  } on StateError {
    bytes[31] = 1;
    print(bytes[31]);
    final release = other
        .lookupFunction<
          Void Function(Pointer<Uint8>),
          void Function(Pointer<Uint8>)
        >('free');
    release(bytes);
  }
  other.close();
  print(2);
}
