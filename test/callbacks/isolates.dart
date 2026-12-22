import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

typedef Local = Int64 Function(Int64);
typedef Address = Pointer<NativeFunction<Local>>;
typedef Heard = Void Function(Pointer<Int64>);
typedef HeardAddress = Pointer<NativeFunction<Heard>>;

/// Each isolate has its own.
int calls = 0;
List<String> texts = [];

int respond(int n) {
  calls++;
  texts.add('$n');
  if (n < 0) throw 'negative';
  return n + calls;
}

/// Calls of C into this isolate, while others do the same.
Future<List<Object>> work(int seed) async {
  final lib = DynamicLibrary.open('./host');
  final invoke = lib
      .lookupFunction<
        Int64 Function(Address, Int64),
        int Function(Address, int)
      >('invoke');
  final address = Pointer.fromFunction<Local>(respond, -7);
  if (address != Pointer.fromFunction<Local>(respond, -7)) throw 'another';
  for (var i = 0; i < 200; i++) {
    invoke(address, seed);
  }
  final local = NativeCallable<Local>.isolateLocal(
    (int n) => n * seed + (texts.length > 1 ? 1 : 0),
    exceptionalReturn: 0,
  );
  final product = invoke(local.nativeFunction, 1);
  local.close();

  // The message is for the isolate that made the function.
  final heard = Completer<int>();
  final listener = NativeCallable<Heard>.listener((Pointer<Int64> value) {
    heard.complete(calls);
  });
  lib.lookupFunction<Void Function(HeardAddress), void Function(HeardAddress)>(
    'tell',
  )(listener.nativeFunction);
  final known = await heard.future;
  listener.close();
  return [calls == texts.length, known == calls, product];
}

Future<void> main() async {
  final results = await Future.wait([
    for (var seed = 1; seed <= 8; seed++) Isolate.run(() => work(seed)),
  ]);
  results.forEach(print);
  print(calls);
}
