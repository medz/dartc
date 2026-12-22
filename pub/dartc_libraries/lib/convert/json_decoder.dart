part of 'convert.dart';

/// Converts JSON to an object.
final class const JsonDecoder([
  final Object? Function(Object? key, Object? value)? _reviver,
]) extends Converter<String, Object?> {
  @override
  dynamic convert(String input) => _JsonParser(input, _reviver).parse();

  /// The sink collects all pieces and converts them at the end.
  @override
  StringConversionSink startChunkedConversion(Sink<Object?> sink) =>
      _TextSink((text) {
        sink.add(convert(text));
        sink.close();
      });
}

/// A list or a map that is not complete, inside [_outer].
final class _OpenValue(
  final _OpenValue? _outer,
  final List<dynamic>? _list,
  final Map<String, dynamic>? _map,
) {
  /// The name of the next value of the map.
  String _key = '';

  Object get _value => _list ?? _map!;
}

/// Reads the grammar of RFC 8259.
final class _JsonParser(
  final String _text,
  final Object? Function(Object? key, Object? value)? _reviver,
) {
  final int _end = _text.length;
  int _at = 0;

  /// The innermost list or map around the next value.
  _OpenValue? _open;

  Object? parse() {
    while (true) {
      while (_opens()) {}
      var value = _wholeValue();
      while (_open != null) {
        if (_addTo(_open!, value)) break;
        value = _open!._value;
        _open = _open!._outer;
      }
      if (_open == null) {
        if (_next() >= 0) _fail();
        return switch (_reviver) {
          final revive? => revive(null, value),
          null => value,
        };
      }
    }
  }

  /// The next unit that is no space, or -1 at the end.
  int _next() {
    for (; _at < _end; _at++) {
      final unit = _unitAt(_text, _at);
      if (unit > 0x20) return unit;
      if (unit != 0x20 && unit != 0x0a && unit != 0x0d && unit != 0x09) {
        return unit;
      }
    }
    return -1;
  }

  /// Whether a list or map begins here that is not empty. An empty one is left
  /// to [_wholeValue].
  bool _opens() {
    final start = _next(), before = _at;
    if (start != 0x5b && start != 0x7b) return false;
    _at++;
    if (_next() == start + 2) {
      _at = before;
      return false;
    }
    if (start == 0x5b) {
      _open = _OpenValue(_open, <dynamic>[], null);
    } else {
      _open = _OpenValue(_open, null, <String, dynamic>{}).._key = _name();
    }
    return true;
  }

  /// Adds [value] to [open] and tells whether another value follows.
  bool _addTo(_OpenValue open, Object? value) {
    final list = open._list, map = open._map, revive = _reviver;
    if (list != null) {
      list.add(revive == null ? value : revive(list.length, value));
    } else {
      final key = open._key;
      map![key] = revive == null ? value : revive(key, value);
    }
    switch (_next()) {
      case 0x2c:
        _at++;
        if (map != null) open._key = _name();
        return true;
      case 0x5d when list != null:
      case 0x7d when map != null:
        _at++;
        return false;
      default:
        _fail();
    }
  }

  /// A name and the colon after it.
  String _name() {
    if (_next() != 0x22) _fail();
    final name = _string();
    if (_next() != 0x3a) _fail();
    _at++;
    return name;
  }

  Object? _wholeValue() {
    final unit = _next();
    switch (unit) {
      case 0x22:
        return _string();
      case 0x2d || >= 0x30 && <= 0x39:
        return _number();
      case 0x5b:
      case 0x7b:
        // [_opens] saw the end.
        _at++;
        _next();
        _at++;
        return unit == 0x5b ? <dynamic>[] : <String, dynamic>{};
      case 0x74:
        return _word('true', true);
      case 0x66:
        return _word('false', false);
      case 0x6e:
        return _word('null', null);
      default:
        _fail();
    }
  }

  Object? _word(String word, Object? value) {
    for (var i = 0; i < word.length; i++, _at++) {
      if (_at == _end || _unitAt(_text, _at) != _unitAt(word, i)) _fail();
    }
    return value;
  }

  String _string() {
    final start = ++_at;
    _at = _plainEnd(_text, start, _end);
    if (_at < _end && _unitAt(_text, _at) == 0x22) {
      return _text.substring(start, _at++);
    }
    final result = StringBuffer(_text.substring(start, _at));
    while (_at < _end) {
      switch (_unitAt(_text, _at)) {
        case 0x22:
          _at++;
          return result.toString();
        case 0x5c:
          _at++;
          result.writeCharCode(_escaped());
        default:
          _fail();
      }
      final from = _at;
      _at = _plainEnd(_text, from, _end);
      result.write(_text.substring(from, _at));
    }
    _fail();
  }

  /// The unit that the characters after a backslash stand for.
  int _escaped() {
    if (_at == _end) _fail();
    final unit = switch (_unitAt(_text, _at)) {
      0x62 => 0x08,
      0x66 => 0x0c,
      0x6e => 0x0a,
      0x72 => 0x0d,
      0x74 => 0x09,
      final same && (0x22 || 0x2f || 0x5c) => same,
      0x75 => -1,
      _ => _fail(),
    };
    _at++;
    if (unit >= 0) return unit;
    var code = 0;
    for (final end = _at + 4; _at < end; _at++) {
      final digit = _at < _end ? _hexDigit(_unitAt(_text, _at)) : -1;
      if (digit < 0) _fail();
      code = code << 4 | digit;
    }
    return code;
  }

  /// The powers of ten that a double has.
  static const _powers = [
    ...[1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11],
    ...[1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22],
  ];

  /// The digits of the number being read as an int, how many there are, and how
  /// many of them follow the point. The int is right up to 18 digits.
  int _digits = 0;
  int _count = 0;
  int _fraction = 0;

  num _number() {
    final start = _at, isNegative = _unitAt(_text, _at) == 0x2d;
    if (isNegative) _at++;
    _digits = _count = _fraction = 0;
    final first = _at;
    _readDigits();
    if (_at > first + 1 && _unitAt(_text, first) == 0x30) {
      _at = first + 1;
      _fail();
    }
    var isInt = true, exponent = 0;
    if (_accepts(0x2e)) {
      isInt = false;
      final point = _at;
      _readDigits();
      _fraction = _at - point;
    }
    if (_accepts(0x65) || _accepts(0x45)) {
      isInt = false;
      exponent = _exponent();
    }
    final digits = isNegative ? -_digits : _digits;
    if (_count <= 18) {
      if (isInt) return digits == 0 && isNegative ? -0.0 : digits;
      // Both numbers are exact, so that the result is rounded once.
      final power = exponent - _fraction;
      if (_digits <= 1 << 53 && _digits > 0 && power.abs() <= 22) {
        return power < 0 ? digits / _powers[-power] : digits * _powers[power];
      }
    }
    final text = _text.substring(start, _at);
    return (isInt ? int.tryParse(text) : null) ?? double.parse(text);
  }

  bool _accepts(int unit) {
    if (_at == _end || _unitAt(_text, _at) != unit) return false;
    _at++;
    return true;
  }

  /// Reads at least one digit.
  void _readDigits() {
    final start = _at;
    for (; _at < _end; _at++) {
      final digit = _unitAt(_text, _at) ^ 0x30;
      if (digit > 9) break;
      _digits = 10 * _digits + digit;
      if (_digits != 0) _count++;
    }
    if (_at == start) _fail();
  }

  /// An exponent after its `e`, or a larger one if it is out of range anyway.
  int _exponent() {
    final isNegative = _accepts(0x2d);
    if (!isNegative) _accepts(0x2b);
    final start = _at;
    var exponent = 0;
    for (; _at < _end; _at++) {
      final digit = _unitAt(_text, _at) ^ 0x30;
      if (digit > 9) break;
      if (exponent < 10000) exponent = 10 * exponent + digit;
    }
    if (_at == start) _fail();
    return isNegative ? -exponent : exponent;
  }

  Never _fail() => throw FormatException(
    _at == _end ? 'Unexpected end of JSON' : 'Unexpected character in JSON',
    _text,
    _at,
  );
}
