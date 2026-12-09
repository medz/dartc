import 'dart:ffi';
import 'dart:math' as math;

import 'package:dartc/interop.dart';

int _calls = 0;

@Export<Int64 Function()>()
int visits() => _calls;

// A user declaration with the same name keeps its own behavior.
double sqrt(double x) => x;

double get value => math.sqrt(16);

@Export<Double Function()>()
double getterRoot() => math.sqrt(value);

double _counted(double x) {
  _calls++;
  return math.sqrt(x);
}

@Export<Double Function(Double, Int32, Double)>()
double choose(double x, int mode, double y) {
  if (mode < 0) return sqrt(y);
  if (mode < 10) return math.sqrt(mode);
  final first = _counted(x);
  _counted(y);
  return math.sqrt(first);
}
