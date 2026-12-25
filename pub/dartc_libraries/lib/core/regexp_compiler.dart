part of 'core.dart';

/// The operations of a compiled pattern. Each is followed by its operands. A
/// register holds a place in the text or a count, and the first ones the start
/// and the end of each group.
abstract final class _Code {
  static const match = 0;

  /// The unit or the set that the text has next, or before.
  static const unit = 1;
  static const set = 2;
  static const unitBefore = 3;
  static const setBefore = 4;
  static const jump = 5;

  /// Two ways to go on: here and at the operand. The first tries here first.
  static const split = 6;
  static const splitLast = 7;

  /// The register gets the place.
  static const save = 8;

  /// The registers from one to another get -1.
  static const clear = 9;

  /// A set, at least and at most how many characters of it follow, and the unit
  /// after them or -1 if it is not known.
  static const longest = 10;
  static const shortest = 11;

  /// A register for the count, the limits of it, the end of the loop and
  /// whether it is greedy.
  static const count = 12;
  static const loop = 13;

  /// The registers of the count and of the place, and the lower limit.
  static const endLoop = 14;

  /// Fails at the place in the register.
  static const moved = 15;

  /// The first of two registers for how to go back, and for a negative
  /// condition where to go on if it does not match.
  static const look = 16;
  static const endLook = 17;
  static const lookNot = 18;
  static const endLookNot = 19;

  /// The text of a group, and whether it ignores case.
  static const reference = 20;
  static const referenceBefore = 21;

  static const start = 22;
  static const end = 23;
  static const lineStart = 24;
  static const lineEnd = 25;

  /// The set of the characters in words.
  static const word = 26;
  static const notWord = 27;
}

/// A compiled pattern, what it was made of and what is known of the start of
/// its matches. No match changes it, so the matchers of equal patterns share it.
final class _RegExpProgram(
  final Storage<int> code,
  final Storage<_CharSet> sets,
  final int registerCount,
  final int groupCount, {

  /// The text that each match begins with, if it has more than one unit.
  required final String prefix,

  /// The characters that a match begins with, or null if it can be empty or
  /// begin with any.
  required final _CharSet? first,

  /// Whether a match is only at the start of the text.
  required final bool isAtStart,
  required final String pattern,
  required final bool isMultiLine,
  required final bool isCaseSensitive,
  required final bool isUnicode,
  required final bool isDotAll,
  required final Map<String, List<int>> names,
});

final class _RegExpCompiler(final RegExp _flags, final int _groupCount) {
  final _code = <int>[];
  final _sets = <_CharSet>[];
  int _registers = 2 * (_groupCount + 1);

  /// Whether the terms match toward the start of the text.
  bool _isBackward = false;

  /// The operand of the last repeated set for the unit that comes next, and
  /// the place where that would be.
  int _nextUnit = 0;
  int _afterRepeat = -1;

  _RegExpProgram compile(_Term term, Map<String, List<int>> names) {
    _emit(term);
    _add(_Code.save, 1);
    _add(_Code.match);
    final code = Storage<int>(_code.length);
    for (var i = 0; i < _code.length; i++) {
      code[i] = _code[i];
    }
    final sets = Storage<_CharSet>(_sets.length);
    for (var i = 0; i < _sets.length; i++) {
      sets[i] = _sets[i];
    }
    final prefix = StringBuffer(), start = <int>[];
    _addPrefix(term, prefix);
    return _RegExpProgram(
      code,
      sets,
      _registers,
      _groupCount,
      prefix: prefix.length > 1 ? prefix.toString() : '',
      first: _addStarts(term, start) ? _CharSet(_unionOf(start)) : null,
      isAtStart: _isAtStart(term),
      pattern: _flags.pattern,
      isMultiLine: _flags.isMultiLine,
      isCaseSensitive: _flags.isCaseSensitive,
      isUnicode: _flags.isUnicode,
      isDotAll: _flags.isDotAll,
      names: names,
    );
  }

  /// Adds an operation and returns the place after it.
  int _add(int code, [int? a, int? b, int? c, int? d]) {
    _code.addAll([code, ?a, ?b, ?c, ?d]);
    return _code.length;
  }

  void _emit(_Term term) {
    switch (term) {
      case _SetTerm(:final set):
        _emitSet(set);
      case _Sequence(:final terms):
        (_isBackward ? terms.reversed : terms).forEach(_emit);
      case _Choice(:final options):
        _emitChoice(options);
      case _GroupTerm(:final index, :final body):
        final start = 2 * index, end = start + 1;
        _save(_isBackward ? end : start);
        _emit(body);
        _save(_isBackward ? start : end);
      case _Repeat():
        _emitRepeat(term);
      case _Look():
        _emitLook(term);
      case _Reference(:final groups, :final ignoresCase):
        // A group that did not match is empty.
        for (final index in groups) {
          _add(
            _isBackward ? _Code.referenceBefore : _Code.reference,
            index,
            ignoresCase ? 1 : 0,
          );
        }
      case _Assertion(:final code, :final words):
        _add(code, words == null ? null : _indexOf(words));
    }
  }

  /// Puts the place into [register], which takes no unit of the text.
  void _save(int register) {
    final isAfterRepeat = _afterRepeat == _code.length;
    _add(_Code.save, register);
    if (isAfterRepeat) _afterRepeat = _code.length;
  }

