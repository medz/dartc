import 'dart:ffi';
import 'dart:typed_data';

final class Lease() implements Finalizable;

final class Row extends Struct implements Finalizable {
  @Int64()
  external int first;
}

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
  final view = lent(acquire(), cleanup)..setAll(0, List.generate(24, (i) => i));
  var result = outstanding();
  // To 0, 0, 1, ..., 22 and from there to 0, 1, ..., 22, 22.
  view
    ..setRange(1, 24, view)
    ..setRange(0, 23, view, 1);
  if (view.reduce((a, b) => a + b) != 275) result = -1;
  lib.close();
  return result;
}

Object? _last;

/// How many blocks C has to keep while the variable of one still is in scope,
/// though that only leads to a field.
int held(DynamicLibrary lib, NativeFinalizer cleanup) {
  final acquire = lib
      .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
        'acquire',
      );
  final outstanding = lib.lookupFunction<Int64 Function(), int Function()>(
    'outstanding',
  );
  final row = acquire().cast<Row>().refWithFinalizer(cleanup.callback);
  row.first = 1;
  for (var i = 0; i < 4000; i++) {
    _last = List<int>.filled(1000, i);
  }
  final result = outstanding();
  return _last is List ? result : -1;
}

void main() {
  final lib = DynamicLibrary.open('./host');
  final cleanup = NativeFinalizer(
    lib.lookup<NativeFinalizerFunction>('release'),
  );
  print(exercise(cleanup));
  print(held(lib, cleanup));
  for (var i = 0; i < 1023; i++) {
    exercise(cleanup);
  }
}
