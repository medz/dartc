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
      return utf8Text(bytes, from + start, from + last, _allowMalformed, true);
    } on MalformedUtf8 catch (malformed) {
      throw FormatException(
        MalformedUtf8.message,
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
      text = utf8Text(bytes, start, end, _allowMalformed, _done == 0);
    } on MalformedUtf8 catch (malformed) {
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
      if (isStart && at - sequenceSize(bytes, at, end) == end) return at;
      break;
    }
    return end;
  }

  Never _fail(int offset) =>
      throw FormatException(MalformedUtf8.message, null, offset);

  @override
  void close() {
    if (_keptLength > 0) {
      if (!_allowMalformed) _fail(_done);
      _keptLength = 0;
      _sink.add('\ufffd');
    }
    _sink.close();
  }
}
