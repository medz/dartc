part of 'core.dart';

/// Runs a program by the rules of ECMAScript, which tries the ways to match in
/// an order and goes back to the last choice where one fails.
///
/// A choice is three words on a stack: where the program goes on, a place in
/// the text, and for a repeated set the lower limit of the place or how many
/// more characters it can take, otherwise -1. A negative first word is the
/// complement of a register, whose value the second word gives back.
final class _RegExpMatcher(final _RegExpProgram _program) {
  bool get _isUnicode => _program.isUnicode;
  final Storage<int> _code = _program.code;
  final Storage<int> _registers = Storage(_program.registerCount);
  Storage<int> _stack = Storage(3 * 32);
  int _top = 0;

  String _text = '';
  int _end = 0;
  bool _isNarrow = true;

  /// The place where [_goBack] goes on.
  int _at = 0;

  /// The start of group n is bound 2n and its end the one after it.
  int boundOf(int index) => _registers[index];

  Storage<int> copyBounds() {
    final count = 2 * (_program.groupCount + 1);
    return Storage(count)..copy(0, _registers, 0, count);
  }

  void _open(String text) {
    _text = text;
    _end = text.length;
    _isNarrow = isNarrow(text);
  }

  int _unit(int at) =>
      _isNarrow ? narrowUnitAt(_text, at) : wideUnitAt(_text, at);

  /// A [start] inside of a character means that character.
  bool matchAt(String text, int start) {
    _open(text);
    return _run(_isInside(start) ? start - 1 : start);
  }

  /// Finds the first match that begins at [start] or later.
  bool search(String text, int start) {
    _open(text);
    var at = _isInside(start) ? start - 1 : start;
    if (_program.isAtStart) return at == 0 && _run(0);
    while (true) {
      at = _nextStart(at);
      if (at < 0) return false;
      if (_run(at)) return true;
      if (at == _end) return false;
      at += _isInside(at + 1) ? 2 : 1;
    }
  }

  /// Whether [at] is between the units of one character.
  bool _isInside(int at) => _isUnicode && _isPairAt(_text, at - 1);

  /// The next place where a match can begin, or -1.
  int _nextStart(int at) {
    final prefix = _program.prefix;
    if (prefix.isNotEmpty) return _indexOfText(_text, prefix, at);
    final first = _program.first;
    if (first == null) return at;
    while (at < _end) {
      if (_after(first, at) >= 0) return at;
      at += _isInside(at + 1) ? 2 : 1;
    }
    return -1;
  }

  /// The place after the character at [at] if it is in [set], or -1.
  int _after(_CharSet set, int at) {
    if (at >= _end) return -1;
    final unit = _unit(at);
    if (unit < 0x100) return set.hasLow(unit) ? at + 1 : -1;
    if (_isUnicode && _isPairAt(_text, at)) {
      return set.has(_pairCode(unit, _unit(at + 1))) ? at + 2 : -1;
    }
    return set.has(unit) ? at + 1 : -1;
  }

  /// The place of the character before [at] if it is in [set], or -1.
  int _before(_CharSet set, int at) {
    if (at == 0) return -1;
    final unit = _unit(at - 1);
    if (_isUnicode && _isPairAt(_text, at - 2)) {
      return set.has(_pairCode(_unit(at - 2), unit)) ? at - 2 : -1;
    }
    return set.has(unit) ? at - 1 : -1;
  }

  bool _run(int start) {
    final code = _code, sets = _program.sets;
    for (var i = 0; i < _registers.length; i++) {
      _registers[i] = -1;
    }
    _registers[0] = start;
    _top = 0;
    var pc = 0, at = start;
    while (true) {
      switch (code[pc]) {
        case _Code.unit:
          if (at < _end && _unit(at) == code[pc + 1]) {
            at++;
            pc += 2;
            continue;
          }
        case _Code.set:
          final next = _after(sets[code[pc + 1]], at);
          if (next >= 0) {
            at = next;
            pc += 2;
            continue;
          }
        case _Code.jump:
          pc = code[pc + 1];
          continue;
        case _Code.split:
          _push(code[pc + 1], at, -1);
          pc += 2;
          continue;
        case _Code.splitLast:
          _push(pc + 2, at, -1);
          pc = code[pc + 1];
          continue;
        case _Code.save:
          _set(code[pc + 1], at);
          pc += 2;
          continue;
        case _Code.longest:
          at = _takeLongest(pc, at);
          pc += 5;
          if (at >= 0) continue;
        case _Code.shortest:
          at = _takeShortest(pc, at);
          pc += 5;
          if (at >= 0) continue;
        case _Code.match:
          return true;
        default:
          _at = at;
          pc = _step(pc);
          at = _at;
          if (pc >= 0) continue;
      }
      pc = _goBack();
      if (pc < 0) return false;
      at = _at;
    }
  }

  void _push(int word, int at, int limit) {
    final top = _top;
    if (top == _stack.length) {
      _stack = Storage(2 * top)..copy(0, _stack, 0, top);
    }
    final stack = _stack;
    stack[top] = word;
    stack[top + 1] = at;
    stack[top + 2] = limit;
    _top = top + 3;
  }

  /// Sets a register so that going back undoes it.
  void _set(int register, int value) {
    final before = _registers[register];
    if (before == value) return;
    _push(~register, before, -1);
    _registers[register] = value;
  }

  /// Takes the last choice, and returns where the program goes on or -1.
  int _goBack() {
    while (_top > 0) {
      final top = _top -= 3;
      final word = _stack[top], at = _stack[top + 1], limit = _stack[top + 2];
      if (word < 0) {
        _registers[~word] = at;
      } else if (limit < 0) {
        _at = at;
        return word;
      } else {
        final next = _code[word] == _Code.longest
            ? _giveBack(word, _isInside(at - 1) ? at - 2 : at - 1, limit)
            : _takeOneMore(word, at, limit);
        if (next >= 0) {
          _at = next;
          return word + 5;
        }
      }
    }
    return -1;
  }
}
