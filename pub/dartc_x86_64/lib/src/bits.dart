part of '../dartc_x86_64.dart';

extension on UpdateOperation {
  Alu get opcode => switch (this) {
    .and => .and,
    .or => .or,
    .xor => .xor,
    .add => .add,
    .subtract => .sub,
  };
}

extension on _Emitter {
  void _update(Memory at, WordUpdate update) {
    final WordUpdate(:operation, :operand, :width) = update;
    final narrow = width == .word32, bits = alloc.constants[operand];
    // Only the low half of a number counts for a half of a word.
    final number = narrow ? bits?.toSigned(32) : bits;
    if (number != null && X64Assembler.isImmediate(number)) {
      a.binaryImmediateAt(operation.opcode, at, number, narrow: narrow);
    } else {
      final by = _read(operand, _other);
      a.binaryAt(operation.opcode, at, by, narrow: narrow);
    }
  }

  void _multiply(int d, ValueId left, ValueId right, {bool narrow = false}) {
    if (_immediate(right) case final n?) {
      final place = alloc.locations[left];
      // Only a small factor into another register is shorter as a product.
      if (_shift(n) case final shift?
          when n > 127 ||
              place == null ||
              !place.isRegister ||
              place.register == d) {
        _into(d, left);
        return a.shiftImmediate(.shl, d, shift, narrow: narrow);
      }
      final value = _read(left, _tmp);
      if (_shift(n - 1) case final shift? when shift <= 3) {
        a.lea(
          d,
          Memory(value, index: value, shift: shift),
          narrow: narrow,
        );
      } else {
        a.imulImmediate(d, value, n, narrow: narrow);
      }
      return;
    }
    if (alloc.locations[right] == Location.inRegister(d)) {
      (left, right) = (right, left);
    }
    if (_slotOf(right) case final at?) {
      _into(d, left);
      return a.multiplyAt(d, at, narrow: narrow);
    }
    final r = _read(right, d == _other ? _tmp : _other);
    _into(d, left);
    a.imul(d, r, narrow: narrow);
  }

  // Keep a shared base for repeated accesses on the hot path. A single
  // access can use RIP directly even if a cold arm also uses the base.
  Map<ValueId, String> _relativeBases() {
    final bases = directBases(
      function,
      (s) => isolated.containsKey(s) ? null : 0,
      (offset, width) => X64Assembler.isImmediate(offset),
      acquireDisplacement: true,
    );
    if (bases.isEmpty) return const {};
    final cold = {
      for (final b in function.blocks)
        if (b.cold)
          for (final (_, op) in b.definitions) ...op.inputs,
    };
    return {
      for (final b in function.blocks)
        for (final (id, op) in b.definitions)
          if (op is DataAddress &&
              bases.containsKey(id) &&
              (alloc.uses(id) == 1 || alloc.uses(id) == 2 && cold.contains(id)))
            id: op.symbol,
    };
  }

  void _dataAddress(int d, ValueId id, String symbol) {
    final at = isolated[symbol];
    if (at == 0 || relative.containsKey(id)) return;
    a.lea(
      d,
      at == null ? Memory.relative(symbol) : Memory(_isolate, offset: at),
    );
  }

  X64Condition _condition(ValueId id) {
    if (alloc.comparisons[id] case final op?) return _compare(op);
    if (_zero != (id, a.offset)) {
      _compareTo(id, 0, narrow: _narrow.contains(id));
    }
    return .notEqual;
  }

  void _testMask(int input, int mask) {
    if (mask >= 0 && mask <= 255) {
      a.testByteImmediate(input, mask);
    } else if (mask == _low) {
      a.test(input, input, narrow: true);
    } else {
      // The 64-bit form sign extends its 32-bit immediate.
      a._reg(0xf7, 0, input, wide: mask < 0);
      a._int32(mask);
    }
  }

  Memory _access(ValueId base, int offset) => switch (relative[base]) {
    final symbol? => Memory.relative(symbol, offset),
    _ => Memory(_read(base, _tmp), offset: alloc.offsetOf(base, offset)),
  };

