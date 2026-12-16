part of '../dartc_x86_64.dart';

extension on _Emitter {
  // Return the first unconsumed definition.
  int _memoryRun(List<(ValueId, WordOp)> ops, int i) {
    if (alloc.indexedUpdate(ops, i) case final update?) {
      final at = Memory(
        update.base,
        index: update.index,
        shift: update.words ? 3 : 0,
      );
      a.binaryAt(update.set ? .or : .and, at, update.mask);
      return i + 4;
    }
    if (alloc.wordSeries(ops, i) case final run?) {
      _series(run);
      return i + run.groups * 16;
    }
    final op = ops[i].$2;
    return op is InitializeWord ? _clear(ops, i, op) : i;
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
    Memory at(int k) => Memory(base, offset: first.offset + 8 * (k - i));
    a.sse(.pxor, zero, zero);
    for (var k = i; k + 1 < j; k += 2) {
      a.storeVector(zero, at(k));
    }
    if ((j - i).isOdd) a.store(zero, at(j - 1), float: true);
    return j;
  }

  void _series(WordSeries run) {
    const values = _floatTemp - _xmm, delta = values - 1;
    _constant(_xmm + values, run.start);
    _constant(_xmm + delta, run.start + run.step);
    a.sse(.punpcklqdq, values, delta);
    _constant(_xmm + delta, run.step * 2);
    final top = CodeLabel();
    a
      ..sse(.punpcklqdq, delta, delta)
      ..lea(_tmp, Memory(run.base, offset: run.offset))
      ..constant(_other, run.groups)
      ..bind(top);
    for (var i = 0; i < 4; i++) {
      a
        ..storeVector(values, Memory(_tmp, offset: i * 16))
        ..sse(.paddq, values, delta);
    }
    a
      ..binaryImmediate(.add, _tmp, 64)
      ..binaryImmediate(.sub, _other, 1)
      ..jumpIf(.notEqual, top);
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
    if (_immediate(right) case final n? when kind == Alu.and) {
      _into(d, left);
      a.binaryImmediate(kind, d, n);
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
}
