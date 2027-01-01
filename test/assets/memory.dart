import 'dart:ffi';
import 'dart:isolate';

@Native<Pointer<Void> Function(Size)>()
external Pointer<Void> malloc(int bytes);

@Native<Pointer<Void> Function(Size, Size)>()
external Pointer<Void> calloc(int count, int bytes);

@Native<Void Function(Pointer<Void>)>()
external void free(Pointer<Void> address);

final class Held() implements Finalizable;

final _finalizer = NativeFinalizer(Native.addressOf(free));

/// Writes to blocks of several sizes and gives the sum of what the cleared
/// ones after them hold.
int _leftovers() {
  var sum = 0;
  for (final bytes in [1, 15, 100, 5000, 1 << 20, (1 << 25) + 9]) {
    final first = malloc(bytes).cast<Uint8>();
    first.asTypedList(bytes).fillRange(0, bytes, 255);
    free(first.cast());
    final second = calloc(bytes, 1).cast<Uint8>();
    for (final byte in second.asTypedList(bytes)) {
      sum += byte;
    }
    _finalizer.attach(Held(), second.cast());
  }
  return sum;
}

Future<void> main() async {
  print(_leftovers());
  print(
    await Future.wait([for (var i = 0; i < 4; i++) Isolate.run(_leftovers)]),
  );
  final sizes = [(1 << 33, 1 << 33), (-1, 1), (1 << 32, 1 << 31)];
  print([for (final (count, bytes) in sizes) calloc(count, bytes) == nullptr]);
  print([malloc(-1) == nullptr, malloc(0) == nullptr]);
  free(nullptr);
}
