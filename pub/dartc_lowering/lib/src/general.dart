part of '../dartc_lowering.dart';

extension on _Lowering {
  WordOp? _general(ValueId id, GeneralOp op) => switch (op) {
    ToGeneral(:final value, from: .integer, :final boxTag?) => _boxInteger(
      id,
      value,
      boxTag,
    ),
    ToGeneral(:final value, from: .boolean) => AddI64(
      _add(ShiftLeftI64(value, _number(2))),
      _number(falseWord),
    ),
    FromGeneral(:final value, to: .integer) => _unboxInteger(id, value),
    FromGeneral(:final value, to: .boolean) => ShiftRightI64(value, 2),
    ValueTag(:final value, :final tags) => _valueTag(id, value, tags),
    ToGeneral(:final value, from: .floating, :final boxTag?) => CopyI64(
      _box(value, boxTag),
    ),
    FromGeneral(:final value, to: .floating) => LoadWord(
      value,
      .word,
      heapFormat.offsetOf(0),
    ),
    ToGeneral(from: .floating) ||
    ToGeneral(from: .integer) => throw StateError('Unexpected $op'),
  };

  // num.== accepts both signs of zero and rejects every NaN, even
  // when its complete word equals that of the other operand.
  WordOp _equalDoubles(ValueId a, ValueId b) {
    // Every nonzero, non-NaN double has a unique representation.
    final constant = switch ((_sources[a], _sources[b])) {
      (IntLiteral(:final value), _) ||
      (_, IntLiteral(:final value)) => value & 0x7fffffffffffffff,
      _ => 0,
    };
    if (constant != 0 && constant <= 0x7ff0000000000000) return EqualI64(a, b);
    final magnitude = _number(0x7fffffffffffffff);
    final absolute = _add(AndI64(a, magnitude));
    final numeric = UnsignedLessI64(absolute, _number(0x7ff0000000000001));
    if (a == b) return numeric;
    final bothZero = _add(
      EqualI64(_add(AndI64(_add(OrI64(a, b)), magnitude)), _number(0)),
    );
    return OrI64(bothZero, _add(AndI64(_add(numeric), _add(EqualI64(a, b)))));
  }

  // An integer converts exactly iff its magnitude spans at most 53
  // significant bits. Unsigned magnitude also covers the minimum int.
  WordOp _equalIntDouble(ValueId n, ValueId d) {
    final zero = _number(0);
    final magnitude = _add(
      SelectI64(_add(SignedLessI64(n, zero)), _add(SubI64(zero, n)), n),
    );
    final padding = _add(
      AddI64(
        _add(CountZerosI64(magnitude)),
        _add(CountZerosI64(magnitude, trailing: true)),
      ),
    );
    final exact = _add(SignedLessI64(_number(10), padding));
    final same = _add(_equalDoubles(_add(SignedI64ToF64(n)), d));
    return AndI64(exact, same);
  }

  /// 2n+1 unless shifting loses the sign, otherwise a fresh box.
  Null _boxInteger(ValueId id, ValueId value, int tag) {
    final small = _add(AddI64(_add(AddI64(value, value)), _number(1)));
    final fits = _add(
      EqualI64(_add(ShiftRightI64(small, 1, signed: true)), value),
    );
    final box = _label(), join = _label();
    _split(Branch(fits, Edge(join, [small]), Edge(box)), box, const []);
    final object = _box(value, tag);
    _split(Jump(Edge(join, [object])), join, [id], cold: true);
  }

  ValueId _box(ValueId value, int tag) {
    final object = _add(
      CallDirect(
        allocateObject,
        [_number(tag), _number(heapFormat.allocationSize(1))],
        signature: const CallSignature(returnsReference: true),
        collects: true,
      ),
    );
    _add(StoreWord(object, value, .word, heapFormat.offsetOf(0)));
    return object;
  }

  Null _unboxInteger(ValueId id, ValueId value) {
    final small = _label(), box = _label(), join = _label();
    _split(
      Branch(_add(AndI64(value, _number(1))), Edge(small), Edge(box)),
      box,
      const [],
    );
    final large = _add(LoadWord(value, .word, heapFormat.offsetOf(0)));
    _split(Jump(Edge(join, [large])), small, const []);
    final word = _add(ShiftRightI64(value, 1, signed: true));
    _split(Jump(Edge(join, [word])), join, [id]);
  }

  /// Null, then the tag of an object, then an int or a bool by its low bit.
  Null _valueTag(ValueId id, ValueId value, GeneralTags tags) {
    final present = _label(), object = _label(), scalar = _label();
    final join = _label();
    _split(
      Branch(value, Edge(present), Edge(join, [_number(tags.none)])),
      present,
      const [],
    );
    final low = _add(AndI64(value, _number(7)));
    _split(Branch(low, Edge(scalar), Edge(object)), object, const []);
    final tag = _add(LoadWord(value, heapFormat.tagWidth));
    _split(Jump(Edge(join, [tag])), scalar, const []);
    final kind = _add(
      SelectI64(
        _add(AndI64(value, _number(1))),
        _number(tags.integer),
        _number(tags.boolean),
      ),
    );
    _split(Jump(Edge(join, [kind])), join, [id]);
  }
}

/// Widths known without reading a header. The UTF-16 length of a literal
/// is known too, including either half of a split surrogate pair.
Map<ValueId, ({bool wide, int? units})> _stringParts(MirFunction body) => {
  for (final b in body.blocks)
    for (final (id, op) in b.definitions)
      if (op case ConstantReference(text: final s?))
        id: (wide: s.codeUnits.any((u) => u > 0xff), units: s.length)
      else if (op case StaticCall(target: integerString || floatingString))
        id: (wide: false, units: null),
};

