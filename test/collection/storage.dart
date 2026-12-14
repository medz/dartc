import 'dart:typed_data';

void main() {
  final data = Uint8List(65537);
  data[65536] = 257;
  final flags = List.filled(131073, false);
  // Both endpoints are in range only if the byte survived as one.
  final offset = data[65536];
  flags[offset - 1] = true;
  flags[131071 + offset] = true;
}
