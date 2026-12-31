part of 'emitter.dart';

extension on FunctionEmitter {
  /// What an equality with zero fused into a branch tests.
  ValueId? _zeroTested(ValueId condition) {
    final constants = _allocation.constants;
    return switch (_allocation.comparisons[condition]) {
      EqualI64(:final left, :final right) when constants[right] == 0 => left,
      EqualI64(:final left, :final right) when constants[left] == 0 => right,
      _ => null,
    };
  }

  /// The branch edges into blocks that nothing else enters, including the
  /// call, which enters the first block.
  Map<BlockId, Edge> _branchEntries() {
    final entries = <BlockId, Edge?>{_blocks.first.id: null};
    for (final block in _blocks) {
      final end = block.end;
      for (final edge in end.edges) {
        entries[edge.block] =
            entries.containsKey(edge.block) ||
                end is! Branch ||
                end.yes.block == end.no.block
            ? null
            : edge;
      }
    }
    return {for (final MapEntry(:key, :value) in entries.entries) key: ?value};
  }

  /// The moves of such an edge run where its block starts, so the branch
  /// needs none and its other edge can fall through.
  List<Move> _arrivals(BlockId block) => switch (_entries[block]) {
    final edge? => _allocation.edgeMoves(edge),
    null => const [],
  };

  /// A comparison with zero branches on the register, as does a condition
  /// that is not a comparison; any other comparison sets the flags.
  void _branch(ValueId condition, Edge yes, Edge no, BlockId? next) {
    final yesMoves = _entries.containsKey(yes.block)
            ? const <Move>[]
            : _allocation.edgeMoves(yes),
        noMoves = _entries.containsKey(no.block)
            ? const <Move>[]
            : _allocation.edgeMoves(no);
    final zero = _zeroTested(condition);
    final compare = _allocation.comparisons[condition];
    final sign =
        compare is SignedLessI64 && _allocation.constants[compare.right] == 0
        ? compare.left
        : null;
    final bit = compare == null || zero != null
        ? _takeBit(zero ?? condition)
        : null;
    // A step that ends at zero sets the flags it is tested on.
    final holds = bit != null
        ? null
        : zero != null && _resultFlags(zero)
        ? Condition.eq
        : zero == null && sign == null && compare != null
        ? _compare(compare)
        : null;
    final (tested, position) = switch ((bit, sign)) {
      (final bit?, _) => bit,
      (_, final sign?) => (_read(sign, _left), 63),
      _ => (holds == null ? _read(zero ?? condition, _left) : 0, null),
    };
    int branchOn(bool expected, int distance) {
      if (holds != null) {
        return branchIf(expected ? holds : holds.inverse, distance);
      }
      final set = expected != (zero != null);
      return position == null || position == _lowHalf
          ? branchIfZero(
              tested,
              distance,
              ifNonzero: set,
              narrow: position != null,
            )
          : branchOnBit(tested, position, distance, set: set);
    }

    void jumpIf(bool expected, Object label) {
      if (far) {
        _words.add(branchOn(!expected, 2));
        _jump(label);
      } else {
        _fixup(
          label,
          position == null || position == _lowHalf ? 19 : 14,
          (distance) => branchOn(expected, distance),
        );
      }
    }

    // Where only the taken edge moves values, its moves fall through.
    if (noMoves.isEmpty &&
        (yesMoves.isNotEmpty ||
            yes.block == next ||
            _allocation.prefersOther(yes, no, next))) {
      jumpIf(false, no.block.index);
      _moveAll(yesMoves);
      if (yes.block != next) _jump(yes.block.index);
      return;
    }
    final trampoline = yesMoves.isEmpty ? null : Object();
    jumpIf(true, trampoline ?? yes.block.index);
    _moveAll(noMoves);
    if (no.block != next || trampoline != null) _jump(no.block.index);
    if (trampoline == null) return;
    _labels[trampoline] = _words.length;
    _copies.forget();
    _moveAll(yesMoves);
    if (yes.block != next) _jump(yes.block.index);
  }

  /// Compares the operands of [comparison], unless the flags already hold
  /// the same comparison, and gives the condition that holds where it is
  /// true.
  Condition _compare(Comparison comparison) {
    final Comparison(:left, :right) = comparison;
    final compared = comparison is JoinedTest
        ? comparison
        : (_kindOf(comparison), left, right);
    if (_flags[compared] case final holds?) return holds;
    final holds = switch (comparison) {
      EqualI64() => _compareEqual(left, right),
      CompareI64() => _compareLess(left, right, _kindOf(comparison)),
      CompareF64() => _compareDoubles(left, right, _kindOf(comparison)),
      JoinedTest() => _compareJoined(comparison),
    };
    _flags = {compared: holds};
    return holds;
  }

  Condition _kindOf(Comparison comparison) => switch (comparison) {
    SignedLessI64() => .lt,
    UnsignedLessI64() => .lo,
    EqualI64() || EqualF64() => .eq,
    LessF64(:final orEqual) => orEqual ? .ls : .mi,
    JoinedTest() => .ne,
  };

