part of '../dartc_x86_64.dart';

/// Word operations with a choice of instructions.
extension on _Emitter {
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
    final bits = alloc.constants[left];
    if (alloc.constants[right] case final count?) {
      final n = count & 63;
      if (bits != null) {
        _constant(d, bits << n);
      } else {
        _into(d, left);
        if (n != 0) a.shiftImmediate(.shl, d, n);
      }
      return;
    }
    // A single bit needs no fixed count register. Negating it gives
    // a high mask with the same number of low zeros.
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
