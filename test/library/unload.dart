import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

import 'package:dartc/interop.dart';

void _last(int _) => Timer.run(() => print('done'));

void _child(SendPort port) {
  port.send(42);
  Isolate.spawn(_last, 0);
}

@Export<Void Function(Pointer<Int64>)>()
void start(Pointer<Int64> result) {
  final inbox = ReceivePort();
  inbox.first.then((value) => result.value = value as int);
  Isolate.spawn(_child, inbox.sendPort);
}
