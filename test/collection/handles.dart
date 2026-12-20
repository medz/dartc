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
        Pointer<Void> Function(Size),
        Pointer<Void> Function(int)
      >('malloc');
  final bytes = allocate(32);
  try {
    final drop = first
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('free');
    drop(bytes);
    print(0);
  } on StateError {
    print(1);
    final release = other
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('free');
    release(bytes);
  }
  other.close();
  print(2);
}
