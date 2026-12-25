part of 'io.dart';

/// Whether [unit] can stand in a token of HTTP.
/// [RFC 9110, 5.6.2](https://www.rfc-editor.org/rfc/rfc9110#section-5.6.2)
bool _isTokenUnit(int unit) => unit < 0x40
    ? 0x03ff6cfa00000000 & 1 << unit != 0
    : unit < 0x80 && 0x57ffffffc7fffffe & 1 << unit - 0x40 != 0;

bool _isToken(String text) =>
    text.isNotEmpty && text.codeUnits.every(_isTokenUnit);

bool _isBlank(int unit) => unit == 0x20 || unit == 9;

base class _HeaderValue(
  @override final String value,
  Map<String, String?> parameters,
) implements HeaderValue {
  @override
  final Map<String, String?> parameters = Map.unmodifiable(parameters);

  @override
  String toString() {
    final text = StringBuffer(value);
    parameters.forEach((name, value) {
      text.write('; $name');
      if (value == null) return;
      text.write('=');
      text.write(_isToken(value) ? value : _quoted(value));
    });
    return '$text';
  }
}

String _quoted(String text) {
  final escaped = text.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
  return '"$escaped"';
}

/// Reads a value with parameters.
final class _ValueParser(
  final String _text,
  final String _parameterSeparator,
  final String? _valueSeparator,
  final bool _keepsBackslash,
) {
  var _at = 0;

  bool _isAt(String? separator) => _text.startsWith(separator!, _at);

  /// Whether a parameter, the next value or the end follows.
  bool get _isOver =>
      _at == _text.length ||
      _isAt(_parameterSeparator) ||
      _valueSeparator != null && _isAt(_valueSeparator);

  void _skipBlanks() {
    while (_at < _text.length && _isBlank(_text.codeUnitAt(_at))) {
      _at++;
    }
  }

  /// What comes before a blank, a separator or [end].
  String _part([int? end]) {
    _skipBlanks();
    final start = _at;
    while (!_isOver) {
      final unit = _text.codeUnitAt(_at);
      if (_isBlank(unit) || unit == end) break;
      _at++;
    }
    final part = _text.substring(start, _at);
    _skipBlanks();
    return part;
  }

  String _quotedText() {
    final text = StringBuffer();
    for (_at++; _at < _text.length; _at++) {
      switch (_text[_at]) {
        case '"':
          _at++;
          _skipBlanks();
          return '$text';
        case r'\' when _at + 1 < _text.length:
          if (_keepsBackslash) text.write(r'\');
          text.write(_text[++_at]);
        case final other:
          text.write(other);
      }
    }
    throw HttpException('The quotes of a header value do not end: $_text');
  }

  (String, Map<String, String?>) read() {
    final value = _part();
    final parameters = <String, String?>{};
    while (_at < _text.length &&
        (_valueSeparator == null || !_isAt(_valueSeparator))) {
      if (_isAt(_parameterSeparator)) {
        _at += _parameterSeparator.length;
        continue;
      }
      const equals = 0x3d;
      final name = _part(equals).toLowerCase();
      String? given;
      if (_at < _text.length && _text.codeUnitAt(_at) == equals) {
        _at++;
        _skipBlanks();
        given = _at < _text.length && _text[_at] == '"'
            ? _quotedText()
            : _part();
      }
      if (name.isNotEmpty) parameters[name] = given;
    }
    return (value, parameters);
  }
}

final class _ContentType(
  @override final String primaryType,
  @override final String subType,
  Map<String, String?> parameters,
) extends _HeaderValue implements ContentType {
  this : super('$primaryType/$subType', parameters);

  /// Only the names of parameters and the character set are the same in any
  /// case. Others, such as the boundary between parts, are not.
  factory read(String text) {
    final (value, parameters) = _ValueParser(text, ';', null, false).read();
    final slash = value.indexOf('/');
    final end = slash < 0 ? value.length : slash;
    return _ContentType(
      value.substring(0, end).toLowerCase(),
      slash < 0 ? '' : value.substring(slash + 1).toLowerCase(),
      _lowered(parameters),
    );
  }

  /// [parameters] with the names and [charset], or their own character set, in
  /// lower case.
  static Map<String, String?> _lowered(
    Map<String, String?> parameters, [
    String? charset,
  ]) {
    final lowered = {
      for (final MapEntry(:key, :value) in parameters.entries)
        key.toLowerCase(): value,
    };
    final used = charset ?? lowered['charset'];
    if (used != null) lowered['charset'] = used.toLowerCase();
    return lowered;
  }

  @override
  String get mimeType => value;
  @override
  String? get charset => parameters['charset'];
}

/// Whether [unit] is a digit of base64.
bool _isBase64(int unit) =>
    unit ^ 0x30 <= 9 ||
    (unit | 0x20) >= 0x61 && (unit | 0x20) <= 0x7a ||
    unit == 0x2b ||
    unit == 0x2f;
