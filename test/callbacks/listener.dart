import 'dart:ffi';

typedef Notice = Void Function(Pointer<Int64>);
typedef Address = Pointer<NativeFunction<Notice>>;

int onOwner(Pointer<Int64> p) {
  final lib = DynamicLibrary.open('./host');
  final consume = lib
      .lookupFunction<
        Int64 Function(Pointer<Int64>),
        int Function(Pointer<Int64>)
      >('consume');
  final result = consume(p);
  lib.close();
  return result;
}

void main() {
  // The library owns the thread identity through both deliveries.
  final lib = DynamicLibrary.open('./host');
  final post = lib
      .lookupFunction<Void Function(Address), void Function(Address)>('post');
  var total = 0;
  late final NativeCallable<Notice> listener;
  listener = NativeCallable<Notice>.listener((Pointer<Int64> p) {
    final n = onOwner(p);
    total += n;
    print(total);
    if (n == 12) listener.close();
  });
  if (!listener.keepIsolateAlive) throw 1;
  listener.keepIsolateAlive = false;
  if (listener.keepIsolateAlive) throw 2;
  listener.keepIsolateAlive = true;
  post(listener.nativeFunction);
  print(total);
}
