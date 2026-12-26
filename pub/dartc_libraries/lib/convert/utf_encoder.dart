part of 'convert.dart';

/// Converts text to UTF-8. A surrogate without its other half becomes U+FFFD.
final class const Utf8Encoder() extends Converter<String, List<int>> {
  @override
  Uint8List convert(String string, [int start = 0, int? end]) {
    final last = RangeError.checkValidRange(start, end, string.length);
    final result = unsetBytes(utf8Length(string, start, last)) as Uint8List;
    writeUtf8(bytesOf(result), 0, result.length, string, start, last);
    return result;
  }

  @override
  StringConversionSink startChunkedConversion(Sink<List<int>> sink) =>
      _Utf8EncoderSink(sink);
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
    if (isHighSurrogate(last)) {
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
