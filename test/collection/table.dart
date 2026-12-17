import 'dart:typed_data';

// Accumulate the indices already written by an earlier row of the
// multiplication table. Read a column selected by the caller after the last row.
int weighted(int end, int probe) {
  final products = Uint8List(end + 1);
  var total = 0;
  for (var i = 2; i <= end; i++) {
    total += products[i] * i;
    for (var j = i + i; j <= end; j += i) {
      products[j] = 1;
    }
  }
  return total * 2 + products[probe];
}

void main() {
  print(weighted(1, 1));
  print(weighted(4, 3));
  print(weighted(9, 4));
  print(weighted(25, 25));
  print(weighted(65, 61));
  print(weighted(111, 111));
}
