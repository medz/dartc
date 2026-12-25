part of '../allocation.dart';

/// Keeps a constant that a target makes in several steps in a register while
/// arithmetic in a loop uses it. A call would leave few registers for that, so
/// the loop is an outermost one among those that only call where they rarely
/// go. [costly] tells the constants, read as a double or as a word. Where the
/// registers do not suffice, a constant is the first to leave its own, since a
/// loop never stores it.
///
/// Each takes the place of a value that needed none, so a bound on the frame
/// that counts every value stays one.
LirFunction holdConstants(
  LirFunction function,
  bool Function(int bits, {required bool floating}) costly,
) {
  final constants = <ValueId, int>{
    for (final b in function.blocks)
      for (final (id, op) in b.definitions)
        if (op case ConstI64(:final bits)) id: bits,
  };
  final held = _HeldConstants(function, constants, costly);
  return held.changed ? held.result() : function;
}

final class _HeldConstants(
  final LirFunction _function,
  final Map<ValueId, int> _constants,
  final bool Function(int bits, {required bool floating}) _costly,
) {
  late final _blocks = {for (final b in _function.blocks) b.id: b};
  late var _next = _function.valueLimit;
  bool get changed => _next != _function.valueLimit;

  LirFunction result() =>
      _function.withBlocks([for (final b in _function.blocks) _blocks[b.id]!]);

  this {
    final users = {
      for (final b in _function.blocks)
        if (!b.cold &&
            b.definitions.any(
              (d) => d.$2.inputs.any(
                (v) => _holds(v, floating: _readsDoubles(d.$2)),
              ),
            ))
          b.id,
    };
    if (users.isNotEmpty) {
      for (final (header, blocks, entry) in _quietLoops(_function)) {
        _hold(header, blocks, entry, users);
      }
    }
  }

  bool _holds(ValueId v, {required bool floating}) =>
      _constants.containsKey(v) && _costly(_constants[v]!, floating: floating);

  void _hold(
    BlockId header,
    Set<BlockId> loop,
    BlockId before,
    Set<BlockId> users,
  ) {
    // By the bits and which bank they are for.
    final held = <(int, int), (ValueId, ValueId)>{};
    ValueId read(ValueId v, {required bool floating}) =>
        _holds(v, floating: floating)
        ? held.putIfAbsent((
            _constants[v]!,
            floating ? 1 : 0,
          ), () => (ValueId(_next++), ValueId(_next++))).$2
        : v;
    for (final id in loop.where(users.contains)) {
      final b = _blocks[id]!;
      _replace(b, [
        for (final (v, op) in b.definitions) (v, _reading(op, read)),
      ], b.end);
    }
    if (held.isEmpty) return;
    Transfer pass(Transfer end, Iterable<ValueId> values) => end.mapEdges(
      (e) => e.block == header ? Edge(header, [...e.arguments, ...values]) : e,
    );
    final kept = held.values.map((v) => v.$2);
    for (final id in loop) {
      final b = _blocks[id]!;
      _replace(
        b,
        b.definitions,
        pass(b.end, kept),
        parameters: id == header ? kept : const [],
      );
    }
    final entry = _blocks[before]!;
    _replace(entry, [
      for (final MapEntry(key: (bits, _), value: (first, _)) in held.entries)
        (first, ConstI64(bits)),
      ...entry.definitions,
    ], pass(entry.end, held.values.map((v) => v.$1)));
  }

  void _replace(
    BasicBlock<WordOp> b,
    Iterable<(ValueId, WordOp)> definitions,
    Transfer end, {
    Iterable<ValueId> parameters = const [],
  }) => _blocks[b.id] = b.changed(
    parameters: [...b.parameters, ...parameters],
    definitions: definitions,
    end: end,
  );
}

WordOp _reading(
  WordOp op,
  ValueId Function(ValueId, {required bool floating}) read,
) {
  ValueId word(ValueId v) => read(v, floating: false);
  ValueId double(ValueId v) => read(v, floating: true);
  return switch (op) {
    // As a plain sum it would be no root.
    ObjectAddress() => op,
    BinaryF64(:final operation, :final left, :final right) => BinaryF64(
      operation,
      double(left),
      double(right),
    ),
    ProductF64(:final mode, :final left, :final right, :final term) =>
      ProductF64(mode, double(left), double(right), double(term)),
    EqualF64(:final left, :final right) => EqualF64(
      double(left),
      double(right),
    ),
    LessF64(:final left, :final right, :final orEqual) => LessF64(
      double(left),
      double(right),
      orEqual: orEqual,
    ),
    MulI64(:final left, :final right) => MulI64(word(left), word(right)),
    AddI64(:final left, :final right) => AddI64(word(left), word(right)),
    AndI64(:final left, :final right) => AndI64(word(left), word(right)),
    OrI64(:final left, :final right) => OrI64(word(left), word(right)),
    XorI64(:final left, :final right) => XorI64(word(left), word(right)),
    EqualI64(:final left, :final right) => EqualI64(word(left), word(right)),
    SignedLessI64(:final left, :final right) => SignedLessI64(
      word(left),
      word(right),
    ),
    UnsignedLessI64(:final left, :final right) => UnsignedLessI64(
      word(left),
      word(right),
    ),
    _ => op,
  };
}

/// The loops whose calls are all rare that one edge enters and that lie in no other, with
/// the block of that edge.
Iterable<(BlockId, Set<BlockId>, BlockId)> _quietLoops(LirFunction f) sync* {
  final calls = {
    for (final b in f.blocks)
      if (!b.cold && b.definitions.any((d) => d.$2 is CallOp)) b.id,
  };
  final inside = <BlockId>{};
  final tree = f.dominators;
  for (final MapEntry(key: header, value: blocks) in tree.loops.entries) {
    if (inside.contains(header) ||
        header == f.blocks.first.id ||
        blocks.any(calls.contains)) {
      continue;
    }
    inside.addAll(blocks);
    final entries = [
      for (final b in tree.predecessors(header))
        if (!blocks.contains(b)) b,
    ];
    if (entries case [final entry]) yield (header, blocks, entry);
  }
}
