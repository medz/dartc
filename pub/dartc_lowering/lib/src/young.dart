part of '../dartc_lowering.dart';

/// Which objects are young, so that storing into them needs no barrier.
extension on _Lowering {
  /// The objects allocated since the last operation that can collect on
  /// every path to each block. A loop's objects are found by starting from
  /// what the first path to its head brings and keeping only what every
  /// path brings, so the sets only shrink and the iteration ends.
  Map<BlockId, Set<ValueId>> _youngAtEntry() {
    final blocks = {for (final block in function.blocks) block.id: block};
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
        NewInstance(storage: .heap) || NewChain() || NewByteList() => {id},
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
      slow.add((ValueId(_next++), CallDirect(rememberStore, [receiver])));
    } else if (_leafStore) {
      final heap = _heapBase ??= _add(DataAddress(heapState));
      final barrier = writeBarrier(_add, heap, receiver);
      final add = BlockId(_nextBlock++), done = BlockId(_nextBlock++);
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
