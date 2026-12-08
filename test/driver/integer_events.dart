import 'dart:async';
import 'dart:ffi';

import 'package:dartc/interop.dart';

int _events = 0;

@Export<Int64 Function()>()
int completedEvents() => _events;

@Export<Int64 Function(Int64)>()
int twice(int value) => value + value;

@Export<Int64 Function(Pointer<NativeFunction<Int64 Function()>>)>()
int drain(Pointer<NativeFunction<Int64 Function()>> callback) {
  scheduleMicrotask(() => _events += 1);
  return callback.asFunction<int Function()>()();
}
