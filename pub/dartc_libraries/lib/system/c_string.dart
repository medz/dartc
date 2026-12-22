/// What C functions take and give.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dartc_libraries/bytes.dart';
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

/// Calls [body] with the address of [data] and its length.
T withBytes<T>(Uint8List data, T Function(int address, int length) body) =>
    body(addressOf(bytesOf(data)) + data.offsetInBytes, data.length);

/// The [length] bytes at [address].
Uint8List bytesAt(int address, int length) =>
    listOf(Bytes(length)..copy(0, Bytes.at(address, length), 0, length), length)
        as Uint8List;
