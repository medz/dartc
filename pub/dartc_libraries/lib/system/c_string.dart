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

/// Where [data] starts. As with [addressOf], only the arguments of a call can
/// have it, since even looking a function up can move the bytes.
int startOf(Uint8List data) => addressOf(bytesOf(data)) + data.offsetInBytes;

/// The [length] bytes at [address].
Uint8List bytesAt(int address, int length) => listOf(
  Bytes.unset(length)..copy(0, Bytes.at(address, length), 0, length),
  length,
) as Uint8List;
