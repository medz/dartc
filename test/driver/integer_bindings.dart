import 'dart:ffi';

import 'package:dartc/interop.dart';

const _stride = 1 + 1;

int _runs = 0;
int _first = _seed();
int _skipped = _seed();
int _visits = 0;
int _nested = _initializeNested();
int _sum = 0;

int _seed() => (_runs += _stride) + 20;

int _initializeNested() {
  if (_visits++ < 1) return _nested + 1;
  return (_nested = 37) + _nested;
}

@Export<Int64 Function(Int64)>()
int sample(int which) {
  if (which < 1) return _runs;
  if (which < 2) return _first;
  if (which < 3) return _skipped;
  if (which < 4) return _nested;
  if (which < 5) return _visits;
  return _sum += (_sum = which);
}

@Export<Int64 Function(Int64)>()
int replaceSkipped(int value) => _skipped = value;

@Export<Int64 Function(Int64)>()
int addToSum(int value) => _sum += value;
