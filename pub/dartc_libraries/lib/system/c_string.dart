import 'dart:convert';

import 'package:dartc_libraries/primitives.dart';

/// [text] in UTF-8 with a zero at the end, as C keeps text. Such text cannot
/// hold a zero itself.
Bytes toCString(String text) {
  final encoded = utf8.encode(text);
  final bytes = Bytes(encoded.length + 1);
  for (final (i, byte) in encoded.indexed) {
    if (byte == 0) throw ArgumentError.value(text, 'text', 'Contains a zero');
    bytes.set8(i, byte);
  }
  return bytes;
}
