part of 'convert.dart';

/// Encodes the first characters of Unicode, up to [_last], as one byte each.
abstract final class const _SubsetEncoder(final int _last)
    extends Converter<String, List<int>> {
  /// Throws an [ArgumentError] if there is another character.
  @override
  Uint8List convert(String string, [int start = 0, int? end]) {
    final last = RangeError.checkValidRange(start, end, string.length);
    for (var i = _checkedWords(string, start, last); i < last; i++) {
      if (_unitAt(string, i) > _last) {
        throw ArgumentError.value(
          string,
          'string',
          'Has a character at $i that cannot be encoded',
        );
      }
    }
    final result = Uint8List(last - start), block = bytesOf(result);
    if (isNarrow(string)) {
      block.copyText(0, string, start, last - start);
    } else {
      for (var i = start; i < last; i++) {
        block.set8(i - start, wideUnitAt(string, i));
      }
    }
    return result;
  }

  /// Where to go on with single units after whole words without any other
  /// character.
  int _checkedWords(String text, int at, int end) {
    if (!isNarrow(text)) return at;
    if (_last == 0xff) return end;
    while (at + 8 <= end && textWordAt(text, at) & _tops == 0) {
      at += 8;
    }
    return at;
  }

  @override
  StringConversionSink startChunkedConversion(Sink<List<int>> sink) =>
      _EachTextSink(sink, convert);
}

/// Decodes what [_SubsetEncoder] encodes. Another number becomes U+FFFD if
/// [_allowInvalid].
abstract final class const _SubsetDecoder(
  final bool _allowInvalid,
  final int _last,
) extends Converter<List<int>, String> {
  @override
  String convert(List<int> bytes, [int start = 0, int? end]) {
    final last = RangeError.checkValidRange(start, end, bytes.length);
    if (bytes is Uint8List) {
      final block = bytesOf(bytes), from = bytes.offsetInBytes;
      if (_last == 0xff ||
          _asciiEnd(block, from + start, from + last) == from + last) {
        final text = NarrowText(last - start);
        return (text..copyBytes(0, block, from + start, last - start)).finish();
      }
    }
    var isValid = true;
    for (var i = start; isValid && i < last; i++) {
      isValid = _isValid(bytes[i]);
      if (!isValid && !_allowInvalid) {
        throw FormatException('Not a character: ${bytes[i]}', bytes, i);
      }
    }
    return isValid
        ? _narrowText(bytes, start, last)
        : _replacedText(bytes, start, last);
  }

  bool _isValid(int value) => value & ~_last == 0;

  String _narrowText(List<int> bytes, int start, int end) {
    final text = NarrowText(end - start);
    for (var i = start; i < end; i++) {
      text[i - start] = bytes[i];
    }
    return text.finish();
  }

  String _replacedText(List<int> bytes, int start, int end) {
    final text = WideText(end - start);
    for (var i = start; i < end; i++) {
      final value = bytes[i];
      text[i - start] = _isValid(value)
          ? value
          : unicodeReplacementCharacterRune;
    }
    return text.finish();
  }

  @override
  ByteConversionSink startChunkedConversion(Sink<String> sink) =>
      _EachBytesSink(sink, convert);
}
