part of '../dartc_lowering.dart';

/// Which objects are young or told of, so that storing into them needs no
/// barrier.
extension on _Lowering {
  /// The objects allocated or stored into since the last operation that can
  /// collect on every path to each block. A loop's objects are found by
  /// starting from what the first path to its head brings and keeping only
  /// what every path brings, so the sets only shrink and the iteration ends.
  Map<BlockId, Set<ValueId>> _youngAtEntry() {
    final blocks = function.blockTable;
    final entry = <BlockId, Set<ValueId>>{function.blocks.first.id: {}};
    for (var changed = true; changed;) {
      changed = false;
      for (final block in function.blocks) {
        final young = entry[block.id];
        if (young == null) continue;
        final out = _youngThrough(block, young);
        for (final Edge(block: target, :arguments) in block.end.edges) {
          final parameters = blocks[target]!.parameters;
          // A parameter holds what this edge passes, not what it held before.
          final brought = {
            ...out.difference(parameters.toSet()),
            for (final (i, argument) in arguments.indexed)
              if (out.contains(argument)) parameters[i],
          };
          final before = entry[target];
          final kept = before?.intersection(brought) ?? brought;
          if (before == null || kept.length != before.length) {
            entry[target] = kept;
            changed = true;
          }
        }
      }
    }
    return {
      for (final block in function.blocks) block.id: entry[block.id] ?? {},
    };
  }

  Set<ValueId> _youngThrough(BasicBlock<MirOp> block, Set<ValueId> young) {
    var through = young;
    for (final (id, op) in block.definitions) {
      if (heapCalls.mayCollect(op)) {
        through = _youngAfter(id, op);
      } else if (_Barriers._owner(op) case final owner?
          when !_loneStores.contains(id)) {
        through = {...through, owner};
      }
    }
    return {...through, ...?_ahead.last[block.id]};
  }

  Set<ValueId> _youngAfter(ValueId id, MirOp op) => {
    if (op is InstanceOp || op is NewArray) id,
    ...?_ahead.renewed[id],
  };

  /// Tells the collector that stores into [owner] may follow.
  void _tell(ValueId owner) {
    if (_frames != null || _inFrame.contains(owner) || !_covered.add(owner)) {
      return;
    }
    if (!_ahead.unsure.contains((_sourceBlock, owner))) return _barrier(owner);
    // What follows can use the address on either way.
    _heapBase ??= _add(DataAddress(heapState));
    final object = _label(), some = _label(), done = _label();
    final kind = _add(AndI64(owner, _number(7)));
    _split(Branch(kind, Edge(done), Edge(some)), some, const []);
    _split(Branch(owner, Edge(object), Edge(done)), object, const []);
    _barrier(owner);
    _split(Jump(Edge(done)), done, const []);
  }

  /// Tells the collector that [receiver] may name [value]. Storing the object
  /// just allocated into one that was young before needs that only when the
  /// allocation collected, so its path that collects tells it instead.
  void _remember(ValueId receiver, ValueId value) {
    if (_allocation case (:final object, :final before, :final slow)
        when value == object && before.contains(receiver)) {
      slow.add((_fresh(), remember(receiver)));
    } else {
      _barrier(receiver);
    }
  }

  /// The stores of references that are the only ones into their array in a
  /// block. The collector is told where such a one was, and of the whole array
  /// where there are more, or for an index that does not change, as in a short
  /// one.
  Set<ValueId> _findLoneStores() {
    if (!hasHeap || _frames != null || _leafStore) return const {};
    final lone = <ValueId>{};
    for (final block in function.blocks) {
      final stores = <ValueId, ValueId?>{};
      for (final (id, op) in block.definitions) {
        if (op case WriteElement(:final array, :final index, reference: true)) {
          final once =
              !stores.containsKey(array) && _bounds.literal(index) == null;
          stores[array] = once ? id : null;
        }
      }
      lone.addAll(stores.values.nonNulls);
    }
    return lone;
  }

  /// Whether nothing else tells the collector of the array that [op] stores
  /// into.
  bool _isAlone(WriteElement op) =>
      !_covered.contains(op.array) &&
      !(_allocation?.object == op.value &&
          _allocation!.before.contains(op.array));

