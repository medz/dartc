part of 'emitter.dart';

/// In place of a bit that a branch tests: all of the low half.
const _lowHalf = -1;

extension on FunctionEmitter {
  /// Stores and selects accept XZR without materializing zero.
  int _wordRegister(ValueId value, [int scratch = _right]) =>
      _allocation.constants[value] == 0 ? zero : _read(value, scratch);

  /// The register whose bits a store of [value] writes, of either bank.
  int _stored(ValueId value, [int scratch = _right]) =>
      _allocation.doubles.contains(value)
      ? _read(value, scratch == _right ? _doubleScratch : d0 + 30)
      : _wordRegister(value, scratch);

  void _shift(ValueId id, int d, ValueId left, ValueId right) {
    final n = _read(left, _left), bits = _allocation.constants[right];
    _words.add(
      bits == null
          ? shiftLeftRegister(d, n, _read(right, _right))
          : shiftLeft(d, n, bits & 63),
    );
    if (bits != null) {
      _shiftSource = (id, _words.length - 1, n, leftBy(bits & 63));
    }
  }

  /// Whether the last word subtracts, so that it can set the flags.
  bool _subtract(int d, ValueId left, ValueId right) {
    if (_allocation.constants[left] == -1) {
      _words.add(complement(d, _read(right, _right)));
      return false;
    }
    if (_takeShift(right, left, halves: _allocation.constants[left] != 0) case (
      final m,
      final form,
    )) {
      _words.add(subRegisters(d, _wordRegister(left, _left), m) | form);
      return true;
    }
    _words.add(switch (_immediate(right, negated: true)) {
      final immediate? => addConstant(d, _read(left, _left), immediate),
      null => subRegisters(d, _wordRegister(left, _left), _read(right, _right)),
    });
    return true;
  }

  /// The definition after [indexed], if its operand and its scale fit the
  /// instructions.
  int? _update(IndexedUpdate indexed) {
    final (:base, :index, :shift, :update) = indexed;
    final WordUpdate(:operation, :operand, :width, :next) = update;
    if (shift != 0 && 1 << shift != width.bytes) return null;
    final bits = _allocation.constants[operand];
    final sums = operation == .add || operation == .subtract;
    final immediate = sums
        ? _immediate(operand, negated: operation == .subtract)
        : null;
    if (bits != null && immediate == null) return null;
    int word({required bool load}) => atIndex(
      _left,
      base,
      index,
      width.bytes,
      load: load,
      scaled: shift != 0,
    );
    final by = immediate == null ? _read(operand, _right) : 0;
    _words
      ..add(word(load: true))
      ..add(switch (operation) {
        .add || .subtract when immediate != null => addConstant(
          _left,
          _left,
          immediate,
        ),
        .and => Logic.and.registers(_left, _left, by),
        .or => Logic.orr.registers(_left, _left, by),
        .xor => Logic.eor.registers(_left, _left, by),
        .add => addRegisters(_left, _left, by),
        .subtract => subRegisters(_left, _left, by),
      })
      ..add(word(load: false));
    return next;
  }

  /// Makes 2n+1 in two sums where the first tells the branch at [end] whether
  /// it fits. The other leaves the flags as they are.
  bool _tagInteger(List<(ValueId, WordOp)> defs, int i, Transfer end) {
    final made = _allocation.taggedInteger(defs, i, end);
    if (made == null) return false;
    final d = _target(made.tagged), n = _read(made.word, _left);
    _words
      ..add(settingAddFlags(addRegisters(d, n, n)))
      ..add(addImmediate(d, d, 1));
    _write(made.tagged, d);
    final test = _allocation.comparisons[(end as Branch).condition]!;
    _flags = {(_kindOf(test), test.left, test.right): .vc};
    return true;
  }

