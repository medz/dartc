part of '../dartc_lowering.dart';

/// Pack only arrays used entirely by binary bulk operations. The physical
/// byte count belongs to the tracing layout. Callers and index checks
/// continue to use the original element count.
Set<ValueId> _bitArrays(MirFunction body) {
  final lengths = <ValueId, ValueId>{
    for (final b in body.blocks)
      for (final (id, op) in b.definitions)
        if (op is NewByteList) id: op.length,
  };
  for (final b in body.blocks) {
    for (final (_, op) in b.definitions) {
      final owner = switch (op) {
        FillBits(:final list, bit: 0 || 1) => list,
        ScanBytes(binary: true, :final list, :final length) ||
        CountZeroBytes(
          :final list,
          :final length,
        ) when lengths[list] == length => list,
        _ => null,
      };
      for (final input in mirInputs(op)) {
        if (input != owner) lengths.remove(input);
      }
    }
    if (b.end case Return(:final value)) lengths.remove(value);
    if (b.end case Branch(:final condition)) lengths.remove(condition);
    for (final e in b.end.edges) {
      for (final v in e.arguments) {
        lengths.remove(v);
      }
    }
  }
  return lengths.keys.toSet();
}

extension on _Lowering {
  ValueId _literal(int v) => _add(ConstI64(v));
  ValueId _plus(ValueId a, int b) => _add(AddI64(a, _literal(b)));
  ValueId _down(ValueId v, int bits) =>
      _add(UnsignedDivideI64(v, _literal(1 << bits)));
  ValueId _multiple(ValueId i, int n) => _add(AndI64(i, _literal(-n)));
  ValueId _bitWord(ValueId base, ValueId i) =>
      _add(SubProductI64(base, _down(i, 6), _literal(-8)));

  ValueId _byteBase(ValueId list) {
    _add(RetainReference(list));
    return _payloads[list] ?? _payload(list);
  }

  // A partial last word has a zero at exactly the length. A full
  // last word can advance only to that same boundary on a miss.
  Null _bitScan(ValueId id, ScanBytes op) {
    BlockId block() => BlockId(_nextBlock++);
    final base = _byteBase(op.list);
    final test = block(),
        inspect = block(),
        miss = block(),
        hit = block(),
        done = block();
    final i = ValueId(_next++);
    _split(Jump(Edge(test, [op.start])), test, [i]);
    _split(
      Branch(_add(SignedLessI64(i, op.length)), Edge(inspect), Edge(done, [i])),
      inspect,
      [],
    );
    final word = _add(LoadWord(_bitWord(base, i), .word));
    final mask = _add(ShiftLeftI64(_literal(-1), i));
    final zeros = _add(AndI64(_add(XorI64(word, _literal(-1))), mask));
    final first = _multiple(i, 64);
    _split(Branch(zeros, Edge(hit), Edge(miss)), miss, []);
    _split(Jump(Edge(test, [_plus(first, 64)])), hit, []);
    final offset = _add(CountZerosI64(zeros, trailing: true));
    _split(Jump(Edge(done, [_add(AddI64(first, offset))])), done, [id]);
    return null;
  }

  // Count set bits in pairs, nibbles and bytes. No byte holds more
  // than eight, so the horizontal sum fits in the high byte.
  ValueId _ones(ValueId word) {
    ValueId mask(ValueId v, int c) => _add(AndI64(v, _literal(c)));
    final pairs = _add(SubI64(word, mask(_down(word, 1), 0x5555555555555555)));
    const part = 0x3333333333333333;
    final quarters = _add(
      AddI64(mask(pairs, part), mask(_down(pairs, 2), part)),
    );
    final bytes = mask(
      _add(AddI64(quarters, _down(quarters, 4))),
      0x0f0f0f0f0f0f0f0f,
    );
    return _down(_add(MulI64(bytes, _literal(0x0101010101010101))), 56);
  }

  Null _bitCount(ValueId id, CountZeroBytes op) {
    BlockId block() => BlockId(_nextBlock++);
    ValueId fresh() => ValueId(_next++);
    final base = _byteBase(op.list);
    final i = fresh(), result = fresh(), mask = fresh();
    final test = block(), word = block(), done = block();
    final rest = _add(SubI64(op.length, op.start));
    final head = _add(ShiftLeftI64(_literal(-1), op.start));
    _split(Jump(Edge(test, [op.start, rest, head])), test, [i, result, mask]);
    _split(
      Branch(
        _add(SignedLessI64(i, op.length)),
        Edge(word),
        Edge(done, [result]),
      ),
      word,
      [],
    );
    final bits = _add(LoadWord(_bitWord(base, i), .word));
    final next = _plus(_multiple(i, 64), 64);
    final left = _add(SubI64(result, _ones(_add(AndI64(bits, mask)))));
    _split(Jump(Edge(test, [next, left, _literal(-1)])), done, [id]);
    return null;
  }
}

extension on _Lowering {
  // Each window starts with the byte containing the current bit. In
  // the worst alignment seven bits of the first byte precede it. A
  // stride through 56 therefore fits at least two marks in one word.
  ValueId _bitWindows(FillBits op, ValueId base) {
    BlockId block() => BlockId(_nextBlock++);
    ValueId fresh() => ValueId(_next++);
    final form = block(), test = block(), apply = block(), tail = block();
    final offset = fresh(), pattern = fresh(), i = fresh(), start = fresh();
    final step = op.step;
    final bound = _plus(op.last, -63);
    final sparse = _add(SignedLessI64(_literal(56), step));
    final small = block();
    _split(Branch(sparse, Edge(tail, [op.start]), Edge(small)), small, []);
    final zero = _literal(0);
    _split(
      Branch(step, Edge(form, [zero, zero]), Edge(tail, [op.start])),
      form,
      [offset, pattern],
    );
    final mask = _add(OrI64(pattern, _add(ShiftLeftI64(_literal(1), offset))));
    final delta = _add(AddI64(offset, step));
    final fits = _add(SignedLessI64(delta, _literal(57)));
    _split(
      Branch(fits, Edge(form, [delta, mask]), Edge(test, [op.start])),
      test,
      [i],
    );
    final short = _add(SignedLessI64(bound, i));
    _split(Branch(short, Edge(tail, [i]), Edge(apply)), apply, []);
    final shift = _add(AndI64(i, _literal(7)));
    _markBits(op.bit, _add(ShiftLeftI64(mask, shift)), base, i, wide: true);
    _split(Jump(Edge(test, [_add(AddI64(i, delta))])), tail, [start]);
    return start;
  }

  void _markBits(
    int bit,
    ValueId mask,
    ValueId base,
    ValueId at, {
    bool wide = false,
  }) {
    final field = bit == 1 ? mask : _add(XorI64(mask, _literal(-1)));
    final address = wide
        ? _add(AddI64(base, _down(at, 3)))
        : _bitWord(base, at);
    final old = _add(LoadWord(address, .word));
    final changed = _add(bit == 1 ? OrI64(old, field) : AndI64(old, field));
    _add(StoreWord(address, changed, .word));
  }
}
