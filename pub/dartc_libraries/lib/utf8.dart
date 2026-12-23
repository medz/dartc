/// Text from UTF-8, for `dart:convert` and for what the system gives.
library;

import 'package:dartc_libraries/primitives.dart';

/// Thrown for the byte at [offset] of a block, which only the caller can name.
final class const MalformedUtf8(final int offset) implements Exception {
  static const message = 'Not UTF-8';
}

/// Where the text begins after a byte order mark, if there is one at [start].
int afterMark(Bytes bytes, int start, int end) =>
    end - start >= 3 &&
        bytes.getUint16(start) == 0xbbef &&
        bytes.getUint8(start + 2) == 0xbf
    ? start + 3
    : start;

String utf8Text(Bytes bytes, int start, int end, bool allowMalformed) {
  final plain = asciiEnd(bytes, start, end), prefix = plain - start;
  final counted = _countUnits(bytes, plain, end);
  final length = prefix + (counted >>> 1);
  final int last;
  // The first thing that is wrong ends the text, so it fits.
  if (counted & 1 == 0) {
    final text = NarrowText(length)..copyBytes(0, bytes, start, prefix);
    (_, last) = writeNarrowUtf8(text, prefix, bytes, plain, end);
    if (last == end) return text.finish();
  } else {
    final text = WideText(length);
    (_, last) = writeWideUtf8(text, 0, bytes, start, end, false);
    if (last == end) return text.finish();
  }
  if (!allowMalformed) throw MalformedUtf8(last < 0 ? ~last : last);
  return _repairedText(bytes, start, end);
}

String _repairedText(Bytes bytes, int start, int end) {
  final whole = WideText(end - start);
  var (length, last) = writeWideUtf8(whole, 0, bytes, start, end, true);
  if (last < end) whole[length++] = 0xfffd;
  return _shortened(whole, length);
}

/// Bytes to write to a StringBuffer, which decodes them where it keeps its
/// text. It leaves in [end] where [writeWideUtf8] would stop.
final class Utf8Piece() {
  Bytes bytes = Bytes(0);
  int start = 0, end = 0;
  bool allowMalformed = false;

  @override
  String toString() {
    final whole = WideText(end - start);
    final (length, last) = writeWideUtf8(
      whole,
      0,
      bytes,
      start,
      end,
      allowMalformed,
    );
    end = last;
    for (var i = 0; i < length; i++) {
      if (whole[i] > 0xff) return _shortened(whole, length);
    }
    final text = NarrowText(length);
    for (var i = 0; i < length; i++) {
      text[i] = whole[i];
    }
    return text.finish();
  }
}

String _shortened(WideText whole, int length) =>
    (WideText(length)..copy(0, whole, 0, length)).finish();

/// Twice the number of units in the text of UTF-8, plus one if any is above
/// 0xff. Of other bytes, those before the first wrong one are counted right.
int _countUnits(Bytes bytes, int at, int end) {
  var units = 0, tops = 0;
  while (at < end) {
    // A byte that goes on with a character stands for what is after the end.
    var word = 0x8080808080808080;
    if (at + 8 <= end) {
      word = bytes.getInt64(at);
      at += 8;
    } else {
      while (at < end) {
        word = word << 8 | bytes.getUint8(at++);
      }
    }
    // Each other byte makes a unit, and one from 0xf0 on makes two.
    final begins = (~word | word << 1) & 0x8080808080808080;
    final pairs = word & word << 1 & word << 2 & word << 3;
    final each = (begins >>> 7) + (pairs >>> 7 & 0x0101010101010101);
    units += each * 0x0101010101010101 >>> 56;
    // The highest bit of a byte from 0xc4 on.
    tops |= (word & 0x7f7f7f7f7f7f7f7f) + 0x3c3c3c3c3c3c3c3c & word;
  }
  return units << 1 | (tops & 0x8080808080808080 == 0 ? 0 : 1);
}

/// What [characterAt] gives if a character only lacks bytes after the end.
const unfinished = -8;

