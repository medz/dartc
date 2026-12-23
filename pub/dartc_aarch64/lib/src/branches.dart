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
      return position == null
          ? branchIfZero(tested, distance, ifNonzero: set)
          : branchOnBit(tested, position, distance, set: set);
    }

    void jumpIf(bool expected, Object label) {
      if (far) {
        _words.add(branchOn(!expected, 2));
        _jump(label);
      } else {
        _fixup(
          label,
          position == null ? 19 : 14,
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
    _moveAll(yesMoves);
    if (yes.block != next) _jump(yes.block.index);
  }

  /// Compares the operands of [comparison], unless the flags already hold
  /// the same comparison, and gives the condition that holds where it is
  /// true.
  Condition _compare(Comparison comparison) {
    final Comparison(:left, :right) = comparison;
    final kind = switch (comparison) {
      SignedLessI64() => Condition.lt,
      UnsignedLessI64() => Condition.lo,
      EqualI64() => Condition.eq,
      LessF64(:final orEqual) => orEqual ? Condition.ls : Condition.mi,
    };
    final compared = (kind, left, right);
    if (_flags[compared] case final holds?) return holds;
    final holds = switch (comparison) {
      EqualI64() => _compareEqual(left, right),
      CompareI64() => _compareLess(left, right, kind),
      LessF64() => _compareDoubles(left, right, kind),
    };
    _flags = {compared: holds};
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

  /// The register and the bit of it that [id] holds, which a branch tests in
  /// place of the instruction that selects it.
  (int, int)? _takeBit(ValueId id) {
    if (_bitSource case (final value, final word, final register, final bit)
        when value == id && word == _words.length - 1) {
      _words.removeLast();
      return (register, bit);
    }
    return null;
  }

  Condition _compareEqual(ValueId left, ValueId right) {
    final (value, constant) = _allocation.constants.containsKey(right)
        ? (left, _allocation.constants[right])
        : (right, _allocation.constants[left]);
    if (constant == 0 && _resultFlags(value)) return .eq;
    switch (constant) {
      case final bits? when bits >= 0 && bits < 4096:
        _words.add(compareImmediate(_read(value, _left), bits));
      case final bits? when bits < 0 && bits > -4096:
        _words.add(compareNegated(_read(value, _left), -bits));
      default:
        _words.add(compareRegisters(_read(left, _left), _read(right, _right)));
    }
    return .eq;
  }

  Condition _compareDoubles(ValueId left, ValueId right, Condition kind) {
    final n = _read(left, _doubleScratch), m = _read(right, d0 + 30);
    _words.add(compareDoubles(n, m));
    return kind;
  }

  Condition _compareLess(ValueId left, ValueId right, Condition kind) {
    if (_small(right) case final bits?) {
      if (kind == .lt && bits == 0 && _resultFlags(left)) return .mi;
      _words.add(compareImmediate(_read(left, _left), bits));
      return kind;
    }
    if (_small(left) case final bits?) {
      _words.add(compareImmediate(_read(right, _left), bits));
      return kind == .lt ? .gt : .hi;
    }
    _words.add(compareRegisters(_read(left, _left), _read(right, _right)));
    return kind;
  }

  /// Sets the flags from [value], unless they tell it already, and gives the
  /// condition that holds where it is true.
  Condition _condition(ValueId value) {
    if (_allocation.comparisons[value] case final comparison?) {
      return _compare(comparison);
    }
    if (_flags[value] case final holds?) return holds;
    _words.add(compareImmediate(_read(value, _left), 0));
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
          _restoreFrame();
          _words.add(returnToLink);
        }
      case Jump(:final edge):
        _moveAll(_allocation.edgeMoves(edge));
        if (edge.block != next) _jump(edge.block.index);
      case Branch(:final condition, :final yes, :final no):
        _branch(condition, yes, no, next);
      case Catch(next: final edge, :final handler):
        _handlers.add((_returned, handler));
        _transfer(Jump(edge), next);
      case Stop():
        break;
    }
  }

  /// The word at which the handler of [edge] starts, after its moves.
  int _landing(Edge edge) {
    final moves = _allocation.edgeMoves(edge), block = edge.block.index;
    if (moves.isEmpty) return _labels[block]!;
    final at = _words.length;
    _moveAll(moves);
    _jump(block);
    return at;
  }

  void _jump(Object label) => _fixup(label, 26, branch);

  /// Leaves a word for a branch to [label], whose distance is signed [bits].
  void _fixup(Object label, int bits, int Function(int) encode) {
    _fixups.add((_words.length, label, bits, encode));
    _words.add(0);
  }
}