  /// The last read is the only observer's memory operand. Compare
  /// in place before any outgoing edge copies can change the flags.
  /// Keep the previous instruction's inputs for the adjacent access. Only
  /// the access uses the address, so neither a move nor a spill separates them.
  Memory? _address(List<(ValueId, WordOp)> ops, int i) {
    if (i + 1 >= ops.length) return null;
    final (id, op) = ops[i];
    final next = ops[i + 1];
    if (op is SubProductI64) {
      if (_farther(ops, i) case final bytes?) {
        return _indexed(next.$1, op, ops[i + 2], bytes);
      }
      return _indexed(id, op, next);
    }
    return switch (alloc.indexedAccess(ops[i], next)) {
      (:final base, :final index, bytes: _, :final offset) => Memory(
        base,
        index: index,
        offset: offset,
      ),
      null => null,
    };
  }

  /// How many bytes the operation after [i] adds to what that one computes, if
  /// nothing else reads either.
  int? _farther(List<(ValueId, WordOp)> ops, int i) => switch (ops[i + 1].$2) {
    AddI64(:final left, :final right)
        when left == ops[i].$1 && alloc.uses(left) == 1 && i + 2 < ops.length =>
      _immediate(right),
    _ => null,
  };

  Memory? _indexed(
    ValueId id,
    SubProductI64 op,
    (ValueId, WordOp) next, [
    int more = 0,
  ]) {
    final (out, access) = next;
    final (address, offset) = switch (access) {
      LoadWord(:final address, :final offset) ||
      LoadReference(:final address, :final offset) => (address, offset),
      // A spilled index and the stored value would share one scratch register.
      StoreWord(:final address, :final offset)
          when alloc.locations[op.left]?.isRegister ?? false =>
        (address, offset),
      _ => (null, 0),
    };
    if (address == id && alloc.uses(id) == 1) {
      final store = access is StoreWord;
      if (!store && alloc.uses(out) == 0) return null;
      if (!X64Assembler.isImmediate(offset + more)) return null;
      final factor = alloc.constants[op.right];
      if (store && factor != null && factor > 0) return null;
      final shift = _shift(factor?.abs());
      if (shift == null || shift > 3) return null;
      final place = store ? null : alloc.locations[out]!;
      final d = place != null && place.isRegister ? place.register : _tmp;
      final base = _read(op.from, _tmp);
      var index = _read(op.left, _other);
      if (factor! > 0) {
        // NEG can overwrite the index only if the load also replaces it.
        if (index != d || base == d) {
          _copy(_other, index);
          index = _other;
        }
        a.neg(index);
      }
      return Memory(base, index: index, shift: shift, offset: offset + more);
    }
    return null;
  }

  X64Condition? _branchAt(
    ValueId id,
    AccessWidth width,
    Memory source,
    ValueId condition,
    List<(ValueId, WordOp)> ops,
    int i,
  ) {
    if (width != .half && i + 1 == ops.length && condition == id) {
      width == .word
          ? a._compareToWord(source, 0, narrow: false)
          : a._compareToZero(source, byte: width == .byte);
      return .notEqual;
    }
    if (_tagTest(id, width, source, condition, ops, i)) return .equal;
    if (width != .word ||
        i + 2 != ops.length ||
        ops.last.$1 != condition ||
        source.index != null) {
      return null;
    }
    final op = alloc.comparisons[condition];
    if (op is! CompareI64 || op.left != id && op.right != id) return null;
    final reverse = op.left == id;
    final other = reverse ? op.right : op.left;
    if (alloc.constants.containsKey(other)) return null;
    a.compare(_read(other, _other), source);
    return switch (op) {
      EqualI64() => .equal,
      SignedLessI64() => reverse ? .greater : .less,
      UnsignedLessI64() => reverse ? .above : .below,
    };
  }

  // Flags have no live range between LIR operations. Use destructive
  // arithmetic for an expiring operand and LEA for three distinct places.
  /// Whether ZF tells whether the sum is zero. LEA leaves the flags.
  bool _add(
    int d,
    ValueId left,
    ValueId right, {
    required bool narrow,
    bool carries = false,
  }) {
    if (_immediate(left) != null && _immediate(right) == null) {
      (left, right) = (right, left);
    }
    if (_immediate(right) case final n?) {
      if (carries) {
        _into(d, left);
        a.binaryImmediate(.add, d, n);
        return true;
      }
      final base = _read(left, _tmp);
      if (d == base && (n == 1 || n == -1)) {
        a._reg(0xff, n > 0 ? 0 : 1, d, wide: !narrow);
        return true;
      }
      a.lea(d, Memory(base, offset: n), narrow: narrow);
      return false;
    }
    final own = Location.inRegister(d);
    if (alloc.locations[right] == own ||
        alloc.locations[left] != own && _slotOf(left) != null) {
      (left, right) = (right, left);
    }
    if (carries || alloc.locations[left] == own || _slotOf(right) != null) {
      _into(d, left);
      _apply(.add, d, right, narrow: narrow);
      return true;
    }
    final base = _read(left, _tmp), index = _read(right, _other);
    a.lea(d, Memory(base, index: index), narrow: narrow);
    return false;
  }

