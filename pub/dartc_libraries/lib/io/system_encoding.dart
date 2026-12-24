part of 'io.dart';

/// The encoding of text for the system: the active code page of Windows and
/// UTF-8 elsewhere.
const SystemEncoding systemEncoding = SystemEncoding();

/// The encoding that the system uses.
final class const SystemEncoding() extends Encoding {
  @override
  String get name => 'system';

  @override
  List<int> encode(String input) => encoder.convert(input);
  @override
  String decode(List<int> encoded) => decoder.convert(encoded);

  @override
  Converter<String, List<int>> get encoder => system.isWindows && !usesUtf8
      ? const _PageEncoder()
      : const Utf8Encoder();
  @override
  Converter<List<int>, String> get decoder => system.isWindows && !usesUtf8
      ? const _PageDecoder()
      : const Utf8Decoder();
}

/// Writes text in the code page, with a question mark for what that lacks.
final class const _PageEncoder() extends Converter<String, List<int>> {
  @override
  List<int> convert(String input) {
    final bytes = encodeForPage(input);
    return _listOf(bytes, bytes.length);
  }

  @override
  StringConversionSink startChunkedConversion(Sink<List<int>> sink) =>
      _PageEncoderSink(sink);
}

final class _PageEncoderSink(final Sink<List<int>> _sink)
    extends StringConversionSink {
  /// The first half of a character whose second one comes next.
  var _half = '';

  @override
  void add(String str) {
    final text = '$_half$str';
    if (text.isEmpty) return;
    final isHalf = text.codeUnitAt(text.length - 1) & 0xfc00 == 0xd800;
    final end = isHalf ? text.length - 1 : text.length;
    _half = text.substring(end);
    if (end > 0) {
      _sink.add(const _PageEncoder().convert(text.substring(0, end)));
    }
  }

  @override
  void addSlice(String chunk, int start, int end, bool isLast) {
    add(chunk.substring(start, end));
    if (isLast) close();
  }

  @override
  void close() {
    if (_half.isNotEmpty) _sink.add(const _PageEncoder().convert(_half));
    _sink.close();
  }
}

final class const _PageDecoder() extends Converter<List<int>, String> {
  @override
  String convert(List<int> input) {
    final (bytes, start) = _memoryOf(_bytesFrom(input, 0, input.length));
    return decodeFromPage(bytes, start, input.length);
  }

  @override
  ByteConversionSink startChunkedConversion(Sink<String> sink) =>
      _PageDecoderSink(sink);
}

final class _PageDecoderSink(final Sink<String> _sink)
    extends ByteConversionSink {
  /// The first byte of a character whose second one comes next.
  int? _lead;

  @override
  void add(List<int> chunk) {
    final bytes = [?_lead, ...chunk];
    var end = 0;
    while (end < bytes.length) {
      final next = end + (pageLeads[bytes[end] & 0xff] ? 2 : 1);
      if (next > bytes.length) break;
      end = next;
    }
    _lead = end < bytes.length ? bytes[end] : null;
    if (end > 0) _sink.add(const _PageDecoder().convert(bytes.sublist(0, end)));
  }

  @override
  void close() {
    if (_lead case final lead?) _sink.add(const _PageDecoder().convert([lead]));
    _sink.close();
  }
}
