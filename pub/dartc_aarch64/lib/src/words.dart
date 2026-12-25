part of 'emitter.dart';

/// Operations on doubles, and on the bits of a word.
extension on FunctionEmitter {
  void _floating(ValueId id, WordOp operation) {
    final d = _target(id);
    switch (operation) {
      case SignedI64ToF64(:final value):
        _words.add(signedToDouble(d, _read(value, _left)));
      case ConvertFloat(:final value, :final narrow):
        _words.add(
          convertFloat(d, _read(value, _doubleScratch), narrow: narrow),
        );
      case AddI64(:final left):
        _words.add(negateDouble(d, _read(left, _doubleScratch)));
      case AndI64(:final left):
        _words.add(absoluteDouble(d, _read(left, _doubleScratch)));
      case SqrtF64(:final value):
        _words.add(sqrtDouble(d, _read(value, _doubleScratch)));
      case RoundF64(:final direction, :final value):
        _words.add(roundDouble(direction, d, _read(value, _doubleScratch)));
      case F64ToSignedI64(:final value):
        _words.add(doubleToSigned(d, _read(value, _doubleScratch)));
      case ProductF64():
        _product(d, operation);
      case BinaryF64(:final operation, :final left, :final right):
        final n = _read(left, _doubleScratch);
        final m = right == left ? n : _read(right, d0 + 30);
        _words.add(binaryDouble(operation, d, n, m));
      default:
        throw StateError('No operation on doubles: $operation');
    }
    _write(id, d);
  }

  void _product(int d, ProductF64 op) {
    final n = _read(op.left, _doubleScratch);
    final m = op.right == op.left ? n : _read(op.right, d0 + 30);
    final a = op.term == op.left ? n : _read(op.term, d0 + 29);
    _words.add(productDouble(op.mode, d, n, m, a));
  }

  /// The shift of [value] by the word before, which is taken back for the
  /// instruction that alone reads it. That reads the register and shifts it by
  /// the form, and [other] is its first operand.
  (int, int)? _takeShift(ValueId value, ValueId other, [Logic? logic]) {
    if (_shiftSource case (final id, final word, final register, final form)
        when id == value &&
            word == _words.length - 1 &&
            _allocation.uses(value) == 1 &&
            _takes(form, other, logic) &&
            (register != _left || _resident(other) != null)) {
      _dropLast();
      return (register, form);
    }
    return null;
  }

  /// Whether [logic], or without one an instruction that adds or subtracts,
  /// can shift by [form]. Only the latter extend a low half, to which the zero
  /// register would be SP, and only logic turns. On low halves alone that leaves zeros above, which is right where
  /// [other] has them too. AND would tell another sign by its flags.
  bool _takes(int form, ValueId other, Logic? logic) {
    if (form == extending) {
      return logic == null && _allocation.constants[other] != 0;
    }
    if (form < turnedBy(0)) return true;
    if (logic == null) return false;
    return form < turnedLowBy(0) || logic != .and && _turned.contains(other);
  }

  /// Adds two words, of which either can be shifted.
  int _sum(int d, ValueId left, ValueId right) {
    for (final (first, second) in [(left, right), (right, left)]) {
      if (_takeShift(second, first) case (final m, final form)) {
        return addRegisters(d, _read(first, _left), m) | form;
      }
    }
    return addRegisters(d, _read(left, _left), _read(right, _right));
  }

  void _logic(ValueId id, Logic logic, int d, ValueId left, ValueId right) {
    final constants = _allocation.constants;
    if (!constants.containsKey(left) && !constants.containsKey(right)) {
      for (final (first, second) in [(left, right), (right, left)]) {
        if (_takeShift(second, first, logic) case (final m, final form)) {
          _words.add(logic.registers(d, _read(first, _left), m) ^ form);
          if (form >= turnedLowBy(0)) _turned.add(id);
          return;
        }
      }
    }
    final swap = constants.containsKey(left);
    final n = _read(swap ? right : left, _left);
    final other = swap ? left : right, c = constants[other];
    if (logic == .eor && c == -1) {
      _words.add(complement(d, n));
      return;
    }
    final mask = c == null ? null : maskOf(c);
    _words.add(
      mask == null
          ? logic.registers(d, n, _read(other, _right))
          : logic.immediate(d, n, mask),
    );
  }

