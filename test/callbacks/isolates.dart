import 'dart:async';
import 'dart:ffi';
import 'dart:io';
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

typedef Lent = Void Function(Int64, Pointer<Int64>, Int64);
typedef LentAddress = Pointer<NativeFunction<Lent>>;

/// Ends with a message of C that nobody handled.
void leave((int, SendPort) given) {
  final (told, port) = given;
  final listener = NativeCallable<Lent>.listener(
    (int _, Pointer<Int64> memory, int length) => memory.value = 0,
  );
  port.send(listener.nativeFunction.address);
  while (Pointer<Int64>.fromAddress(told).value == 0) {
    sleep(const Duration(milliseconds: 1));
  }
  Isolate.exit();
}

/// What such a message leads to still belongs to C.
Future<int> lend() async {
  const size = 1 << 16;
  final pages = DynamicLibrary.process()
      .lookupFunction<
        Pointer<Int64> Function(Size, Size),
        Pointer<Int64> Function(int, int)
      >('aligned_alloc')(size, 2 * size);
  pages.value = 0;
  final lent = Pointer<Int64>.fromAddress(pages.address + size)..value = 42;
  final addresses = ReceivePort(), ends = ReceivePort();
  await Isolate.spawn(leave, (
    pages.address,
    addresses.sendPort,
  ), onExit: ends.sendPort);
  final address = await addresses.first as int;
  LentAddress.fromAddress(address)
      .asFunction<void Function(int, Pointer<Int64>, int)>()(0, lent, size);
  pages.value = 1;
  await ends.first;
  return lent.value;
}

Future<void> main() async {
  print(await lend());
  final results = await Future.wait([
    for (var seed = 1; seed <= 8; seed++) Isolate.run(() => work(seed)),
  ]);
  results.forEach(print);
  print(calls);
}
