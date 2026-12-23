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

/// The memory behind [buffer].
Bytes bytesOf(ByteBuffer buffer) => buffer._bytes;

/// Lets typed data share [bytes].
ByteBuffer bufferOf(Bytes bytes) => ByteBuffer._(bytes, false);
