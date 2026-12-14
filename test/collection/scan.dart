import 'dart:typed_data';

int gaps(int length, int skip, int mark) {
  final bytes = Uint8List(length);
  for (var i = 0; i < length; i++) {
    if (i == skip) continue;
    bytes[i] = mark;
  }
  var total = 0;
  for (var i = 0; i < length; i++) {
    if (bytes[i] != 0) continue;
    total += i + 1;
  }
  return total;
}

void main() {
  print(gaps(0, 0, 1));
  print(gaps(7, 3, 128));
  print(gaps(8, 7, -1));
  print(gaps(9, 8, 1));
  print(gaps(19, 13, 1));
  print(gaps(19, 20, 511));
  print(gaps(19, 7, 256));
}
