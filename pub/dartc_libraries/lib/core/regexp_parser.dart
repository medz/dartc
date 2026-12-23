part of 'core.dart';

/// Reads the grammar of patterns in ECMAScript. A pattern that is not Unicode
/// has the one of annex B, where a character that begins nothing stands for
/// itself.
final class _RegExpParser(final String _source, final RegExp _flags) {
  final int _end = _source.length;
  int _at = 0;

  /// The groups that began so far.
  int _begun = 0;

  /// All groups of the pattern, since a reference can come before its group.
  late final int groupCount;
  late final bool _hasNames;
  final groupNames = <String, int>{};
  final _named = <_Reference>[];

  bool get _isUnicode => _flags.isUnicode;

  _Term parse() {
    _countGroups();
    final term = _disjunction();
    if (_at < _end) _fail('No group ends here');
    for (final reference in _named) {
      reference.index =
          groupNames[reference.name] ?? _fail('No group ${reference.name}');
    }
    return term;
  }

  Never _fail(String message, [int? at]) =>
      throw FormatException(message, _source, at ?? _at);

  void _countGroups() {
    var count = 0, hasNames = false, inClass = false;
    for (var i = 0; i < _end; i++) {
      switch (_source.codeUnitAt(i)) {
        case 0x5c:
          i++;
        case 0x5b:
          inClass = true;
        case 0x5d:
          inClass = false;
        case 0x28 when !inClass:
          final isNamed =
              _source.startsWith('?<', i + 1) &&
              !_source.startsWith('=', i + 3) &&
              !_source.startsWith('!', i + 3);
          if (isNamed) hasNames = true;
          if (isNamed || !_source.startsWith('?', i + 1)) count++;
      }
    }
    groupCount = count;
    _hasNames = hasNames;
  }

  /// The unit here, or -1 at the end.
  int get _unit => _at < _end ? _source.codeUnitAt(_at) : -1;

  bool _accept(String text) {
    if (!_source.startsWith(text, _at)) return false;
    _at += text.length;
    return true;
  }

  /// Reads a character, which is a unit unless the pattern is Unicode.
  int _character() {
    if (_isUnicode && _isPairAt(_source, _at)) {
      _at += 2;
      return _pairCode(
        _source.codeUnitAt(_at - 2),
        _source.codeUnitAt(_at - 1),
      );
    }
    return _source.codeUnitAt(_at++);
  }

  _Term _disjunction() {
    final options = [_alternative()];
    while (_accept('|')) {
      options.add(_alternative());
    }
    return options.length == 1 ? options.single : _Choice(options);
  }

  _Term _alternative() {
    final terms = <_Term>[];
    while (_at < _end && _unit != 0x7c && _unit != 0x29) {
      terms.add(_term());
    }
    return terms.length == 1 ? terms.single : _Sequence(terms);
  }

  _Term _term() {
    final groups = _begun, isMultiLine = _flags.isMultiLine;
    if (_accept('^')) {
      return _Assertion(isMultiLine ? _Code.lineStart : _Code.start);
    }
    if (_accept(r'$')) {
      return _Assertion(isMultiLine ? _Code.lineEnd : _Code.end);
    }
    if (_accept(r'\b')) return _Assertion(_Code.word);
    if (_accept(r'\B')) return _Assertion(_Code.notWord);
    final term = _atom();
    final canRepeat = term is! _Look || term.isAhead && !_isUnicode;
    return canRepeat ? _quantified(term, groups) : term;
  }

  _Term _atom() {
    switch (_unit) {
      case 0x28:
        _at++;
        return _group();
      case 0x2e:
        _at++;
        return _SetTerm(
          _CharSet(_complementOf(_flags.isDotAll ? const [] : _lineEndBounds)),
        );
      case 0x5b:
        _at++;
        return _SetTerm(_class());
      case 0x5c:
        _at++;
        return _atomEscape();
      case 0x2a || 0x2b || 0x3f:
        _fail('Nothing to repeat');
      case 0x7b when _isUnicode || _bounds() != null:
        _fail('Nothing to repeat');
      case 0x5d || 0x7d when _isUnicode:
        _fail('A bracket without its start');
      default:
        return _one(_character());
    }
  }

