import 'dart:ffi';

typedef Notice = Void Function(Int64);
typedef Address = Pointer<NativeFunction<Notice>>;

void main() {
  final lib = DynamicLibrary.open('./host');
  final send = lib
      .lookupFunction<Void Function(Address), void Function(Address)>('batch');
  var sum = 4;
  late final NativeCallable<Notice> listener;
  listener = NativeCallable<Notice>.listener((int n) {
    if (n < 0) listener.close();
    sum += n;
    print(sum);
  });
  send(listener.nativeFunction);
  lib.close();
  print(sum);
}
