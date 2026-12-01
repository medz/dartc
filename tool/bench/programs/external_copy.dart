// Shift overlapping ranges in an external buffer in both directions.
import 'dart:ffi';

import 'external_bytes.dart' show allocate, release;

void main() {
  const length = 64 * 1024 + 3;
  final pointer = allocate(length);
  final bytes = pointer.asTypedList(length);
  for (var i = 0; i < length; i++) {
    bytes[i] = i;
  }
  var sum = 0;
  for (var round = 0; round < 4096; round++) {
    bytes.setRange(1, length, bytes);
    bytes[1] += round;
    bytes.setRange(0, length - 1, bytes, 1);
    sum += bytes[0];
  }
  release(pointer);
  print(sum);
}
