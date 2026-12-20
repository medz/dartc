import 'dart:ffi';

import 'loops.dart' show fold;

typedef Visit = Int64 Function(Int64);
typedef Address = Pointer<NativeFunction<Visit>>;

final class Lease() implements Finalizable;

int respond(int n) {
  final lib = DynamicLibrary.process();
  final owner = lib.lookupFunction<Int64 Function(), int Function()>(
    'dartc_test_owner',
  );
  if (owner() == 0) throw n;
  return fold(n, 37) + fold(n + 1, 53);
}

void main(List<String> args) {
  final lib = DynamicLibrary.process();
  final invoke = lib
      .lookupFunction<
        Int64 Function(Address, Int64),
        int Function(Address, int)
      >('dartc_test_invoke');
  final token = lib
      .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
        'dartc_test_token',
      );
  final cleanup = NativeFinalizer(
    lib.lookup<NativeFinalizerFunction>('dartc_test_release'),
  );
  final lease = Lease();
  cleanup.attach(lease, token());
  final callback = NativeCallable<Visit>.isolateLocal(
    respond,
    exceptionalReturn: -1,
  );
  print(invoke(callback.nativeFunction, int.parse(args.first)));
  callback.close();
}
