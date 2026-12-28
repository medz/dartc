/// Reads the YAML of packages.
library;

/// The value of the top-level [key] of the YAML mapping in [text], or [other]
/// if it has none: a `Map<String, Object?>`, a `List<Object?>`, a [String], a
/// [num], a [bool] or null, by YAML's core schema.
///
/// This reads what a `pubspec.yaml` or a lock file uses: mappings and
/// sequences, in lines or in brackets, and every style of scalar. It passes
/// over the values of other keys unread. Throws a [FormatException] at anything
/// else, such as an anchor or a tag, rather than give another value for it.
/// [YAML 1.2.2](https://yaml.org/spec/1.2.2/)
Object? valueInYaml(String text, String key, [Object? other]) =>
    _Reader(text)._valueOf(key, other);

final class _Reader(final String _text) {
  var _at = 0;

  static final _breaks = RegExp(r'\r\n?|\n');
  static final _marker = RegExp(r'(?:---|\.\.\.)(?=[ \t\r\n]|$)');
  static final _blockScalar = RegExp(
    r'[|>](?:([1-9])?([+-])?|([+-])([1-9]))[ \t]*(?:(?<=[ \t])#.*)?$',
    multiLine: true,
  );

  Never _fail(String message, [int? at]) =>
      throw FormatException(message, _text, at ?? _at);

  /// The code unit at [at], or 0 after the end.
  int _unit([int? at]) {
    at ??= _at;
    return at < _text.length ? _text.codeUnitAt(at) : 0;
  }

  bool _isBreak(int unit) => unit == 0x0a || unit == 0x0d;
  bool _isSpace(int unit) => unit == 0x20 || unit == 0x09;

  /// Whether a line, a word or the text ends at [at].
  bool _isBlank(int at) =>
      at >= _text.length || _isSpace(_unit(at)) || _isBreak(_unit(at));

  bool get _ended => _at >= _text.length;

  int get _column => _at - _lineStart(_at);

  int _lineStart(int at) {
    while (at > 0 && !_isBreak(_unit(at - 1))) {
      at--;
    }
    return at;
  }

  void _skipSpaces() {
    while (_isSpace(_unit())) {
      _at++;
    }
  }

  void _skipLine() {
    final end = _text.indexOf(_breaks, _at);
    _at = end < 0 ? _text.length : _breaks.matchAsPrefix(_text, end)!.end;
  }

  /// Goes on to what follows spaces, comments and line ends. Gives whether
  /// that starts a line.
  bool _skipBlanks() {
    var starts = _text.substring(_lineStart(_at), _at).trim().isEmpty;
    while (true) {
      final from = _at;
      _skipSpaces();
      if (_unit() == 0x23 && (starts || _at > from)) {
        _skipLine();
      } else if (_isBreak(_unit())) {
        _skipLine();
      } else {
        return starts;
      }
      starts = true;
    }
  }

  /// Goes on to the content of the next line in lines that nest by their
  /// indentation. Gives its column, or -1 where the document ends.
  int _nextLine() {
    if (!_skipBlanks() && !_ended) _fail('Expected the end of the line');
    if (_ended || _marker.matchAsPrefix(_text, _at) != null && _column == 0) {
      return -1;
    }
    final start = _lineStart(_at);
    if (_text.substring(start, _at).contains('\t')) {
      _fail('Expected spaces to indent a line, not a tab');
    }
    return _at - start;
  }

  Object? _valueOf(String key, Object? other) {
    if (_text.startsWith('\u{feff}')) _at++;
    var column = _nextLine();
    if (column < 0 && _text.startsWith('---', _at)) {
      _at += 3;
      column = _nextLine();
    }
    if (column < 0) return other;
    if (_unit() == 0x7b) {
      final all = _collection() as Map<String, Object?>;
      if (_nextLine() >= 0) _fail('Expected the end of the document');
      return all.containsKey(key) ? all[key] : other;
    }
    final indent = column;
    var value = other, found = false;
    while (column >= 0) {
      if (column != indent) _fail('Expected the same indentation as above');
      final start = _at;
      if (_key() != key) {
        _skipEntry(indent);
      } else if (found) {
        _fail('Expected the key "$key" only once', start);
      } else {
        found = true;
        value = _node(indent, afterKey: true);
      }
      column = _nextLine();
    }
    _skipDocumentEnd();
    return value;
  }

  void _skipDocumentEnd() {
    if (_ended) return;
    if (_text.startsWith('...', _at)) {
      _at += 3;
      if (_nextLine() < 0 && _ended) return;
    }
    _fail('Expected only one document');
  }

