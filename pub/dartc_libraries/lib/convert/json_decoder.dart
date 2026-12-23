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

/// Reads the grammar of RFC 8259.
final class _JsonParser(
  final String _text,
  final Object? Function(Object? key, Object? value)? _reviver,
) {
  final int _end = _text.length;
  int _at = 0;

  /// What the open lists and maps have so far, the outermost first. The name of
  /// an entry is before its value, and what [_open] was outside a list or map
  /// is before its first part. The list or map is made at its end, when its
  /// size is known.
  final List<dynamic> _parts = [];

  /// Twice the index in [_parts] where the innermost open list or map begins,
  /// plus one for a map, or -1 if none is open.
  int _open = -1;

  Object? parse() {
    while (true) {
      final unit = _next();
      Object? value;
      if (unit == 0x5b || unit == 0x7b) {
        _at++;
        if (_next() != unit + 2) {
          _parts.add(_open);
          _open = 2 * _parts.length + (unit >> 5 & 1);
          if (unit == 0x7b) _addName();
          continue;
        }
        _at++;
        value = unit == 0x5b ? <dynamic>[] : <String, dynamic>{};
      } else {
        value = _simple(unit);
      }
      while (_open >= 0 && !_add(value)) {
        value = _close();
      }
      if (_open < 0) {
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
    final text = _text, end = _end;
    for (var at = _at; at < end; at++) {
      final unit = isNarrow(text)
          ? narrowUnitAt(text, at)
          : wideUnitAt(text, at);
      if (unit > 0x20 ||
          unit != 0x20 && unit != 0x0a && unit != 0x0d && unit != 0x09) {
        _at = at;
        return unit;
      }
    }
    _at = end;
    return -1;
  }

  /// Adds [value] to the innermost list or map and tells whether another value
  /// follows.
  bool _add(Object? value) {
    final parts = _parts, revive = _reviver, isMap = _open & 1 != 0;
    if (revive != null) {
      final count = parts.length;
      value = revive(isMap ? parts[count - 1] : count - (_open >> 1), value);
    }
    parts.add(value);
    final unit = _next();
    if (unit == 0x2c) {
      _at++;
      if (isMap) _addName();
      return true;
    }
    if (unit != (isMap ? 0x7d : 0x5d)) _fail();
    _at++;
    return false;
  }

  /// Takes the innermost list or map out of [_parts].
  Object _close() {
    final parts = _parts, start = _open >> 1;
    final Object result;
    if (_open & 1 == 0) {
      result = parts.sublist(start);
    } else {
      final map = <String, dynamic>{}, count = parts.length;
      if (map is HashedMap<String, dynamic>) map.reserve(count - start >> 1);
      for (var i = start; i < count; i += 2) {
        map[parts[i] as String] = parts[i + 1];
      }
      result = map;
    }
    _open = parts[start - 1] as int;
    parts.length = start - 1;
    return result;
  }

  /// Adds a name, which a colon follows.
  void _addName() {
    if (_next() != 0x22) _fail();
    _parts.add(_string());
    if (_next() != 0x3a) _fail();
    _at++;
  }

  /// The value that begins with [unit] and is neither a list nor a map.
  Object? _simple(int unit) => switch (unit) {
    0x22 => _string(),
    0x2d || >= 0x30 && <= 0x39 => _number(unit == 0x2d),
    0x74 => _word('true', true),
    0x66 => _word('false', false),
    0x6e => _word('null', null),
    _ => _fail(),
  };

  /// Reads [word], which has at most eight units of ASCII.
  Object? _word(String word, Object? value) {
    final text = _text, start = _at, count = word.length;
    if (isNarrow(text) && start + 8 <= _end) {
      final others = textWordAt(text, start) ^ textWordAt(word, 0);
      if (others << 64 - 8 * count == 0) {
        _at = start + count;
        return value;
      }
    }
    rare();
    for (var i = 0; i < count; i++) {
      if (!_accepts(narrowUnitAt(word, i))) _fail();
    }
    return value;
  }

  /// Most texts have no escape. Their words go into a new one as they are, but
  /// for what follows in the last.
  String _string() {
    final text = _text, start = ++_at;
    if (isNarrow(text)) {
      for (var at = start; at + 8 <= _end; at += 8) {
        final word = textWordAt(text, at), marks = _specialMarks(word);
        if (marks == 0) continue;
        final bits = trailingZeros(marks) & 56;
        if (word >>> bits & 0xff != 0x22) break;
        final count = at - start + (bits >> 3);
        _at = start + count + 1;
        final units = NarrowText(count);
        for (var i = 0; i + 8 <= count; i += 8) {
          units.setWord(i, textWordAt(text, start + i));
        }
        if (bits != 0) units.setWord(at - start, word & ~(-1 << bits));
        return units.finish();
      }
    }
    rare();
    return _escapedString(start);
  }

  String _escapedString(int start) {
    StringBuffer? before;
    while (true) {
      _at = _plainEnd(_text, start, _end);
      final part = _text.substring(start, _at);
      final unit = _at < _end ? _unitAt(_text, _at) : -1;
      if (unit != 0x22 && unit != 0x5c) _fail();
      _at++;
      if (unit == 0x22) {
        return before == null ? part : (before..write(part)).toString();
      }
      before = (before ?? StringBuffer())
        ..write(part)
        ..writeCharCode(_escaped());
      start = _at;
    }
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

  num _number(bool isNegative) {
    final start = _at, first = isNegative ? start + 1 : start;
    // The digits as an int, which wraps beyond 64 bits, how many there are after
    // zeros, and where those after the point begin.
    var digits = 0, count = 0, point = -1, at = first, unit = -1;
    final text = _text, end = _end;
    for (; ; at++) {
      unit = at == end
          ? -1
          : isNarrow(text)
          ? narrowUnitAt(text, at)
          : wideUnitAt(text, at);
      final digit = unit - 0x30;
      if (isIndex(digit, 10)) {
        digits = 10 * digits + digit;
        if (digits != 0) count++;
      } else if (unit == 0x2e && point < 0 && at > first) {
        point = at + 1;
      } else {
        break;
      }
    }
    if ((point < 0 ? at : point - 1) > first + 1 &&
        _unitAt(text, first) == 0x30) {
      _at = first + 1;
      _fail();
    }
    _at = at;
    if (at == first || at == point) _fail();
    var isInt = point < 0, power = isInt ? 0 : point - at;
    if (unit | 0x20 == 0x65) {
      _at++;
      isInt = false;
      power += _exponent();
    }
    final value = isNegative ? -digits : digits;
    if (isInt) {
      if (count == 0) return isNegative ? -0.0 : 0;
      // Fewer than 20 digits are below 2^64, so that an int has their sign. The
      // twentieth is not counted if the digits wrap to zero with it.
      if (count < 20 && (isNegative ? value < 0 : value > 0)) return value;
    } else if (count <= 18 &&
        digits <= 1 << 53 &&
        digits > 0 &&
        power.abs() <= 22) {
      // Both numbers are exact, so that the result is rounded once.
      return power < 0 ? value / _powers[-power] : value * _powers[power];
    }
    rare();
    return double.parse(text.substring(start, _at));
  }

  bool _accepts(int unit) {
    if (_at == _end || _unitAt(_text, _at) != unit) return false;
    _at++;
    return true;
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
