import 'dart:ffi';

final class Lease() implements Finalizable;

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
  final result = outstanding();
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
