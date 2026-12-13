import 'dart:io';
import 'dart:typed_data';

void main(List<String> arguments) {
  const length = 8 * 1024 * 1024 + 5;
  final data = Uint8List(length + 1);
  for (var i = 0; i < length; i++) {
    data[i] = i;
  }
  final out = arguments.isEmpty ? Uint8List(length + 1) : data;
  out.setRange(1, length + 1, data);
  for (var i = 0; i < length; i++) {
    if (out[i + 1] != (i & 255)) throw StateError('byte $i');
  }
  print(out[length]);
  exitCode = 0;
}
