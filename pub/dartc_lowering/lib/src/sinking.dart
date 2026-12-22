part of '../dartc_lowering.dart';

/// Gives each edge from one loop straight into another a block of its own,
/// where what only the second loop needs can go.
List<BasicBlock<WordOp>> _withWaysIn(
  List<BasicBlock<WordOp>> blocks,
  BlockId Function() label,
) {
  final loops = Dominators(blocks).loops;
  bool crosses(BlockId from, BlockId to) =>
      loops[to]?.contains(from) == false &&
      loops.values.any((loop) => loop.contains(from) && !loop.contains(to));
  final out = <BasicBlock<WordOp>>[];
  for (final b in blocks) {
    final ways = <BasicBlock<WordOp>>[];
    Edge split(Edge edge) {
      if (b.end is! Branch || !crosses(b.id, edge.block)) return edge;
      final id = label();
      ways.add(BasicBlock(id, const [], const [], Jump(edge)));
      return Edge(id);
    }

    out
      ..add(b.changed(end: b.end.mapEdges(split)))
      ..addAll(ways);
  }
  return out;
}

/// Computes each word where every path needs it, but in no loop that it was
/// not in before. Other paths then do without the work, and no register holds
/// the word on the way. What it is computed from may be needed for longer, so
/// at most one of its inputs is not needed there anyway.
final class _Sinking(final List<BasicBlock<WordOp>> _blocks) {
  late final _dominators = Dominators(_blocks);
  late final _definitions = {
    for (final b in _blocks) b.id: b.definitions.toList(),
  };
  late final _calls = {
    for (final b in _blocks)
      if (b.end case Catch(:final call)) b.id: call,
  };
  final _homes = <ValueId, BlockId>{};
  final _constants = <ValueId>{};
  final _users = <ValueId, List<BlockId>>{};

  List<BasicBlock<WordOp>> build() {
    for (final b in _blocks) {
      for (final p in b.parameters) {
        _homes[p] = b.id;
      }
      for (final (id, op) in b.definitions) {
        _homes[id] = b.id;
        if (op is ConstI64) _constants.add(id);
        _use(op.inputs, b.id);
      }
      _use(b.end.inputs, b.id);
      for (final edge in b.end.edges) {
        _use(edge.arguments, b.id);
      }
    }
    // A user comes after what it reads and moves first.
    for (final home in _dominators.order.reversed) {
      for (final d in _definitions[home]!.reversed.toList()) {
        if (_target(d, home) case final to?) _move(d, home, to);
      }
    }
    return [
      for (final b in _blocks) b.changed(definitions: _definitions[b.id]!),
    ];
  }

  void _use(Iterable<ValueId> values, BlockId block) {
    for (final v in values) {
      (_users[v] ??= []).add(block);
    }
  }

  BlockId? _target((ValueId, WordOp) definition, BlockId home) {
    final (id, op) = definition;
    final users = _users[id];
    if (users == null || !_movable(op) || users.contains(home)) return null;
    var to = users.reduce(_dominators.common);
    while (_dominators.around(to).any((loop) => !loop.contains(home))) {
      to = _dominators.parent(to);
    }
    if (to == home) return null;
    final passed = _dominators.around(to);
    bool needed(ValueId v) =>
        _constants.contains(v) ||
        _users[v]!.contains(to) ||
        passed.any((loop) => !loop.contains(_homes[v]));
    return op.inputs.where((v) => !needed(v)).length > 1 ? null : to;
  }

  /// A lane has to be read right after its call. The collector finds an object
  /// in a grant only by its own address.
  bool _movable(WordOp op) =>
      op is ComputeOp &&
      op is! ConstI64 &&
      op is! StackSpace &&
      op is! ResultLane &&
      op is! ObjectAddress;

  /// Puts [definition] before what reads it first, where a target can still
  /// make one instruction of both. A call whose throw the block catches stays
  /// last.
  void _move((ValueId, WordOp) definition, BlockId home, BlockId to) {
    final (id, op) = definition;
    _definitions[home]!.remove(definition);
    final others = _definitions[to]!;
    final reader = others.indexWhere(
      (d) => d.$1 == _calls[to] || d.$2.inputs.contains(id),
    );
    others.insert(reader < 0 ? others.length : reader, definition);
    _homes[id] = to;
    for (final v in op.inputs) {
      _users[v]!
        ..remove(home)
        ..add(to);
    }
  }
}
