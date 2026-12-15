part of '../dartc_lowering.dart';

extension on _Lowering {
  Null _fillBits(FillBits op) {
    BlockId block() => BlockId(_nextBlock++);
    ValueId fresh() => ValueId(_next++);
    final fixed = switch (_definitions.lastOrNull) {
      (final step, ConstI64(:final bits)) when step == op.step => bits,
      _ => null,
    };
    _add(RetainReference(op.list));
    final base = _payloads[op.list] ?? _payload(op.list);
    var start = op.start;
    if (fixed == null || (fixed > 0 && fixed <= 4)) {
      final tail = block();
      if (fixed == null) {
        final small = block();
        final wide = _add(SignedLessI64(_add(ConstI64(4)), op.step));
        _split(Branch(wide, Edge(tail, [start]), Edge(small)), small, []);
      }
      start = fresh();
      _wordFill(op, base, tail, start, fixed);
    }

    // Two independent addresses share one upper bound. The second
    // address is used only while first <= last - step.
    final test = block(),
        both = block(),
        single = block(),
        one = block(),
        end = block();
    final p = fresh(), q = fresh(), i = fresh();
    final bound = _add(SubI64(op.last, op.step));
    final delta = _add(AddI64(op.step, op.step));
    final second = _add(AddI64(start, op.step));
    final value = _add(CopyI64(_add(ConstI64(op.bit))));
    _split(Jump(Edge(test, [start, second])), test, [p, q]);
    _split(
      Branch(_add(SignedLessI64(bound, p)), Edge(single, [p]), Edge(both)),
      both,
      [],
    );
    void store(ValueId at) =>
        _add(StoreWord(_add(AddI64(base, at)), value, .byte));
    store(p);
    store(q);
    final a = _add(AddI64(p, delta)), b = _add(AddI64(q, delta));
    _split(Jump(Edge(test, [a, b])), single, [i]);
    _split(
      Branch(_add(SignedLessI64(op.last, i)), Edge(end), Edge(one)),
      one,
      [],
    );
    store(i);
    _split(Jump(Edge(end)), end, []);
    return null;
  }

  // For four or more stores per two words, set only the selected
  // lanes. A stride that does not divide 16 advances to the first
  // index beyond both words. Remaining bytes use the ordinary path.
  void _wordFill(
    FillBits op,
    ValueId base,
    BlockId tail,
    ValueId start,
    int? fixed,
  ) {
    BlockId block() => BlockId(_nextBlock++);
    ValueId fresh() => ValueId(_next++);
    final setup = block(), test = block(), body = block();
    final lo = fresh(), hi = fresh(), delta = fresh(), i = fresh();
    ValueId number(int v) => _add(ConstI64(v));
    for (var step = 1; step <= 4; step++) {
      if (fixed != null && step != fixed) continue;
      ValueId bits(int offset) {
        var mask = 0;
        for (var k = 0; k < 8; k++) {
          if ((k + offset) % step == 0) mask |= 1 << (8 * k);
        }
        return number(op.bit == 1 ? mask : ~mask);
      }

      final args = [bits(0), bits(8), number((16 + step - 1) ~/ step * step)];
      if (fixed != null) {
        _split(Jump(Edge(setup, args)), setup, [lo, hi, delta]);
        break;
      }
      final other = block();
      final matches = _add(EqualI64(op.step, number(step)));
      _split(Branch(matches, Edge(setup, args), Edge(other)), other, []);
    }
    if (fixed == null) {
      _split(Jump(Edge(tail, [op.start])), setup, [lo, hi, delta]);
    }
    final bound = _add(SubI64(op.last, number(15)));
    _split(Jump(Edge(test, [op.start])), test, [i]);
    _split(
      Branch(_add(SignedLessI64(bound, i)), Edge(tail, [i]), Edge(body)),
      body,
      [],
    );
    final address = _add(AddI64(base, i));
    void update(ValueId mask, int offset) {
      final w = _add(LoadWord(address, .word, offset));
      final bits = _add(op.bit == 1 ? OrI64(w, mask) : AndI64(w, mask));
      _add(StoreWord(address, bits, .word, offset));
    }

    update(lo, 0);
    update(hi, 8);
    _split(Jump(Edge(test, [_add(AddI64(i, delta))])), tail, [start]);
  }
}
