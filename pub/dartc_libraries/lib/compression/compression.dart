/// DEFLATE and the formats around it, in parts of any size.
///
/// - [RFC 1950](https://www.rfc-editor.org/rfc/rfc1950): zlib
/// - [RFC 1951](https://www.rfc-editor.org/rfc/rfc1951): DEFLATE
/// - [RFC 1952](https://www.rfc-editor.org/rfc/rfc1952): gzip
library;

import 'dart:math' show max, min;

import 'package:dartc_libraries/iterables/iterables.dart' show sortNaturally;
import 'package:dartc_libraries/primitives.dart';

part 'bit_reader.dart';
part 'checksums.dart';
part 'codes.dart';
part 'compressor.dart';
part 'decompressor.dart';
part 'deflate.dart';
part 'deflate_blocks.dart';
part 'inflate.dart';
part 'inflate_tables.dart';

/// The most by which a repetition can go back.
const _mostWindow = 32768;

const _leastMatch = 3;
const _mostMatch = 258;

/// What stands around the compressed data.
enum Wrapper() {
  none,
  zlib,
  gzip,
}

/// What each code for a length or a distance starts at, and how many bits
/// follow it. [RFC 1951, 3.2.5](https://www.rfc-editor.org/rfc/rfc1951#page-11)
const _lengthBases = [
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, //
  31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258,
];
const _lengthExtras = [
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, //
  2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
];
const _distanceBases = [
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, //
  193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289,
  16385, 24577,
];
const _distanceExtras = [
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, //
  6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13,
];

/// The order in which a block tells the lengths of the codes for lengths.
const _lengthOrder = [
  16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15, //
];

/// The code that ends a block, after those for bytes.
const _endOfBlock = 256;

/// The lengths of the fixed codes for bytes and lengths.
int _fixedLength(int symbol) => symbol < 144
    ? 8
    : symbol < 256
    ? 9
    : symbol < 280
    ? 7
    : 8;
