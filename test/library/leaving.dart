import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:dartc/interop.dart';

typedef Visit = Int32 Function(Int32);

final class Pair extends Struct {
  @Int64()
  external int first;
  @Double()
  external double second;
}

late final RandomAccessFile file;

/// Has a file open until the isolate ends.
@Export<Void Function()>()
void hold() => file = File(Platform.isWindows ? 'NUL' : '/dev/null').openSync();

/// Ends the isolate in one of several ways, or not for another [way]. Nothing
/// can catch that, and it runs no finally block.
@Export<Int64 Function(Int32)>()
int leave(int way) {
  try {
    if (way == 0) Isolate.exit();
    if (way == 1) Isolate.current.kill();
    if (way == 2) {
      Future(() async {
        try {
          await null;
          Isolate.exit();
        } catch (_) {
          print('caught');
        } finally {
          print('finally');
        }
      });
    }
    return 7;
  } catch (_) {
    print('caught');
    return 8;
  } finally {
    print('left $way');
  }
}

@Export<Pair Function(Int64)>()
Pair pair(int n) {
  if (n < 0) Isolate.exit();
  return Struct.create<Pair>()
    ..first = n
    ..second = n / 2;
}

@Export<Int64 Function(Pointer<NativeFunction<Visit>>, Int32)>()
int outer(Pointer<NativeFunction<Visit>> visit, int n) {
  final live = [for (var i = 0; i < 100; i++) '$i'];
  try {
    return visit.asFunction<int Function(int)>()(n) + live.length;
  } finally {
    print('outer');
  }
}

int visited(int n) => n < 0 ? Isolate.exit() : n + 1;

@Export<Pointer<NativeFunction<Visit>> Function()>()
Pointer<NativeFunction<Visit>> visitor() =>
    Pointer.fromFunction<Visit>(visited, -5);

@Export<Pointer<NativeFunction<Void Function(Int32)>> Function()>()
Pointer<NativeFunction<Void Function(Int32)>> listener() {
  final callable = NativeCallable<Void Function(Int32)>.listener((int n) {});
  callable.keepIsolateAlive = false;
  return callable.nativeFunction;
}
