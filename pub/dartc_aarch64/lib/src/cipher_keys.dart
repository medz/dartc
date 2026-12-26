import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';

/// Has each round of the cipher AES add its key first, as AESE does. What a
/// round added last goes to the round after it, also around a loop, and only
/// what something else reads is added at once.
LirFunction addKeysFirst(LirFunction function) {
  bool isRound((ValueId, WordOp) d) => _isRound(d.$2);
  return function.blocks.any((b) => b.definitions.any(isRound))
      ? _KeysFirst(function).result()
      : function;
}

bool _isRound(WordOp op) =>
    op is BinaryLanes &&
    (op.operation == .aesRound || op.operation == .aesLastRound);

final class _KeysFirst(final LirFunction _function) {
  /// What each value is without the key that was added last, and that key.
  final _bare = <ValueId, ValueId>{}, _keys = <ValueId, ValueId>{};

  /// The parameters of each header for the keys that edges back to it bring.
  final _brought = <BlockId, Map<ValueId, ValueId>>{};

  /// The values that are read with their key.
  final _whole = <ValueId>{};
  late final _loops = _function.dominators.loops;
  late var _next = _function.valueLimit;

  ValueId _make() => ValueId(_next++);

  LirFunction result() {
    for (final block in _function.blocks) {
      for (final (v, op) in block.definitions) {
        if (_isRound(op)) {
          _bare[v] = _make();
          _keys[v] = op.inputs.last;
        }
      }
    }
    _loops.forEach(_carry);
    for (final block in _function.blocks) {
      for (final (_, op) in block.definitions) {
        _whole.addAll(_isRound(op) ? op.inputs.skip(1) : op.inputs);
      }
      if (block.end case Return(:final inputs)) _whole.addAll(inputs);
      for (final edge in block.end.edges) {
        for (final (i, v) in edge.arguments.indexed) {
          if (!_isCarried(block, edge, i)) _whole.add(v);
        }
      }
    }
    return _function.withBlocks([..._function.blocks.map(_changed)]);
  }

  /// Leaves the key out of what the only edge back to [header] brings.
  void _carry(BlockId header, Set<BlockId> loop) {
    final back = [
      for (final block in _function.incoming[header]!)
        if (loop.contains(block.id))
          for (final edge in block.end.edges)
            if (edge.block == header) edge,
    ];
    if (back.length > 1) return;
    for (final (i, p) in _parameters(header).indexed) {
      if (_keys[back.single.arguments[i]] case final key?) {
        _bare[p] = _make();
        _keys[p] = (_brought[header] ??= {})[key] ??= _make();
      }
    }
  }

  List<ValueId> _parameters(BlockId id) => _function.blockTable[id]!.parameters;

  bool _isCarried(BasicBlock<WordOp> from, Edge edge, int i) =>
      _brought.containsKey(edge.block) &&
      _loops[edge.block]!.contains(from.id) &&
      _bare.containsKey(_parameters(edge.block)[i]);

  BasicBlock<WordOp> _changed(BasicBlock<WordOp> block) {
    final definitions = <(ValueId, WordOp)>[];
    ValueId define(ValueId v, WordOp op) {
      definitions.add((v, op));
      return v;
    }

    ValueId none() =>
        define(_make(), RepeatLane(define(_make(), ConstI64(0)), .word));
    void whole(ValueId v) {
      if (_whole.contains(v)) {
        define(v, BinaryLanes(.xor, .byte, _bare[v]!, _keys[v]!));
      }
    }

    block.parameters.where(_bare.containsKey).forEach(whole);
    for (final (v, op) in block.definitions) {
      if (op is BinaryLanes && _isRound(op)) {
        final left = op.left, key = _keys[left] ?? none();
        define(
          _bare[v]!,
          BinaryLanes(
            op.operation == .aesRound ? .aesKeyedRound : .aesKeyedLastRound,
            .byte,
            _bare[left] ?? left,
            key,
          ),
        );
        whole(v);
      } else {
        define(v, op);
      }
    }
    final end = block.end.mapEdges((edge) {
      final wanted = _brought[edge.block];
      if (wanted == null) return edge;
      final isBack = _loops[edge.block]!.contains(block.id);
      return Edge(edge.block, [
        for (final (i, v) in edge.arguments.indexed)
          _isCarried(block, edge, i) ? _bare[v]! : v,
        for (final key in wanted.keys) isBack ? key : none(),
      ]);
    });
    return block.changed(
      parameters: [
        for (final p in block.parameters) _bare[p] ?? p,
        ...?_brought[block.id]?.values,
      ],
      definitions: definitions,
      end: end,
    );
  }
}