  void _rememberElement(ValueId array, ValueId index) {
    if (_coldSource) {
      _add(rememberPart(array, index));
      return;
    }
    final heap = _heapBase ??= _add(DataAddress(heapState));
    final barrier = writeBarrier(_add, heap, array);
    final add = _label(), done = _label();
    _split(Branch(barrier.needed, Edge(add), Edge(done)), add, const []);
    _add(rememberPart(array, index));
    _split(Jump(Edge(done)), done, const [], cold: true);
  }

  void _barrier(ValueId owner) {
    if (!hasHeap) return;
    if (_coldSource && !_leafStore) {
      _add(remember(owner));
      return;
    }
    final heap = _heapBase ??= _add(DataAddress(heapState));
    final barrier = writeBarrier(_add, heap, owner);
    final add = _label(), done = _label();
    _split(Branch(barrier.needed, Edge(add), Edge(done)), add, const []);
    if (_leafStore) {
      barrier.record(_add);
    } else {
      _add(remember(owner));
    }
    _split(Jump(Edge(done)), done, const [], cold: true);
  }

  // Remove the frame only when the barrier would be its only call.
  bool get _leafStore {
    var found = false;
    for (final b in function.blocks) {
      for (final (_, op) in b.definitions) {
        switch (op) {
          case MirOp(effects: Effects(collects: true) || Effects(calls: true)):
            return false;
          case WriteField(reference: true) || WriteElement(reference: true):
            if (found) return false;
            found = true;
          default:
        }
      }
    }
    return found;
  }
}

typedef _LoopCursor = ({
  BlockId header,
  ValueId cursor,
  ValueId next,
  Set<BlockId> exits,
});

extension on _Lowering {
  /// The loops with one reservation on every path round them, by each of
  /// their blocks. A loop is the blocks from its header to its one back
  /// edge. It is entered only at its header, by jumps, and its other edges
  /// are forward. Its cursor stays private: only the refill, its returns
  /// and the blocks it exits to publish it, and all of them leave before
  /// the bump, so the header's cursor is the one to publish.
  Map<BlockId, _LoopCursor> _loopCursors() {
    final blocks = function.blocks;
    final at = {for (final (i, b) in blocks.indexed) b.id: i};
    final loops = <BlockId, _LoopCursor>{};
    for (final (last, latch) in blocks.indexed) {
      if (latch.end case Jump(:final edge) when at[edge.block]! <= last) {
        final exits = _oneReservation(blocks, at, at[edge.block]!, last);
        if (exits == null) continue;
        final loop = (
          header: edge.block,
          cursor: _fresh(),
          next: _fresh(),
          exits: exits,
        );
        for (var i = at[edge.block]!; i <= last; i++) {
          loops[blocks[i].id] = loop;
        }
      }
    }
    return loops;
  }

  /// The blocks the loop exits to, each entered only from the loop, or
  /// null when one reservation does not cover every trip. All paths agree
  /// on whether a bump has occurred.
  Set<BlockId>? _oneReservation(
    List<BasicBlock<MirOp>> blocks,
    Map<BlockId, int> at,
    int first,
    int last,
  ) {
    final header = blocks[first].id;
    final inside = {for (var i = first; i <= last; i++) blocks[i].id};
    ValueId? object;
    final passed = {header: false};
    final exits = <BlockId>{};
    for (var i = first; i <= last; i++) {
      final b = blocks[i];
      final before = passed[b.id];
      if (before == null) return null;
      var after = before;
      for (final (id, op) in b.definitions) {
        // A library store has no local proof of the stored word's layout.
        if (op.effects.calls || op is WriteBinding) return null;
        if (!op.effects.collects) continue;
        // A call makes the objects of a cold block.
        if (op is! NewInstance || b.cold || object != null) return null;
        object = id;
        after = true;
      }
      if (after && b.end is Return) return null;
      for (final e in b.end.edges) {
        if (e.block == header) {
          if (i != last || !after) return null;
        } else if (!inside.contains(e.block)) {
          if (after) return null;
          exits.add(e.block);
        } else if (at[e.block]! <= i || (passed[e.block] ?? after) != after) {
          return null;
        } else {
          passed[e.block] = after;
        }
      }
    }
    for (final b in blocks) {
      if (inside.contains(b.id)) continue;
      for (final e in b.end.edges) {
        if (e.block == header && b.end is! Jump ||
            e.block != header && inside.contains(e.block) ||
            exits.contains(e.block)) {
          return null;
        }
      }
    }
    return exits;
  }

