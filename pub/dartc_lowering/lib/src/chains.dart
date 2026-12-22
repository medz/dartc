part of '../dartc_lowering.dart';

/// The smallest page on a supported target, which none maps at address zero.
const _unmappedBytes = 4096;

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
  /// The miss edge carries the actual reference, including null at the end,
  /// so no value of this trip stays live past its own block. A trip that
  /// first decides whether to leave predicts only after it decides to
  /// continue, and its miss, which a short walk takes at its last link,
  /// follows the prediction.
  Transfer _walk(Transfer end) {
    switch (end) {
      case Jump(:final edge):
        final guess = _walked(edge);
        if (guess == null) return end;
        final miss = _label();
        final carried = [for (final _ in edge.arguments) _fresh()];
        _cold.add((
          _blocks.length + 1,
          miss,
          carried,
          const [],
          Jump(Edge(edge.block, carried)),
        ));
        return guess(miss);
      case Branch(:final condition, :final yes, :final no):
        for (final (edge, other) in [(yes, no), (no, yes)]) {
          final guess = _walked(edge);
          if (guess == null) continue;
          final predicting = _label(), miss = _label();
          final carried = [for (final _ in edge.arguments) _fresh()];
          _split(
            edge == yes
                ? Branch(condition, Edge(predicting), other)
                : Branch(condition, other, Edge(predicting)),
            predicting,
            [],
          );
          _split(guess(miss), miss, carried);
          return Jump(Edge(edge.block, carried));
        }
        return end;
      case Return() || Catch():
        return end;
    }
  }

  /// Checks the edge's trip against the instance below the current one,
  /// when the edge carries the next reference this block loaded. A call
  /// after the load has already given it the time to arrive. The miss
  /// receives the edge's own arguments.
  Branch Function(BlockId miss)? _walked(Edge edge) {
    for (final (value, op) in _definitions.reversed) {
      if (op is CallDirect || op is CallAddress) return null;
      if (op is! LoadReference) continue;
      final i = edge.arguments.indexOf(value);
      if (i < 0) continue;
      final test = function.blocks.firstWhere((b) => b.id == edge.block);
      final last = _lastFields[op.address] ?? op.offset;
      final past = _pastNullTest(test, i, last + 8);
      final current = past == null
          ? test.parameters[i]
          : function.blocks.firstWhere((b) => b.id == past).parameters[i];
      if (test.end is! Branch || current != op.address) continue;
      return (miss) {
        final earlier = _offset(op.address, -last - 8);
        final expected = [...edge.arguments]..[i] = earlier;
        return Branch(
          _add(EqualI64(value, earlier)),
          Edge(past ?? test.id, expected),
          Edge(miss, edge.arguments),
        );
      };
    }
    return null;
  }

  /// No supported target maps the first page, where null points, so the
  /// word [distance] below a live instance is not null when that distance
  /// is below a page. A hit names such an instance and can enter past a
  /// header that only tests it for null and forwards its parameters.
  BlockId? _pastNullTest(BasicBlock<MirOp> test, int i, int distance) {
    if (distance >= _unmappedBytes) return null;
    if (_nullTest(test) case (final value, _, final no)
        when value == test.parameters[i] &&
            _sameEdge(no, Edge(no.block, test.parameters)) &&
            !_readOutside(test)) {
      return no.block;
    }
    return null;
  }

  /// Whether a block other than [test] reads what [test] receives or
  /// defines, which a trip past [test] would leave behind.
  bool _readOutside(BasicBlock<MirOp> test) {
    final own = {...test.parameters, for (final (v, _) in test.definitions) v};
    return function.blocks.any(
      (b) =>
          b.id != test.id &&
          [
            for (final (_, op) in b.definitions) ...op.inputs,
            ...b.end.inputs,
          ].any(own.contains),
    );
  }

  /// A batch contains only complete objects. Its fields cannot be observed
  /// until construction finishes. Only the head crosses a collecting call.
  Null _chain(ValueId result, NewChain chain) {
    final base = _heapBase;
    _links(result, chain);
    // An empty chain passes by the reservation and the address it uses.
    _heapBase = base;
    _covered = {result};
    _allocation = null;
  }

  void _links(ValueId result, NewChain chain) {
    final miss = _label(), loop = _label(), more = _label(), done = _label();
    final size = heapFormat.allocationSize(chain.values.length);
    final n = chain.length, zero = _number(0);
    final width = _number(size);
    // Without a refill, no partial chain is live at an allocation.
    final bounds = everyAllocation
        ? null
        : inputs?._lengths[(function.declaration, n)];
    final single =
        bounds != null &&
        bounds.maximum > 0 &&
        bounds.maximum <= heapFormat.groupLength(size);
    final fixed = single && bounds.fixed;
    final ValueId i, tail, end, bytes;
    if (single) {
      i = tail = zero;
      if (fixed) {
        end = _number(bounds.maximum);
        bytes = _number(bounds.maximum * size);
      } else {
        if (!chain.nonEmpty) {
          _split(Branch(n, Edge(miss), Edge(more, [zero])), miss, []);
        }
        end = n;
        bytes = _add(MulI64(n, width));
      }
    } else {
      i = _fresh();
      tail = _fresh();
      final first = Edge(miss, [zero, zero]);
      _split(
        chain.nonEmpty ? Jump(first) : Branch(n, first, Edge(done, [zero])),
        miss,
        [i, tail],
      );
      end = _batchEnd(n, i, size, zero, chain.nonEmpty);
      bytes = _add(MulI64(_add(SubI64(end, i)), width));
    }
    final base = _reserve(_fresh(), chain.classTag, bytes, batch: true);
    final j = _fresh(), previous = _fresh(), at = _fresh();
    _split(Jump(Edge(loop, [base, tail, i])), loop, [at, previous, j]);

    final head = single ? result : _fresh();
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
    final after = _add(AddI64(at, paired ? _number(2 * size) : width));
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
  }

  /// A negative length never ends, so its batches stay full.
  ValueId _batchEnd(
    ValueId n,
    ValueId i,
    int bytes,
    ValueId zero,
    bool nonEmpty,
  ) {
    final count = everyAllocation ? 1 : heapFormat.batchLength(bytes);
    final through = _offset(i, count);
    final sooner = _add(SelectI64(_add(SignedLessI64(n, through)), n, through));
    if (nonEmpty) return sooner;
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
    final value = _offset(j, 1);
    final words = _wordsOf(chain, previous, value);
    var last = value;
    // Where a link occupies an odd number of words, its last write
    // and the header of the next link share a pair store.
    if (words.length.isOdd) {
      if (!even) {
        final one = _label(), two = _label();
        final alone = _add(EqualI64(value, end));
        _split(Branch(alone, Edge(one), Edge(two)), one, []);
        _storeLinks(at, words);
        _split(Jump(Edge(more, [at])), two, [], cold: true);
      }
      last = _offset(j, 2);
      _storeLinks(at, [...words, ..._wordsOf(chain, at, last)]);
    } else {
      _storeLinks(at, words);
    }
    return (last, words.length.isOdd);
  }

  List<ValueId> _wordsOf(NewChain chain, ValueId previous, ValueId value) => [
    _number(chain.classTag),
    for (final (field, word) in chain.values.indexed)
      if (field == chain.link)
        previous
      else if (word == null)
        value
      else
        _number(word),
  ];

  void _storeLinks(ValueId at, List<ValueId> words) {
    for (final (i, word) in words.indexed) {
      _add(StoreWord(at, word, .word, i * 8));
    }
  }
}