  /// Makes the right test, and then the left one if that leaves the answer
  /// open. The flags otherwise become such as the answer has.
  Condition _compareJoined(JoinedTest joined) {
    final JoinedTest(:left, :right, :any, :negated) = joined;
    final so = _condition(right);
    final open = any ? so.inverse : so;
    final test = _allocation.comparisons[left];
    var kind = test == null ? Condition.ne : _kindOf(test);
    final Comparison(left: a, right: b) = test ?? EqualI64(left, left);
    final int Function(int flags) make;
    if (test is CompareF64) {
      final n = _read(a, _doubleScratch), m = _read(b, d0 + 30);
      make = (flags) => compareDoublesIf(open, n, m, flags);
    } else if (test == null) {
      final n = _read(left, _left);
      make = (flags) => compareConstantIf(open, n, 0, flags);
    } else if (_allocation.constants[b] case final bits?) {
      final n = _read(a, _left);
      make = (flags) => compareConstantIf(open, n, bits, flags);
    } else if (_allocation.constants[a] case final bits?) {
      final n = _read(b, _left);
      kind = switch (kind) {
        .lt => .gt,
        .lo => .hi,
        final equal => equal,
      };
      make = (flags) => compareConstantIf(open, n, bits, flags);
    } else {
      final n = _read(a, _left), m = _read(b, _right);
      make = (flags) => compareRegistersIf(open, n, m, flags);
    }
    final holds = negated ? kind.inverse : kind;
    _words.add(make((any ? holds : holds.inverse).flags));
    return holds;
  }

  /// Only the sign and zero bits describe the wrapped output independently
  /// of carry or signed overflow. Never cross another instruction.
  bool _resultFlags(ValueId id) {
    if (_flagSource case (final value, final word, final setFlags)
        when value == id && word == _words.length - 1) {
      _words[word] = setFlags(_words[word]);
      _flags = const {};
      return true;
    }
    return false;
  }

  /// The register and the bit of it that [id] holds, or [_lowHalf], which a
  /// branch tests in place of the instruction that selects it.
  (int, int)? _takeBit(ValueId id) {
    if (_bitSource case (final value, final word, final register, final bit)
        when value == id && word == _words.length - 1) {
      _dropLast();
      return (register, bit);
    }
    return null;
  }

  Condition _compareEqual(ValueId left, ValueId right) {
    final (value, immediate) = switch (_immediate(right)) {
      final immediate? => (left, immediate),
      null => (right, _immediate(left)),
    };
    if (immediate == null) return _compareWords(left, right, .eq);
    if (immediate.bits != 0 || !_resultFlags(value)) {
      _words.add(compareConstant(_read(value, _left), immediate));
    }
    return .eq;
  }

  Condition _compareDoubles(ValueId left, ValueId right, Condition kind) {
    final n = _read(left, _doubleScratch), m = _read(right, d0 + 30);
    _words.add(compareDoubles(n, m));
    return kind;
  }

  Condition _compareLess(ValueId left, ValueId right, Condition kind) {
    if (_immediate(right) case final immediate?) {
      if (kind == .lt && immediate.bits == 0 && _resultFlags(left)) return .mi;
      _words.add(compareConstant(_read(left, _left), immediate));
      return kind;
    }
    if (_immediate(left) case final immediate?) {
      _words.add(compareConstant(_read(right, _left), immediate));
      return kind == .lt ? .gt : .hi;
    }
    return _compareWords(left, right, kind);
  }

  /// Sets the flags from [value], unless they tell it already, and gives the
  /// condition that holds where it is true.
  Condition _condition(ValueId value) {
    if (_allocation.comparisons[value] case final comparison?) {
      return _compare(comparison);
    }
    if (_flags[value] case final holds?) return holds;
    _words.add(compareConstant(_read(value, _left), noImmediate));
    _flags = {value: .ne};
    return .ne;
  }

  void _transfer(Transfer end, BlockId? next) {
    switch (end) {
      case Return(:final value):
        if (_allocation.tailCalls.contains(value)) return;
        _moveAll(_allocation.returnMoves(end));
        if (!_framed) {
          _words.add(returnToLink);
        } else if (_epilogue case final shared?) {
          _jump(shared);
        } else {
          _labels[_epilogue = Object()] = _words.length;
          _copies.forget();
          _restoreFrame();
          _words.add(returnToLink);
        }
      case Jump(:final edge):
        _moveAll(_allocation.edgeMoves(edge));
        if (edge.block != next) _jump(edge.block.index);
      case Branch(:final condition, :final yes, :final no):
        _branch(condition, yes, no, next);
      case Catch(next: final edge):
        _transfer(Jump(edge), next);
      case Stop():
        break;
      case Unreachable():
        _words.add(breakpoint);
    }
  }

  /// The word at which the handler of [edge] starts, after its moves.
  int _landing(Edge edge) {
    final moves = _allocation.edgeMoves(edge), block = edge.block.index;
    final caught = _allocation.caught.contains(edge.block);
    if (caught && moves.isEmpty) return _labels[block]!;
    final at = _words.length;
    _regainStack();
    _moveAll(moves);
    _jump(block);
    return at;
  }

  /// Marks the call before with its [handler], as `arm64CatchMark` tells.
  void _catchAt(Edge handler) {
    int mark(int distance) => nearAddress(zero, 4 * distance);
    if (far) {
      _words
        ..add(mark(2))
        ..add(branch(2));
      _jump(handler);
    } else {
      _fixup(handler, 19, mark);
    }
  }

  void _jump(Object label) => _fixup(label, 26, branch);

  /// Leaves a word for a branch to [label], whose distance is signed [bits].
  void _fixup(Object label, int bits, int Function(int) encode) {
    _fixups.add((_words.length, label, bits, encode));
    _words.add(0);
  }
}
