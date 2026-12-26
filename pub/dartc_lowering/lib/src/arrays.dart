part of '../dartc_lowering.dart';

extension on _Lowering {
  WordOp? _arrayOperation(ValueId id, ArrayOp op) => switch (op) {
    NewArray() => _newArray(id, op),
    GrowArray() => _grow(op),
    ReadElement() => _readElement(op),
    WriteElement() => _writeElement(id, op),
    ElementCount(:final array, :final bytes) => _count(array, bytes),
    MoveElements() => _move(id, op),
    ClearElements() => _clear(op),
  };

  /// An array of references counts them, but one that is not cleared is made as
  /// its bytes are.
  WordOp? _newArray(ValueId id, NewArray op) {
    final NewArray(:classTag, :length, :reference, :cleared) = op;
    final tag = _number(classTag);
    if (cleared) {
      return reference
          ? _storage(allocateReferences, tag, length)
          : _storage(allocateBytes, tag, _wordBytes(length));
    }
    if (_knownSize(op) case final size?) {
      assert(!reference || _isFilledAtOnce(id, _bounds.literal(length)!));
      if (_shares.containsKey(id)) {
        _allocate(id, classTag, size);
      } else {
        _definitions.add((id, _storage(allocateObject, tag, _number(size))));
      }
    } else {
      final made = _storage(allocateUnset, tag, _wordBytes(length));
      if (!reference) return made;
      _definitions.add((id, made));
    }
    _add(
      StoreWord(
        id,
        reference ? length : _wordBytes(length),
        .word,
        heapFormat.count,
      ),
    );
    return null;
  }

  /// The size of a short array of a known length that is not cleared.
  int? _knownSize(NewArray op) => switch (_bounds.literal(op.length)) {
    final n? when !op.cleared && n < 1 << 12 => heapFormat.payload + 8 * n,
    _ => null,
  };

  /// Whether each of the [count] elements of the new [array] is written before
  /// the collector can run, as far as its block tells.
  bool _isFilledAtOnce(ValueId array, int count) {
    final block = function.blockTable[_sourceBlock]!;
    final written = <int>{};
    for (final (id, op) in block.definitions.skipWhile((d) => d.$1 != array)) {
      if (op is WriteElement && op.array == array) {
        if (_bounds.literal(op.index) case final i?) written.add(i);
      } else if (op is MoveElements && op.to == array) {
        return true;
      } else if (id != array && heapCalls.mayCollect(op)) {
        return written.length == count;
      }
    }
    return true;
  }

  WordOp _grow(GrowArray op) {
    final GrowArray(:array, :length, :used, :bytes) = op;
    // An array counts references or bytes.
    final count = bytes == 8 ? _wordBytes(length) : length;
    final kept = bytes == 1 ? used : _size(used);
    final shift = _number(bytes == null ? 3 : 0);
    return _onSpans(
      [array],
      CallDirect(
        growStorage,
        [array, _number(op.classTag), count, kept, shift, op.releases],
        signature: const CallSignature(references: {0}, returnsReference: true),
        collects: true,
      ),
    );
  }

  WordOp _count(ValueId array, int bytes) {
    final count = LoadWord(array, .word, heapFormat.count);
    return bytes == 1 ? count : ShiftRightI64(_add(count), bytes.bitLength - 1);
  }

  ValueId _size(ValueId count) {
    final (of, bytes) = _scaled(count);
    return _add(MulI64(of, _number(bytes)));
  }

  ValueId _place(ValueId array, ValueId index) {
    if (_bounds.literal(index) == 0) return _payload(array);
    final (of, bytes) = _scaled(index);
    return _add(SubProductI64(_payload(array), of, _number(-bytes)));
  }

  /// What the bytes of [count] elements of [size] bytes are a multiple of. A
  /// shift by two powers of two is one shift.
  (ValueId, int) _scaled(ValueId count, [int size = 8]) {
    switch (_sources[count]) {
      case IntMultiply(:final left, :final right):
        for (final (value, factor) in [(left, right), (right, left)]) {
          final n = _bounds.literal(factor) ?? 0;
          if (n > 0 && n < 1 << 24 && n & (n - 1) == 0) {
            return (value, size * n);
          }
        }
      case IntShiftLeft(:final left, :final right):
        final bits = _bounds.literal(right) ?? 24;
        if (bits < 24) return (left, size << bits);
      default:
        break;
    }
    return (count, size);
  }

  /// As many stores as a call takes instructions need no more room than it.
  WordOp _clear(ClearElements op) {
    final ClearElements(:array, :start, :count) = op;
    final words = _bounds.literal(count);
    if (words == null || words == 0 || words > 4) {
      return _onSpans(
        [array],
        CallDirect(fillBytes, [_place(array, start), _number(0), _size(count)]),
      );
    }
    final (address, offset) = _word(array, start);
    final zero = _number(0);
    for (var i = 1; i < words; i++) {
      _add(StoreWord(address, zero, .word, offset + 8 * i));
    }
    return StoreWord(address, zero, .word, offset);
  }