  void _emitSet(_CharSet set) {
    final unit = set.single;
    if (_isUnit(unit)) {
      if (!_isBackward && _afterRepeat == _code.length) {
        _code[_nextUnit] = unit;
      }
      _add(_isBackward ? _Code.unitBefore : _Code.unit, unit);
    } else {
      _add(_isBackward ? _Code.setBefore : _Code.set, _indexOf(set));
    }
  }

  /// Whether the character [code] is one unit wherever it is. A surrogate can
  /// be a half of another character.
  bool _isUnit(int code) =>
      code >= 0 &&
      code < 0x10000 &&
      !(_flags.isUnicode && code & 0xf800 == 0xd800);

  int _indexOf(_CharSet set) {
    _sets.add(set);
    return _sets.length - 1;
  }

  void _emitChoice(List<_Term> options) {
    final jumps = <int>[];
    for (final option in options.take(options.length - 1)) {
      final next = _add(_Code.split, 0) - 1;
      _emit(option);
      jumps.add(_add(_Code.jump, 0) - 1);
      _code[next] = _code.length;
    }
    _emit(options.last);
    for (final jump in jumps) {
      _code[jump] = _code.length;
    }
  }

  void _emitRepeat(_Repeat term) {
    final _Repeat(:body, :min, :max, :isGreedy) = term;
    if (body is _SetTerm && !_isBackward) {
      _add(
        isGreedy ? _Code.longest : _Code.shortest,
        _indexOf(body.set),
        min,
        max,
        -1,
      );
      _nextUnit = _code.length - 1;
      _afterRepeat = _code.length;
      return;
    }
    if (max == 0) return;
    if (min == 0 && (max == 1 || max == _unlimited)) {
      _emitOptional(term, max == _unlimited);
      return;
    }
    if (min == 1 && max == _unlimited && body.least > 0) {
      final start = _code.length;
      _emitBody(term);
      _add(isGreedy ? _Code.splitLast : _Code.split, start);
      return;
    }
    final count = _registers++, place = _registers++;
    _add(_Code.count, count);
    final loop = _code.length;
    _add(_Code.loop, count, min, max, 0);
    _code.add(isGreedy ? 1 : 0);
    _add(_Code.save, place);
    _emitBody(term);
    _add(_Code.endLoop, count, place, min);
    _add(_Code.jump, loop);
    _code[loop + 4] = _code.length;
  }

  void _emitBody(_Repeat term) {
    if (term.groupsEnd > term.firstGroup) {
      _add(_Code.clear, 2 * term.firstGroup, 2 * term.groupsEnd);
    }
    _emit(term.body);
  }

  /// A body that can match without a lower limit, once or as often as it does.
  /// A repetition that matches nothing fails.
  void _emitOptional(_Repeat term, bool isLoop) {
    final start = _code.length;
    final end = _add(term.isGreedy ? _Code.split : _Code.splitLast, 0) - 1;
    final place = term.body.least == 0 ? _registers++ : -1;
    if (place >= 0) _add(_Code.save, place);
    _emitBody(term);
    if (place >= 0) _add(_Code.moved, place);
    if (isLoop) _add(_Code.jump, start);
    _code[end] = _code.length;
  }

  void _emitLook(_Look term) {
    final registers = _registers;
    _registers += 2;
    final outer = _isBackward;
    _isBackward = !term.isAhead;
    if (term.isNegative) {
      final end = _add(_Code.lookNot, registers, 0) - 1;
      _emit(term.body);
      _add(_Code.endLookNot, registers);
      _code[end] = _code.length;
    } else {
      _add(_Code.look, registers);
      _emit(term.body);
      _add(_Code.endLook, registers);
    }
    _isBackward = outer;
  }

  /// Adds the units that each match of [term] begins with to [prefix], and
  /// tells whether that is all of it.
  bool _addPrefix(_Term term, StringBuffer prefix) {
    switch (term) {
      case _SetTerm(:final set) when _isUnit(set.single):
        prefix.writeCharCode(set.single);
        return true;
      case _Sequence(:final terms):
        return terms.every((term) => _addPrefix(term, prefix));
      case _GroupTerm(:final body):
        return _addPrefix(body, prefix);
      default:
        return false;
    }
  }

  /// Adds the characters that a match of [term] can begin with to [starts], and
  /// tells whether each match has one of them.
  bool _addStarts(_Term term, List<int> starts) {
    switch (term) {
      case _SetTerm(:final set):
        starts.addAll(set.bounds);
        return true;
      case _Sequence(:final terms):
        return terms.any((term) => _addStarts(term, starts));
      case _Choice(:final options):
        return options
            .map((option) => _addStarts(option, starts))
            .toList()
            .every((isKnown) => isKnown);
      case _GroupTerm(:final body):
        return _addStarts(body, starts);
      case _Repeat(:final body, :final min):
        return _addStarts(body, starts) && min > 0;
      case _Reference():
        starts.addAll(const [0, _allCharacters]);
        return false;
      case _Look() || _Assertion():
        return false;
    }
  }

  bool _isAtStart(_Term term) => switch (term) {
    _Assertion(:final code) => code == _Code.start,
    _Sequence(:final terms) => terms.isNotEmpty && _isAtStart(terms.first),
    _GroupTerm(:final body) => _isAtStart(body),
    _Choice(:final options) => options.every(_isAtStart),
    _ => false,
  };
}
