import 'dart:convert';

import 'package:dartc_syntax/dartc_syntax.dart';
import 'package:test/test.dart';

void main() {
  test('a position counts lines and the code units of a string', () {
    const text = 'a\n\nbé\u20ac😀c\n';
    final source = utf8.encode(text);
    final found = <String>[];
    for (final (i, byte) in source.indexed) {
      if (byte & 0xc0 == 0x80) continue;
      final (:line, :column) = positionIn(source, i);
      found.add('$line:$column');
    }
    expect(found.join(' '), '1:1 1:2 2:1 3:1 3:2 3:3 3:4 3:6 3:7');
    expect(positionIn(source, source.length), (line: 4, column: 1));
  });
}
