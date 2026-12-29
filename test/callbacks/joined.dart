import 'dart:ffi';
import 'dart:isolate';

final class _Entry extends Struct {
  external Pointer<Uint8> name;
  external Pointer<NativeFunction<Pointer<Void> Function()>> function;
}

/// The address of the isolate that C is in on this thread, as the table that
/// native libraries start with tells it. The program itself needs no library.
int current() {
  final table = NativeApi.initializeApiDLData.cast<Pointer<_Entry>>() + 1;
  const wanted = 'Dart_CurrentIsolate';
  for (var entry = table.value; entry.ref.name != nullptr; entry++) {
    final name = entry.ref.name;
    var length = 0;
    while (length < wanted.length &&
        name[length] == wanted.codeUnitAt(length)) {
      length++;
    }
    if (length == wanted.length && name[length] == 0) {
      return entry.ref.function
          .asFunction<Pointer<Void> Function()>()()
          .address;
    }
  }
  throw StateError('$wanted is missing');
}

Future<(int, int)> twice() async {
  final first = current();
  await Future<void>.delayed(const Duration(milliseconds: 20));
  return (first, current());
}

void main() async {
  final main = current();
  final others = await Future.wait([
    for (var i = 0; i < 4; i++) Isolate.run(twice),
  ]);
  print({main, for (final (first, _) in others) first}.length);
  print(others.every((seen) => seen.$1 == seen.$2) && current() == main);
}