  int _combine(List<(ValueId, WordOp)> defs, int i, Transfer end) {
    if (_tagInteger(defs, i, end)) return defs.length - i;
    if (_sumWithCarry(defs, i)) return 1;
    if (_addCarry(defs, i) case final taken?) return taken;
    if (_allocation.indexedUpdate(defs, i) case final update?) {
      if (_update(update) case final next?) return next - i;
    }
    if (i + 1 == defs.length) return 0;
    final (id, first) = defs[i];
    var j = i + 1;
    if (first is StackSpace ||
        first is Comparison ||
        first is MulI64 ||
        first is ShiftLeftI64 ||
        first is ShiftRightI64) {
      while (j < defs.length && defs[j].$2 is ConstI64) {
        j++;
      }
      if (j == defs.length) return 0;
    }
    final (out, next) = defs[j];
    if (_allocation.doubles.contains(out) &&
        (next is SelectI64 || next is AddI64 || next is AndI64)) {
      return 0;
    }
    if (_scaledSum(defs, i, j)) return j - i + 1;
    if (_allocation.uses(id) == 1 && _allocation.uses(out) != 0) {
      if (_tested(id, first, defs[j])) return j - i + 1;
      if (first is SubI64 &&
          next is ShiftLeftI64 &&
          next.right == id &&
          _allocation.constants[next.left] == 1 &&
          _allocation.constants[first.left] == 63) {
        // Both shifts use the low six count bits. Select bit 63 - i
        // directly by shifting the high bit right by i.
        final d = _target(out);
        _constant(_left, 1 << 63);
        _words.add(shiftRightRegister(d, _left, _read(first.right, _right)));
        _write(out, d);
        return 2;
      }
      if (first is StackSpace && next is AddI64 && next.left == id) {
        final offset = _allocation.constants[next.right];
        if (offset != null && offset >= 0 && offset <= first.bytes) {
          final d = _target(out);
          _relative(d, sp, _bufferBase + _allocation.buffers[id]! + offset);
          _write(out, d);
          return j - i + 1;
        }
      }
      if (next is SelectI64 && _alters(id, first, out, next)) return 2;
    }
    if (first is DivideI64 &&
        _allocation.remainder(defs, i) != null &&
        _allocation.uses(out) != 0 &&
        _allocation.locations[id]!.isRegister) {
      final divisor = _allocation.constants[first.right];
      if (divisor != null && exponentOf(divisor) == null) {
        // The dividend remains live until MSUB. Neither the quotient
        // nor the dividend occupies the reserved constant register.
        final n = _read(first.left, _left), m = _read(first.right, _right);
        final q = _target(id), d = _target(out);
        _words
          ..add(
            (first is SignedDivideI64 ? divideSigned : divideUnsigned)(q, n, m),
          )
          ..add(subtractProduct(d, q, m, n));
        _write(out, d);
        return 2;
      }
    }
    return _paired(defs[i], defs[i + 1]) ? 2 : 0;
  }

  /// A choice can negate or increment its second value in one instruction.
  bool _alters(ValueId id, WordOp first, ValueId out, SelectI64 choice) {
    final SelectI64(:condition, :ifTrue, :ifFalse) = choice;
    final constants = _allocation.constants;
    if (condition == id || ifTrue != id && ifFalse != id) return false;
    if (first is SubI64 &&
        constants[first.left] == 0 &&
        ifTrue == id &&
        ifFalse == first.right) {
      final holds = _condition(condition);
      final d = _target(out);
      _words.add(negateIf(d, _read(first.right, _left), holds));
      _write(out, d);
      return true;
    }
    if (first is AddI64 && constants[first.right] == 1) {
      final holds = _condition(condition), last = ifFalse == id;
      final d = _target(out);
      _words.add(
        selectIncrement(
          d,
          _wordRegister(last ? ifTrue : ifFalse, _left),
          _wordRegister(first.left),
          last ? holds : holds.inverse,
        ),
      );
      _write(out, d);
      return true;
    }
    return false;
  }

  /// A negated comparison or a bit field takes one instruction.
  bool _tested(ValueId id, WordOp first, (ValueId, WordOp) following) {
    final (out, next) = following;
    if (!_allocation.needed(out, next)) return false;
    if (first is Comparison && _allocation.negates(id, next)) {
      final d = _target(out);
      _words.add(setIf(d, _compare(first).inverse));
      _write(out, d);
      return true;
    }
    if (_extract(id, first, next) case (final value, final low, final width)?) {
      final d = _target(out);
      _words.add(extractBits(d, _read(value, _left), low, width));
      _write(out, d);
      return true;
    }
    return false;
  }

