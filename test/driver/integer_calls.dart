import 'dart:ffi';

import 'package:dartc/interop.dart';

int identity(int value) => value;

@Export<Int64 Function(Int64, Int64)>()
int step(int x, int y) {
  final z = x + y;
  return z < 0 ? y : z;
}

int callStep(int x, int y) => step(identity(x), y);

int _calls = 0;

@Export<Int64 Function(Int64, Int64)>()
int observedStep(int x, int y) => _countedStep(x, y);

int _countedStep(int x, int y) {
  _calls++;
  return callStep(x, y);
}

@Export<Int64 Function()>()
int invocationCount() => _calls;

@Export<Int32 Function(Int32, Int32)>()
int narrowStep(int x, int y) => step(x, y);

@Export<Int64 Function(Int64, Int64)>()
int guardedStep(int x, int y) {
  try {
    return callStep(x, y);
  } catch (_) {
    return 0;
  }
}
