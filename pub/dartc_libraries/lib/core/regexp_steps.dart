part of 'core.dart';

/// The operations with more to do than one comparison.
extension on _RegExpMatcher {
  /// Takes as many characters of a set as there are, and returns the place
  /// after them or -1.
  int _takeLongest(int pc, int at) {
    final set = _program.sets[_code[pc + 1]];
    final least = _code[pc + 2], most = _code[pc + 3];
    var place = at, lowest = at;
    if (_isNarrow) {
      final end = most < _end - at ? at + most : _end;
      while (place < end && set.hasLow(narrowUnitAt(_text, place))) {
        place++;
      }
      if (place - at < least) return -1;
      lowest = at + least;
    } else {
      var count = 0;
      while (count < most) {
        final next = _after(set, place);
        if (next < 0) break;
        place = next;
        if (++count == least) lowest = place;
      }
      if (count < least) return -1;
    }
    return _giveBack(pc, place, lowest);
  }

  /// The last place from [place] down to [lowest] that has the unit which the
  /// program needs next, or -1.
  int _giveBack(int pc, int place, int lowest) {
    final next = _code[pc + 4];
    if (next >= 0) {
      while (place == _end || _unit(place) != next) {
        if (--place < lowest) return -1;
      }
      // Before this place are characters of the set, which are not the next.
      if (!_program.sets[_code[pc + 1]].has(next)) return place;
    }
    if (place > lowest) _push(pc, place, lowest);
    return place;
  }

  /// Takes as few characters of a set as it can.
  int _takeShortest(int pc, int at) {
    final set = _program.sets[_code[pc + 1]];
    final least = _code[pc + 2];
    var place = at;
    for (var count = 0; count < least; count++) {
      place = _after(set, place);
      if (place < 0) return -1;
    }
    return _takeUntilNext(pc, place, _code[pc + 3] - least);
  }

  int _takeOneMore(int pc, int at, int left) {
    final place = _after(_program.sets[_code[pc + 1]], at);
    return place < 0 ? -1 : _takeUntilNext(pc, place, left - 1);
  }

  /// Takes up to [left] characters until the unit follows that the program
  /// needs next.
  int _takeUntilNext(int pc, int at, int left) {
    final set = _program.sets[_code[pc + 1]], next = _code[pc + 4];
    var place = at, rest = left;
    while (next >= 0 && (place == _end || _unit(place) != next)) {
      if (rest-- == 0) return -1;
      place = _after(set, place);
      if (place < 0) return -1;
    }
    if (rest > 0) _push(pc, place, rest);
    return place;
  }

  /// Runs the operation at [pc] and returns the next one, or -1 if it fails.
  int _step(int pc) {
    final code = _code, at = _at;
    switch (code[pc]) {
      case _Code.unitBefore:
        if (at == 0 || _unit(at - 1) != code[pc + 1]) return -1;
        _at = at - 1;
        return pc + 2;
      case _Code.setBefore:
        _at = _before(_program.sets[code[pc + 1]], at);
        return _at < 0 ? -1 : pc + 2;
      case _Code.clear:
        for (var i = code[pc + 1]; i < code[pc + 2]; i++) {
          _set(i, -1);
        }
        return pc + 3;
      case _Code.count:
        _set(code[pc + 1], 0);
        return pc + 2;
      case _Code.loop:
        return _loop(pc);
      case _Code.endLoop:
        final count = _registers[code[pc + 1]];
        final hasMoved = _registers[code[pc + 2]] != at;
        if (!hasMoved && count >= code[pc + 3]) return -1;
        _set(code[pc + 1], count + 1);
        return pc + 4;
      case _Code.moved:
        return _registers[code[pc + 1]] == at ? -1 : pc + 2;
      case _Code.reference || _Code.referenceBefore:
        _at = _takeReference(pc);
        return _at < 0 ? -1 : pc + 3;
      case >= _Code.look && <= _Code.endLookNot:
        return _look(pc);
      case _Code.word || _Code.notWord:
        final words = _program.sets[code[pc + 1]];
        final isEdge = _isIn(words, at - 1) != _isIn(words, at);
        return isEdge == (code[pc] == _Code.word) ? pc + 2 : -1;
      default:
        return _holds(code[pc]) ? pc + 1 : -1;
    }
  }