  /// Passes over the lines that belong to the entry of a mapping at [indent].
  void _skipEntry(int indent) {
    for (_skipLine(); !_ended; _skipLine()) {
      final start = _at;
      while (_unit() == 0x20) {
        _at++;
      }
      final belongs =
          _isBlank(_at) ||
          _at - start > indent ||
          _unit() == 0x23 ||
          _isDash ||
          _unit() == 0x5d ||
          _unit() == 0x7d;
      if (!belongs) {
        _at = start;
        return;
      }
    }
  }

  /// Whether an entry of a sequence starts here.
  bool get _isDash => _unit() == 0x2d && _isBlank(_at + 1);

  /// Reads a key and its colon, or gives null and stays if there is none.
  String? _maybeKey() {
    final start = _at;
    final quote = _unit();
    String? key;
    if (quote == 0x22 || quote == 0x27) {
      key = _quoted();
      if (_text.substring(start, _at).contains(_breaks)) key = null;
    } else if (!_isDash && _startsPlain) {
      key = _plainOnLine(inBrackets: false);
    }
    _skipSpaces();
    if (key != null && _unit() == 0x3a && _isBlank(_at + 1)) {
      _at++;
      return key;
    }
    _at = start;
    return null;
  }

  String _key() => _maybeKey() ?? _fail('Expected a key and a colon');

  /// Reads the value of an entry of a mapping or a sequence whose own column
  /// is [above]. The dashes of a sequence can be in the column of its key.
  Object? _node(int above, {required bool afterKey}) {
    final from = _at;
    _skipSpaces();
    final block = _unit() == 0x7c || _unit() == 0x3e;
    if (block) return _block(above);
    _at = from;
    final starts = _skipBlanks();
    if (_ended) return null;
    final column = starts ? _nextLine() : _column;
    if (column < above || column == above && !(afterKey && _isDash)) {
      return null;
    }
    if (starts || !afterKey) {
      if (_isDash) return _sequence(column);
      final start = _at;
      if (_maybeKey() != null) {
        _at = start;
        return _mapping(column);
      }
    }
    return switch (_unit()) {
      0x22 || 0x27 => _quoted(),
      0x5b || 0x7b => _collection(),
      _ => _plain(above),
    };
  }

  Map<String, Object?> _mapping(int column) {
    final entries = <String, Object?>{};
    var next = column;
    while (next == column) {
      final start = _at;
      _put(entries, _key(), start, () => _node(column, afterKey: true));
      next = _nextLine();
    }
    if (next > column) _fail('Expected the same indentation as above');
    return entries;
  }

  void _put(
    Map<String, Object?> entries,
    String key,
    int at,
    Object? Function() value,
  ) {
    if (entries.containsKey(key)) {
      _fail('Expected the key "$key" only once', at);
    }
    entries[key] = value();
  }

  List<Object?> _sequence(int column) {
    final items = <Object?>[];
    var next = column;
    while (next == column && _isDash) {
      _at++;
      items.add(_node(column, afterKey: false));
      next = _nextLine();
    }
    if (next > column) _fail('Expected the same indentation as above');
    return items;
  }

  /// Reads a mapping or a sequence in brackets.
  Object _collection() {
    final start = _at;
    final isMapping = _unit() == 0x7b;
    final close = isMapping ? 0x7d : 0x5d;
    final entries = <String, Object?>{};
    final items = <Object?>[];
    _at++;
    while (true) {
      _skipBlanks();
      if (_ended) _fail('Expected a closing bracket', start);
      if (_unit() == close) break;
      final at = _at;
      final quoted = _unit() == 0x22 || _unit() == 0x27;
      final item = _inBrackets();
      _skipBlanks();
      final hasValue =
          _unit() == 0x3a && (quoted || _endsPlain(_at + 1, inBrackets: true));
      if (!isMapping) {
        if (hasValue) _fail('Expected no key in a sequence in brackets');
        items.add(item);
      } else {
        if (item is Map || item is List) _fail('Expected a scalar as key', at);
        final key = quoted ? item as String : _text.substring(at, _at).trim();
        if (key.contains(_breaks)) _fail('Expected a key on one line', at);
        _put(entries, key, at, () {
          if (!hasValue) return null;
          _at++;
          _skipBlanks();
          return _unit() == 0x2c || _unit() == close ? null : _inBrackets();
        });
        _skipBlanks();
      }
      if (_unit() == 0x2c) {
        _at++;
      } else if (_unit() != close) {
        _fail('Expected a comma or a closing bracket');
      }
    }
    _at++;
    return isMapping ? entries : items;
  }

