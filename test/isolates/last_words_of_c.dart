// The same where the memory for messages comes from the C library, among blocks
// that belong to others.

import 'dart:ffi';
import 'dart:io';

import 'last_words.dart' as words;

final DynamicLibrary _c = DynamicLibrary.process();
final Pointer<Uint8> Function(int) allocate = _c
    .lookupFunction<
      Pointer<Uint8> Function(Size),
      Pointer<Uint8> Function(int)
    >('malloc');
final void Function(Pointer<Uint8>) free = _c
    .lookupFunction<
      Void Function(Pointer<Uint8>),
      void Function(Pointer<Uint8>)
    >('free');

Future<void> main() async {
  final kept = <(Pointer<Uint8>, int)>[], gaps = <Pointer<Uint8>>[];
  for (var i = 0; i < 60; i++) {
    final size = 90000 + 777 * i, bytes = allocate(size);
    for (var at = 0; at < size; at++) {
      bytes[at] = at + i;
    }
    kept.add((bytes, size));
    gaps.add(allocate(words.block + 9000 * i));
  }
  gaps.forEach(free);
  await words.main();
  for (final (i, (bytes, size)) in kept.indexed) {
    for (var at = 0; at < size; at++) {
      if (bytes[at] == (at + i) & 255) continue;
      print('Block $i changed at $at');
      exitCode = 1;
      break;
    }
    free(bytes);
  }
}
