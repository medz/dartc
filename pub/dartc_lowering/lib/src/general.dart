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
    FromGeneral(to: .integer) when _unboxed[_sourceBlock] == id => null,
    FromGeneral(:final value, to: .integer) => _unboxInteger(id, value),
    FromGeneral(:final value, to: .boolean) => ShiftRightI64(value, 2),
    final ValueTag op => _valueTag(id, op),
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
    const magnitude = 0x7fffffffffffffff, infinity = 0x7ff0000000000000;
    for (final (value, other) in [(a, b), (b, a)]) {
      if (_sources[value] case IntLiteral(value: final bits)
          when bits & magnitude <= infinity) {
        // Every number but zero has a unique representation.
        return bits & magnitude != 0
            ? EqualI64(a, b)
            : EqualI64(_add(AndI64(other, _number(magnitude))), _number(0));
      }
    }
    return a == b ? LessF64(a, b, orEqual: true) : EqualF64(a, b);
  }

  // An int that rounds to the double and is what the double converts to
  // equals it. The greatest int rounds to 2^63, which converts back to it.
  WordOp _equalIntDouble(ValueId n, ValueId d) {
    final rounded = _add(EqualF64(_add(SignedI64ToF64(n)), d));
    final whole = _add(EqualI64(_add(F64ToSignedI64(.towardZero, d)), n));
    final below = _add(SignedLessI64(n, _number(0x7fffffffffffffff)));
    return AndI64(rounded, _add(AndI64(whole, below)));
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
        [_number(heapFormat.allocationSize(1)), _number(tag)],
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

  /// The tag of an object, then that of null, then an int or a bool by its low
  /// bit. The way of an object, the most common one, has only one jump.
  Null _valueTag(ValueId id, ValueTag op) {
    final ValueTag(:value, :tags, present: known) = op;
    assert(tags.integer == tags.boolean + 1);
    final absent = _label(), object = _label(), scalar = _label();
    final join = _label();
    if (!known) {
      final present = _label();
      _split(Branch(value, Edge(present), Edge(absent)), present, const []);
    }
    final low = _add(AndI64(value, _number(7)));
    _split(Branch(low, Edge(scalar), Edge(object)), object, const []);
    final tag = _add(LoadWord(value, heapFormat.tagWidth));
    final end = Jump(Edge(join, [tag]));
    if (known) {
      _split(end, scalar, const []);
    } else {
      _split(end, absent, const []);
      _split(Jump(Edge(join, [_number(tags.none)])), scalar, const []);
    }
    final kind = _add(
      AddI64(_add(AndI64(value, _number(1))), _number(tags.boolean)),
    );
    _split(Jump(Edge(join, [kind])), join, [id]);
  }
}

/// What is known of a String before the program runs: whether some of its units
/// do not fit in a byte, and how many there are.
final class const _StringPart({required final bool wide, final int? units});

/// Widths known without reading a header. The UTF-16 length of a literal
/// is known too, including either half of a split surrogate pair.
Map<ValueId, _StringPart> _stringParts(MirFunction body) => {
  for (final b in body.blocks)
    for (final (id, op) in b.definitions)
      if (op case ConstantReference(text: final s?))
        id: _StringPart(wide: s.codeUnits.any((u) => u > 0xff), units: s.length)
      else if (op case StaticCall(target: integerString || floatingString))
        id: const _StringPart(wide: false),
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

  /// The class of [value], if a block that leads here has read it and no call
  /// followed. Over a call a register costs more than another read.
  ValueId? _knownTag(ValueId value) {
    final dominators = _bounds.dominators;
    if (_tags[value] case _ReadTag(:final tag, :final home, :final calls)
        when dominators.dominates(home, _sourceBlock)) {
      for (var b = _sourceBlock; b != home; b = dominators.parent(b)) {
        if (_calls.containsKey(b)) return null;
      }
      if ((_calls[home] ?? 0) <= calls) return tag;
    }
    return null;
  }

  /// Reads the class of [value] into [id], unless it is known.
  WordOp _readTag(ValueId id, ValueId value) {
    if (_knownTag(value) case final tag?) return CopyI64(tag);
    _tags[value] = _ReadTag(id, _sourceBlock, _callCount);
    return LoadWord(value, heapFormat.tagWidth);
  }

  ValueId _tagOf(ValueId value) {
    if (_knownTag(value) case final tag?) return tag;
    final tag = _add(LoadWord(value, heapFormat.tagWidth));
    _tags[value] = _ReadTag(tag, _sourceBlock, _callCount);
    return tag;
  }

  WordOp _stringLength(ValueId value, int wide) {
    final known = _strings[value];
    if (known?.units case final n?) return ConstI64(n);
    final size = _add(LoadWord(value, .word, heapFormat.count));
    if (known != null) {
      return known.wide ? ShiftRightI64(size, 1) : CopyI64(size);
    }
    final isWide = _add(EqualI64(_tagOf(value), _number(wide)));
    return SelectI64(isWide, _half(size), size);
  }

  /// The units of a narrow literal that a few stores can write in no more
  /// room than a call that copies them.
  List<int>? _shortUnits(ValueId part) => switch (_sources[part]) {
    ConstantReference(text: final s?)
        when s.length < 8 && s.codeUnits.every((u) => u <= 0xff) =>
      s.codeUnits,
    _ => null,
  };

  /// The widths of the parts select a call that finds them all, unless they are
  /// known. Each part is an owning reference across the allocation.
  Null _join(ValueId id, JoinStrings op) {
    final pieces = op.values;
    final wide = pieces.any((v) => _strings[v]?.wide == true);
    if (!wide && pieces.any((v) => _strings[v] == null)) {
      return _joinAny(id, pieces);
    }
    final starts = <ValueId>[];
    ValueId? total;
    for (final part in pieces) {
      starts.add(total ?? _number(0));
      final count = _units(part, op.tags);
      total = total == null ? count : _add(AddI64(total, count));
    }
    ValueId bytes(ValueId n) => wide ? _add(AddI64(n, n)) : n;
    final tag = _number(wide ? op.tags.wide : op.tags.narrow);
    _definitions.add((id, _storage(allocateUnset, tag, bytes(total!))));
    for (final (i, part) in pieces.indexed) {
      if (_shortUnits(part) case final text? when !wide) {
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

  ValueId _units(ValueId part, GeneralTags tags) {
    final known = _strings[part];
    if (known?.units case final n?) return _number(n);
    final size = _add(LoadWord(part, .word, heapFormat.count));
    if (known != null) return known.wide ? _half(size) : size;
    final tag = _add(LoadWord(part, heapFormat.tagWidth));
    final narrow = _add(EqualI64(tag, _number(tags.narrow)));
    return _add(SelectI64(narrow, size, _half(size)));
  }

  Null _joinAny(ValueId id, List<ValueId> pieces) {
    final bytes = 8 * pieces.length;
    final area = _add(StackArguments(outgoing: bytes + 15 & -16));
    for (final (i, part) in pieces.indexed) {
      _add(StoreWord(area, part, .word, 8 * i));
    }
    _definitions.add((
      id,
      CallDirect(
        joinStrings,
        [area, _number(pieces.length)],
        signature: stringSignatures[joinStrings]!,
        collects: true,
      ),
    ));
    for (final part in pieces) {
      if (_sources[part] is! ConstantReference) _add(RetainReference(part));
    }
  }
}

/// The class of an object, the block that read it and the calls before that.
final class _ReadTag(final ValueId tag, final BlockId home, final int calls);
