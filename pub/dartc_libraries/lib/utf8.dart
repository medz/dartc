/// Text from UTF-8, for `dart:convert` and for what the system gives.
library;

import 'package:dartc_libraries/primitives.dart';

/// Thrown for the byte at [offset] of a block, which only the caller can name.
final class const MalformedUtf8(final int offset) implements Exception {
  static const message = 'Not UTF-8';
}

String utf8Text(
  Bytes bytes,
  int start,
  int end,
  bool allowMalformed,
  bool skipsMark,
) {
  if (skipsMark &&
      end - start >= 3 &&
      bytes.getUint16(start) == 0xbbef &&
      bytes.getUint8(start + 2) == 0xbf) {
    start += 3;
  }
  final measured = _measureUtf8(bytes, start, end);
  if (measured < 0) {
    if (!allowMalformed) throw MalformedUtf8(~measured);
    final repaired = _repairedUtf8(bytes, start, end);
    return utf8Text(repaired, 0, repaired.length, false, false);
  }
  final length = measured >>> 1;
  if (measured & 1 != 0) return _wideUtf8Text(bytes, start, end, length);
  if (length < end - start) return _narrowUtf8Text(bytes, start, end, length);
  return (NarrowText(length)..copyBytes(0, bytes, start, length)).finish();
}

/// Twice the number of units in the text, plus one if any is above 0xff. If the
/// bytes are not UTF-8, the complement of where that begins.
int _measureUtf8(Bytes bytes, int start, int end) {
  var length = end - start, isWide = 0, at = asciiEnd(bytes, start, end);
  while (at < end) {
    final lead = bytes.getUint8(at);
    if (lead < 0x80) {
      at = asciiEnd(bytes, at, end);
      continue;
    }
    final size = sequenceSize(bytes, at, end);
    if (size < 0) return ~at;
    // Four bytes make two units and fewer make one.
    length -= size == 4 ? 2 : size - 1;
    if (lead > 0xc3) isWide = 1;
    at += size;
  }
  return length << 1 | isWide;
}

/// The size of the character at [at], which is not ASCII. If it is malformed,
/// the negated number of bytes that begin a character, which is at least one.
///
/// The bounds of the second byte leave out what a shorter sequence encodes,
/// the surrogates and what is above U+10FFFF.
int sequenceSize(Bytes bytes, int at, int end) {
  final lead = bytes.getUint8(at);
  if (lead < 0xc2 || lead > 0xf4 || at + 1 == end) return -1;
  final second = bytes.getUint8(at + 1);
  if (lead < 0xe0) return second & 0xc0 == 0x80 ? 2 : -1;
  final least = switch (lead) {
    0xe0 => 0xa0,
    0xf0 => 0x90,
    _ => 0x80,
  };
  final most = switch (lead) {
    0xed => 0x9f,
    0xf4 => 0x8f,
    _ => 0xbf,
  };
  if (second < least || second > most) return -1;
  final size = lead < 0xf0 ? 3 : 4;
  for (var i = 2; i < size; i++) {
    if (at + i == end || bytes.getUint8(at + i) & 0xc0 != 0x80) return -i;
  }
  return size;
}

String _narrowUtf8Text(Bytes bytes, int at, int end, int length) {
  final text = NarrowText(length);
  for (var i = 0; i < length; i++) {
    final lead = bytes.getUint8(at++);
    text[i] = lead < 0x80
        ? lead
        : (lead & 3) << 6 | bytes.getUint8(at++) & 0x3f;
  }
  return text.finish();
}

String _wideUtf8Text(Bytes bytes, int at, int end, int length) {
  final text = WideText(length);
  for (var i = 0; i < length; i++) {
    final lead = bytes.getUint8(at++);
    if (lead < 0x80) {
      text[i] = lead;
      continue;
    }
    final second = bytes.getUint8(at++) & 0x3f;
    if (lead < 0xe0) {
      text[i] = (lead & 0x1f) << 6 | second;
      continue;
    }
    final high = second << 6 | bytes.getUint8(at++) & 0x3f;
    if (lead < 0xf0) {
      text[i] = (lead & 0xf) << 12 | high;
      continue;
    }
    final code = (lead & 7) << 18 | high << 6 | bytes.getUint8(at++) & 0x3f;
    text[i++] = 0xd7c0 + (code >>> 10);
    text[i] = 0xdc00 | code & 0x3ff;
  }
  return text.finish();
}

/// These bytes with U+FFFD for each longest start of a character that does not
/// go on, and for each other byte that is not UTF-8.
Bytes _repairedUtf8(Bytes bytes, int start, int end) {
  // At most one byte grows to three.
  final whole = Bytes(3 * (end - start));
  var length = 0;
  for (var at = start; at < end;) {
    final size = bytes.getUint8(at) < 0x80 ? 1 : sequenceSize(bytes, at, end);
    if (size > 0) {
      for (var i = 0; i < size; i++) {
        whole.set8(length++, bytes.getUint8(at++));
      }
    } else {
      whole.set16(length, 0xbfef);
      whole.set8(length + 2, 0xbd);
      length += 3;
      at -= size;
    }
  }
  return Bytes(length)..copy(0, whole, 0, length);
}

/// The first byte from [at] on that is not ASCII, or [end].
int asciiEnd(Bytes bytes, int at, int end) {
  for (; at + 8 <= end; at += 8) {
    final tops = bytes.getInt64(at) & 0x8080808080808080;
    if (tops != 0) return at + (trailingZeros(tops) >>> 3);
  }
  while (at < end && bytes.getUint8(at) < 0x80) {
    at++;
  }
  return at;
}