  /// Whether ZF tells whether the difference is zero.
  bool _subtract(int d, ValueId left, ValueId right, {required bool narrow}) {
    if (_immediate(right) case final n? when X64Assembler.isImmediate(-n)) {
      final from = _read(left, _tmp);
      if (from != d) {
        a.lea(d, Memory(from, offset: -n), narrow: narrow);
        return false;
      }
      if (n == 1) {
        a._reg(0xff, 1, d, wide: !narrow);
      } else {
        a.binaryImmediate(.sub, d, n, narrow: narrow);
      }
      return true;
    } else if (_immediate(left) case final n?
        when n == 0 || alloc.locations[right] == Location.inRegister(d)) {
      _into(d, right);
      a.neg(d, narrow: narrow);
      if (n != 0) a.binaryImmediate(.add, d, n, narrow: narrow);
    } else if (alloc.locations[right] == Location.inRegister(d) &&
        left != right) {
      a.neg(d, narrow: narrow);
      _apply(.add, d, left, narrow: narrow);
    } else {
      _into(d, left);
      _apply(.sub, d, right, narrow: narrow);
    }
    return true;
  }

  // Return the first unconsumed definition.
  int _combine(List<(ValueId, WordOp)> ops, int i) {
    final (id, op) = ops[i];
    // DIV writes both words. Its register file reserves RDX even
    // while the quotient is moved into its allocated location.
    if (op is DivideI64 &&
        (op is SignedDivideI64 || _shift(alloc.constants[op.right]) == null) &&
        alloc.locations[id] != const Location.inRegister(_dx)) {
      if (alloc.remainder(ops, i) case final result?) {
        _operation(id, op);
        _write(result, _dx);
        return i + 2;
      }
    }
    if (alloc.highHalf(ops, i) case final high?) {
      _multiplyBoth(id, high, ops[i + 1].$2 as MultiplyHighI64);
      return i + 2;
    }
    if (_carry(ops, i) case final next?) return next;
    final sign = op is AddI64 && alloc.uses(id) == 2;
    if (sign ||
        (_isLow(op) ||
                op is AndI64 ||
                op is StackSpace ||
                _isBit(op) ||
                op is Comparison && alloc.needed(id, op)) &&
            alloc.uses(id) == 1) {
      var j = i + 1;
      while (j < ops.length && !alloc.needed(ops[j].$1, ops[j].$2)) {
        j++;
      }
      if (j < ops.length &&
          (sign ? _signChoice(id, op, ops[j]) : _pair(id, op, ops[j]))) {
        return j + 1;
      }
    }
    if (alloc.indexedUpdate(ops, i) case final update?) {
      final (:base, :index, :shift, update: _) = update;
      final at = Memory(base, index: index, shift: shift);
      _update(at, update.update);
      return update.update.next;
    }
    return op is InitializeWord && !relative.containsKey(op.address)
        ? _clear(ops, i, op)
        : i;
  }

  /// The word that [op] keeps the low half of. AND would take the mask from a
  /// register, since its immediate extends the sign.
  ValueId? _masked(WordOp op) => switch (op) {
    ZeroExtendI32(:final value) => value,
    AndI64(:final left, :final right) when alloc.constants[right] == _low =>
      left,
    AndI64(:final left, :final right) when alloc.constants[left] == _low =>
      right,
    _ => null,
  };

  /// Whether the low half of what [op] gives needs only that of each input, so
  /// that [op] on 32 bits gives the same word as with a mask after it.
  bool _isLow(WordOp op) => switch (op) {
    ShiftLeftI64(:final right) => switch (alloc.constants[right]) {
      final bits? => bits > 0 && bits < 32,
      null => false,
    },
    AddI64() || SubI64() || MulI64() || OrI64() || XorI64() => true,
    _ => false,
  };

