import 'dart:async';
import 'dart:ffi';

import 'package:dartc/interop.dart';

@Export<Void Function(Int64, Pointer<Int64>)>()
void evaluate(int delta, Pointer<Int64> result) {
  unawaited(_run(delta, result));
}

int step(int x, int y) {
  final sum = x + y;
  return sum < 0 ? y : sum;
}

Future<T> invoke<T>(T value, T Function(T) apply) async {
  final resumed = await Future<T>.value(value);
  return apply(resumed);
}

Future<void> _run(int delta, Pointer<Int64> result) async {
  final first = await invoke<int>(4, (x) => step(x, delta));
  try {
    await invoke<int>(first, (x) => throw step(x, -1));
  } on int catch (value) {
    result.value = step(first, value);
  }
}