  /// The bit field that two operations select: a value, the lowest bit, which
  /// is below zero for a shift left, and the width with its zeroes.
  (ValueId, int, int)? _extract(ValueId id, WordOp first, WordOp next) {
    final constants = _allocation.constants;
    switch ((first, next)) {
      case (
            ShiftRightI64(:final value, :final bits, signed: false),
            AndI64(:final left, :final right),
          )
          when left == id:
        final width = exponentOf((constants[right] ?? -1) + 1) ?? 0;
        return width == 0 || bits + width > 64 ? null : (value, bits, width);
      case (
            ShiftLeftI64(:final left, :final right),
            ShiftRightI64(:final value, :final bits, signed: false),
          )
          when value == id:
        final count = constants[right];
        if (count == null) return null;
        return (left, bits - (count & 63), 64 - bits);
      default:
        return null;
    }
  }

  void _mask(ValueId id, int d, ValueId left, ValueId right) {
    if (_narrow(d, left, right)) return;
    _logic(.and, d, left, right);
    _flagSource = (id, _words.length - 1, settingAndFlags);
    _bitSource = _selectedBit(id, left, right);
  }

  /// The low half of a word made just before for this alone needs no mask.
  /// The instruction that makes it clears the high half on 32-bit registers.
  bool _narrow(int d, ValueId left, ValueId right) {
    final constants = _allocation.constants;
    if (_lowSource case (final value, final word)
        when word == _words.length - 1 &&
            addsLow(_words[word]) &&
            _allocation.uses(value) == 1 &&
            (value == left && constants[right] == 0xffffffff ||
                value == right && constants[left] == 0xffffffff)) {
      _words.add(narrowed(_dropLast(), d));
      return true;
    }
    return false;
  }

  /// The bit that an AND with a power of two just selected, or [_lowHalf].
  (ValueId, int, int, int)? _selectedBit(
    ValueId id,
    ValueId left,
    ValueId right,
  ) {
    final (value, mask) = _allocation.constants.containsKey(left)
        ? (right, left)
        : (left, right);
    final bit = switch (_allocation.constants[mask]) {
      const (1 << 63) => 63,
      0xffffffff => _lowHalf,
      final bits? => exponentOf(bits),
      null => null,
    };
    return bit == null || _allocation.uses(id) != 1
        ? null
        : (id, _words.length - 1, (_words.last >> 5) & 31, bit);
  }

  (ValueId, int)? _factor(MulI64 op) {
    final constants = _allocation.constants;
    if (constants[op.right] case final n?) return (op.left, n);
    if (constants[op.left] case final n?) return (op.right, n);
    return null;
  }

  /// Whether the last word multiplies or adds, not only shifts.
  bool _multiply(int d, MulI64 op) {
    if (_factor(op) case (final value, final n)) {
      if (exponentOf(n) case final shift?) {
        _words.add(shiftLeft(d, _read(value, _left), shift));
        return false;
      }
      if (exponentOf(n - 1) case final shift?) {
        final x = _read(value, _left);
        _words.add(addRegisters(d, x, x, shift));
        return true;
      }
    }
    _words.add(multiply(d, _read(op.left, _left), _read(op.right, _right)));
    return true;
  }

  int? _resident(ValueId value) {
    final at = _allocation.locations[value];
    return at != null && at.isRegister && at.register < d0 ? at.register : null;
  }

  // MADD reads all three registers before replacing the destination.
  // Materialize two constants only if each needs one instruction or
  // the separate multiply and add already need both in registers.
  (int, int, int)? _sumOperands(
    MulI64 product,
    ValueId other,
    (ValueId, int)? factor,
  ) {
    if (factor == null) {
      final n = _resident(product.left), m = _resident(product.right);
      final addend = _allocation.constants[other];
      final a = addend == null || addend.bitLength > 16
          ? _resident(other)
          : _right;
      if (n == null || m == null || a == null) return null;
      if (addend != null) _constant(a, addend);
      return (n, m, a);
    }
    final value = _resident(factor.$1);
    final addend = _allocation.constants[other];
    if (value == null || exponentOf(factor.$2 - 1) != null) return null;
    final short =
        addend != null && addend.bitLength <= 16 && factor.$2.bitLength <= 16;
    if (!short &&
        (addend != null && _immediate(other) != null ||
            exponentOf(factor.$2 + 1) != null)) {
      return null;
    }
    _constant(_left, factor.$2);
    return (value, _left, _read(other, _right));
  }

