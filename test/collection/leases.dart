import 'dart:ffi';

import '../crossing/ownership.dart' show respond;

final class Lease(final int id) implements Finalizable;

int exercise(NativeFinalizer release, int id) {
  final acquire = DynamicLibrary.process()
      .lookupFunction<
        Pointer<Void> Function(Size),
        Pointer<Void> Function(int)
      >('malloc');
  final drop = DynamicLibrary.process()
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('free');
  final resource = Lease(id);
  final first = acquire(32);
  final second = acquire(48);
  // Two resources return to the caller. The other remains the responsibility
  // of the finalizer, through normal shutdown if there is no collection.
  release.attach(resource, first, detach: resource, externalSize: 32);
  release.attach(resource, acquire(16), externalSize: 16);
  release.attach(resource, second, externalSize: 48, detach: resource);
  release.detach(resource);
  drop(first);
  drop(second);
  return resource.id;
}

int repeat(NativeFinalizer release, int n, int total) {
  if (n == 0) return total;
  return repeat(release, n - 1, total + exercise(release, n - 1));
}

void main(List<String> args) {
  final release = NativeFinalizer(
    DynamicLibrary.process().lookup<NativeFinalizerFunction>('free'),
  );
  final before = exercise(release, 19);
  final result = respond(args.length == 1 ? 60000000 : 6);
  print(repeat(release, 19, before + result));
}
