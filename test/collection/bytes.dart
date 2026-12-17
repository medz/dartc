import 'dart:typed_data';

int value() {
  print(7);
  return 258;
}

int visit(int length, int index) {
  try {
    final data = Uint8List(length);
    data[0] = -1;
    final seen = List.filled(length, false);
    final assigned = data[index] = value();
    if (seen[index]) return -2;
    seen[index] = true;
    if (seen[index]) {
      return assigned + data[0] + data[index] + data[length - 1] + seen.length;
    }
    return -3;
  } on RangeError {
    return -1;
  }
}

void main() {
  print(visit(3, 1));
  print(visit(3, -1));
  print(visit(3, 3));
  print(visit(0, 0));
  print(visit(-1, 0));
}
