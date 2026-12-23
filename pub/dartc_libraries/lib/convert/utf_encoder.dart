part of 'convert.dart';

/// Converts text to UTF-8. A surrogate without its other half becomes U+FFFD.
final class const Utf8Encoder() extends Converter<String, List<int>> {
  @override
  Uint8List convert(String string, [int start = 0, int? end]) {
    final last = RangeError.checkValidRange(start, end, string.length);
    final result = Uint8List(_utf8Length(string, start, last));
    _writeUtf8(bytesOf(result), 0, result.length, string, start, last);
    return result;
  }

  @override
  StringConversionSink startChunkedConversion(Sink<List<int>> sink) =>
      _Utf8EncoderSink(sink);
}

/// How many bytes the units of [text] from [start] to [end] take.
int _utf8Length(String text, int start, int end) {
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
    if (_isLowSurrogate(wideUnitAt(text, i)) &&
        _isHighSurrogate(wideUnitAt(text, i - 1))) {
      count++;
    }
  }
  return count;
}

/// Writes these units to the [length] bytes from [at] on that they take.
void _writeUtf8(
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
      if (_isHighSurrogate(unit) && _isLowSurrogate(next)) {
        final code = 0x10000 + ((unit & 0x3ff) << 10 | next & 0x3ff);
        bytes.set16(at, 0x80f0 | code >>> 18 | (code >>> 12 & 0x3f) << 8);
        bytes.set8(at + 2, 0x80 | code >>> 6 & 0x3f);
        bytes.set8(at + 3, 0x80 | code & 0x3f);
        at += 4;
        i++;
        continue;
      }
      unit = unicodeReplacementCharacterRune;
    }
    bytes.set16(at, 0x80e0 | unit >>> 12 | (unit >>> 6 & 0x3f) << 8);
    bytes.set8(at + 2, 0x80 | unit & 0x3f);
    at += 3;
  }
}

/// Keeps the first half of a pair at the end of a piece for the next one.
final class _Utf8EncoderSink(final Sink<List<int>> _sink)
    extends StringConversionSink {
  int? _half;

  @override
  void addSlice(String chunk, int start, int end, bool isLast) {
    RangeError.checkValidRange(start, end, chunk.length);
    if (start < end) _addUnits(chunk, start, end);
    if (isLast) close();
  }

  void _addUnits(String chunk, int start, int end) {
    if (_half case final half?) {
      _half = null;
      final joined = String.fromCharCode(half) + chunk.substring(start, end);
      return _addUnits(joined, 0, joined.length);
    }
    final last = _unitAt(chunk, end - 1);
    if (_isHighSurrogate(last)) {
      _half = last;
      end--;
    }
    if (start < end) _sink.add(utf8.encoder.convert(chunk, start, end));
  }

  @override
  void close() {
    if (_half case final half?) {
      _half = null;
      _sink.add(utf8.encode(String.fromCharCode(half)));
    }
    _sink.close();
  }
}
