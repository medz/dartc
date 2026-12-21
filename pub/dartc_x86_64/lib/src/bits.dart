part of '../dartc_x86_64.dart';

Access _width(AccessWidth width) => switch (width) {
  .byte => .u8,
  .half => .u16,
  .word32 => .u32,
  .word => .i64,
};

extension on MaskOperation {
  Alu get opcode => switch (this) {
    .and => .and,
    .or => .or,
    .xor => .xor,
  };
}

extension on _Emitter {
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
          for (final (_, op) in b.definitions) ...operandsOf(op),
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
    a.lea(d, at == null ? Memory.relative(symbol) : Memory(15, offset: at));
  }

  X64Condition _condition(ValueId id) {
    if (alloc.comparisons[id] case final op?) return _compare(op);
    final r = _read(id, _tmp);
    a.test(r, r);
    return .notEqual;
  }

  /// Folds the field read at [j] into its only use, an addition or a
  /// multiplication that updates the other operand in place, and returns
  /// the index of that use. A paired reference load may come between them
  /// if it writes neither the address nor the result, and the address is in
  /// no scratch register, which emitting that load may overwrite.
  int _arithmeticAt(
    ValueId field,
    Memory source,
    List<(ValueId, WordOp)> ops,
    int j,
  ) {
    if (alloc.uses(field) != 1) return j;
    var use = j + 1;
    const scratch = {_tmp, _other};
    if (ops.elementAtOrNull(use) case (final between, LoadReference())
        when !scratch.contains(source.base) &&
            !scratch.contains(source.index) &&
            switch (alloc.locations[between]) {
              final at? =>
                at.isRegister &&
                    at.register != source.base &&
                    at.register != source.index,
              null => false,
            }) {
      use++;
    }
    if (ops.elementAtOrNull(use)
        case (
          final out,
          MulI64(:final left, :final right) ||
              AddI64(:final left, :final right),
        )
        when left == field || right == field) {
      final dst = alloc.locations[out];
      if (dst != null &&
          dst.isRegister &&
          dst == alloc.locations[left == field ? right : left]) {
        if (use != j + 1) _operation(ops[j + 1].$1, ops[j + 1].$2);
        if (ops[use].$2 is AddI64) {
          a._memory(0x03, dst.register, source);
        } else {
          a.multiplyAt(dst.register, source);
        }
        return use;
      }
    }
    return j;
  }

  Memory _access(ValueId base, int offset) => switch (relative[base]) {
    final symbol? => Memory.relative(symbol, offset),
    _ => Memory(_read(base, _tmp), offset: alloc.offsetOf(base, offset)),
  };

  /// The last read is the only observer's memory operand. Compare
  /// in place before any outgoing edge copies can change the flags.
  X64Condition? _branchAt(
    ValueId id,
    AccessWidth width,
    Memory source,
    ValueId condition,
    List<(ValueId, WordOp)> ops,
    int i,
  ) {
    if (width == .byte && i + 1 == ops.length && condition == id) {
      a._compareToZero(source, byte: true);
      return .notEqual;
    }
    if (width != .word ||
        i + 2 != ops.length ||
        ops.last.$1 != condition ||
        source.index != null) {
      return null;
    }
    final op = alloc.comparisons[condition];
    if (op == null || op.left != id && op.right != id) return null;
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

  /// A constant arm of a diamond can set the result before the test.
  /// At entry only parameters are live. The test emits no other values,
  /// so it cannot overwrite the default, nor can the default kill an input.
  List<BasicBlock<WordOp>> _fallThrough() {
    final blocks = alloc.fallThroughOrder();
    if (blocks.length != 4) return blocks;
    final [entry, work, fallback, join] = blocks;
    if ((entry.end, work.end, fallback.end)
        case (
          Branch(:final yes, :final no),
          Jump(edge: final done),
          Jump(edge: final other),
        )
        when yes.block == fallback.id &&
            no.block == work.id &&
            yes.arguments.isEmpty &&
            no.arguments.isEmpty &&
            done.block == join.id &&
            other.block == join.id &&
            join.end is Return &&
            entry.definitions.every((d) => !alloc.needed(d.$1, d.$2)) &&
            fallback.definitions.every((d) => d.$2 is ConstI64)) {
      final moves = alloc.edgeMoves(other);
      if (moves.length == 1 &&
          moves.single.bits != null &&
          moves.single.to == const Location.inRegister(_ax) &&
          !entry.parameters.any((p) => alloc.locations[p] == moves.single.to)) {
        _move(moves.single);
        labels[fallback.id] = labels[join.id]!;
        return [entry, work, join];
      }
    }
    return blocks;
  }

  // Flags have no live range between LIR operations. Use destructive
  // arithmetic for an expiring operand and LEA for three distinct places.
  /// Whether ZF tells whether the sum is zero. LEA leaves the flags.
  bool _add(int d, ValueId left, ValueId right) {
    if (_immediate(left) != null && _immediate(right) == null) {
      (left, right) = (right, left);
    }
    final base = _read(left, _tmp);
    if (_immediate(right) case final n?) {
      if (d == base && (n == 1 || n == -1)) {
        a._reg(0xff, n > 0 ? 0 : 1, d);
        return true;
      }
      a.lea(d, Memory(base, offset: n));
      return false;
    }
    final index = _read(right, _other);
    if (base == d || index == d) {
      a.binary(.add, d, base == d ? index : base);
      return true;
    }
    a.lea(d, Memory(base, index: index));
    return false;
  }

  /// Whether ZF tells whether the difference is zero.
  bool _subtract(int d, ValueId left, ValueId right) {
    if (_immediate(right) case final n? when X64Assembler.isImmediate(-n)) {
      final from = _read(left, _tmp);
      if (from != d) {
        a.lea(d, Memory(from, offset: -n));
        return false;
      }
      if (n == 1) {
        a._reg(0xff, 1, d);
      } else {
        a.binaryImmediate(.sub, d, n);
      }
      return true;
    } else if (_immediate(left) == 0) {
      _into(d, right);
      a.neg(d);
    } else {
      final result = alloc.locations[right] == Location.inRegister(d)
          ? _tmp
          : d;
      _into(result, left);
      a.binary(.sub, result, _read(right, _other));
      _copy(d, result);
    }
    return true;
  }

  // Return the first unconsumed definition.
  int _combine(List<(ValueId, WordOp)> ops, int i) {
    final (id, op) = ops[i];
    // DIV writes both words. Its register file reserves RDX even
    // while the quotient is moved into its allocated location.
    if (op is UnsignedDivideI64 &&
        _shift(alloc.constants[op.right]) == null &&
        alloc.locations[id] != const Location.inRegister(_dx)) {
      if (alloc.remainder(ops, i) case final result?) {
        _operation(id, op);
        _write(result, _dx);
        return i + 2;
      }
    }
    final sign = op is AddI64 && alloc.uses(id) == 2;
    if (sign ||
        (op is MulI64 ||
                op is AndI64 ||
                op is AddI64 ||
                op is StackSpace ||
                op is CompareI64 && alloc.needed(id, op)) &&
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
      final at = Memory(
        update.base,
        index: update.index,
        shift: update.words ? 3 : 0,
      );
      a.binaryAt(update.operation.opcode, at, update.mask);
      return i + 4;
    }
    return op is InitializeWord && !relative.containsKey(op.address)
        ? _clear(ops, i, op)
        : i;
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
    if (op is CompareI64 && alloc.negates(id, use)) {
      _boolean(d, _compare(op).inverse);
    } else if (op is MulI64 && use is AddI64 && use.left == id) {
      final factor = _immediate(op.right);
      if (factor == null) return false;
      final shift = _shift(factor - 1);
      final offset = _immediate(use.right);
      if (shift != null && shift <= 3 && offset != null) {
        final n = _read(op.left, _tmp);
        a.lea(d, Memory(n, index: n, shift: shift, offset: offset));
      } else if (!_shiftSum(d, id, op.left, factor, use.right)) {
        return false;
      }
    } else if (op is AddI64 && use is AddI64 && use.left == id) {
      final offset = _immediate(use.right);
      if (offset == null || _immediate(op.right) != null) return false;
      final base = _read(op.left, _tmp), index = _read(op.right, _other);
      a.lea(d, Memory(base, index: index, offset: offset));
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
      void testMask() {
        if (mask >= 0 && mask <= 255) {
          a.testByteImmediate(input, mask);
        } else {
          // The 64-bit form sign extends its 32-bit immediate.
          a._reg(0xf7, 0, input, wide: mask < 0);
          a._int32(mask);
        }
      }

      // Zeroing the result before TEST preserves its flags for CMOV.
      // Both the tested word and the alternative must still be readable.
      if (_immediate(use.ifTrue) == 0 &&
          d != input &&
          alloc.locations[use.ifFalse] != Location.inRegister(d)) {
        a._reg(0x31, d, d, wide: false);
        testMask();
        a.moveIf(.notEqual, d, _read(use.ifFalse, _other));
      } else {
        testMask();
        _select(d, use.ifTrue, use.ifFalse, .equal);
      }
    } else {
      return false;
    }
    if (!place.isRegister) _store(d, place.slot);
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

  // The zero test of a difference can branch directly on CMP.
  X64Condition? _branchOnArithmetic(WordOp op) {
    if (op is LoadAcquire32) {
      a._compareToZero(_access(op.address, 0), byte: false);
      return .notEqual;
    }
    if (op is SubI64) return _compare(EqualI64(op.left, op.right)).inverse;
    if (op is AddI64) {
      final offset = _immediate(op.right);
      if (offset != null && X64Assembler.isImmediate(-offset)) {
        a.binaryImmediate(.cmp, _read(op.left, _tmp), -offset);
        return .notEqual;
      }
    }
    return null;
  }

  // XOR must precede the test. No input of the condition or the
  // surviving alternative may be in the register that it clears.
  void _choose(int d, ValueId condition, ValueId yes, ValueId no) {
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
        a.moveIf(clear ? test.inverse : test, d, _read(alternative, _other));
        return;
      }
    }
    _select(d, yes, no, _condition(condition));
  }

  void _select(int d, ValueId ifTrue, ValueId ifFalse, X64Condition holds) {
    if (alloc.locations[ifTrue] == Location.inRegister(d)) {
      a.moveIf(holds.inverse, d, _read(ifFalse, _other));
    } else {
      _into(d, ifFalse);
      a.moveIf(holds, d, _read(ifTrue, _other));
    }
  }

  // XMM15 is reserved for the emitter. MOVUPS permits an unaligned
  // address and MOVSD writes exactly the last word of an odd run.
  int _clear(List<(ValueId, WordOp)> ops, int i, InitializeWord first) {
    var j = i;
    while (j < ops.length) {
      final op = ops[j].$2;
      if (op is! InitializeWord ||
          op.address != first.address ||
          op.offset != first.offset + 8 * (j - i) ||
          _immediate(op.value) != 0) {
        break;
      }
      j++;
    }
    if (j - i < 2) return i;
    const zero = _floatTemp - _xmm;
    final base = _read(first.address, _tmp);
    final offset = alloc.offsetOf(first.address, first.offset);
    Memory at(int k) => Memory(base, offset: offset + 8 * (k - i));
    a.sse(.pxor, zero, zero);
    for (var k = i; k + 1 < j; k += 2) {
      a.storeVector(zero, at(k));
    }
    if ((j - i).isOdd) a.store(zero, at(j - 1), float: true);
    return j;
  }

  // POPCNT is optional on the baseline target. Sum pairs, nibbles,
  // then bytes. Multiplication puts the total in the high byte.
  void _population(int d, ValueId value) {
    _into(d, value);
    final shifted = d == _tmp ? _ax : _tmp;
    if (d == _tmp) _copy(_floatTemp, _ax);
    void part(int bits) {
      a
        ..mov(shifted, d)
        ..shiftImmediate(.shr, shifted, bits);
    }

    part(1);
    a
      ..constant(_other, 0x5555555555555555)
      ..binary(.and, shifted, _other)
      ..binary(.sub, d, shifted);
    part(2);
    a
      ..constant(_other, 0x3333333333333333)
      ..binary(.and, shifted, _other)
      ..binary(.and, d, _other)
      ..binary(.add, d, shifted);
    part(4);
    a
      ..binary(.add, d, shifted)
      ..constant(_other, 0x0f0f0f0f0f0f0f0f)
      ..binary(.and, d, _other)
      ..constant(_other, 0x0101010101010101)
      ..imul(d, _other)
      ..shiftImmediate(.shr, d, 56);
    if (d == _tmp) _copy(_ax, _floatTemp);
  }

  void _logic(int d, ValueId left, ValueId right, Alu kind) {
    if (kind == .xor && _immediate(right) == -1) {
      _into(d, left);
      a._reg(0xf7, 2, d); // NOT r64
    } else if (_immediate(right) case final n? when kind == Alu.and) {
      if (n == 255) {
        a.extendByte(d, _read(left, _tmp));
      } else {
        _into(d, left);
        // A register AND saves at least three bytes per imm32. Two
        // such uses pay for loading the six-byte scratch constant.
        if (n > 127 && alloc.uses(right) > 2) {
          if (a.literalOf(_other) != n) a.constant(_other, n);
          a.binary(kind, d, _other);
        } else {
          a.binaryImmediate(kind, d, n);
        }
      }
    } else if (alloc.locations[right] == Location.inRegister(d)) {
      a.binary(kind, d, _read(left, _other));
    } else {
      _into(d, left);
      a.binary(kind, d, _read(right, _other));
    }
  }

  void _shiftLeft(int d, ValueId left, ValueId right) {
    // A single bit needs no fixed count register. Negating it gives
    // a high mask with the same number of low zeros.
    final bits = alloc.constants[left];
    if (bits == 1 || bits == -1) {
      final index = _read(right, _other);
      final target = index == d ? _tmp : d;
      a.binary(.xor, target, target);
      a.setBit(target, index);
      if (bits == -1) a.neg(target);
      _copy(d, target);
      return;
    }
    const cx = X64Assembler.rcx;
    final count = alloc.locations[right];
    final save = d != cx && count != const Location.inRegister(cx);
    // A dying count can share the result. Read it before writing the
    // destination, unless moving it to RCX would overwrite the input.
    final aliases = count == Location.inRegister(d);
    final early =
        aliases && alloc.locations[left] != const Location.inRegister(cx);
    final result = d == cx || (aliases && !early) ? _tmp : d;
    if (!early) _into(result, left);
    if (save) _copy(_other, cx);
    _into(cx, right);
    if (early) _into(result, left);
    a.shiftByCl(.shl, result);
    if (save) _copy(cx, _other);
    _copy(d, result);
  }

  void _subProduct(int d, ValueId id, SubProductI64 op) {
    final SubProductI64(:from, :left, :right) = op;
    if (alloc.constants[right] case final n?
        when X64Assembler.isImmediate(-n)) {
      final base = _read(from, _tmp), index = _read(left, _other);
      final shift = _shift(-n);
      if (shift != null && shift <= 3) {
        a.lea(d, Memory(base, index: index, shift: shift));
      } else if (shift != null &&
          base != index &&
          (index == _other || alloc.consumesWord(left, id))) {
        a.shiftImmediate(.shl, index, shift);
        if (d == base) return a.binary(.add, d, index);
        if (d == index) return a.binary(.add, d, base);
        a.lea(d, Memory(base, index: index));
      } else {
        a.imulImmediate(_other, index, -n);
        a.lea(d, Memory(base, index: _other));
      }
    } else {
      _multiply(_other, left, right);
      _into(d, from);
      a.binary(.sub, d, _other);
    }
  }
}
