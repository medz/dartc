import 'dart:ffi';

final class Lease() implements Finalizable;

final class Number(final int value);

Number next(Number old, int delta) => Number(old.value + delta);

typedef Local = Int64 Function(Int64);
typedef Listener = Void Function(Int64);

late final NativeFinalizer cleanup;
late final Pointer<Void> Function() acquire;
late final void Function(Pointer<Void>) release;
late final int Function() outstanding;
late final int Function(Pointer<NativeFunction<Local>>, int) invoke;

final shutdown = Lease();

int sum(int n, int value) {
  if (n < 1) return value;
  return sum(n - 1, value + n);
}

// The two sums can run concurrently. The callback owns the object and
// the sum difference is n for every positive input.
int respond(int n) {
  final original = Number(n);
  final delta = sum(n, 0) - sum(n - 1, 0);
  return next(original, delta).value;
}

void closePair() {
  final key = Number(0);
  final live = Lease();
  final a = acquire(), b = acquire();
  cleanup.attach(live, a, detach: key, externalSize: 32);
  cleanup.attach(live, b, detach: key, externalSize: 32);
  // This registration must survive the other two being detached. It may
  // be released after block exit or remain outstanding until shutdown.
  cleanup.attach(live, acquire(), detach: live, externalSize: 32);
  cleanup.detach(key);
  release(a);
  release(b);
}

late final Pointer<Void> ticket;

Number register(Lease hold, Number n) {
  ticket = acquire();
  cleanup.attach(hold, ticket, detach: n, externalSize: 32);
  return n;
}

Number nativeCall(Number n) {
  final local = NativeCallable<Local>.isolateLocal((int arg) {
    final result = next(n, arg);
    if (arg < 0) throw result.value;
    return result.value;
  }, exceptionalReturn: -7);
  final result = invoke(local.nativeFunction, 4);
  local.close();
  local.close();
  if (outstanding() != 2) throw 'early release';
  cleanup.detach(n);
  release(ticket);
  return next(n, result);
}

Number across(Number sole, Number argument) {
  // Only the scope of this SSA local protects the lease during the callback.
  var hold = Lease();
  if (argument.value > 0) hold = Lease();
  final result = nativeCall(register(hold, argument));
  return next(sole, result.value);
}

void main(List<String> args) {
  final lib = DynamicLibrary.open(args.first);
  final callback = lib.lookup<NativeFunction<Void Function(Pointer<Void>)>>(
    'release',
  );
  cleanup = NativeFinalizer(callback);
  acquire = lib
      .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
        'acquire',
      );
  release = callback.asFunction();
  outstanding = lib.lookupFunction<Int64 Function(), int Function()>(
    'outstanding',
  );
  invoke = lib
      .lookupFunction<
        Int64 Function(Pointer<NativeFunction<Local>>, Int64),
        int Function(Pointer<NativeFunction<Local>>, int)
      >('invoke');
  final post = lib
      .lookupFunction<
        Void Function(Pointer<NativeFunction<Listener>>),
        void Function(Pointer<NativeFunction<Listener>>)
      >('post');
  cleanup.attach(shutdown, acquire(), externalSize: 32);
  final saved = across(Number(8), Number(5));
  final reference = WeakReference(saved);
  final compute = NativeCallable<Local>.isolateLocal(
    respond,
    exceptionalReturn: -7,
  );
  final count = args.length == 1 ? 11 : 60000000;
  final result = invoke(compute.nativeFunction, count);
  compute.close();
  if (result != 200 * count - 1 || !identical(reference.target, saved)) {
    throw 'callback lost root';
  }
  if (outstanding() != 1) throw 'detach';
  for (var i = 0; i < 16; i++) {
    closePair();
  }
  if (args.length > 1) {
    print(saved.value);
    return;
  }
  late final NativeCallable<Listener> listener;
  listener = NativeCallable<Listener>.listener((int n) {
    print(next(saved, n).value);
    listener.close();
  });
  post(listener.nativeFunction);
}
