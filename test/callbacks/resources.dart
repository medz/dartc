import 'dart:ffi';
import 'dart:typed_data';

final class Lease() implements Finalizable;

/// A view of bytes that C lends until nothing can reach them.
Uint8List lent(Pointer<Void> bytes, NativeFinalizer cleanup) =>
    Uint8List.sublistView(
      bytes.cast<Uint8>().asTypedList(32, finalizer: cleanup.callback),
      8,
    );

int exercise(NativeFinalizer cleanup) {
  final lib = DynamicLibrary.open('./host');
  final acquire = lib
      .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
        'acquire',
      );
  final release = cleanup.callback.asFunction<void Function(Pointer<Void>)>();
  final outstanding = lib.lookupFunction<Int64 Function(), int Function()>(
    'outstanding',
  );
  final lease = Lease();
  final p = acquire();
  cleanup.attach(lease, p, detach: lease, externalSize: 32);
  cleanup.attach(lease, acquire(), externalSize: 32);
  cleanup.detach(lease);
  release(p);
  // Each list here may collect what nothing reaches. The view is not that.
  final view = lent(acquire(), cleanup)..setAll(0, List.filled(24, 7));
  var result = outstanding();
  if (view.reduce((a, b) => a + b) != 7 * 24) result = -1;
  lib.close();
  return result;
}

void main() {
  final lib = DynamicLibrary.open('./host');
  final cleanup = NativeFinalizer(
    lib.lookup<NativeFinalizerFunction>('release'),
  );
  print(exercise(cleanup));
  for (var i = 0; i < 1023; i++) {
    exercise(cleanup);
  }
}
