part of '../dartc_lowering.dart';

extension on _Lowering {
  WordOp? _byteOperation(ValueId id, ByteListOp op) => switch (op) {
    ScanBytes() when _packed.containsKey(op.list) => _bitScan(id, op),
    CountZeroBytes() when _packed.containsKey(op.list) => _bitCount(id, op),
    NewByteList() when _packed.containsKey(id) => _bytes(
      op.classTag,
      _down(_offset(op.length, 7), 3),
    ),
    ScanBytes() => _scan(id, op),
    FillBits() => _fillBits(op),
    CountZeroBytes() => _countZeros(id, op),
    NewByteList(:final classTag, :final length) => _bytes(classTag, length),
    ReadByte(:final list, :final index) => LoadWord(
      _element(list, index),
      .byte,
    ),
    WriteByte(:final list, :final index, :final value) => StoreWord(
      _element(list, index),
      value,
      .byte,
    ),
  };

  WordOp _bytes(int tag, ValueId length) =>
      _storage(allocateBytes, _number(tag), length);

  WordOp _storage(Declaration service, ValueId tag, ValueId length) =>
      CallDirect(
        service,
        [tag, length],
        signature: const CallSignature(returnsReference: true),
        collects: true,
      );

  ValueId _payload(ValueId list) => _offset(list, heapFormat.payload);

  // A payload pointer is stable, but the collector must see its owner
  // across any intervening call. Only the header address is a root.
  ValueId _byteBase(ValueId list) {
    _add(RetainReference(list));
    return _payloads[list] ?? _payload(list);
  }

  ValueId _element(ValueId list, ValueId index) =>
      _add(AddI64(_byteBase(list), index));

  // The lowest set marker belongs to the first zero. Subtraction can
  // borrow out of that byte, but never into it from a nonzero prefix.
  Null _scan(ValueId id, ScanBytes op) {
    final test = _label(), word = _label(), more = _label(), found = _label();
    final tail = _label(), byte = _label(), next = _label(), done = _label();
    final i = _fresh(), j = _fresh();
    final base = _byteBase(op.list);
    final last = _offset(op.length, -8);
    _split(Jump(Edge(test, [op.start])), test, [i]);
    _split(
      Branch(_add(SignedLessI64(last, i)), Edge(tail, [i]), Edge(word)),
      word,
      [],
    );
    final w = _add(LoadWord(_add(AddI64(base, i)), .word));
    final bits = _markers(w, op.binary);
    _split(Branch(bits, Edge(found), Edge(more)), more, []);
    final after = _offset(i, 8);
    _split(Jump(Edge(test, [after])), found, []);
    final zeros = _add(CountZerosI64(bits, trailing: true));
    final offset = _down(zeros, 3);
    final first = _add(AddI64(i, offset));
    _split(Jump(Edge(done, [first])), tail, [j]);
    _split(
      Branch(_add(SignedLessI64(j, op.length)), Edge(byte), Edge(done, [j])),
      byte,
      [],
    );
    final value = _add(LoadWord(_add(AddI64(base, j)), .byte));
    _split(Branch(value, Edge(next), Edge(done, [j])), next, []);
    final following = _offset(j, 1);
    _split(Jump(Edge(tail, [following])), done, [id]);
    return null;
  }

  ValueId _markers(ValueId w, bool binary) {
    final ones = _number(0x0101010101010101);
    // With one bit per byte this subtraction has no borrow.
    if (binary) return _add(SubI64(ones, w));
    final less = _add(SubI64(w, ones));
    final flipped = _add(SubI64(_number(-1), w));
    return _add(
      AndI64(_add(AndI64(less, flipped)), _number(0x8080808080808080)),
    );
  }

  Null _fillBits(FillBits op) {
    final base = _byteBase(op.list);
    final packed = _packed.containsKey(op.list);
    final value = _add(CopyI64(_number(packed ? 1 : op.bit)));
    final start = packed ? _bitWindows(op, base, value) : op.start;
    final test = _label(), body = _label(), end = _label();
    final i = _fresh();
    _split(Jump(Edge(test, [start])), test, [i]);
    _split(
      Branch(_add(SignedLessI64(op.last, i)), Edge(end), Edge(body)),
      body,
      [],
    );
    if (packed) {
      _markBits(op.bit, _add(ShiftLeftI64(value, i)), base, i);
    } else {
      _add(StoreWord(_add(AddI64(base, i)), value, .byte));
    }
    final next = _add(AddI64(i, op.step));
    _split(Jump(Edge(test, [next])), end, []);
    return null;
  }

  Null _countZeros(ValueId id, CountZeroBytes op) {
    final test = _label(), body = _label(), done = _label();
    final i = _fresh(), total = _fresh();
    final base = _byteBase(op.list);
    final length = _add(SubI64(op.length, op.start));
    _split(Jump(Edge(test, [op.start, length])), test, [i, total]);
    _split(
      Branch(
        _add(SignedLessI64(i, op.length)),
        Edge(body),
        Edge(done, [total]),
      ),
      body,
      [],
    );
    final bit = _add(LoadWord(_add(AddI64(base, i)), .byte));
    final next = _offset(i, 1);
    _split(Jump(Edge(test, [next, _add(SubI64(total, bit))])), done, [id]);
    return null;
  }
}