  // The elements may be younger than the array that they come to.
  Null _move(ValueId id, MoveElements op) {
    final MoveElements(:to, :from) = op;
    final arguments = [
      _place(to, op.at),
      _place(from, op.start),
      _size(op.count),
    ];
    _definitions.add((
      id,
      _onSpans([to, from], CallDirect(moveBytes, arguments)),
    ));
    if (op.reference && hasHeap) _add(CallDirect(rememberStore, [to]));
  }

  // Scaling a length past the arena could wrap to a small request. The
  // allocator refuses the largest word like any length it cannot hold.
  ValueId _wordBytes(ValueId length) {
    const limit = 1 << 60;
    final words = _bounds.literal(length);
    if (words != null && 0 <= words && words < limit) return _number(8 * words);
    return _add(
      SelectI64(
        _add(UnsignedLessI64(length, _number(limit))),
        _add(MulI64(length, _number(8))),
        _number(0x7fffffffffffffff),
      ),
    );
  }

  /// The address of an element and the offset the access has to add. What
  /// lies a number of elements apart shares one address until the next call.
  /// The collector finds the array through its own address, never this one.
  (ValueId, int) _word(ValueId array, ValueId index) {
    _add(RetainReference(array));
    final payload = _payloads[array];
    final first = payload == null ? heapFormat.payload : 0;
    final (from, words) = _ownIndices.contains((array, index))
        ? (index, 0)
        : _distance(index);
    if (from == null) return (payload ?? array, first + 8 * words);
    final address = (_elements[array] ??= {})[(from, 8)] ??= () {
      final (of, bytes) = _scaled(from);
      return _add(SubProductI64(payload ?? array, of, _number(-bytes)));
    }();
    return (address, first + 8 * words);
  }

  /// The indices that others than accesses of elements read as well, where no
  /// element nearby is accessed. An address made of what such an index is
  /// computed from would keep both alive.
  Set<(ValueId, ValueId)> _findOwnIndices() {
    final near = <ValueId, Map<ValueId?, Set<ValueId>>>{};
    final read = <ValueId>{};
    for (final block in function.blocks) {
      read.addAll(block.end.inputs);
      for (final (_, op) in block.definitions) {
        if (op
            case ReadElement(:final array, :final index) ||
                WriteElement(:final array, :final index)) {
          ((near[array] ??= {})[_distance(index).$1] ??= {}).add(index);
          read.addAll(op.inputs.where((v) => v != index));
        } else {
          read.addAll(op.inputs);
        }
      }
    }
    return {
      for (final MapEntry(key: array, value: groups) in near.entries)
        for (final indices in groups.values)
          if (indices.singleOrNull case final index? when read.contains(index))
            (array, index),
    };
  }

  /// A value and how far [index] lies beyond it, or from zero without one.
  (ValueId?, int) _distance(ValueId index) {
    int? near(ValueId v) => switch (_bounds.literal(v)) {
      final n? when n < 1 << 24 => n,
      _ => null,
    };
    if (near(index) case final n?) return (null, n);
    // An AArch64 access subtracts at most 256 bytes.
    return switch (_sources[index]) {
      IntAdd(:final left, :final right) when near(right) != null => (
        left,
        near(right)!,
      ),
      IntAdd(:final left, :final right) when near(left) != null => (
        right,
        near(left)!,
      ),
      IntSubtract(:final left, :final right) when (near(right) ?? 33) <= 32 => (
        left,
        -near(right)!,
      ),
      _ => (index, 0),
    };
  }

  void _keepPayload(ValueId array) {
    if (_addressed.contains(array)) _payloads[array] = _payload(array);
  }

  WordOp _readElement(ReadElement op) {
    final (address, offset) = _word(op.array, op.index);
    return op.reference
        ? LoadReference(address, offset)
        : LoadWord(address, .word, offset);
  }

  Null _writeElement(ValueId id, WriteElement op) {
    final (address, offset) = _word(op.array, op.index);
    _definitions.add((id, StoreWord(address, op.value, .word, offset)));
    if (!op.reference) return;
    if (_loneStores.contains(id) && _isAlone(op)) {
      _rememberElement(op.array, op.index);
    } else if (_covered.add(op.array)) {
      _remember(op.array, op.value);
    }
  }
}

/// The arrays that keep the address of their first element: every new list
/// of bytes, and an array from outside a loop that accesses its elements.
Set<ValueId> _arraysToAddress(MirFunction body) {
  final arrays = <ValueId>{};
  var words = false;
  for (final block in body.blocks) {
    for (final (id, op) in block.definitions) {
      if (op is NewByteList) arrays.add(id);
      words |= op is ReadElement || op is WriteElement;
    }
  }
  if (!words) return arrays;
  final blocks = body.blockTable;
  for (final loop in body.dominators.loops.values) {
    final own = {
      for (final id in loop) ...[
        ...blocks[id]!.parameters,
        for (final (value, _) in blocks[id]!.definitions) value,
      ],
    };
    for (final id in loop) {
      for (final (_, op) in blocks[id]!.definitions) {
        if (op case ReadElement(:final array) || WriteElement(:final array)
            when !own.contains(array)) {
          arrays.add(array);
        }
      }
    }
  }
  return arrays;
}