  /// Whether [op] makes the one bit at an index that is no constant.
  bool _isBit(WordOp op) =>
      op is ShiftLeftI64 &&
      alloc.constants[op.left] == 1 &&
      !alloc.constants.containsKey(op.right);

  /// Sets or turns the bit of [d] at an index, which an instruction on
  /// registers takes modulo 64 as a shift does.
  void _withBit(int d, ValueId value, ValueId at, {required bool turns}) {
    var index = _read(at, _other);
    if (index == d && alloc.locations[value] != Location.inRegister(d)) {
      _copy(_other, index);
      index = _other;
    }
    _into(d, value);
    turns ? a.turnBit(d, index) : a.setBit(d, index);
  }

  // A wrapped sum and the selected word share a register. ADD, unlike
  // LEA, reports bit 63 in SF. CMOVL would also read OF, which describes
  // the unwrapped addition and can be set on either sign of overflow.
  bool _signChoice(ValueId id, AddI64 sum, (ValueId, WordOp) next) {
    final (result, choice) = next;
    if (choice is! SelectI64 || choice.ifTrue != id && choice.ifFalse != id) {
      return false;
    }
    final test = alloc.comparisons[choice.condition];
    final at = alloc.locations[id];
    if (test is! SignedLessI64 ||
        test.left != id ||
        _immediate(test.right) != 0 ||
        at == null ||
        !at.isRegister ||
        at != alloc.locations[result] ||
        _immediate(sum.left) != null ||
        _immediate(sum.right) != null) {
      return false;
    }
    final d = at.register;
    final left = _read(sum.left, _tmp), right = _read(sum.right, _other);
    if (d != right) _copy(d, left);
    a.binary(.add, d, d == right ? left : right);
    _select(d, choice.ifTrue, choice.ifFalse, .negative);
    return true;
  }

  // Only non-emitting definitions separate these uses. The single
  // consumer reads the original operands before overwriting its result.
  bool _pair(ValueId id, WordOp op, (ValueId, WordOp) next) {
    final (result, use) = next;
    final place = alloc.locations[result];
    if (place == null) return false;
    final d = place.isRegister ? place.register : _tmp;
    if (_isLow(op) && _masked(use) == id) {
      _operation(result, op);
      return true;
    }
    final narrow = _narrow.contains(result);
    if (op is ShiftLeftI64 && _isBit(op)) {
      if (alloc.doubles.contains(result)) return false;
      switch (use) {
        case OrI64(:final left, :final right) when left == id || right == id:
          _withBit(d, left == id ? right : left, op.right, turns: false);
        case XorI64(:final left, :final right) when left == id || right == id:
          _withBit(d, left == id ? right : left, op.right, turns: true);
        default:
          return false;
      }
    } else if (op is Comparison && alloc.negates(id, use)) {
      _boolean(d, _compare(op).inverse);
    } else if (op is MulI64 && use is AddI64 && use.left == id) {
      final factor = _immediate(op.right);
      if (factor == null) return false;
      final shift = _shift(factor - 1);
      final offset = _immediate(use.right);
      if (shift != null && shift <= 3 && offset != null) {
        final n = _read(op.left, _tmp);
        final sum = Memory(n, index: n, shift: shift, offset: offset);
        a.lea(d, sum, narrow: narrow);
      } else if (!_shiftSum(d, id, op.left, factor, use.right)) {
        return false;
      }
    } else if (op is AddI64 && use is SelectI64) {
      if (!_countIf(d, id, op, use)) return false;
    } else if (op is AddI64 && use is AddI64 && use.left == id) {
      final offset = _immediate(use.right);
      if (offset == null || _immediate(op.right) != null) return false;
      final base = _read(op.left, _tmp), index = _read(op.right, _other);
      a.lea(
        d,
        Memory(base, index: index, offset: offset),
        narrow: narrow,
      );
    } else if (op is StackSpace && use is AddI64 && use.left == id) {
      final offset = _immediate(use.right);
      if (offset == null) return false;
      final total = alloc.buffers[id]! + offset;
      if (!X64Assembler.isImmediate(total)) return false;
      a.lea(d, Memory(_sp, offset: total));
    } else if (op is AndI64 && use is SelectI64) {
      final test = alloc.comparisons[use.condition];
      final mask = _immediate(op.right);
      if (test is! EqualI64 ||
          test.left != id ||
          _immediate(test.right) != 0 ||
          mask == null) {
        return false;
      }
      final input = _read(op.left, _tmp);
      // Zeroing the result before TEST preserves its flags for CMOV.
      // Both the tested word and the alternative must still be readable.
      if (_immediate(use.ifTrue) == 0 &&
          d != input &&
          alloc.locations[use.ifFalse] != Location.inRegister(d)) {
        a._reg(0x31, d, d, wide: false);
        _testMask(input, mask);
        final other = _read(use.ifFalse, _other);
        a.moveIf(.notEqual, d, other, narrow: narrow);
      } else {
        _testMask(input, mask);
        _select(d, use.ifTrue, use.ifFalse, .equal, narrow: narrow);
      }
    } else {
      return false;
    }
    if (!place.isRegister) _store(d, place);
    return true;
  }

