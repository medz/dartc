part of 'core.dart';

/// What follows a backslash, and classes in brackets.
extension on _RegExpParser {
  _Term _atomEscape() {
    if (_escapedSet() case final bounds?) {
      return _SetTerm(_CharSet(_matched(bounds)));
    }
    if (_unit >= 0x31 && _unit <= 0x39) {
      final start = _at, index = _number()!;
      if (index <= groupCount) return _Reference(null, index);
      if (_isUnicode) _fail('No group $index', start);
      _at = start;
    }
    if ((_isUnicode || _hasNames) && _accept('k')) {
      if (!_accept('<')) _fail('No name of a group');
      final reference = _Reference(_name(), 0);
      _named.add(reference);
      return reference;
    }
    return _one(_escapedCharacter(false));
  }

  /// The bounds of a set such as `\d`, or null if the escape is another one.
  List<int>? _escapedSet() {
    final unit = _unit;
    final isWithoutCase = !_flags.isCaseSensitive && _isUnicode;
    final words = isWithoutCase ? _wordBoundsWithoutCase : _wordBounds;
    final List<int>? bounds = switch (unit) {
      0x64 => _digitBounds,
      0x44 => _complementOf(_digitBounds),
      0x73 => _spaceBounds,
      0x53 => _complementOf(_spaceBounds),
      0x77 => words,
      0x57 => _complementOf(words),
      _ => null,
    };
    if (bounds != null) {
      _at++;
      return bounds;
    }
    if (!_isUnicode || unit != 0x70 && unit != 0x50) return null;
    _at++;
    final end = _source.indexOf('}', _at);
    if (!_accept('{') || end < 0) _fail('No property in braces');
    final found = _propertyBounds(_source.substring(_at, end));
    if (found == null) _fail('Not a property');
    _at = end + 1;
    return unit == 0x50 ? _complementOf(found) : found;
  }

  int _escapedCharacter(bool inClass) {
    if (_at == _end) _fail('Nothing after the backslash');
    final unit = _unit;
    switch (unit) {
      case 0x62 when inClass:
        _at++;
        return 0x8;
      case 0x66:
        _at++;
        return 0xc;
      case 0x6e:
        _at++;
        return 0xa;
      case 0x72:
        _at++;
        return 0xd;
      case 0x74:
        _at++;
        return 0x9;
      case 0x76:
        _at++;
        return 0xb;
      case >= 0x30 && <= 0x37:
        return _octalEscape();
      case 0x63:
        return _controlEscape(inClass);
      case 0x78:
        _at++;
        final code = _hexadecimal(2);
        if (code >= 0) return code;
      case 0x75:
        _at++;
        final code = _unicodeEscape(_isUnicode);
        if (code >= 0) return code;
      case 0x6b when _hasNames && !_isUnicode:
        _fail('A name is only outside of a class');
      default:
        final canEscape =
            !_isUnicode ||
            _isSyntax(unit) ||
            unit == 0x2f ||
            unit == 0x2d && inClass;
        if (!canEscape) _fail('Nothing to escape');
        return _character();
    }
    if (_isUnicode) _fail('Not an escape');
    return unit;
  }

  /// Up to three digits below 0x100. Only zero is Unicode.
  int _octalEscape() {
    final start = _at;
    var code = 0;
    while (_at < start + 3 &&
        _unit >= 0x30 &&
        _unit <= 0x37 &&
        8 * code + _unit - 0x30 < 0x100) {
      code = 8 * code + _unit - 0x30;
      _at++;
    }
    final isZero =
        _at == start + 1 && code == 0 && !_isInBounds(_digitBounds, _unit);
    if (_isUnicode && !isZero) _fail('Not an escape', start);
    return code;
  }

  /// `\c` and a letter. Otherwise the backslash stands for itself.
  int _controlEscape(bool inClass) {
    final next = _at + 1 < _end ? _source.codeUnitAt(_at + 1) : 0;
    final letter = (next | 0x20) - 0x61;
    final isLetter = letter >= 0 && letter < 26;
    if (isLetter || inClass && !_isUnicode && _isInBounds(_wordBounds, next)) {
      _at += 2;
      return next & 0x1f;
    }
    if (_isUnicode) _fail('Not a control character');
    return 0x5c;
  }

  /// [count] hexadecimal digits, or -1 and no move if they are not here.
  int _hexadecimal(int count) {
    if (_at + count > _end) return -1;
    var code = 0;
    for (var i = 0; i < count; i++) {
      final digit = _digitValue(_source.codeUnitAt(_at + i));
      if (digit > 15) return -1;
      code = code << 4 | digit;
    }
    _at += count;
    return code;
  }

  /// What follows `\u`, or -1. Only [isWhole] knows braces and pairs.
  int _unicodeEscape(bool isWhole) {
    if (isWhole && _accept('{')) {
      var code = -1;
      while (_at < _end && _digitValue(_unit) < 16) {
        code = (code < 0 ? 0 : code << 4) | _digitValue(_unit);
        if (code >= _allCharacters) _fail('Not a character');
        _at++;
      }
      return _accept('}') ? code : -1;
    }
    final code = _hexadecimal(4);
    if (!isWhole || code & ~0x3ff != 0xd800) return code;
    final start = _at;
    final low = _accept(r'\u') ? _hexadecimal(4) : -1;
    if (low & ~0x3ff == 0xdc00) return _pairCode(code, low);
    _at = start;
    return code;
  }

  /// A class after its bracket.
  _CharSet _class() {
    final start = _at - 1, isNegative = _accept('^');
    final ranges = <int>[];
    while (!_accept(']')) {
      if (_at == _end) _fail('A class without its end', start);
      final from = _at;
      final (first, isOne) = _classAtom();
      if (_unit != 0x2d || _source.startsWith(']', _at + 1)) {
        ranges.addAll(first);
        continue;
      }
      _at++;
      if (_at == _end) _fail('A class without its end', start);
      final (last, endsWithOne) = _classAtom();
      if (isOne && endsWithOne) {
        if (first[0] > last[0]) _fail('A range is out of order', from);
        ranges
          ..add(first[0])
          ..add(last[1]);
      } else {
        if (_isUnicode) _fail('A range from or to a set', from);
        ranges
          ..addAll(first)
          ..addAll(last)
          ..addAll(const [0x2d, 0x2e]);
      }
    }
    final bounds = _matched(_unionOf(ranges));
    return _CharSet(isNegative ? _complementOf(bounds) : bounds);
  }

  /// The bounds of a character or of an escaped set, and whether it is one
  /// character.
  (List<int>, bool) _classAtom() {
    if (!_accept(r'\')) {
      final code = _character();
      return ([code, code + 1], true);
    }
    if (_escapedSet() case final bounds?) return (bounds, false);
    final code = _escapedCharacter(true);
    return ([code, code + 1], true);
  }
}
