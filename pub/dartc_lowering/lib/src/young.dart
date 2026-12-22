part of '../dartc_lowering.dart';

/// Which objects are young, so that storing into them needs no barrier.
extension on _Lowering {
  /// The objects allocated since the last operation that can collect on
  /// every path to each block. A loop's objects are found by starting from
  /// what the first path to its head brings and keeping only what every
  /// path brings, so the sets only shrink and the iteration ends.
  Map<BlockId, Set<ValueId>> _youngAtEntry() {
    final blocks = function.indexBlocks();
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
      through = switch (op) {
        NewInstance(storage: .heap) ||
        NewChain() ||
        NewByteList() ||
        JoinStrings() => {id},
        ToGeneral(boxTag: _?) ||
        WriteString() ||
        NewArray() ||
        ExtendArray() => {},
        StaticCall(:final target) when heapCalls.collecting.contains(target) =>
          {},
        Invoke() when heapCalls.collecting.isNotEmpty => {},
        _ => through,
      };
    }
    return through;
  }

  /// Tells the collector that [receiver] may name [value]. Storing the object
  /// just allocated into one that was young before needs that only when the
  /// allocation collected, so its path that collects tells it instead.
  void _remember(ValueId receiver, ValueId value) {
    if (_allocation case (:final object, :final before, :final slow)
        when value == object && before.contains(receiver)) {
      slow.add((_fresh(), CallDirect(rememberStore, [receiver])));
    } else if (_leafStore) {
      final heap = _heapBase ??= _add(DataAddress(heapState));
      final barrier = writeBarrier(_add, heap, receiver);
      final add = _label(), done = _label();
      _split(Branch(barrier.needed, Edge(add), Edge(done)), add, const []);
      barrier.record(_add);
      _split(Jump(Edge(done)), done, const [], cold: true);
    } else {
      _add(CallDirect(rememberStore, [receiver]));
    }
  }

  // Remove the frame only when the barrier would be its only call.
  bool get _leafStore {
    var found = false;
    for (final b in function.blocks) {
      for (final (_, op) in b.definitions) {
        switch (op) {
          case StaticCall() ||
              Invoke() ||
              NewInstance(storage: .heap) ||
              NewArray() ||
              ExtendArray() ||
              JoinStrings() ||
              WriteString() ||
              NewChain():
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
        if (op is Invoke || op is StaticCall || op is WriteBinding) return null;
        if (op is WriteField && op.reference && op.receiver != object) {
          return null;
        }
        if (!op.allocates) continue;
        if (op is! NewInstance || object != null) return null;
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
    if (!batch) _add(StoreWord(cursor, _number(tag), .word));
    _split(Jump(Edge(join, [cursor, if (loop != null) after])), join, [
      id,
      ?loop?.next,
    ]);
    final tagged = _fresh(), made = _fresh();
    final collecting = <(ValueId, WordOp)>[
      if (loop != null) (_fresh(), StoreWord(heap, cursor, .word, youngCursor)),
      (tagged, ConstI64(tag)),
      (
        made,
        CallDirect(
          allocateObject,
          [tagged, bytes],
          signature: const CallSignature(returnsReference: true),
          collects: true,
        ),
      ),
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
    _covered = {id};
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
