part of 'convert.dart';

const HtmlEscape htmlEscape = HtmlEscape();

/// Which characters besides `&` are escaped.
final class const HtmlEscapeMode({
  final String _name = 'custom',
  final bool escapeLtGt = false,
  final bool escapeQuot = false,
  final bool escapeApos = false,
  final bool escapeSlash = false,
}) {
  /// All of them, for a text that goes to an unknown place.
  static const HtmlEscapeMode unknown = HtmlEscapeMode(
    name: 'unknown',
    escapeLtGt: true,
    escapeQuot: true,
    escapeApos: true,
    escapeSlash: true,
  );

  /// For the value of an attribute in double quotes.
  static const HtmlEscapeMode attribute = HtmlEscapeMode(
    name: 'attribute',
    escapeLtGt: true,
    escapeQuot: true,
  );

  /// For the value of an attribute in single quotes.
  static const HtmlEscapeMode sqAttribute = HtmlEscapeMode(
    name: 'attribute',
    escapeLtGt: true,
    escapeApos: true,
  );

  /// For the content of an element.
  static const HtmlEscapeMode element = HtmlEscapeMode(
    name: 'element',
    escapeLtGt: true,
  );

  @override
  String toString() => _name;
}

/// Replaces characters with a meaning in HTML by entities.
final class const HtmlEscape([
  final HtmlEscapeMode mode = HtmlEscapeMode.unknown,
]) extends Converter<String, String> {
  @override
  String convert(String text) => _between(text, 0, text.length);

  String _between(String text, int start, int end) {
    StringBuffer? result;
    var written = start;
    for (var i = start; i < end; i++) {
      final entity = _entity(_unitAt(text, i));
      if (entity == null) continue;
      (result ??= StringBuffer())
        ..write(text.substring(written, i))
        ..write(entity);
      written = i + 1;
    }
    final rest = text.substring(written, end);
    return result == null ? rest : (result..write(rest)).toString();
  }

  String? _entity(int unit) => switch (unit) {
    0x26 => '&amp;',
    0x22 when mode.escapeQuot => '&quot;',
    0x27 when mode.escapeApos => '&#39;',
    0x2f when mode.escapeSlash => '&#47;',
    0x3c when mode.escapeLtGt => '&lt;',
    0x3e when mode.escapeLtGt => '&gt;',
    _ => null,
  };

  @override
  StringConversionSink startChunkedConversion(Sink<String> sink) =>
      _EachTextSink(sink, _between);
}
