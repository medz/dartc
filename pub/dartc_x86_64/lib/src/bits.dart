part of '../dartc_x86_64.dart';

extension on _Emitter {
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
    final bits = alloc.constants[left] ?? _copies[left];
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
    final result = d == cx || count == Location.inRegister(d) ? _tmp : d;
    _into(result, left);
    if (save) _copy(_other, cx);
    _into(cx, right);
    a.shiftByCl(.shl, result);
    if (save) _copy(cx, _other);
    _copy(d, result);
  }
}