  /// The choice of a word, or of one that needs no register, as zero has one
  /// and the instruction can add one to that or invert it.
  int _choice(int d, ValueId ifTrue, ValueId ifFalse, Condition holds) {
    for (final (last, first, chosen) in [
      (ifFalse, ifTrue, holds),
      (ifTrue, ifFalse, holds.inverse),
    ]) {
      final make = switch (_allocation.constants[last]) {
        1 => selectIncrement,
        -1 => selectComplement,
        _ => null,
      };
      if (make != null) return make(d, _wordRegister(first), zero, chosen);
    }
    final a = _wordRegister(ifTrue, _left), b = _wordRegister(ifFalse);
    return select(d, a, b, holds);
  }

  /// Compares two words and gives the condition for [kind], which is another
  /// one if they change places.
  Condition _compareWords(ValueId left, ValueId right, Condition kind) {
    if (_takeShift(right, left) case (final m, final form)) {
      _words.add(compareRegisters(_read(left, _left), m) | form);
      return kind;
    }
    if (_takeShift(left, right) case (final m, final form)) {
      _words.add(compareRegisters(_read(right, _left), m) | form);
      return switch (kind) {
        .lt => .gt,
        .lo => .hi,
        final equal => equal,
      };
    }
    _words.add(compareRegisters(_read(left, _left), _read(right, _right)));
    return kind;
  }

  void _bits(ValueId id, int d, WordOp op) {
    switch (op) {
      case RotateRightI64(:final value, :final bits):
        final n = _read(value, _left);
        _words.add(rotateRight(d, n, bits));
        _shiftSource = (id, _words.length - 1, n, turnedBy(bits));
      case RotateRightI32(:final value, :final bits):
        final n = _read(value, _left);
        _words.add(rotateRightLow(d, n, bits));
        _shiftSource = (id, _words.length - 1, n, turnedLowBy(bits));
        _turned.add(id);
      case ShiftRightI64(:final value, :final bits, :final signed):
        final n = _read(value, _left);
        _words.add(
          signed ? shiftRightSigned(d, n, bits) : shiftRight(d, n, bits),
        );
        final form = rightBy(bits, signed: signed);
        _shiftSource = (id, _words.length - 1, n, form);
      case CountZerosI64(:final value, :final trailing):
        final src = _read(value, _left);
        if (trailing) _words.add(reverseBits(d, src));
        _words.add(leadingZeros(d, trailing ? d : src));
      case SwapBytesI64(:final value, :final width):
        final n = _read(value, _left);
        _words.add(reverseBytes(d, n, whole: width == .word));
        if (width == .half) _words.add(shiftRight(d, d, 16));
      case SignExtendI32(:final value):
        final n = _read(value, _left);
        _words.add(signExtendWord32(d, n));
        _shiftSource = (id, _words.length - 1, n, extending);
      case ZeroExtendI32(:final value):
        _words.add(moveWord32(d, _read(value, _left)));
      case PopulationI64(:final value):
        _words.addAll(population(d, _read(value, _left), _doubleScratch));
      case ShiftRightByI64(:final left, :final right, :final signed):
        final n = _read(left, _left), m = _read(right, _right);
        _words.add(
          signed
              ? shiftRightSignedRegister(d, n, m)
              : shiftRightRegister(d, n, m),
        );
      case MultiplyHighI64(:final left, :final right):
        _words.add(multiplyHigh(d, _read(left, _left), _read(right, _right)));
      default:
        throw StateError('No operation on bits: $op');
    }
  }
}