  Object? _inBrackets() => switch (_unit()) {
    0x22 || 0x27 => _quoted(),
    0x5b || 0x7b => _collection(),
    _ => _plain(-1, inBrackets: true),
  };

  /// Whether a plain scalar can start here.
  bool get _startsPlain =>
      switch (_text.substring(_at, _ended ? _at : _at + 1)) {
        '' => false,
        '-' || '?' || ':' => !_isBlank(_at + 1),
        final first => !',[]{}#&*!|>\'"%@`'.contains(first),
      };

  /// Whether what is at [at] ends a plain scalar if a colon is before it.
  bool _endsPlain(int at, {required bool inBrackets}) =>
      _isBlank(at) || inBrackets && ',[]{}'.contains(_text[at]);

  /// Reads the part of a plain scalar that is on this line.
  String _plainOnLine({required bool inBrackets}) {
    final start = _at;
    var end = start;
    for (; !_ended && !_isBreak(_unit()); _at++) {
      final unit = _unit();
      if (unit == 0x3a && _endsPlain(_at + 1, inBrackets: inBrackets)) break;
      if (unit == 0x23 && _at > start && _isSpace(_unit(_at - 1))) break;
      if (inBrackets && ',[]{}'.contains(_text[_at])) break;
      if (!_isSpace(unit)) end = _at + 1;
    }
    _at = end;
    return _text.substring(start, end);
  }

  /// Reads a plain scalar, whose further lines are indented more than [above].
  Object? _plain(int above, {bool inBrackets = false}) {
    if (!_startsPlain) {
      _fail(switch (_unit()) {
        0x26 || 0x2a => 'Not supported yet: anchors and aliases',
        0x21 => 'Not supported yet: tags',
        0x3f => 'Not supported yet: keys that a question mark starts',
        _ => 'Expected a value',
      });
    }
    final start = _at;
    final lines = StringBuffer(_plainOnLine(inBrackets: inBrackets));
    var single = true;
    while (true) {
      final end = _at;
      final empty = _foldedLines();
      final goesOn =
          empty != null &&
          !_ended &&
          _column > above &&
          !(_column == 0 && _marker.matchAsPrefix(_text, _at) != null) &&
          _unit() != 0x23 &&
          !(inBrackets && ',[]{}:'.contains(_text[_at]));
      if (!goesOn) {
        _at = end;
        break;
      }
      single = false;
      lines
        ..write(empty)
        ..write(_plainOnLine(inBrackets: inBrackets));
    }
    return single ? _resolve('$lines', start) : '$lines';
  }

  /// Goes over the end of this line and empty lines, and gives what they
  /// are in a scalar: a space, or the empty lines. Gives null if the line goes
  /// on.
  String? _foldedLines() {
    _skipSpaces();
    if (!_isBreak(_unit())) return null;
    var breaks = 0;
    while (_isBreak(_unit())) {
      _skipLine();
      _skipSpaces();
      breaks++;
    }
    return breaks == 1 ? ' ' : '\n' * (breaks - 1);
  }

  static final _integer = RegExp(r'[-+]?[0-9]+$');
  static final _radix = RegExp(r'0(?:o[0-7]+|x[0-9a-fA-F]+)$');
  static final _float = RegExp(
    r'[-+]?(?:\.[0-9]+|[0-9]+(?:\.[0-9]*)?)(?:[eE][-+]?[0-9]+)?$',
  );
  static final _notFinite = RegExp(
    r'(?:[-+]?\.(?:inf|Inf|INF)|\.(?:nan|NaN|NAN))$',
  );

  /// The value of a plain scalar by the core schema, chapter 10.3.2.
  Object? _resolve(String text, int at) {
    switch (text) {
      case '~' || 'null' || 'Null' || 'NULL':
        return null;
      case 'true' || 'True' || 'TRUE':
        return true;
      case 'false' || 'False' || 'FALSE':
        return false;
    }
    if (_integer.matchAsPrefix(text) != null) {
      return int.tryParse(text) ?? _fail('Expected a smaller number', at);
    }
    if (_radix.matchAsPrefix(text) != null) {
      return int.tryParse(text.substring(2), radix: text[1] == 'x' ? 16 : 8) ??
          _fail('Expected a smaller number', at);
    }
    if (_float.matchAsPrefix(text) != null) {
      final value = double.parse(text);
      if (value.isFinite) return value;
      _fail('Expected a smaller number', at);
    }
    if (_notFinite.matchAsPrefix(text) != null) {
      _fail('Expected a finite number', at);
    }
    return text;
  }