  _Term _one(int code) => _SetTerm(_CharSet(_matched([code, code + 1])));

  /// All characters that match one of [bounds].
  List<int> _matched(List<int> bounds) =>
      _flags.isCaseSensitive ? bounds : _withoutCase(bounds, _isUnicode);

  _Term _quantified(_Term term, int groups) {
    final (min, max) = switch (_unit) {
      0x2a => (0, _unlimited),
      0x2b => (1, _unlimited),
      0x3f => (0, 1),
      0x7b => _bounds() ?? (-1, -1),
      _ => (-1, -1),
    };
    if (min < 0) {
      if (_unit == 0x7b && _isUnicode) _fail('Not a quantifier');
      return term;
    }
    if (_unit != 0x7b) {
      _at++;
    } else {
      _at = _source.indexOf('}', _at) + 1;
    }
    if (max < min) _fail('The limits of a quantifier are out of order');
    final isGreedy = !_accept('?');
    return _Repeat(term, min, max, isGreedy, groups + 1, _begun + 1);
  }

  /// The limits in the braces here, or null if they are no quantifier. Stays
  /// before them.
  (int, int)? _bounds() {
    final start = _at++;
    final min = _number();
    int? max = min;
    if (_accept(',')) max = _unit == 0x7d ? _unlimited : _number();
    final isWhole = min != null && max != null && _unit == 0x7d;
    _at = start;
    return isWhole ? (min, max) : null;
  }

  /// Decimal digits, of which too many mean that there is no limit.
  int? _number() {
    int? value;
    for (; _unit >= 0x30 && _unit <= 0x39; _at++) {
      final before = value ?? 0;
      value = before >= 1 << 53 ? _unlimited : 10 * before + _unit - 0x30;
    }
    return value;
  }

  _Term _group() {
    final start = _at - 1;
    final _Term term;
    if (_accept('?:')) {
      // A condition in a group can repeat.
      term = _Sequence([_disjunction()]);
    } else if (_accept('?=')) {
      term = _Look(_disjunction(), true, false);
    } else if (_accept('?!')) {
      term = _Look(_disjunction(), true, true);
    } else if (_accept('?<=')) {
      term = _Look(_disjunction(), false, false);
    } else if (_accept('?<!')) {
      term = _Look(_disjunction(), false, true);
    } else {
      final index = ++_begun;
      if (_accept('?<')) {
        final name = _name();
        if (groupNames.containsKey(name)) _fail('Two groups are named $name');
        groupNames[name] = index;
      } else if (_unit == 0x3f) {
        _fail('Not a group');
      }
      term = _GroupTerm(index, _disjunction());
    }
    if (!_accept(')')) _fail('A group without its end', start);
    return term;
  }

  /// The name of a group and the `>` after it.
  String _name() {
    final result = StringBuffer();
    while (!_accept('>')) {
      if (_at == _end) _fail('A group name without its end');
      final start = _at;
      var code = _isPairAt(_source, _at)
          ? _pairCode(_unit, _source.codeUnitAt(++_at))
          : _unit;
      _at++;
      if (code == 0x5c) code = _accept('u') ? _unicodeEscape(true) : -1;
      final isPart = result.isEmpty
          ? code == 0x24 || code == 0x5f || _hasProperty(code, 'ID_Start')
          : code == 0x24 ||
                code == 0x200c ||
                code == 0x200d ||
                _hasProperty(code, 'ID_Continue');
      if (!isPart) _fail('Not a character of a group name', start);
      result.writeCharCode(code);
    }
    if (result.isEmpty) _fail('An empty group name');
    return result.toString();
  }

  /// Whether the identifier property [name] has [code].
  static bool _hasProperty(int code, String name) {
    if (code < 0x80) {
      return code >= 0 &&
          _isInBounds(_wordBounds, code) &&
          (name == 'ID_Continue' || !_isInBounds(_digitBounds, code));
    }
    return _isInBounds(_propertyBounds(name)!, code);
  }
}

int _pairCode(int high, int low) =>
    0x10000 + ((high & 0x3ff) << 10 | low & 0x3ff);
