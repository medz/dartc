import 'dart:ffi';

import '../crossing/ownership.dart' show respond;
import 'leases.dart' show Lease, exercise, repeat;

void main(List<String> args) {
  final release = NativeFinalizer(
    DynamicLibrary.process().lookup<NativeFinalizerFunction>('free'),
  );
  final acquire = DynamicLibrary.process()
      .lookupFunction<
        Pointer<Void> Function(Size),
        Pointer<Void> Function(int)
      >('malloc');

  // This key is live across the entire loop. None of its nested detach
  // operations can cancel the obligation of the outer scope.
  final witness = Lease(19);
  release.attach(witness, acquire(32), detach: witness, externalSize: 32);
  final before = exercise(release, 19);
  final result = respond(args.length == 1 ? 60000000 : 6);
  final answer = repeat(release, 19, before + result);
  print(answer + witness.id - 19);
}
