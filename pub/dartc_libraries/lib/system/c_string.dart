/// What C functions take and give.
library;

import 'dart:typed_data';

import 'package:dartc_libraries/bytes.dart';
import 'package:dartc_libraries/primitives.dart';
import 'package:dartc_libraries/utf8.dart';

/// [text] in UTF-8 with a zero at the end, as C keeps text. Such text cannot
/// hold a zero itself.
Bytes toCString(String text) {
  if (text.contains('\x00')) {
    throw ArgumentError.value(text, 'text', 'Contains a zero');
  }
  final length = utf8Length(text, 0, text.length);
  final bytes = Bytes.unset(length + 1)..set8(length, 0);
  writeUtf8(bytes, 0, length, text, 0, text.length);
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
