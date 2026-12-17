import 'dart:typed_data';

void main() {
  final data = Uint8List(65537);
  data[65536] = 257;
  // Cross a 64 KiB grant with odd and even word counts while data is live.
  for (var n = 4089; n <= 4105; n++) {
    final temporary = Uint8List(n);
    temporary[n - 1 + temporary[0]] = 255;
    temporary[0] = 1;
  }
  final flags = List.filled(131073, false);
  // Both endpoints are in range only if the byte survived as one.
  final offset = data[65536];
  flags[offset - 1] = true;
  flags[131071 + offset] = true;
}
