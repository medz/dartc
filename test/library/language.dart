import 'dart:async';
import 'dart:ffi';

import 'package:dartc/interop.dart';

final _seen = <int>[];

@Export<Int64 Function(Int64)>()
int square(int n) {
  _seen.add(n);
  print('square $n of $_seen');
  return n * n;
}

@Export<Void Function(Int64)>()
void later(int n) {
  Future(() => print('later $n'));
}

/// Totals a batch in its own zone. The host sees all that the call scheduled,
/// each microtask before any timer, once the call returns.
@Export<Void Function(Pointer<Int64>, Int32)>()
void deliver(Pointer<Int64> batch, int count) {
  final values = batch.asTypedList(count);
  runZoned(
    () {
      final never = Timer(Duration.zero, () => values[0] = -1);
      Timer(const Duration(milliseconds: 1), () {
        print('timer ${values[0]}');
        values[0] *= 2;
      });
      scheduleMicrotask(() {
        values[0] = values.fold(0, (a, b) => a + b);
        throw StateError('after ${values[0]}');
      });
      never.cancel();
      print('turn ${values[0]}');
    },
    zoneSpecification: ZoneSpecification(
      handleUncaughtError: (_, _, _, error, _) => print(error),
    ),
  );
}

@Export<Double Function(Double, Pointer<Int32>, Int32)>()
double mean(double base, Pointer<Int32> values, int count) =>
    base + values.asTypedList(count).fold<int>(0, (a, b) => a + b) / count;

@Export<Void Function(Int64)>()
void limit(int n) {
  if (n > 2) throw StateError('no $n');
  print('fine');
}
