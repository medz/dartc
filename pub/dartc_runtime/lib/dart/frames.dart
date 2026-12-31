part of 'runtime.dart';

/// Finds what the [table] of an image tells of the frame of a call, which
/// returns to [offset] bytes from where the code of the image starts. Gives the
/// address of the description, or zero if the frame is of no Dart code.
///
/// Only the bytes between two starts in a row can match. One byte is read at a
/// time: a digit of an offset, a gap, or both.
int lookupFrame(int table, int offset) {
  final shift = isArm64 ? 2 : 0;
  final slices = loadUint32(table), slice = offset >>> frameSliceBits;
  if (slice >= slices) return 0;
  final starts = table + slice * 4;
  final end = loadUint32(starts + 8);
  var at = loadUint32(starts + 4);
  var left = offset >>> shift & (1 << frameSliceBits - shift) - 1;
  var plan = 0;
  while (at < end) {
    var byte = loadUint8(table + at), digits = 0;
    at++;
    while (byte >= 128) {
      digits = (digits << 7) + byte - 128;
      byte = loadUint8(table + at);
      at++;
    }
    final most = (128 >> shift) - 1, gap = isArm64 ? byte & most : byte;
    plan ^= isArm64 ? (digits << shift) + (byte >>> 7 - shift) : digits;
    left -= gap;
    if (left == 0 && gap != most) {
      return table + loadUint32(table + slices * 4 + 4) + plan;
    }
  }
  return 0;
}
