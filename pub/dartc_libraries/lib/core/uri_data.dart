part of 'core.dart';

/// The media type and the content of a `data:` URI, as in RFC 2397.
final class UriData._(
  final String _text,

  /// The place of the comma between the media type and the content.
  final int _comma,
  final bool isBase64,
) {
  static const _typeStart = 5;

  factory fromString(
    String content, {
    String? mimeType,
    Encoding? encoding,
    Map<String, String>? parameters,
    bool base64 = false,
  }) {
    final charset = parameters?['charset'];
    final used = encoding ?? Encoding.getByName(charset) ?? ascii;
    return UriData._build(used.encode(content), mimeType ?? '', {
      if (encoding != null && charset == null) 'charset': encoding.name,
      ...?parameters,
    }, base64);
  }

  factory fromBytes(
    List<int> bytes, {
    String mimeType = "application/octet-stream",
    Map<String, String>? parameters,
    bool percentEncoded = false,
  }) =>
      UriData._build(bytes, mimeType, parameters ?? const {}, !percentEncoded);

  factory _build(
    List<int> bytes,
    String mimeType,
    Map<String, String> parameters,
    bool isBase64,
  ) {
    final text = StringBuffer('data:');
    if (mimeType.isNotEmpty && !_equalsIgnoringCase(mimeType, 'text/plain')) {
      final slash = mimeType.indexOf('/');
      if (slash < 1 || slash == mimeType.length - 1) {
        throw ArgumentError.value(mimeType, 'mimeType', 'Not a MIME type');
      }
      text
        ..write(_escaped(mimeType.substring(0, slash), _UriSet.token))
        ..write('/')
        ..write(_escaped(mimeType.substring(slash + 1), _UriSet.token));
    }
    parameters.forEach((name, value) {
      if (name.isEmpty) {
        throw ArgumentError.value(name, 'parameters', 'An empty name');
      }
      text
        ..write(';')
        ..write(_escaped(name, _UriSet.token))
        ..write('=')
        ..write(_escaped(value, _UriSet.token));
    });
    if (isBase64) text.write(';base64');
    final comma = text.length;
    text
      ..write(',')
      ..write(
        isBase64
            ? base64.encode(bytes)
            : _escapedBytes(bytes, _UriSet.query, false),
      );
    return UriData._(text.toString(), comma, isBase64);
  }

  factory fromUri(Uri uri) {
    if (!uri.isScheme('data')) {
      throw ArgumentError.value(uri, 'uri', 'Not a data URI');
    }
    if (uri.hasAuthority || uri.hasFragment) {
      throw ArgumentError.value(uri, 'uri', 'Has an authority or a fragment');
    }
    return parse('$uri');
  }

  static UriData parse(String uri) {
    if (!_startsIgnoringCase(uri, 'data:')) {
      throw FormatException('Not a data URI', uri, 0);
    }
    final comma = uri.indexOf(',');
    if (comma < 0) {
      throw FormatException('No comma after the type', uri, uri.length);
    }
    final parts = uri.substring(_typeStart, comma).split(';');
    final slash = parts.first.indexOf('/');
    if (parts.first.isNotEmpty &&
        (slash < 1 || slash == parts.first.length - 1)) {
      throw FormatException('Not a MIME type', uri, _typeStart);
    }
    final isBase64 = parts.length > 1 && parts.last == 'base64';
    for (var i = 1; i < parts.length - (isBase64 ? 1 : 0); i++) {
      if (parts[i].indexOf('=') < 1) {
        throw FormatException('Not a parameter: ${parts[i]}', uri, comma);
      }
    }
    final type = _component(uri.substring(_typeStart, comma), _UriSet.query);
    final content = isBase64
        ? base64.normalize(uri.substring(comma + 1))
        : _component(uri.substring(comma + 1), _UriSet.query);
    return UriData._('data:$type,$content', _typeStart + type.length, isBase64);
  }

  Uri get uri => Uri.parse(_text);

  /// The parts between the scheme and the comma, without `base64`.
  Iterable<String> get _parts {
    final parts = _text.substring(_typeStart, _comma).split(';');
    return isBase64 ? parts.take(parts.length - 1) : parts;
  }

  String get mimeType {
    final type = _parts.first;
    return type.isEmpty ? 'text/plain' : Uri.decodeComponent(type);
  }

  bool isMimeType(String mimeType) => _equalsIgnoringCase(
    mimeType.isEmpty ? 'text/plain' : mimeType,
    this.mimeType,
  );

  String get charset => parameters['charset'] ?? 'US-ASCII';

  bool isCharset(String charset) {
    if (charset.isEmpty) charset = 'US-ASCII';
    final own = this.charset;
    if (_equalsIgnoringCase(charset, own)) return true;
    final encoding = Encoding.getByName(charset);
    return encoding != null && encoding == Encoding.getByName(own);
  }

  bool isEncoding(Encoding encoding) => encoding == Encoding.getByName(charset);

  String get contentText => _text.substring(_comma + 1);

  Uint8List contentAsBytes() {
    if (isBase64) return base64.decode(contentText);
    final text = contentText, bytes = Uint8List(text.length);
    var count = 0;
    for (var at = 0; at < text.length; count++) {
      final escape = _escapeAt(text, at, text.length);
      bytes[count] = escape < 0 ? text.codeUnitAt(at) : escape;
      at += escape < 0 ? 1 : 3;
    }
    return bytes.sublist(0, count);
  }

  String contentAsString({Encoding? encoding}) =>
      (encoding ?? Encoding.getByName(charset) ?? ascii).decode(
        contentAsBytes(),
      );

  Map<String, String> get parameters => {
    for (final part in _parts.skip(1))
      if (part.indexOf('=') case final equals)
        Uri.decodeComponent(part.substring(0, equals)): Uri.decodeComponent(
          part.substring(equals + 1),
        ),
  };

  String toString() => _text;
}

/// Compares two texts apart from the case of ASCII letters.
bool _equalsIgnoringCase(String a, String b) =>
    a.length == b.length && _startsIgnoringCase(a, b);

/// Whether [text] begins with [start] apart from the case of ASCII letters.
bool _startsIgnoringCase(String text, String start) {
  if (text.length < start.length) return false;
  for (var i = 0; i < start.length; i++) {
    final unit = _unitAt(text, i);
    final difference = unit ^ _unitAt(start, i);
    if (difference == 0) continue;
    final letter = (unit | 0x20) - 0x61;
    if (difference != 0x20 || letter < 0 || letter > 25) return false;
  }
  return true;
}
