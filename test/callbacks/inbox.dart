import 'dart:ffi';

typedef Notice = Void Function(Int64);

void receive(int word) {
  print(word);
}

void main(List<String> args) {
  final listener = NativeCallable<Notice>.listener(receive);
  // Materialize the native entry without importing a host library.
  listener.nativeFunction;
  if (!listener.keepIsolateAlive) throw 1;
  final count = args.length;
  if (count == 0) {
    listener.close();
    listener.close();
  } else if (count == 2) {
    listener.keepIsolateAlive = false;
  }
  print(23);
}
