import 'dart:ffi';

import 'package:dartc/interop.dart';

@Export<Int64 Function(Int64, Int64)>()
int exercise(int left, int right) {
  final Object value = left < right ? const <int>[] : const <String>[];
  return value is List<num> ? 1 : 0;
}
