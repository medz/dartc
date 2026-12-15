part of '../dartc_lowering.dart';

/// A value check can precede the link read in a different block.
/// The largest offset supplies only a guess, never a layout guarantee.
Map<ValueId, int> _lastReads(MirFunction f) {
  final offsets = <ValueId, int>{};
  for (final b in f.blocks) {
    for (final (_, op) in b.definitions) {
      if (op is! ReadField) continue;
      final offset = heapFormat.offsetOf(op.field);
      if (offset > (offsets[op.receiver] ?? 0)) offsets[op.receiver] = offset;
    }
  }
  return offsets;
}

extension on _Lowering {
  /// A run of adjacent instances can be walked without waiting for the
  /// previous load to produce the next address. Always check the link first.
  /// The cold edge carries the actual reference, including null at the end.
  Transfer _walk(Jump back) {
    final edge = back.edge;
    for (final (value, op) in _definitions) {
      if (op is! LoadReference) continue;
      final i = edge.arguments.indexOf(value);
      if (i < 0) continue;
      final test = function.blocks.firstWhere((b) => b.id == edge.block);
      if (test.end is! Branch || test.parameters[i] != op.address) continue;
      final last = _lastFields[op.address] ?? op.offset;
      final earlier = _add(AddI64(op.address, _add(ConstI64(-last - 8))));
      final expected = [...edge.arguments]..[i] = earlier;
      final miss = BlockId(_nextBlock++);
      _cold.add((_blocks.length + 1, miss, [], back));
      final equal = _add(EqualI64(value, earlier));
      return Branch(equal, Edge(test.id, expected), Edge(miss));
    }
    return back;
  }

  /// A batch contains only complete objects. Its fields cannot be observed
  /// until construction finishes. Only the head crosses a collecting call.
  Null _chain(ValueId result, NewChain chain) {
    BlockId block() => BlockId(_nextBlock++);
    ValueId fresh() => ValueId(_next++);
    final miss = block(), loop = block(), more = block(), done = block();
    final size = heapFormat.allocationSize(chain.values.length);
    final n = chain.length, zero = _add(ConstI64(0));
    final width = _add(ConstI64(size));
    // Without a refill, no partial chain is live at an allocation.
    final bounds = everyAllocation
        ? null
        : inputs?.length(function.declaration, n);
    final single =
        bounds != null &&
        bounds.maximum > 0 &&
        bounds.maximum <= heapFormat.groupLength(size);
    final fixed = single && bounds.fixed;
    final ValueId i, tail, end, bytes;
    if (single) {
      i = tail = zero;
      if (fixed) {
        end = _add(ConstI64(bounds.maximum));
        bytes = _add(ConstI64(bounds.maximum * size));
      } else {
        _split(Branch(n, Edge(miss), Edge(more, [zero])), miss, []);
        end = n;
        bytes = _add(MulI64(n, width));
      }
    } else {
      i = fresh();
      tail = fresh();
      _split(Branch(n, Edge(miss, [zero, zero]), Edge(done, [zero])), miss, [
        i,
        tail,
      ]);
      end = _batchEnd(n, i, size, zero);
      bytes = _add(MulI64(_add(SubI64(end, i)), width));
    }
    final base =
        _destination ?? _reserve(fresh(), chain.classTag, bytes, batch: true);
    final j = fresh(), previous = fresh(), at = fresh();
    _split(Jump(Edge(loop, [base, tail, i])), loop, [at, previous, j]);

    final head = single ? result : fresh();
    final (last, paired) = _fillLinks(
      chain,
      j,
      at,
      previous,
      end,
      more,
      even: fixed && bounds.maximum.isEven,
    );
    final link = _add(paired ? ObjectAddress(at, width) : CopyI64(at));
    final after = _add(AddI64(at, paired ? _add(ConstI64(2 * size)) : width));
    _split(
      Branch(
        _add(EqualI64(last, end)),
        Edge(more, [link]),
        Edge(loop, [after, link, last]),
      ),
      more,
      [head],
    );
    if (!single) {
      _split(
        Branch(
          _add(EqualI64(end, n)),
          Edge(done, [head]),
          Edge(miss, [end, head]),
        ),
        done,
        [result],
      );
    }
    _young = {result};
    _allocation = null;
  }

  ValueId _batchEnd(ValueId n, ValueId i, int bytes, ValueId zero) {
    final count = everyAllocation ? 1 : heapFormat.batchLength(bytes);
    final through = _add(AddI64(i, _add(ConstI64(count))));
    final sooner = _add(SelectI64(_add(SignedLessI64(n, through)), n, through));
    return _add(SelectI64(_add(SignedLessI64(n, zero)), through, sooner));
  }

  (ValueId, bool) _fillLinks(
    NewChain chain,
    ValueId j,
    ValueId at,
    ValueId previous,
    ValueId end,
    BlockId more, {
    required bool even,
  }) {
    final value = _add(AddI64(j, _add(ConstI64(1))));
    final words = _wordsOf(chain, previous, value);
    var last = value;
    // Where a link occupies an odd number of words, its last write
    // and the header of the next link share a pair store.
    if (words.length.isOdd) {
      if (!even) {
        final one = BlockId(_nextBlock++), two = BlockId(_nextBlock++);
        final alone = _add(EqualI64(value, end));
        _split(Branch(alone, Edge(one), Edge(two)), one, []);
        _storeLinks(at, words);
        _split(Jump(Edge(more, [at])), two, [], cold: true);
      }
      last = _add(AddI64(j, _add(ConstI64(2))));
      _storeLinks(at, [...words, ..._wordsOf(chain, at, last)]);
    } else {
      _storeLinks(at, words);
    }
    return (last, words.length.isOdd);
  }

  List<ValueId> _wordsOf(NewChain chain, ValueId previous, ValueId value) => [
    _add(ConstI64(chain.classTag)),
    for (final (field, word) in chain.values.indexed)
      if (field == chain.link)
        previous
      else if (word == null)
        value
      else
        _add(ConstI64(word)),
  ];

  void _storeLinks(ValueId at, List<ValueId> words) {
    for (final (i, word) in words.indexed) {
      _add(StoreWord(at, word, .word, i * 8));
    }
  }
}

/// Consecutive fresh instances can take one grant. Between two allocations
/// permit only scalar computation and stores into this same group. No
/// safepoint may observe the grant before all its headers are installed.
typedef _Share = ({ValueId first, int index, int count});

Map<ValueId, _Share> _groups(BasicBlock<MirOp> block) {
  final groups = <ValueId, _Share>{};
  final batch = <ValueId>{};
  var width = 0;
  void finish() {
    if (batch.length > 1) {
      for (final (index, id) in batch.indexed) {
        groups[id] = (first: batch.first, index: index, count: batch.length);
      }
    }
    batch.clear();
  }

  for (final (id, op) in block.definitions) {
    switch (op) {
      case NewInstance(storage: .heap, :final fields):
        final bytes = heapFormat.allocationSize(fields);
        if (width != bytes || batch.length == heapFormat.batchLength(bytes)) {
          finish();
        }
        width = bytes;
        batch.add(id);
      case IntLiteral() || NullLiteral() || IntSubtract() || IntAdd():
        break;
      case WriteField(:final receiver) when batch.contains(receiver):
        break;
      default:
        finish();
    }
  }
  finish();
  return groups;
}