/// The character at [at], which is not ASCII, above three bits for its size.
/// If it is malformed, the negated number of bytes that begin a character,
/// which is at least one.
///
/// The bounds after the second byte leave out what a shorter sequence encodes,
/// the surrogates and what is above U+10FFFF.
int characterAt(Bytes bytes, int at, int end) {
  final lead = bytes.getUint8(at);
  if (lead < 0xc2 || lead > 0xf4) return -1;
  final size = lead < 0xe0
      ? 2
      : lead < 0xf0
      ? 3
      : 4;
  var code = lead & 0x7f >> size;
  for (var i = 1; i < size; i++) {
    if (at + i == end) return unfinished;
    final next = bytes.getUint8(at + i) ^ 0x80;
    if (next > 0x3f) return -i;
    code = code << 6 | next;
    if (i > 1) continue;
    if (size == 3 && (code < 0x20 || code >>> 5 == 0x1b)) return -1;
    if (size == 4 && (code < 0x10 || code > 0x10f)) return -1;
  }
  return code << 3 | size;
}

/// Writes units up to the first that is above 0xff or wrong. This gives the
/// place after them and where that is, or [end].
(int, int) writeNarrowUtf8(
  NarrowText to,
  int at,
  Bytes bytes,
  int start,
  int end,
) {
  while (start < end) {
    final lead = bytes.getUint8(start);
    if (lead < 0x80) {
      to[at++] = lead;
      start++;
      continue;
    }
    if (lead & 0xfe != 0xc2 || start + 1 == end) break;
    final second = bytes.getUint8(start + 1) ^ 0x80;
    if (second > 0x3f) break;
    to[at++] = (lead & 3) << 6 | second;
    start += 2;
  }
  return (at, start);
}

/// Writes at most one unit for each byte. This gives the place after them and
/// where they end: at [end], at a character that only lacks bytes after that,
/// or at a wrong one, for which it is the complement.
///
/// With [allowMalformed], U+FFFD stands for each longest start of a character
/// that does not go on, and for each other byte that is not UTF-8.
(int, int) writeWideUtf8(
  WideText to,
  int at,
  Bytes bytes,
  int start,
  int end,
  bool allowMalformed,
) {
  while (start < end) {
    final lead = bytes.getUint8(start);
    if (lead < 0x80) {
      to[at++] = lead;
      start++;
      continue;
    }
    // What is short and right needs no call.
    if (lead < 0xe0) {
      if (lead > 0xc1) {
        if (start + 1 == end) break;
        final second = bytes.getUint8(start + 1) ^ 0x80;
        if (second < 0x40) {
          to[at++] = (lead & 0x1f) << 6 | second;
          start += 2;
          continue;
        }
      }
    } else if (lead < 0xf0 && start + 2 < end) {
      final second = bytes.getUint8(start + 1) ^ 0x80;
      final third = bytes.getUint8(start + 2) ^ 0x80;
      final code = (lead & 0xf) << 12 | second << 6 | third;
      if ((second | third) < 0x40 && code > 0x7ff && code >>> 11 != 0x1b) {
        to[at++] = code;
        start += 3;
        continue;
      }
    }
    final found = characterAt(bytes, start, end);
    if (found < 0) {
      if (found == unfinished) break;
      if (!allowMalformed) return (at, ~start);
      to[at++] = 0xfffd;
      start -= found;
      continue;
    }
    final code = found >>> 3;
    start += found & 7;
    if (code <= 0xffff) {
      to[at++] = code;
    } else {
      to[at] = 0xd7c0 + (code >>> 10);
      to[at + 1] = 0xdc00 | code & 0x3ff;
      at += 2;
    }
  }
  return (at, start);
}

/// The first byte from [at] on that is not ASCII, or [end].
int asciiEnd(Bytes bytes, int at, int end) {
  while (at + 16 <= end) {
    final tops = bytes.getInt64(at) | bytes.getInt64(at + 8);
    if (tops & 0x8080808080808080 != 0) break;
    at += 16;
  }
  for (; at + 8 <= end; at += 8) {
    final tops = bytes.getInt64(at) & 0x8080808080808080;
    if (tops != 0) return at + (trailingZeros(tops) >>> 3);
  }
  while (at < end && bytes.getUint8(at) < 0x80) {
    at++;
  }
  return at;
}
