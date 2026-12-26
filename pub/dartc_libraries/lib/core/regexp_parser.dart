part of 'core.dart';

/// Reads the grammar of patterns in ECMAScript. A pattern that is not Unicode
/// has the one of annex B, where a character that begins nothing stands for
/// itself.
final class _RegExpParser(final String _source, RegExp flags) {
  final int _end = _source.length;
  final bool _isUnicode = flags.isUnicode;
  int _at = 0;

  /// The flags of [_modifiers] that are on here, a bit for each. A group can
  /// change them for what it holds.
  int _modes =
      (flags.isCaseSensitive ? 0 : _ignoresCase) |
      (flags.isMultiLine ? _isMultiLine : 0) |
      (flags.isDotAll ? _isDotAll : 0);

  /// The groups that began so far.
  int _begun = 0;

  /// All groups of the pattern, since a reference can come before its group.
  late final int groupCount;
  bool get _hasNames => _names != null;

  /// The groups with each name, of which no two match together.
  Map<String, List<int>>? _names;
  Map<String, List<int>> get groupNames => _names ?? const {};

  /// The names of the groups that can match together with one that begins here.
  final _taken = <String>[];
  final _named = <_Reference>[];

  _Term parse() {
    _countGroups();
    final term = _disjunction();
    if (_at < _end) _fail('No group ends here');
    for (final reference in _named) {
      reference.groups =
          groupNames[reference.name] ?? _fail('No group ${reference.name}');
    }
    return term;
  }

  Never _fail(String message, [int? at]) =>
      throw FormatException(message, _source, at ?? _at);

  void _countGroups() {
    var count = 0, inClass = false;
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
          if (isNamed) _names ??= {};
          if (isNamed || !_source.startsWith('?', i + 1)) count++;
      }
    }
    groupCount = count;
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
    final start = _taken.length, others = <String>[];
    final options = [_alternative()];
    while (_accept('|')) {
      others.addAll(_taken.skip(start));
      _taken.length = start;
      options.add(_alternative());
    }
    _taken.addAll(others);
    if (options.length == 1) return options.single;
    // All matching branches consume the same character and leave no captures.
    final bounds = <int>[];
    for (final option in options) {
      if (option is! _SetTerm) return _Choice(options);
      bounds.addAll(option.bounds);
    }
    return _SetTerm(_unionOf(bounds));
  }

  _Term _alternative() {
    final terms = <_Term>[];
    while (_at < _end && _unit != 0x7c && _unit != 0x29) {
      terms.add(_term());
    }
    return terms.length == 1 ? terms.single : _Sequence(terms);
  }

  _Term _term() {
    final groups = _begun, isMultiLine = _modes & _isMultiLine != 0;
    if (_accept('^')) {
      return _Assertion(isMultiLine ? _Code.lineStart : _Code.start);
    }
    if (_accept(r'$')) {
      return _Assertion(isMultiLine ? _Code.lineEnd : _Code.end);
    }
    if (_accept(r'\b')) return _Assertion(_Code.word, _words);
    if (_accept(r'\B')) return _Assertion(_Code.notWord, _words);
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
          _complementOf(_modes & _isDotAll != 0 ? const [] : _lineEndBounds),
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

  _Term _one(int code) => _SetTerm(_matched([code, code + 1]));

  /// All characters that match one of [bounds].
  List<int> _matched(List<int> bounds) =>
      _modes & _ignoresCase == 0 ? bounds : _withoutCase(bounds, _isUnicode);

  /// The bounds of `\w`.
  List<int> get _words => _modes & _ignoresCase != 0 && _isUnicode
      ? _wordBoundsWithoutCase
      : _wordBounds;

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
    if (_accept('?=')) {
      term = _Look(_disjunction(), true, false);
    } else if (_accept('?!')) {
      term = _Look(_disjunction(), true, true);
    } else if (_accept('?<=')) {
      term = _Look(_disjunction(), false, false);
    } else if (_accept('?<!')) {
      term = _Look(_disjunction(), false, true);
    } else if (_unit == 0x3f && !_source.startsWith('<', _at + 1)) {
      _at++;
      final before = _modes;
      if (!_accept(':')) {
        final added = _modifiers();
        final removed = _accept('-') ? _modifiers() : 0;
        if (added | removed == 0 || added & removed != 0 || !_accept(':')) {
          _fail('Not a group');
        }
        _modes = (before | added) & ~removed;
      }
      // A group can repeat even if it holds a single lookaround.
      final body = _disjunction();
      term = body is _Look ? _Sequence([body]) : body;
      _modes = before;
    } else {
      final index = ++_begun;
      if (_accept('?<')) {
        final name = _name();
        if (_taken.contains(name)) _fail('Two groups are named $name');
        _taken.add(name);
        (_names![name] ??= []).add(index);
      }
      term = _GroupTerm(index, _disjunction());
    }
    if (!_accept(')')) _fail('A group without its end', start);
    return term;
  }

  static const _ignoresCase = 1;
  static const _isMultiLine = 2;
  static const _isDotAll = 4;

  /// The flags that a group begins with.
  int _modifiers() {
    var result = 0;
    while (true) {
      final flag = switch (_unit) {
        0x69 => _ignoresCase,
        0x6d => _isMultiLine,
        0x73 => _isDotAll,
        _ => 0,
      };
      if (flag == 0) return result;
      if (result & flag != 0) _fail('A flag twice');
      result |= flag;
      _at++;
    }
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
