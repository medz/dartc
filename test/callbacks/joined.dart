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

/// Tells [parent] where C is, before and after all isolates have done so.
Future<void> report(SendPort parent) async {
  final all = ReceivePort();
  parent.send((current(), all.sendPort));
  await all.first;
  parent.send(current());
}

void main() async {
  final main = current();
  final told = ReceivePort();
  for (var i = 0; i < 4; i++) {
    await Isolate.spawn(report, told.sendPort);
  }
  final before = {main}, after = {main};
  final waiting = <SendPort>[];
  await for (final message in told) {
    switch (message) {
      case (final int isolate, final SendPort goOn):
        before.add(isolate);
        waiting.add(goOn);
        if (waiting.length == 4) {
          for (final port in waiting) {
            port.send(null);
          }
        }
      case final int isolate:
        after.add(isolate);
        if (after.length == 5) told.close();
    }
  }
  print(before.length);
  print(before.containsAll(after) && current() == main);
}
