// The callback crosses a native frame and allocates on the owner. The
// isolate must keep its suspended roots and drain active native attachments
// at shutdown. No particular collection is required to retire a token.
import 'dart:async';
import 'dart:ffi';

final class Resource(final int value) implements Finalizable;

Resource create(int n) => Resource(n + 1);

typedef Local = Int64 Function(Int64);
typedef Remote = Void Function(Int64);

Resource? held;

void temporary(NativeFinalizer f) {
  final value = create(300);
  f.attach(value, Pointer<Void>.fromAddress(3), externalSize: 100);
}

Future<void> main(List<String> args) async {
  final lib = DynamicLibrary.open(args.single);
  final f = NativeFinalizer(lib.lookup('dispose'));
  final count = lib.lookupFunction<Local, int Function(int)>('count');
  final invoke = lib
      .lookupFunction<
        Int64 Function(Pointer<NativeFunction<Local>>, Int64),
        int Function(Pointer<NativeFunction<Local>>, int)
      >('invoke');
  final publish = lib
      .lookupFunction<
        Int64 Function(Pointer<NativeFunction<Remote>>, Int64),
        int Function(Pointer<NativeFunction<Remote>>, int)
      >('publish');

  final key = Object();
  final r = held = create(4);
  f.attach(r, Pointer<Void>.fromAddress(1), externalSize: 1024);
  f.attach(r, Pointer<Void>.fromAddress(2), detach: key, externalSize: 32768);
  temporary(f);
  f.detach(key);
  final scoped = create(9);
  f.attach(scoped, Pointer<Void>.fromAddress(4));

  final callback = NativeCallable<Local>.isolateLocal((int n) {
    if (n < 0) throw n;
    return create(n).value;
  }, exceptionalReturn: -7);
  final root = [create(10)];
  if (invoke(callback.nativeFunction, 41) != 42 ||
      invoke(callback.nativeFunction, -1) != -7 ||
      root.single.value != 11) {
    throw 'native call';
  }
  callback.close();
  final message = Completer<int>();
  final listener = NativeCallable<Remote>.listener((int n) {
    message.complete(create(n).value);
  });
  if (publish(listener.nativeFunction, 11) != 0 || await message.future != 12) {
    throw 'message';
  }
  listener.close();
  if (held!.value != 5 || count(1) + count(2) + count(4) != 0 || count(3) > 1) {
    throw 'lifetime';
  }
  print('ok');
}