  int _loop(int pc) {
    final code = _code, count = _registers[code[pc + 1]];
    final body = pc + 6, end = code[pc + 4];
    if (count < code[pc + 2]) return body;
    if (count == code[pc + 3]) return end;
    final isGreedy = code[pc + 5] != 0;
    _push(isGreedy ? end : body, _at, -1);
    return isGreedy ? body : end;
  }

  int _look(int pc) {
    final register = _code[pc + 1];
    switch (_code[pc]) {
      case _Code.look || _Code.lookNot:
        final top = _top;
        _set(register, top);
        _set(register + 1, _at);
        if (_code[pc] == _Code.look) return pc + 2;
        _push(_code[pc + 2], _at, -1);
        return pc + 3;
      case _Code.endLook:
        _at = _registers[register + 1];
        _dropChoices(_registers[register]);
        return pc + 2;
      default:
        final top = _registers[register];
        while (_top > top) {
          _top -= 3;
          final word = _stack[_top];
          if (word < 0) _registers[~word] = _stack[_top + 1];
        }
        return -1;
    }
  }

  /// Drops the choices above [top], but keeps what gives registers back.
  void _dropChoices(int top) {
    final stack = _stack;
    var kept = top;
    for (var i = top; i < _top; i += 3) {
      if (stack[i] >= 0) continue;
      stack[kept] = stack[i];
      stack[kept + 1] = stack[i + 1];
      stack[kept + 2] = -1;
      kept += 3;
    }
    _top = kept;
  }

  /// The place after the text of the group that the operation at [pc] names, or
  /// before it, or -1. A group that did not match is empty.
  int _takeReference(int pc) {
    final index = _code[pc + 1], isForward = _code[pc] == _Code.reference;
    final start = _registers[2 * index], end = _registers[2 * index + 1];
    if (start < 0 || end < 0) return _at;
    final length = end - start, from = isForward ? _at : _at - length;
    if (from < 0 || from + length > _end) return -1;
    for (var i = 0; i < length; i++) {
      final a = _unit(start + i), b = _unit(from + i);
      if (a == b) continue;
      if (_code[pc + 2] == 0) return -1;
      final isSecond = _isInside(start + i) && _isInside(from + i);
      final isFirst = _isInside(start + i + 1) && _isInside(from + i + 1);
      final same = isSecond
          ? _isSamePair(start + i - 1, from + i - 1)
          : isFirst
          ? _isSamePair(start + i, from + i)
          : _canonical(a, _isUnicode) == _canonical(b, _isUnicode);
      if (!same) return -1;
    }
    final place = isForward ? from + length : from;
    return _isInside(place) ? -1 : place;
  }

  bool _isSamePair(int i, int j) {
    int canonicalAt(int at) =>
        _canonical(_pairCode(_unit(at), _unit(at + 1)), true);
    return canonicalAt(i) == canonicalAt(j);
  }

  /// Whether the condition [code] holds at the place.
  bool _holds(int code) => switch (code) {
    _Code.start => _at == 0,
    _Code.end => _at == _end,
    _Code.lineStart => _at == 0 || _isLineEnd(_unit(_at - 1)),
    _ => _at == _end || _isLineEnd(_unit(_at)),
  };

  bool _isIn(_CharSet set, int at) =>
      at >= 0 && at < _end && set.has(_unit(at));
}

bool _isLineEnd(int unit) =>
    unit == 0xa || unit == 0xd || unit == 0x2028 || unit == 0x2029;
