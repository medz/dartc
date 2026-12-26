/// Lists and views of fixed-size numbers over shared bytes, with what the other
/// libraries need to share them. The analyzer finds typed data by this name.
library dart.typed_data;

import 'dart:collection';
import 'dart:math' as math;

import 'package:dartc_libraries/primitives.dart';

part 'buffer.dart';
part 'byte_data.dart';
part 'bytes_builder.dart';
part 'compare.dart';
part 'elements.dart';
part 'floats.dart';
part 'integers.dart';
part 'simd.dart';
part 'simd_integers.dart';
part 'simd_lists.dart';
part 'sort.dart';

/// The memory of [data] from its first element on.
Bytes bytesOf(TypedData data) => (data as _View)._bytes;

/// Lets typed data share [bytes].
ByteBuffer bufferOf(Bytes bytes) => ByteBuffer._(bytes, false);

/// New bytes that are anything until each is written. Nobody may see one before.
Uint8List unsetBytes(int length) => _Uint8List(Bytes.unset(length), 0, length);

/// The first [used] of [list], which came from [unsetBytes], with room for
/// [length] bytes. Nobody uses [list] after that.
Uint8List grownBytes(Uint8List list, int used, int length) =>
    _Uint8List(bytesOf(list).grow(length, used, true), 0, length);