/// Place adjacent instances in one grant. Field loads and stores cannot
/// collect. A store to an earlier receiver still uses the ordinary barrier.
typedef _Share = ({ValueId first, int offset, int bytes});

Map<ValueId, _Share> _groups(BasicBlock<MirOp> block) {
  final groups = <ValueId, _Share>{};
  final offsets = <ValueId, int>{};
  var bytes = 0;
  void finish() {
    if (offsets.length > 1) {
      final first = offsets.keys.first;
      offsets.forEach((id, offset) {
        groups[id] = (first: first, offset: offset, bytes: bytes);
      });
    }
    offsets.clear();
    bytes = 0;
  }

  for (final (id, op) in block.definitions) {
    switch (op) {
      case NewInstance(storage: .heap, :final fields):
        final size = heapFormat.allocationSize(fields);
        if (bytes + size > heapFormat.batchBytes) finish();
        offsets[id] = bytes;
        bytes += size;
      case IntLiteral() ||
          NullLiteral() ||
          IntSubtract() ||
          IntAdd() ||
          ReadField() ||
          WriteField():
        break;
      default:
        finish();
    }
  }
  finish();
  return groups;
}

/// The reference a block only tests for null, with the edge it takes when
/// that reference is null and the other edge.
(ValueId, Edge, Edge)? _nullTest(BasicBlock<MirOp> block) {
  final ops = {for (final (id, op) in block.definitions) id: op};
  if (!ops.values.every(_pureWord)) return null;
  if (block.end case Branch(:final condition, :final yes, :final no)) {
    if (ops[condition] case IsNull(:final value)) return (value, yes, no);
    if (ops[condition] case WordEquals(:final left, :final right)) {
      if ((ops[left], ops[right]) case (
        IsNull(:final value),
        IntLiteral(value: 0),
      )) {
        return (value, no, yes);
      }
    }
  }
  return null;
}

bool _sameEdge(Edge a, Edge b) =>
    a.block == b.block &&
    a.arguments.length == b.arguments.length &&
    [for (final (i, v) in a.arguments.indexed) v == b.arguments[i]]
        .every((same) => same);

/// Computes a word without an effect or a failure.
bool _pureWord(MirOp op) =>
    op is IntLiteral ||
    op is NullLiteral ||
    op is IsNull ||
    op is WordEquals ||
    op is IntLess ||
    op is IntAdd ||
    op is IntSubtract;
