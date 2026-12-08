import 'dart:ffi';

import 'package:dartc/interop.dart';

int _changes = 0;

int _sum(int a, int b) => a + b;

@Export<Int64 Function(Int32, Int64, Int32)>(symbol: 'wide')
int widen(int a, int b, int c) {
  try {
    return _sum(a, b) + c;
  } catch (_) {
    return 991;
  }
}

@Export<Int32 Function(Int64)>()
int truncate(int value) => value;

int _checked(int value) {
  _changes += 1;
  if (value < 0) throw value;
  return value + 4;
}

@Export<Int64 Function(Int32)>()
int catchValue(int value) {
  try {
    return _checked(value);
  } catch (error) {
    return error is int ? error + 1000 : -1;
  }
}

@Export<Int64 Function()>()
int changes() => _changes;