/// The decimal texts that one [JoinStrings] copies and nothing else sees, with
/// the tag of a narrow String. They stay in the frame, which holds only the
/// last one of a loop.
Map<ValueId, int> _joinedDigits(MirFunction body) {
  final joins = <ValueId, int>{}, uses = <ValueId, int>{};
  void count(Iterable<ValueId> values) {
    for (final v in values) {
      uses[v] = (uses[v] ?? 0) + 1;
    }
  }

  for (final b in body.blocks) {
    for (final (_, op) in b.definitions) {
      count(op.inputs);
      if (op is JoinStrings) {
        for (final v in op.values) {
          joins[v] = op.tags.narrow;
        }
      }
    }
    count(b.end.inputs);
  }
  return {
    for (final b in body.blocks)
      for (final (id, op) in b.definitions)
        if (op is StaticCall && op.target == integerString)
          if (uses[id] == 1) id: ?joins[id],
  };
}

extension on _Lowering {
  /// A narrow String in this frame. Its count is the length word of the view.
  WordOp _framedDigits(ValueId value, int narrow) {
    final before = heapFormat.count;
    final space = _add(StackSpace(before + decimalBufferBytes));
    final view = _add(CallDirect(decimalText, [value, _offset(space, before)]));
    final text = _offset(view, -before);
    _add(StoreWord(text, _number(narrow), .word32));
    return CopyI64(text);
  }

  ({BlockId block, ValueId wide, ValueId? payload}) _view(
    ValueId value,
    int tag,
  ) {
    if (_stringViews[value] case final view?
        when _bounds.dominators.dominates(view.block, _sourceBlock)) {
      return view;
    }
    final header = _add(LoadWord(value, heapFormat.tagWidth));
    return _stringViews[value] = (
      block: _sourceBlock,
      wide: _add(EqualI64(header, _number(tag))),
      payload: _indexedStrings.contains(value) ? _payload(value) : null,
    );
  }

  WordOp _stringLength(ValueId value, int tag) {
    final known = _strings[value];
    if (known?.units case final n?) return ConstI64(n);
    final size = _add(LoadWord(value, .word, heapFormat.count));
    if (known != null) {
      return known.wide ? ShiftRightI64(size, 1) : CopyI64(size);
    }
    return SelectI64(_view(value, tag).wide, _down(size, 1), size);
  }

  WordOp? _stringUnit(ValueId id, StringUnit op) {
    final known = _strings[op.value], i = op.index;
    final view = known == null ? _view(op.value, op.wideTag) : null;
    _add(RetainReference(op.value));
    final base = view?.payload ?? _payload(op.value);
    WordOp load(bool wide) {
      final at = wide ? SubProductI64(base, i, _number(-2)) : AddI64(base, i);
      return LoadWord(_add(at), wide ? .half : .byte);
    }

    if (view == null) return load(known!.wide);
    final small = _label(), large = _label(), join = _label();
    _split(Branch(view.wide, Edge(large), Edge(small)), large, []);
    _split(Jump(Edge(join, [_add(load(true))])), small, []);
    _split(Jump(Edge(join, [_add(load(false))])), join, [id]);
    return null;
  }

  /// The units of a narrow literal that a few stores can write in no more
  /// room than a call that copies them.
  List<int>? _shortUnits(ValueId part) => switch (_sources[part]) {
    ConstantReference(text: final s?)
        when s.length < 8 && s.codeUnits.every((u) => u <= 0xff) =>
      s.codeUnits,
    _ => null,
  };

  /// Sum UTF-16 lengths, then convert offsets to bytes at the selected
  /// width. Each part is still an owning reference across the allocation.
  Null _join(ValueId id, JoinStrings op) {
    final pieces = op.values;
    final wide = pieces.any((v) => _strings[v]?.wide == true);
    final tags = op.tags;
    late final narrow = _number(tags.narrow);
    final zero = _number(0);
    ValueId? allNarrow;
    ValueId units(ValueId part) {
      final known = _strings[part];
      if (known?.units case final n?) return _number(n);
      final size = _add(LoadWord(part, .word, heapFormat.count));
      if (known != null) return known.wide ? _down(size, 1) : size;
      final small = _add(EqualI64(_add(LoadWord(part, .word32)), narrow));
      if (!wide) {
        final before = allNarrow;
        allNarrow = before == null ? small : _add(AndI64(before, small));
      }
      return _add(SelectI64(small, size, _down(size, 1)));
    }

    final starts = <ValueId>[];
    var total = zero;
    for (final part in pieces) {
      starts.add(total);
      final count = units(part);
      total = total == zero ? count : _add(AddI64(total, count));
    }
    final test = allNarrow;
    ValueId select(ValueId a, ValueId b) => _add(SelectI64(test!, a, b));
    ValueId bytes(ValueId n) {
      if (n == zero || !wide && test == null) return n;
      final twice = _add(AddI64(n, n));
      return wide ? twice : select(n, twice);
    }

    final tag = wide
        ? _number(tags.wide)
        : test == null
        ? narrow
        : select(narrow, _number(tags.wide));
    _definitions.add((id, _storage(allocateString, tag, bytes(total))));
    for (final (i, part) in pieces.indexed) {
      if (_shortUnits(part) case final text? when !wide && test == null) {
        final at = _add(AddI64(_payload(id), starts[i]));
        _literalBytes(at, text);
        continue;
      }
      _add(
        CallDirect(copyString, [
          id,
          bytes(starts[i]),
          part,
        ], signature: stringSignatures[copyString]!),
      );
    }
  }
}
