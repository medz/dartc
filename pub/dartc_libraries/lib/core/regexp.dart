part of 'core.dart';

/// A pattern with the syntax and the meaning of the regular expressions of
/// ECMAScript, with what its annex B adds for patterns without [isUnicode].
abstract interface class RegExp implements Pattern {
  /// Throws a [FormatException] if [source] is not in the syntax.
  factory RegExp(
    String source, {
    bool multiLine = false,
    bool caseSensitive = true,
    bool unicode = false,
    bool dotAll = false,
  }) => _RegExp(source, multiLine, caseSensitive, unicode, dotAll);

  /// A pattern for exactly [text].
  static String escape(String text) {
    StringBuffer? result;
    var written = 0;
    for (var i = 0; i < text.length; i++) {
      if (!_isSyntax(text.codeUnitAt(i))) continue;
      (result ??= StringBuffer())
        ..write(text.substring(written, i))
        ..writeCharCode(0x5c);
      written = i;
    }
    if (result == null) return text;
    return (result..write(text.substring(written))).toString();
  }

  RegExpMatch? firstMatch(String input);
  Iterable<RegExpMatch> allMatches(String input, [int start = 0]);
  bool hasMatch(String input);
  String? stringMatch(String input);
  String get pattern;
  bool get isMultiLine;
  bool get isCaseSensitive;
  bool get isUnicode;
  bool get isDotAll;
}

abstract interface class RegExpMatch implements Match {
  String? namedGroup(String name);
  Iterable<String> get groupNames;
  RegExp get pattern;
}

/// Whether [unit] is one of `^$\.*+?()[]{}|`.
bool _isSyntax(int unit) => switch (unit) {
  0x24 || >= 0x28 && <= 0x2b || 0x2e || 0x3f || 0x5e => true,
  >= 0x5b && <= 0x5d || >= 0x7b && <= 0x7d => true,
  _ => false,
};

final class _RegExp(
  @override final String pattern,
  @override final bool isMultiLine,
  @override final bool isCaseSensitive,
  @override final bool isUnicode,
  @override final bool isDotAll,
) implements RegExp {
  /// It keeps its memory from one match to the next.
  late final _RegExpMatcher _matcher;

  this {
    _matcher = _RegExpMatcher(_compile(this));
  }

  @override
  RegExpMatch? firstMatch(String input) => _search(input, 0);

  @override
  bool hasMatch(String input) => _matcher.search(input, 0);

  @override
  String? stringMatch(String input) {
    final matcher = _matcher;
    return matcher.search(input, 0)
        ? input.substring(matcher.boundOf(0), matcher.boundOf(1))
        : null;
  }

  @override
  Iterable<RegExpMatch> allMatches(String input, [int start = 0]) {
    RangeError.checkValueInInterval(start, 0, input.length, 'start');
    return _RegExpMatches(this, input, start);
  }

  @override
  RegExpMatch? matchAsPrefix(String string, [int start = 0]) {
    RangeError.checkValueInInterval(start, 0, string.length, 'start');
    return _matcher.matchAt(string, start) ? _match(string) : null;
  }

  RegExpMatch? _search(String input, int start) =>
      _matcher.search(input, start) ? _match(input) : null;

  RegExpMatch _match(String input) =>
      _RegExpMatch(this, input, _matcher.copyBounds());

  @override
  String toString() {
    final flags = [
      if (!isCaseSensitive) 'i',
      if (isMultiLine) 'm',
      if (isDotAll) 's',
      if (isUnicode) 'u',
    ];
    return 'RegExp/$pattern/${flags.join()}';
  }
}

/// The patterns compiled last, so that making one of them again only makes a
/// matcher of its own. Each isolate has its own.
final _recent = Storage<_RegExpProgram?>(64);

/// Where the next pattern goes, over the oldest one.
var _oldest = 0;

/// The program of [regExp], which it shares with the last ones like it.
_RegExpProgram _compile(_RegExp regExp) {
  for (var i = 0; i < _recent.length; i++) {
    final program = _recent[i];
    if (program == null) break;
    if (program.pattern == regExp.pattern &&
        program.isMultiLine == regExp.isMultiLine &&
        program.isCaseSensitive == regExp.isCaseSensitive &&
        program.isUnicode == regExp.isUnicode &&
        program.isDotAll == regExp.isDotAll) {
      return program;
    }
  }
  final parser = _RegExpParser(regExp.pattern, regExp);
  final term = parser.parse();
  final compiler = _RegExpCompiler(regExp, parser.groupCount);
  final program = _recent[_oldest] = compiler.compile(term, parser.groupNames);
  _oldest = (_oldest + 1) & 63;
  return program;
}

final class _RegExpMatches(
  final _RegExp _pattern,
  final String _input,
  final int _start,
) extends Iterable<RegExpMatch> {
  @override
  Iterator<RegExpMatch> get iterator =>
      _RegExpIterator(_pattern, _input, _start);
}

final class _RegExpIterator(
  final _RegExp _pattern,
  final String _input,
  var int _next,
) implements Iterator<RegExpMatch> {
  RegExpMatch? _current;

  @override
  RegExpMatch get current => _current!;

  @override
  bool moveNext() {
    if (_next > _input.length) {
      _current = null;
      return false;
    }
    final match = _current = _pattern._search(_input, _next);
    if (match == null) {
      _next = _input.length + 1;
      return false;
    }
    _next = match.end;
    // The next match after an empty one begins at the next character.
    if (match.start == match.end) {
      _next += _pattern.isUnicode && _isPairAt(_input, _next) ? 2 : 1;
    }
    return true;
  }
}

/// Whether two units at [at] are one character.
bool _isPairAt(String text, int at) =>
    at >= 0 &&
    at + 1 < text.length &&
    !isNarrow(text) &&
    wideUnitAt(text, at) & 0xfc00 == 0xd800 &&
    wideUnitAt(text, at + 1) & 0xfc00 == 0xdc00;

final class _RegExpMatch(
  final _RegExp _pattern,
  @override final String input,

  /// The start and the end of each group, or -1 for one that did not match.
  final Storage<int> _bounds,
) implements RegExpMatch {
  @override
  RegExp get pattern => _pattern;

  @override
  int get start => _bounds[0];

  @override
  int get end => _bounds[1];

  @override
  int get groupCount => _bounds.length ~/ 2 - 1;

  @override
  String? group(int group) {
    RangeError.checkValueInInterval(group, 0, groupCount, 'group');
    final start = _bounds[2 * group], end = _bounds[2 * group + 1];
    return start < 0 || end < 0 ? null : input.substring(start, end);
  }

  @override
  String? operator [](int group) => this.group(group);

  @override
  List<String?> groups(List<int> groupIndices) => [
    for (final index in groupIndices) group(index),
  ];

  @override
  Iterable<String> get groupNames => _pattern._matcher._program.names.keys;

  @override
  String? namedGroup(String name) {
    final groups = _pattern._matcher._program.names[name];
    if (groups == null) {
      throw ArgumentError.value(name, 'name', 'Not a group name');
    }
    for (final index in groups) {
      if (group(index) case final text?) return text;
    }
    return null;
  }
}
