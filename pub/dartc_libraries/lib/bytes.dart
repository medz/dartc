/// The memory of lists of bytes, for the libraries that also run on the Dart
/// VM. The lists of dart:typed_data are other types there.
library;

import 'package:dartc_libraries/primitives.dart';
import 'package:dartc_libraries/typed_data/views.dart' as views;

/// The memory of [list], a Uint8List, from its first element on.
Bytes bytesOf(Object list) => views.bytesOf(list as views.Uint8List);

/// A Uint8List of the first [length] of [bytes].
Object listOf(Bytes bytes, int length) =>
    views.bufferOf(bytes).asUint8List(0, length);

/// A new Uint8List whose bytes are anything until each is written. Nobody may see
/// one before.
Object unsetBytes(int length) => views.unsetBytes(length);
