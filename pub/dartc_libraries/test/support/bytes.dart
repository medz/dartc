/// The operations of lib/bytes.dart for the lists of the Dart VM.
library;

import 'dart:typed_data';

import 'primitives.dart';

Bytes bytesOf(Object list) => Bytes.over((list as Uint8List).buffer);

Object listOf(Bytes bytes, int length) => bytes.list(length);
