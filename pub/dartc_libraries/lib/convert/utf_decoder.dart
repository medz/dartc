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
    final to = from + last;
    try {
      return utf8Text(
        bytes,
        afterMark(bytes, from + start, to),
        to,
        _allowMalformed,
      );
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
  /// The [_sink] if it can decode a piece itself.
  final _WritingSink? _target = _sink is _WritingSink && _sink._takesPieces
      ? _sink
      : null;

  /// The start of a character, and what goes on with it in the next pieces.
  final _kept = Bytes(4);
  int _keptLength = 0;

  /// How many bytes the text so far was made of.
  int _done = 0;

  @override
  void add(List<int> chunk) {
    if (chunk is Uint8List) {
      final from = chunk.offsetInBytes;
      _addBytes(bytesOf(chunk), from, from + chunk.length);
    } else {
      final length = chunk.length;
      _addBytes(_bytesOf(chunk, 0, length), 0, length);
    }
  }

  @override
  void addSlice(List<int> chunk, int start, int end, bool isLast) {
    RangeError.checkValidRange(start, end, chunk.length);
    if (chunk is Uint8List) {
      final from = chunk.offsetInBytes;
      _addBytes(bytesOf(chunk), from + start, from + end);
    } else {
      _addBytes(_bytesOf(chunk, start, end), 0, end - start);
    }
    if (isLast) close();
  }

  void _addBytes(Bytes bytes, int start, int end) {
    if (_keptLength > 0) {
      final lead = _kept.getUint8(0);
      final size = lead < 0xe0
          ? 2
          : lead < 0xf0
          ? 3
          : 4;
      while (_keptLength < size) {
        if (start == end) return;
        final byte = bytes.getUint8(start);
        if (byte & 0xc0 != 0x80) break;
        _kept.set8(_keptLength++, byte);
        start++;
      }
      _addKept();
    }
    if (start == end) return;
    final int last;
    if (_target case final target?) {
      final from = _afterMark(bytes, start, end);
      last = target._addPiece(bytes, from, end, _allowMalformed);
      if (last < 0) _fail(_done + ~last - start);
      _done += last - start;
    } else {
      last = _wholeEnd(bytes, start, end);
      _addWhole(bytes, start, last);
    }
    for (var at = last; at < end; at++) {
      _kept.set8(_keptLength++, bytes.getUint8(at));
    }
  }

  void _addKept() {
    _addWhole(_kept, 0, _keptLength);
    _keptLength = 0;
  }

  /// Adds the text of bytes after which no character goes on.
  void _addWhole(Bytes bytes, int start, int end) {
    final from = _afterMark(bytes, start, end);
    if (_target case final target?) {
      final last = target._addPiece(bytes, from, end, _allowMalformed);
      if (last < end) {
        if (!_allowMalformed) _fail(_done + (last < 0 ? ~last : last) - start);
        target._addReplacement();
      }
    } else if (from < end) {
      try {
        _sink.add(utf8Text(bytes, from, end, _allowMalformed));
      } on MalformedUtf8 catch (malformed) {
        _fail(_done + malformed.offset - start);
      }
    }
    _done += end - start;
  }

  /// Leaves out a byte order mark at the start of the text.
  int _afterMark(Bytes bytes, int start, int end) =>
      _done == 0 ? afterMark(bytes, start, end) : start;

  /// Where the character begins that only lacks bytes after [end], or [end].
  int _wholeEnd(Bytes bytes, int start, int end) {
    for (var at = end - 1; at >= start && at >= end - 3; at--) {
      final byte = bytes.getUint8(at);
      if (byte < 0x80) break;
      if (byte < 0xc0) continue;
      if (characterAt(bytes, at, end) == unfinished) return at;
      break;
    }
    return end;
  }

  Never _fail(int offset) =>
      throw FormatException(MalformedUtf8.message, null, offset);

  @override
  void close() {
    if (_keptLength > 0) _addKept();
    _sink.close();
  }
}
