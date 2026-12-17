import 'dart:typed_data';

void main() {
  for (var n = 131072; n < 131076; n++) {
    final bytes = Uint8List(n);
    // The last access is in bounds only if reused storage starts at zero.
    bytes[n - 1 + bytes[0]] = 1;
    bytes[0] = 1;
  }
}