  /// A shift serving one addition or subtraction can be an operand.
  /// In word arithmetic (2^k - 1)x + y = (y - x) + (x << k).
  bool _scaledSum(List<(ValueId, WordOp)> defs, int i, int j) {
    final (id, scale) = defs[i];
    if (scale is! MulI64 &&
        scale is! ShiftLeftI64 &&
        scale is! UnsignedDivideI64) {
      return false;
    }
    final (out, op) = defs[j];
    final other = switch (op) {
      AddI64(:final left, :final right) ||
      SubI64(:final left, :final right) when right == id => left,
      AddI64(:final left, :final right) when left == id => right,
      _ => null,
    };
    if (other == null ||
        _allocation.uses(id) != 1 ||
        _allocation.uses(out) == 0) {
      return false;
    }
    final factor = switch (scale) {
      MulI64() => _factor(scale),
      ShiftLeftI64(:final left, :final right) => (
        left,
        1 << ((_allocation.constants[right] ?? 0) & 63),
      ),
      UnsignedDivideI64(:final left, :final right) => (
        left,
        _allocation.constants[right] ?? 0,
      ),
      _ => null,
    };
    if (factor != null && factor.$2 <= 1) return false;
    final d = _target(out);
    final shift = factor == null ? null : exponentOf(factor.$2);
    if (factor == null || shift == null) {
      if (scale is! MulI64 || op is! AddI64) return false;
      if (_sumOperands(scale, other, factor) case (final n, final m, final a)) {
        _words.add(addProduct(d, n, m, a));
        _lowSource = (out, _words.length - 1);
        _write(out, d);
        return true;
      }
      if (factor == null) return false;
      final bits = exponentOf(factor.$2 + 1);
      if (bits == null) return false;
      // 3x and a small constant take two additions without a register.
      if (exponentOf(factor.$2 - 1) != null && _immediate(other) != null) {
        return false;
      }
      final a = _read(factor.$1, _left), b = _read(other, _right);
      _words
        ..add(subRegisters(_right, b, a))
        ..add(addRegisters(d, _right, a, bits));
      _lowSource = (out, _words.length - 1);
    } else {
      // LSL and ADD immediate use no extra register for the addend.
      if (scale is! UnsignedDivideI64 &&
          op is AddI64 &&
          _immediate(other) != null &&
          _allocation.constants[other] != 0) {
        return false;
      }
      final combine = op is SubI64 ? subRegisters : addRegisters;
      final a = _wordRegister(other, _left), b = _read(factor.$1, _right);
      final word = combine(d, a, b, shift);
      final divided = scale is UnsignedDivideI64;
      _words.add(divided ? logicalRight(word) : word);
      _lowSource = (out, _words.length - 1);
    }
    _write(out, d);
    return true;
  }

  bool _clearBits((ValueId, WordOp) current, (ValueId, WordOp) next) {
    final (firstId, first) = current;
    final (second, op) = next;
    if ((first, op)
        case (
          XorI64(:final left, :final right),
          AndI64(left: final bits, right: final mask),
        )
        when bits == firstId &&
            _allocation.constants[right] == -1 &&
            _allocation.uses(firstId) == 1 &&
            _allocation.uses(second) > 0) {
      final d = _target(second);
      _words.add(clearBits(d, _read(mask, _left), _read(left, _right)));
      _write(second, d);
      return true;
    }
    return false;
  }