  String _quoted() {
    final start = _at;
    final quote = _unit();
    final out = StringBuffer();
    _at++;
    while (true) {
      if (_ended) _fail('Expected a closing quotation mark', start);
      final unit = _unit();
      if (unit == quote) {
        _at++;
        if (quote == 0x22 || _unit() != quote) return '$out';
        out.write("'");
        _at++;
      } else if (unit == 0x5c && quote == 0x22) {
        _at++;
        _escape(out);
      } else if (_isSpace(unit) || _isBreak(unit)) {
        final from = _at;
        out.write(_foldedLines() ?? _text.substring(from, _at));
        if (_column == 0 && _marker.matchAsPrefix(_text, _at) != null) {
          _fail('Expected a closing quotation mark', start);
        }
      } else {
        out.writeCharCode(unit);
        _at++;
      }
    }
  }

  static const _escapes = {
    '0': '\u0000', 'a': '\u0007', 'b': '\b', 't': '\t', '\t': '\t', //
    'n': '\n', 'v': '\v', 'f': '\f', 'r': '\r', 'e': '\u001b', ' ': ' ',
    '"': '"', '/': '/', r'\': r'\', 'N': '\u0085', '_': '\u00a0',
    'L': '\u2028', 'P': '\u2029',
  };
  static final _hexadecimal = RegExp(
    'x([0-9a-fA-F]{2})|u([0-9a-fA-F]{4})|U([0-9a-fA-F]{8})',
  );

  /// Writes what the escape after a backslash means.
  void _escape(StringBuffer out) {
    if (_isBreak(_unit())) {
      // The line goes on in the next, without a space for its end.
      while (true) {
        _skipLine();
        _skipSpaces();
        if (!_isBreak(_unit())) return;
        out.write('\n');
      }
    }
    if (_hexadecimal.matchAsPrefix(_text, _at) case final match?) {
      final code = int.parse(match[0]!.substring(1), radix: 16);
      if (code > 0x10ffff) _fail('Expected a Unicode character');
      out.writeCharCode(code);
      _at = match.end;
      return;
    }
    final escape = _ended ? null : _escapes[_text[_at]];
    if (escape == null) _fail('Expected an escape sequence');
    out.write(escape);
    _at++;
  }

  /// Reads a scalar whose lines are as they are, or folded, in an entry whose
  /// column is [above]. Chapter 8.1.
  String _block(int above) {
    final header = _blockScalar.matchAsPrefix(_text, _at);
    if (header == null) _fail('Expected a block scalar');
    final folded = _unit() == 0x3e;
    final chomping = header[2] ?? header[3];
    var indent = switch (header[1] ?? header[4]) {
      final digit? => above + int.parse(digit),
      null => null,
    };
    _at = header.end;
    if (!_ended) _skipLine();
    final lines = <String>[];
    var longest = 0;
    while (!_ended) {
      final start = _at;
      while (_unit() == 0x20 && (indent == null || _at - start < indent)) {
        _at++;
      }
      final spaces = _at - start;
      if (_isBreak(_unit()) || _ended) {
        if (indent == null && spaces > longest) longest = spaces;
        if (_ended) break;
        lines.add('');
        _skipLine();
        continue;
      }
      if (spaces <= above || spaces < (indent ?? 0)) {
        _at = start;
        break;
      }
      if (spaces < longest) _fail('Expected no more spaces above', start);
      indent ??= spaces;
      final from = _at;
      _skipLine();
      lines.add(_text.substring(from, _at).replaceFirst(_breaks, ''));
    }
    final end = lines.lastIndexWhere((line) => line.isNotEmpty) + 1;
    final out = StringBuffer();
    if (folded) {
      _fold(lines.sublist(0, end), out);
    } else {
      out.write(lines.take(end).join('\n'));
    }
    final last = switch (chomping) {
      '-' => 0,
      '+' => lines.length - end + (end > 0 ? 1 : 0),
      _ => end > 0 ? 1 : 0,
    };
    return '$out${'\n' * last}';
  }

  /// Joins [lines] with spaces, where neither of two starts with one.
  void _fold(List<String> lines, StringBuffer out) {
    var breaks = 0;
    // Before the first line, every end of a line counts.
    var before = false, any = false;
    for (final line in lines) {
      if (line.isEmpty) {
        breaks++;
        continue;
      }
      final spaced = _isSpace(line.codeUnitAt(0));
      if (any && (before || spaced)) breaks++;
      if (any && breaks == 0) out.write(' ');
      out
        ..write('\n' * breaks)
        ..write(line);
      (breaks, before, any) = (0, spaced, true);
    }
  }
}
