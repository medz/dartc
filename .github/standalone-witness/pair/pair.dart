import 'dart:ffi';

// Two simultaneously live allocations. A null result is acceptable to
// free, and there are no unguarded accesses to allocation contents.
void main(List<String> args) {
  print(1);
  try {
    final count = int.parse(args.first);
    final library = DynamicLibrary.process();
    final take = library
        .lookupFunction<
          Pointer<Uint8> Function(Size),
          Pointer<Uint8> Function(int)
        >('malloc');
    final give = library
        .lookupFunction<
          Void Function(Pointer<Uint8>),
          void Function(Pointer<Uint8>)
        >('free');
    var done = 0;
    for (var i = 0; i < count; i++) {
      final first = take(32);
      final second = take(48);
      give(first);
      give(second);
      done++;
    }
    library.close();
    print(done);
  } on StateError {
    print(-2);
  } on FormatException {
    print(-1);
  }
}
