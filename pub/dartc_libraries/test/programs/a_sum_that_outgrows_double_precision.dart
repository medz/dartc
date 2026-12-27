import 'dart:typed_data';

void main() {
  // On the third pass the quarters no longer fit. Adding the unchanged
  // elements as one number would leave 16.
  const high = 1 << 46;
  final values = Float64List(16);
  for (var i = 0; i < values.length; i++) {
    values[i] = high + 0.25;
  }
  var sum = 0.0;
  for (var round = 0; round < 3; round++) {
    values[0] = (round & 7) + 0.5;
    for (final value in values) {
      sum += value;
    }
  }
  assert(sum - 3 * 15 * high == 13);
}
