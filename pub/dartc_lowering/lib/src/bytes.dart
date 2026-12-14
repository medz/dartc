part of '../dartc_lowering.dart';

extension on _Lowering {
  WordOp? _byteOperation(ValueId id, ByteListOp op) => switch (op) {
    ScanBytes() => _scan(id, op),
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

  WordOp _bytes(int tag, ValueId length) => CallDirect(
    allocateBytes,
    [_add(ConstI64(tag)), length],
    signature: const CallSignature(returnsReference: true),
    collects: true,
  );

  ValueId _payload(ValueId list) =>
      _add(AddI64(list, _add(ConstI64(heapFormat.payload))));

  // A payload pointer is stable, but the collector must see its owner
  // across any intervening call. Only the header address is a root.
  ValueId _element(ValueId list, ValueId index) {
    _add(RetainReference(list));
    return _add(AddI64(_payloads[list] ?? _payload(list), index));
  }

  // The lowest set marker belongs to the first zero. Subtraction can
  // borrow out of that byte, but never into it from a nonzero prefix.
  Null _scan(ValueId id, ScanBytes op) {
    BlockId block() => BlockId(_nextBlock++);
    ValueId fresh() => ValueId(_next++);
    final test = block(), word = block(), more = block(), found = block();
    final tail = block(), byte = block(), next = block(), done = block();
    final i = fresh(), j = fresh();
    _add(RetainReference(op.list));
    final base = _payloads[op.list] ?? _payload(op.list);
    final last = _add(AddI64(op.length, _add(ConstI64(-8))));
    _split(Jump(Edge(test, [op.start])), test, [i]);
    _split(
      Branch(_add(SignedLessI64(last, i)), Edge(tail, [i]), Edge(word)),
      word,
      [],
    );
    final w = _add(LoadWord(_add(AddI64(base, i)), .word));
    final bits = _markers(w, op.binary);
    _split(Branch(bits, Edge(found), Edge(more)), more, []);
    final after = _add(AddI64(i, _add(ConstI64(8))));
    _split(Jump(Edge(test, [after])), found, []);
    final zeros = _add(CountZerosI64(bits, trailing: true));
    final offset = _add(UnsignedDivideI64(zeros, _add(ConstI64(8))));
    final first = _add(AddI64(i, offset));
    _split(Jump(Edge(done, [first])), tail, [j]);
    _split(
      Branch(_add(SignedLessI64(j, op.length)), Edge(byte), Edge(done, [j])),
      byte,
      [],
    );
    final value = _add(LoadWord(_add(AddI64(base, j)), .byte));
    _split(Branch(value, Edge(next), Edge(done, [j])), next, []);
    final following = _add(AddI64(j, _add(ConstI64(1))));
    _split(Jump(Edge(tail, [following])), done, [id]);
    return null;
  }

  ValueId _markers(ValueId w, bool binary) {
    final ones = _add(ConstI64(0x0101010101010101));
    // With one bit per byte this subtraction has no borrow.
    if (binary) return _add(SubI64(ones, w));
    final less = _add(SubI64(w, ones));
    final flipped = _add(SubI64(_add(ConstI64(-1)), w));
    return _add(
      AndI64(_add(AndI64(less, flipped)), _add(ConstI64(0x8080808080808080))),
    );
  }
}
