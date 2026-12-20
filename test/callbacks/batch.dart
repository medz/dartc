import 'dart:ffi';

typedef Notice = Void Function(Int64);
typedef Address = Pointer<NativeFunction<Notice>>;

void main() {
  final lib = DynamicLibrary.open('./host');
  final send = lib
      .lookupFunction<Void Function(Address), void Function(Address)>('batch');
  var up = 0, down = 0;
  int total() => up - down;
  late final NativeCallable<Notice> listener;
  listener = NativeCallable<Notice>.listener((int n) {
    // The two producers can interleave. Each stream must remain ordered.
    if (n == 0) {
      listener.close();
      print(total());
    } else if (n > 0) {
      up++;
      if (n != up) print(n);
      if (n == 4097) print(total());
    } else {
      down--;
      if (n != down) print(n);
    }
  });
  send(listener.nativeFunction);
  lib.close();
  print(total());
}
