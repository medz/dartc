/// Writes what certificates hold, also what no signer would.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:tls/src/der.dart';

/// A value of [tag] that holds [parts].
Uint8List der(int tag, List<List<int>> parts) {
  final contents = parts.expand((part) => part).toList();
  final length = contents.length;
  return Uint8List.fromList([
    tag,
    if (length > 255) ...[0x82, length >> 8, length & 255],
    if (length > 127 && length < 256) ...[0x81, length],
    if (length < 128) length,
    ...contents,
  ]);
}

Uint8List sequence(List<List<int>> parts) => der(Tag.sequence, parts);

/// The name with one part for each of [attributes], which gives the last number
/// of its kind below 2.5.4, the tag of its text, and the text.
Uint8List name(List<(int, int, String)> attributes) => sequence([
  for (final (kind, tag, text) in attributes)
    der(Tag.set, [
      sequence([
        der(Tag.identifier, [
          [0x55, 4, kind],
        ]),
        der(tag, [utf8.encode(text)]),
      ]),
    ]),
]);

/// The extension with the identifier [id], or that number below 2.5.29.
Uint8List extension(Object id, List<int> value, {bool isCritical = false}) =>
    sequence([
      der(Tag.identifier, [
        id is int ? [0x55, 0x1d, id] : id as List<int>,
      ]),
      if (isCritical)
        der(Tag.boolean, [
          [255],
        ]),
      der(Tag.octetString, [value]),
    ]);

/// A certificate that nobody signed.
Uint8List unsigned({
  List<List<int>>? extensions,
  List<int>? version,
  List<int> algorithm = const [6, 1, 42],
  List<int> otherAlgorithm = const [6, 1, 42],
  List<int> rest = const [],
}) {
  final number = der(Tag.integer, [
    [1],
  ]);
  final time = der(Tag.utcTime, [ascii.encode('260101000000Z')]);
  final signature = der(Tag.bitString, [
    [0],
  ]);
  return sequence([
    sequence([
      der(0xa0, [
        version ??
            der(Tag.integer, [
              [2],
            ]),
      ]),
      number,
      sequence([otherAlgorithm]),
      name([(3, Tag.utf8String, 'signer')]),
      sequence([time, time]),
      name([(3, Tag.utf8String, 'owner')]),
      sequence([]),
      if (extensions != null) der(0xa3, [sequence(extensions)]),
      rest,
    ]),
    sequence([algorithm]),
    signature,
  ]);
}
