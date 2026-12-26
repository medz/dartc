import 'dart:typed_data';

/// Where each line of [source] starts.
List<int> lineStarts(Uint8List source) => Uint32List.fromList([
  0,
  for (var i = 0; i < source.length; i++)
    if (source[i] == 0x0a) i + 1,
]);

/// The line and the column of the byte [offset] of [source], from 1 on. A
/// column counts what Dart calls the characters of a string, of which some take
/// several bytes.
({int line, int column}) positionIn(Uint8List source, int offset) =>
    positionAmong(source, lineStarts(source), offset);

/// As [positionIn] where the [lines] of [source] start is known.
({int line, int column}) positionAmong(
  Uint8List source,
  List<int> lines,
  int offset,
) {
  var line = 0, after = lines.length;
  while (line + 1 < after) {
    final middle = (line + after) ~/ 2;
    lines[middle] <= offset ? line = middle : after = middle;
  }
  var column = 1;
  for (var i = lines[line]; i < offset; i++) {
    final byte = source[i];
    if (byte & 0xc0 != 0x80) column += byte >= 0xf0 ? 2 : 1;
  }
  return (line: line + 1, column: column);
}