  /// A loop's header receives its cursor, and a block a loop exits to
  /// publishes it.
  void _carryCursorInto(BlockId block) {
    if (_bumps[block] case final loop? when loop.header == block) {
      _segmentParameters = [..._segmentParameters, loop.cursor];
    }
    if (_exits[block] case final loop?) {
      final heap = _heapBase = _add(DataAddress(heapState));
      _add(StoreWord(heap, loop.cursor, .word, youngCursor));
    }
  }

  /// The cursor a jump to a loop's header carries: its own after a trip,
  /// the published one on entry. A return inside a loop publishes it.
  Transfer _carryCursor(Transfer end) {
    final loop = _bumps[_sourceBlock];
    if (loop != null && end is Return) {
      final heap = _add(DataAddress(heapState));
      _add(StoreWord(heap, loop.cursor, .word, youngCursor));
    }
    if (end is! Jump) return end;
    final target = _bumps[end.edge.block];
    if (target == null || end.edge.block != target.header) return end;
    final cursor = loop == target
        ? target.next
        : _add(LoadWord(_add(DataAddress(heapState)), .word, youngCursor));
    return Jump(Edge(target.header, [...end.edge.arguments, cursor]));
  }

  /// Both the bump and the refill paths yield the first byte of a grant.
  /// The batch loop writes a tag at the start of every object itself.
  ValueId _reserve(ValueId id, int tag, ValueId bytes, {bool batch = false}) {
    final heap = _heapBase ??= _add(DataAddress(heapState));
    final loop = _bumps[_sourceBlock];
    final cursor = loop?.cursor ?? _add(LoadWord(heap, .word, youngCursor));
    final after = _add(AddI64(cursor, bytes));
    final limit = _add(LoadWord(heap, .word, youngLimit));
    final full = _add(SignedLessI64(limit, after));
    final fast = _label(), slow = _label();
    final join = _label();
    _split(Branch(full, Edge(slow), Edge(fast)), fast, const []);
    if (loop == null) _add(StoreWord(heap, after, .word, youngCursor));
    _split(Jump(Edge(join, [cursor, if (loop != null) after])), join, [
      id,
      ?loop?.next,
    ]);
    // Both ways write the tag here, so the call does not need it.
    if (!batch) _add(StoreWord(id, _number(tag), .word));
    final made = _fresh();
    final collecting = <(ValueId, WordOp)>[
      if (loop != null) (_fresh(), StoreWord(heap, cursor, .word, youngCursor)),
      (
        made,
        CallDirect(
          allocateObject,
          [bytes],
          signature: const CallSignature(returnsReference: true, unset: 1),
          collects: true,
        ),
      ),
      for (final owner in _ahead.renewed[id] ?? const <ValueId>{})
        (_fresh(), remember(owner)),
    ];
    final args = [made];
    if (loop != null) {
      // A refill can change the active grant or return a reused hole.
      final current = _fresh(), state = _fresh();
      collecting.add((state, DataAddress(heapState)));
      collecting.add((current, LoadWord(state, .word, youngCursor)));
      args.add(current);
    }
    _cold.add((
      _blocks.length,
      slow,
      const [],
      collecting,
      Jump(Edge(join, args)),
    ));
    _allocation = (object: id, before: _covered, slow: collecting);
    return id;
  }
}

extension on _Lowering {
  /// Writes zero to every field of a new object not yet written.
  List<(ValueId, WordOp)> _clearing() {
    if (_unwritten.values.every((fields) => fields.isEmpty)) {
      _unwritten.clear();
      return const [];
    }
    final zero = _fresh();
    final stores = [
      (zero, ConstI64(0)),
      for (final MapEntry(key: object, value: fields) in _unwritten.entries)
        for (final field in fields)
          (_fresh(), InitializeWord(object, zero, heapFormat.offsetOf(field))),
    ];
    _unwritten.clear();
    return stores;
  }
}
