part of '../dartc_lowering.dart';

extension on _Lowering {
  Null _fillBits(FillBits op) {
    BlockId block() => BlockId(_nextBlock++);
    ValueId fresh() => ValueId(_next++);
    final fixed = switch (_definitions.lastOrNull) {
      (final step, ConstI64(:final bits)) when step == op.step => bits,
      _ => null,
    };
    final base = _byteBase(op.list);
    final packed = _packed.containsKey(op.list);
    final unit = packed ? _add(CopyI64(_literal(1))) : null;
    var start = op.start;
    if (unit != null) {
      start = _bitWindows(op, base, unit);
    } else if (fixed == null || (fixed > 0 && fixed <= 4)) {
      final tail = block();
      if (fixed == null) {
        final small = block();
        final wide = _add(SignedLessI64(_add(ConstI64(4)), op.step));
        _split(Branch(wide, Edge(tail, [start]), Edge(small)), small, []);
      }
      start = fresh();
      _wordFill(op, base, tail, start, fixed);
    }

    // Guard both writes with a single comparison. A zero step
    // keeps writing the same element when the body is entered.
    final test = block(),
        both = block(),
        single = block(),
        one = block(),
        end = block();
    final p = fresh(), i = fresh();
    final bound = _add(SubI64(op.last, op.step));
    final delta = _add(AddI64(op.step, op.step));
    final second = packed ? null : _add(AddI64(base, op.step));
    final value = unit ?? _add(CopyI64(_literal(op.bit)));
    void store(ValueId at, [ValueId? other]) {
      if (packed) {
        _markBits(op.bit, _add(ShiftLeftI64(value, at)), base, at);
      } else {
        final address = _add(AddI64(other ?? base, at));
        _add(StoreWord(address, value, .byte));
      }
    }

    _split(Jump(Edge(test, [start])), test, [p]);
    _split(
      Branch(_add(SignedLessI64(bound, p)), Edge(single, [p]), Edge(both)),
      both,
      [],
    );
    store(p);
    store(packed ? _add(AddI64(p, op.step)) : p, second);
    final next = _add(AddI64(p, delta));
    _split(Jump(Edge(test, [next])), single, [i]);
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
