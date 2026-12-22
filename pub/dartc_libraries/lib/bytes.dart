/// The memory of lists of bytes, for the libraries that also run on the Dart
/// VM. The lists of dart:typed_data are other types there.
library;

import 'package:dartc_libraries/primitives.dart';
import 'package:dartc_libraries/typed_data/views.dart' as views;

/// The memory behind [list], a Uint8List that begins at its offsetInBytes.
Bytes bytesOf(Object list) => views.bytesOf((list as views.Uint8List).buffer);

/// A Uint8List of the first [length] of [bytes].
Object listOf(Bytes bytes, int length) =>
    views.bufferOf(bytes).asUint8List(0, length);
