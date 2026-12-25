import 'dart:typed_data';

/// The line and the column of the byte [offset] of [source], from 1 on. A
/// column counts what Dart calls the characters of a string, of which some take
/// several bytes.
({int line, int column}) positionIn(Uint8List source, int offset) {
  var line = 1, start = 0;
  for (var i = 0; i < offset; i++) {
    if (source[i] != 0x0a) continue;
    line++;
    start = i + 1;
  }
  var column = 1;
  for (var i = start; i < offset; i++) {
    final byte = source[i];
    if (byte & 0xc0 != 0x80) column += byte >= 0xf0 ? 2 : 1;
  }
  return (line: line, column: column);
}
