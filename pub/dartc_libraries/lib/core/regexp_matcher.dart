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
  Storage<int> _stack = Storage.empty();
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

  int _unit(int at) =>
      _isNarrow ? narrowUnitAt(_text, at) : wideUnitAt(_text, at);

  /// Finds the first match at [start] or, unless [prefix], after it.
  bool search(String text, int start, {bool prefix = false}) {
    final first = _program.first;
    final narrow = isNarrow(text);
    if (prefix &&
        narrow &&
        first != null &&
        (start == text.length || !first.hasLow(narrowUnitAt(text, start)))) {
      return false;
    }
    _text = text;
    _end = text.length;
    _isNarrow = narrow;
    final at = _isInside(start) ? start - 1 : start;
    final found = prefix ? _run(at) : _search(at);
    _text = '';
    return found;
  }

  bool _search(int at) {
    if (_program.isAtStart) return at == 0 && _run(0);
    final prefix = _program.prefix, first = _program.first;
    while (at <= _end) {
      if (prefix.isNotEmpty) {
        at = _indexOfText(_text, prefix, at);
        if (at < 0) return false;
      } else if (first != null && _isNarrow) {
        while (at < _end && !first.hasLow(narrowUnitAt(_text, at))) {
          at++;
        }
        if (at == _end) return false;
      } else if (first != null && _after(first, at) < 0) {
        at += _isInside(at + 1) ? 2 : 1;
        continue;
      }
      if (_run(at)) return true;
      at += _isInside(at + 1) ? 2 : 1;
    }
    return false;
  }

  /// Whether [at] is between the units of one character.
  bool _isInside(int at) => _isUnicode && _isPairAt(_text, at - 1);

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
    // Group zero is only read after a successful match.
    for (var i = 2; i < _registers.length; i++) {
      _registers[i] = -1;
    }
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
          _registers[0] = start;
          _registers[1] = at;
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
      rare();
      _stack = _stack.grow(2 * top + 3 * 4, top, true);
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
    // Until the first choice no path can come back to this value.
    if (_top > 0) _push(~register, before, -1);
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
