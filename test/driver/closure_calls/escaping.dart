import 'dart:ffi';

import 'package:dartc/interop.dart';

import '../../programs/closures/closures_keep_their_context.dart';

@Export<Int64 Function(Int64, Int64)>()
int exercise(int seed, int by) {
  final update = counter(seed);
  return update(by);
}
