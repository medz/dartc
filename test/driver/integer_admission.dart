import 'dart:ffi';

import 'package:dartc/interop.dart';

int _total = 0;

@Export<Int64 Function(Int64)>()
int independent(int value) => value + 8;

@Export<Int64 Function(Int64)>()
int addTotal(int value) => _total += value;

@Export<Int64 Function(Pointer<NativeFunction<Int64 Function(Int64)>>)>()
int enterHost(Pointer<NativeFunction<Int64 Function(Int64)>> callback) {
  final invoke = callback.asFunction<int Function(int)>();
  return invoke(7) + _total;
}
