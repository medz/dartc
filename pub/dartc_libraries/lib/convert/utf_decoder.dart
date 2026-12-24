part of 'convert.dart';

/// Converts UTF-8 to text.
final class const Utf8Decoder({final bool _allowMalformed = false})
    extends Converter<List<int>, String> {
  /// Leaves out a byte order mark at the start.
  @override
  String convert(List<int> codeUnits, [int start = 0, int? end]) {
    final last = RangeError.checkValidRange(start, end, codeUnits.length);
    final (bytes, from) = _blockOf(codeUnits, start, last);
    final to = from + last;
    final (text, wrong) = utf8Text(
      bytes,
      afterMark(bytes, from + start, to),
      to,
      _allowMalformed,
    );
    if (wrong == to) return text;
    throw FormatException(malformedUtf8, codeUnits, wrong - from);
  }

  @override
  ByteConversionSink startChunkedConversion(Sink<String> sink) =>
      _Utf8DecoderSink(sink, _allowMalformed);

  @override
  Converter<List<int>, T> fuse<T>(Converter<String, T> next) =>
      super.fuse(next);
}

/// A block with the numbers from [start] to [end], and where in it the first of
/// the list is or would be. There 0xff stands for what is no byte, since it is
/// never a part of UTF-8.
(Bytes, int) _blockOf(List<int> list, int start, int end) {
  if (list is Uint8List) return (bytesOf(list), list.offsetInBytes);
  final bytes = Bytes(end - start);
  for (var i = start; i < end; i++) {
    final value = list[i];
    bytes.set8(i - start, value & ~0xff == 0 ? value : 0xff);
  }
  return (bytes, -start);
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
  void add(List<int> chunk) => _addBetween(chunk, 0, chunk.length);

  @override
  void addSlice(List<int> chunk, int start, int end, bool isLast) {
    RangeError.checkValidRange(start, end, chunk.length);
    _addBetween(chunk, start, end);
    if (isLast) close();
  }

  void _addBetween(List<int> chunk, int start, int end) {
    final (bytes, from) = _blockOf(chunk, start, end);
    _addBytes(bytes, from + start, from + end);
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
    for (var at = _decode(bytes, start, end); at < end; at++) {
      _kept.set8(_keptLength++, bytes.getUint8(at));
    }
  }

  /// Adds the bytes that are kept, after which no character goes on.
  void _addKept() {
    final last = _decode(_kept, 0, _keptLength);
    if (last < _keptLength) {
      if (!_allowMalformed) _fail(_done);
      _sink.add('\ufffd');
      _done += _keptLength - last;
    }
    _keptLength = 0;
  }

  /// Adds the text of these bytes and gives where the character begins that
  /// only lacks bytes after [end], or [end]. A byte order mark at the start of
  /// the text is left out.
  int _decode(Bytes bytes, int start, int end) {
    final from = _done == 0 ? afterMark(bytes, start, end) : start;
    final int last;
    if (_target case final target?) {
      last = target._addPiece(bytes, from, end, _allowMalformed);
      if (last < 0) _fail(_done + ~last - start);
    } else {
      last = _wholeEnd(bytes, from, end);
      final (text, wrong) = utf8Text(bytes, from, last, _allowMalformed);
      if (wrong < last) _fail(_done + wrong - start);
      if (from < last) _sink.add(text);
    }
    _done += last - start;
    return last;
  }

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

  Never _fail(int offset) => throw FormatException(malformedUtf8, null, offset);

  @override
  void close() {
    if (_keptLength > 0) _addKept();
    _sink.close();
  }
}
