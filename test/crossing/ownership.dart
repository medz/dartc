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
late final int Function(Pointer<NativeFunction<Local>>) invoke;

final shutdown = Lease();

void closePair() {
  final key = Number(0);
  final live = Lease();
  final a = acquire(), b = acquire();
  cleanup.attach(live, a, detach: key, externalSize: 32);
  cleanup.attach(live, b, detach: key, externalSize: 32);
  cleanup.detach(key);
  release(a);
  release(b);
}

Number nativeCall(Number n) {
  final hold = Lease();
  final token = acquire();
  cleanup.attach(hold, token, detach: hold, externalSize: 32);
  final local = NativeCallable<Local>.isolateLocal((int arg) {
    final result = next(n, arg);
    if (arg < 0) throw result.value;
    return result.value;
  }, exceptionalReturn: -7);
  final result = invoke(local.nativeFunction);
  local.close();
  local.close();
  if (outstanding() != 2) throw 'early release';
  cleanup.detach(hold);
  release(token);
  return next(n, result);
}

Number across(Number sole, Number argument) {
  final result = nativeCall(argument);
  return next(sole, result.value);
}

void main(List<String> args) {
  final lib = DynamicLibrary.open(args.single);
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
        Int64 Function(Pointer<NativeFunction<Local>>),
        int Function(Pointer<NativeFunction<Local>>)
      >('invoke');
  final post = lib
      .lookupFunction<
        Void Function(Pointer<NativeFunction<Listener>>),
        void Function(Pointer<NativeFunction<Listener>>)
      >('post');
  cleanup.attach(shutdown, acquire(), externalSize: 32);
  for (var i = 0; i < 16; i++) {
    closePair();
  }
  final saved = across(Number(8), Number(5));
  late final NativeCallable<Listener> listener;
  listener = NativeCallable<Listener>.listener((int n) {
    print(next(saved, n).value);
    listener.close();
  });
  post(listener.nativeFunction);
  if (outstanding() != 1) throw 'detach';
}
