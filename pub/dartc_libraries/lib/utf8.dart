/// Text from and to UTF-8, for `dart:convert` and for the system.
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
    final tops = bytes.getInt64(at) & _tops;
    if (tops != 0) return at + (trailingZeros(tops) >>> 3);
  }
  while (at < end && bytes.getUint8(at) < 0x80) {
    at++;
  }
  return at;
}

/// The top bit of each byte, and the lowest bit of each unit of sixteen.
const _tops = 0x8080808080808080;
const _ones16 = 0x0001000100010001;

bool isHighSurrogate(int unit) => unit & 0xfc00 == 0xd800;
bool isLowSurrogate(int unit) => unit & 0xfc00 == 0xdc00;

/// How many bytes the units of [text] from [start] to [end] take.
int utf8Length(String text, int start, int end) {
  var length = end - start, at = start;
  if (isNarrow(text)) {
    for (; at + 8 <= end; at += 8) {
      length += oneBits(textWordAt(text, at) & _tops);
    }
    for (; at < end; at++) {
      length += narrowUnitAt(text, at) >>> 7;
    }
    return length;
  }
  for (; at + 4 <= end; at += 4) {
    final word = textWordAt(text, 2 * at);
    length += oneBits(_reaching(word, 0x80) | _reaching(word, 0x800) >>> 1);
    if (_reaching(word ^ 0xd800 * _ones16, 0x800) != 0x8000 * _ones16) {
      length -= 2 * _pairs(text, start, at, at + 4);
    }
  }
  length -= 2 * _pairs(text, start, at, end);
  for (; at < end; at++) {
    final unit = wideUnitAt(text, at);
    if (unit > 0x7f) length += unit > 0x7ff ? 2 : 1;
  }
  return length;
}

/// The top bit of each unit of [word] that is at least [least].
int _reaching(int word, int least) =>
    ((word & 0x7fff * _ones16) + (0x8000 - least) * _ones16 | word) &
    0x8000 * _ones16;

/// How many units from [from] to [to] end a pair that begins at [start] or
/// later. A pair takes four bytes, and its halves alone would take three each.
int _pairs(String text, int start, int from, int to) {
  var count = 0;
  for (var i = from == start ? from + 1 : from; i < to; i++) {
    if (isLowSurrogate(wideUnitAt(text, i)) &&
        isHighSurrogate(wideUnitAt(text, i - 1))) {
      count++;
    }
  }
  return count;
}

/// Writes these units to the [length] bytes from [at] on that they take.
void writeUtf8(
  Bytes bytes,
  int at,
  int length,
  String text,
  int start,
  int end,
) {
  if (isNarrow(text)) {
    if (length == end - start) {
      bytes.copyText(at, text, start, length);
    } else {
      _writeNarrowUtf8(bytes, at, text, start, end);
    }
  } else {
    _writeWideUtf8(bytes, at, text, start, end);
  }
}

void _writeNarrowUtf8(Bytes bytes, int at, String text, int start, int end) {
  for (var i = start; i < end; i++) {
    final unit = narrowUnitAt(text, i);
    if (unit < 0x80) {
      bytes.set8(at++, unit);
    } else {
      bytes.set16(at, 0x80c0 | unit >>> 6 | (unit & 0x3f) << 8);
      at += 2;
    }
  }
}

void _writeWideUtf8(Bytes bytes, int at, String text, int start, int end) {
  for (var i = start; i < end; i++) {
    var unit = wideUnitAt(text, i);
    if (unit < 0x80) {
      bytes.set8(at++, unit);
      continue;
    }
    if (unit < 0x800) {
      bytes.set16(at, 0x80c0 | unit >>> 6 | (unit & 0x3f) << 8);
      at += 2;
      continue;
    }
    if (unit & 0xf800 == 0xd800) {
      final next = i + 1 < end ? wideUnitAt(text, i + 1) : 0;
      if (isHighSurrogate(unit) && isLowSurrogate(next)) {
        final code = 0x10000 + ((unit & 0x3ff) << 10 | next & 0x3ff);
        bytes.set16(at, 0x80f0 | code >>> 18 | (code >>> 12 & 0x3f) << 8);
        bytes.set8(at + 2, 0x80 | code >>> 6 & 0x3f);
        bytes.set8(at + 3, 0x80 | code & 0x3f);
        at += 4;
        i++;
        continue;
      }
      unit = 0xfffd;
    }
    bytes.set16(at, 0x80e0 | unit >>> 12 | (unit >>> 6 & 0x3f) << 8);
    bytes.set8(at + 2, 0x80 | unit & 0x3f);
    at += 3;
  }
}