  /// Combines an address and its only load or two adjacent word accesses.
  /// Two loads pair when both results go to
  /// distinct registers and the first does not replace the base, which the
  /// second load would otherwise read.
  bool _paired((ValueId, WordOp) current, (ValueId, WordOp) next) {
    final (firstId, first) = current;
    final (second, op) = next;
    if (_clearBits(current, next)) return true;
    if (_allocation.indexedAccess(current, next) case (
      :final base,
      :final index,
      :final bytes,
      offset: 0,
    )) {
      if (bytes == 16) {
        _lanesAtIndex(second, op, base, index);
      } else if (op is StoreWord) {
        final value = _stored(op.value);
        _words.add(atIndex(value, base, index, bytes, load: false));
      } else {
        final d = _target(second);
        _words.add(atIndex(d, base, index, bytes, load: true));
        _write(second, d);
      }
      return true;
    }
    if (first is SubProductI64 && _allocation.uses(firstId) == 1) {
      if (_atIndex(firstId, first, second, op)) return true;
    }
    return _pairAt(current, next);
  }

  /// An access at a scaled index. A spilled index and a spilled value would
  /// need the same scratch register.
  bool _atIndex(ValueId at, SubProductI64 sum, ValueId id, WordOp op) {
    final (address, bytes) = switch (op) {
      LoadWord(:final address, :final width, offset: 0) ||
      StoreWord(
        :final address,
        :final width,
        offset: 0,
      ) => (address, width.bytes),
      LoadReference(:final address, offset: 0) => (address, 8),
      LoadLanes(:final address, offset: 0) ||
      StoreLanes(:final address, offset: 0) => (address, 16),
      _ => (null, 0),
    };
    if (address != at || _allocation.constants[sum.right] != -bytes) {
      return false;
    }
    if (bytes == 16) {
      final base = _read(sum.from, _left), index = _read(sum.left, _right);
      _lanesAtIndex(id, op, base, index, scaled: true);
      return true;
    }
    if (op case StoreWord(:final value)) {
      final spilled = [
        for (final v in [sum.left, value])
          if (_allocation.locations[v]?.isRegister != true) v,
      ];
      if (spilled.isNotEmpty && _allocation.constants[value] != 0) return false;
      final base = _read(sum.from, _left), index = _read(sum.left, _right);
      final t = _stored(value);
      _words.add(atIndex(t, base, index, bytes, load: false, scaled: true));
      return true;
    }
    if (_allocation.uses(id) == 0) return false;
    final d = _target(id);
    final base = _read(sum.from, _left), index = _read(sum.left, _right);
    _words.add(atIndex(d, base, index, bytes, load: true, scaled: true));
    _write(id, d);
    return true;
  }

  bool _pairAt((ValueId, WordOp) current, (ValueId, WordOp) next) {
    final (firstId, first) = current;
    final (second, op) = next;
    final (address, delta, other, reverse) = switch ((first, op)) {
      (
        StoreWord(:final address, width: .word, :final offset),
        StoreWord(address: final other, width: .word, offset: final after),
      )
          when after == offset + 8 =>
        (address, offset, other, false),
      (
        LoadWord(:final address, width: .word, :final offset) ||
            LoadReference(:final address, :final offset),
        LoadWord(address: final other, width: .word, offset: final after) ||
            LoadReference(address: final other, offset: final after),
      )
          when after == offset + 8 || after == offset - 8 =>
        (address, after < offset ? after : offset, other, after < offset),
      _ => (null, 0, null, false),
    };
    if (address == null || address != other) return false;
    if (_allocation.pageBases.contains(address)) return false;
    final offset = _allocation.offsetOf(address, delta);
    if (offset % 8 != 0 || offset < -512 || offset > 496) return false;
    if (first case StoreWord(value: final a)) {
      final StoreWord(value: b) = op as StoreWord;
      final doubles = _allocation.doubles;
      if (doubles.contains(a) != doubles.contains(b)) return false;
      final base = _read(address, _left);
      final left = _stored(a), right = _stored(b, 8);
      _words.add(pair(left, right, base, offset ~/ 8, load: false));
      return true;
    }
    final at = _allocation.locations[address];
    final (one, two) = (
      _allocation.locations[firstId],
      _allocation.locations[second],
    );
    if (at == null || one == null || two == null) return false;
    if (!at.isRegister || !one.isRegister || !two.isRegister) return false;
    if ((one.register < d0) != (two.register < d0)) return false;
    if (one.register == two.register || one.register == at.register) {
      return false;
    }
    final (lo, hi) = reverse ? (two, one) : (one, two);
    _words.add(
      pair(lo.register, hi.register, at.register, offset ~/ 8, load: true),
    );
    return true;
  }
}
