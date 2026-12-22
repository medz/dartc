part of 'convert.dart';

/// Converts UTF-8 to text.
final class const Utf8Decoder({final bool _allowMalformed = false})
    extends Converter<List<int>, String> {
  /// Leaves out a byte order mark at the start.
  @override
  String convert(List<int> codeUnits, [int start = 0, int? end]) {
    final last = RangeError.checkValidRange(start, end, codeUnits.length);
    final (bytes, from) = codeUnits is Uint8List
        ? (bytesOf(codeUnits), codeUnits.offsetInBytes)
        : (_bytesOf(codeUnits, start, last), -start);
    try {
      return _utf8Text(bytes, from + start, from + last, _allowMalformed, true);
    } on _MalformedUtf8 catch (malformed) {
      throw FormatException(
        _MalformedUtf8.message,
        codeUnits,
        malformed.offset - from,
      );
    }
  }

  @override
  ByteConversionSink startChunkedConversion(Sink<String> sink) =>
      _Utf8DecoderSink(sink, _allowMalformed);

  @override
  Converter<List<int>, T> fuse<T>(Converter<String, T> next) =>
      super.fuse(next);
}

/// Thrown for the byte at [offset] of a block, which only the caller can name.
final class const _MalformedUtf8(final int offset) implements Exception {
  static const message = 'Not UTF-8';
}

/// The numbers from [start] to [end], where 0xff stands for what is no byte. It
/// is never a part of UTF-8.
Bytes _bytesOf(List<int> list, int start, int end) {
  final bytes = Bytes(end - start);
  for (var i = start; i < end; i++) {
    final value = list[i];
    bytes.set8(i - start, value & ~0xff == 0 ? value : 0xff);
  }
  return bytes;
}

String _utf8Text(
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
    if (!allowMalformed) throw _MalformedUtf8(~measured);
    final repaired = _repairedUtf8(bytes, start, end);
    return _utf8Text(repaired, 0, repaired.length, false, false);
  }
  final length = measured >>> 1;
  if (measured & 1 != 0) return _wideUtf8Text(bytes, start, end, length);
  if (length < end - start) return _narrowUtf8Text(bytes, start, end, length);
  return (NarrowText(length)..copyBytes(0, bytes, start, length)).finish();
}

/// Twice the number of units in the text, plus one if any is above 0xff. If the
/// bytes are not UTF-8, the complement of where that begins.
int _measureUtf8(Bytes bytes, int start, int end) {
  var length = end - start, isWide = 0, at = _asciiEnd(bytes, start, end);
  while (at < end) {
    final lead = bytes.getUint8(at);
    if (lead < 0x80) {
      at = _asciiEnd(bytes, at, end);
      continue;
    }
    final size = _sequence(bytes, at, end);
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
int _sequence(Bytes bytes, int at, int end) {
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
    final size = bytes.getUint8(at) < 0x80 ? 1 : _sequence(bytes, at, end);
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

/// Keeps the start of a character at the end of a piece for the next one.
final class _Utf8DecoderSink(
  final Sink<String> _sink,
  final bool _allowMalformed,
) extends ByteConversionSink {
  /// At most three bytes.
  final _kept = Bytes(3);
  int _keptLength = 0;

  /// How many bytes the text so far was made of.
  int _done = 0;

  @override
  void add(List<int> chunk) => addSlice(chunk, 0, chunk.length, false);

  @override
  void addSlice(List<int> chunk, int start, int end, bool isLast) {
    RangeError.checkValidRange(start, end, chunk.length);
    if (chunk is Uint8List && _keptLength == 0) {
      final from = chunk.offsetInBytes;
      _addBytes(bytesOf(chunk), from + start, from + end);
    } else {
      final added = chunk is Uint8List
          ? (bytesOf(chunk), chunk.offsetInBytes + start)
          : (_bytesOf(chunk, start, end), 0);
      final joined = Bytes(_keptLength + end - start)
        ..copy(0, _kept, 0, _keptLength)
        ..copy(_keptLength, added.$1, added.$2, end - start);
      _addBytes(joined, 0, joined.length);
    }
    if (isLast) close();
  }

  void _addBytes(Bytes bytes, int start, int end) {
    final last = _wholeEnd(bytes, start, end);
    _keptLength = end - last;
    _kept.copy(0, bytes, last, end - last);
    if (last > start) _addText(bytes, start, last);
  }

  void _addText(Bytes bytes, int start, int end) {
    final String text;
    try {
      text = _utf8Text(bytes, start, end, _allowMalformed, _done == 0);
    } on _MalformedUtf8 catch (malformed) {
      _fail(_done + malformed.offset - start);
    }
    _done += end - start;
    if (text.isNotEmpty) _sink.add(text);
  }

  /// Where the character begins that only lacks bytes after [end], or [end].
  int _wholeEnd(Bytes bytes, int start, int end) {
    for (var at = end - 1; at >= start && at >= end - 3; at--) {
      final byte = bytes.getUint8(at);
      if (byte < 0x80) break;
      if (byte < 0xc0) continue;
      final isStart = byte >= 0xc2 && byte <= 0xf4;
      if (isStart && at - _sequence(bytes, at, end) == end) return at;
      break;
    }
    return end;
  }

  Never _fail(int offset) =>
      throw FormatException(_MalformedUtf8.message, null, offset);

  @override
  void close() {
    if (_keptLength > 0) {
      if (!_allowMalformed) _fail(_done);
      _sink.add('\ufffd');
    }
    _sink.close();
  }
}
