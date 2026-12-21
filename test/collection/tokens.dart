import 'dart:ffi';

final class Lease(final int id) implements Finalizable;

// The process handle can supply the same finalizer as a direct lookup.
// Closing it invalidates the alias before a new attachment is created.
void main(List<String> args) {
  final host = DynamicLibrary.process();
  final alias = host;
  final take = host
      .lookupFunction<
        Pointer<Void> Function(Size),
        Pointer<Void> Function(int)
      >('malloc');
  if (args.length == 1) host.close();
  final release = NativeFinalizer(
    alias.lookup<NativeFinalizerFunction>('free'),
  );
  final active = Lease(42);
  release.attach(active, take(48), detach: active, externalSize: 48);
  print(active.id);
}