  // (2^k - 1)*x + y = (x << k) + (y - x). Shift and subtract
  // are independent, shortening loop-carried dependencies. Keep LEA
  // for small factors and IMUL when either operand needs a reload.
  bool _shiftSum(int d, ValueId product, ValueId x, int factor, ValueId y) {
    final bits = _shift(factor + 1);
    if (bits == null || bits < 3) return false;
    final left = alloc.locations[x], right = alloc.locations[y];
    if (left == null ||
        !left.isRegister ||
        left.register >= _xmm ||
        right == null ||
        !right.isRegister ||
        right.register >= _xmm) {
      return false;
    }
    final n = left.register, m = right.register;
    if (n == m) {
      _copy(d, n);
      a.shiftImmediate(.shl, d, bits);
      return true;
    }
    // Destructively shift x only when its location is being replaced.
    final shift = d == n || alloc.locations[product] == left ? n : _other;
    final difference = d == n ? _other : d;
    _copy(shift, n);
    _copy(difference, m);
    a
      ..binary(.sub, difference, n)
      ..shiftImmediate(.shl, shift, bits)
      ..binary(.add, d, d == shift ? difference : shift);
    return true;
  }

  /// How the branch at [end] tests what [ops] has at [i], if nothing else
  /// reads that and only constants and comparisons come between.
  X64Condition? _branchOn(Transfer end, List<(ValueId, WordOp)> ops, int i) {
    final (id, op) = ops[i];
    if (end is! Branch ||
        alloc.uses(id) != 1 ||
        ops.skip(i + 1).any((d) => alloc.needed(d.$1, d.$2))) {
      return null;
    }
    if (end.condition == id) return _branchOnArithmetic(op);
    return switch (alloc.comparisons[end.condition]) {
      EqualI64(:final left, :final right)
          when left == id && _immediate(right) == 0 =>
        _branchOnArithmetic(op)?.inverse,
      _ => null,
    };
  }

  // XOR must precede the test. No input of the condition or the
  // surviving alternative may be in the register that it clears.
  void _choose(
    int d,
    ValueId condition,
    ValueId yes,
    ValueId no, {
    required bool narrow,
  }) {
    if ((_immediate(yes), _immediate(no)) case (1, 0) || (0, 1)) {
      final holds = _condition(condition);
      return _boolean(d, _immediate(yes) == 1 ? holds : holds.inverse);
    }
    final clear = _immediate(yes) == 0;
    final alternative = clear ? no : yes;
    bool occupies(ValueId value) =>
        alloc.locations[value] == Location.inRegister(d);
    if (d != _tmp &&
        (clear || _immediate(no) == 0) &&
        !occupies(alternative) &&
        !occupies(condition)) {
      final op = alloc.comparisons[condition];
      if (op == null || !occupies(op.left) && !occupies(op.right)) {
        a._reg(0x31, d, d, wide: false);
        final test = _condition(condition);
        final holds = clear ? test.inverse : test;
        _moveIf(holds, d, alternative, narrow: narrow);
        return;
      }
    }
    _select(d, yes, no, _condition(condition), narrow: narrow);
  }

  void _select(
    int d,
    ValueId ifTrue,
    ValueId ifFalse,
    X64Condition holds, {
    bool narrow = false,
  }) {
    if (alloc.locations[ifTrue] == Location.inRegister(d)) {
      _moveIf(holds.inverse, d, ifFalse, narrow: narrow);
    } else {
      _into(d, ifFalse);
      _moveIf(holds, d, ifTrue, narrow: narrow);
    }
  }
}
