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
        ToGeneral(boxTag: _?) || WriteString() => {},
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
              JoinStrings() ||
              WriteString() ||
              NewChain():
            return false;
          case WriteField(reference: true):
            if (found) return false;
            found = true;
          default:
        }
      }
    }
    return found;
  }
}

typedef _LoopCursor = ({BlockId header, ValueId cursor, ValueId next});

extension on _Lowering {
  /// A single bump on every trip, with no other user of the grant.
  /// Only the refill and exits observe the cursor. Removing the back
  /// edge leaves a forward scan. All paths agree on whether a bump
  /// has occurred, and all returns leave before the bump.
  _LoopCursor? _loopCursor() {
    final entry = function.blocks.first;
    final start = entry.end;
    if (start is! Jump) return null;
    final header = start.edge.block;
    ValueId? object;
    final passed = {entry.id: false};
    final seen = <BlockId>{};
    var back = false;
    for (final b in function.blocks) {
      seen.add(b.id);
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
        if (op is! NewInstance || object != null || b == entry) return null;
        object = id;
        after = true;
      }
      if (after && b.end is Return) return null;
      for (final e in b.end.edges) {
        if (e.block == header && b != entry) {
          if (back || !after || b.end is! Jump) return null;
          back = true;
        } else {
          if (seen.contains(e.block) || (passed[e.block] ?? after) != after) {
            return null;
          }
          passed[e.block] = after;
        }
      }
    }
    if (!back) return null;
    return (header: header, cursor: _fresh(), next: _fresh());
  }

  Transfer _carryCursor(_LoopCursor loop, Transfer end) {
    if (end is Return) {
      final heap = _add(DataAddress(heapState));
      _add(StoreWord(heap, loop.cursor, .word, youngCursor));
    }
    if (end is! Jump || end.edge.block != loop.header) return end;
    final cursor = _sourceBlock == function.blocks.first.id
        ? _add(LoadWord(_add(DataAddress(heapState)), .word, youngCursor))
        : loop.next;
    return Jump(Edge(loop.header, [...end.edge.arguments, cursor]));
  }

  /// Both the bump and the refill paths yield the first byte of a grant.
  /// The batch loop writes a tag at the start of every object itself.
  ValueId _reserve(ValueId id, int tag, ValueId bytes, {bool batch = false}) {
    final heap = _heapBase ??= _add(DataAddress(heapState));
    final loop = _bump;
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
    _cold.add((_blocks.length, slow, collecting, Jump(Edge(join, args))));
    _allocation = (object: id, before: _covered, slow: collecting);
    _covered = {id};
    return id;
  }
}
