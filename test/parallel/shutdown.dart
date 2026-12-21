import 'dart:ffi';

import '../collection/leases.dart' show Lease;
import 'loops.dart' show pair;

/// An uncaught failure after a completed batch bypasses the ordinary return
/// from main. Both a registration and an idle worker still belong to us.
void main(List<String> args) {
  final release = NativeFinalizer(
    DynamicLibrary.process().lookup<NativeFinalizerFunction>('free'),
  );
  final acquire = DynamicLibrary.process()
      .lookupFunction<
        Pointer<Void> Function(Size),
        Pointer<Void> Function(int)
      >('malloc');
  final witness = Lease(19);
  release.attach(witness, acquire(48), detach: witness, externalSize: 48);
  final n = int.parse(args.first);
  final m = int.parse(args[1]);
  print(pair(n, m) + witness.id - 19);
  print(int.parse(args.last));
}
