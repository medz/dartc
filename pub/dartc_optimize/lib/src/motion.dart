part of '../dartc_optimize.dart';

/// Computes before a loop what every iteration would compute again.
MirFunction _moveOut(MirFunction body) {
  if (body.blocks.length < 3) return body;
  final loops = _Entered(body);
  if (loops.headers.isEmpty) return body;
  final motion = _Motion(loops);
  return loops.before.isEmpty ? body : loops.rebuild(motion.definitions);
}

/// The loops of a function that one edge enters, outer ones first, and what
/// is to run on those edges.
final class _Entered(final MirFunction body) {
  late final graph = _LoopGraph(body);
  late final dominators = body.dominators;
  final before = <BlockId, List<(ValueId, MirOp)>>{};
  late var next = body.valueLimit;

  late final headers = [
    for (final header in dominators.loops.keys)
      if (header != body.blocks.first.id && entering(header) != null) header,
  ];

  late final homes = {
    for (final b in body.blocks) ...{
      for (final p in b.parameters) p: b.id,
      for (final (id, _) in b.definitions) id: b.id,
    },
  };

  late final users = _users();

  Map<ValueId, List<BlockId>> _users() {
    final users = <ValueId, List<BlockId>>{};
    for (final b in body.blocks) {
      for (final v in [
        for (final (_, op) in b.definitions) ...op.inputs,
        ...b.end.inputs,
      ]) {
        (users[v] ??= []).add(b.id);
      }
    }
    return users;
  }

  Set<BlockId> loop(BlockId header) => dominators.loops[header]!;

  /// The block whose edge is the only way into the loop.
  BasicBlock<MirOp>? entering(BlockId header) => graph.incoming[header]!
      .where((b) => !loop(header).contains(b.id))
      .singleOrNull;

  /// A call leaves few registers to a value that the loop keeps.
  bool calls(BlockId header) => loop(header).any(
    (id) => graph.blocks[id]!.definitions.any(
      (d) => d.$2.effects.calls || d.$2.effects.collects,
    ),
  );

  ValueId define(List<(ValueId, MirOp)> definitions, MirOp op) {
    final id = ValueId(next++);
    definitions.add((id, op));
    return id;
  }

  MirFunction rebuild(Map<BlockId, List<(ValueId, MirOp)>> definitions) {
    var label = body.blockLimit;
    final entries = <BlockId, BasicBlock<MirOp>>{};
    final rebuilt = <BasicBlock<MirOp>>[];
    for (final b in body.blocks) {
      final own = [...definitions[b.id]!];
      Edge pass(Edge edge) {
        final loop = dominators.loops[edge.block];
        if (loop == null) return edge;
        final extra = loop.contains(b.id) ? null : before[edge.block];
        if (extra == null) return edge;
        if (b.end is Jump) {
          own.addAll(extra);
          return edge;
        }
        final entry = BlockId(label++);
        entries[edge.block] = BasicBlock(entry, [], extra, Jump(edge));
        return Edge(entry);
      }

      final end = b.end.mapEdges(pass);
      rebuilt.add(b.changed(definitions: own, end: end));
    }
    return body.withBlocks([
      for (final b in rebuilt) ...[?entries[b.id], b],
    ]);
  }
}

final class _Motion(final _Entered _loops) {
  late final definitions = {
    for (final b in _loops.body.blocks) b.id: b.definitions,
  };

  this {
    // From the outer loops inwards, so that a value leaves all it can.
    _loops.headers.forEach(_leave);
  }

  void _leave(BlockId header) {
    final _Entered(:graph, :homes) = _loops;
    final loop = _loops.loop(header), calls = _loops.calls(header);
    final outside = _loops.entering(header)!.id;
    final moved = <(ValueId, MirOp)>[];
    final bases = <(ValueId, ValueId), ValueId>{};
    for (final id in _loops.dominators.inOrder(header)) {
      if (graph.blocks[id]!.cold) continue;
      final stay = <(ValueId, MirOp)>[];
      for (final (v, whole) in definitions[id]!) {
        final op = _gathered(whole, (address, part) {
          if (loop.contains(homes[address]) || loop.contains(homes[part])) {
            return null;
          }
          return bases[(address, part)] ??= _loops.define(
            moved,
            IntAdd(address, part),
          );
        });
        final literals = {
          for (final input in op.inputs)
            if (loop.contains(homes[input])) input: graph.ops[input],
        };
        if (literals.values.every((o) => o is IntLiteral) &&
            _moves(op, loop, calls: calls)) {
          final own = {
            for (final MapEntry(:key, :value) in literals.entries)
              key: _loops.define(moved, value!),
          };
          moved.add((v, op.withInputs((v) => own[v] ?? v)));
          homes[v] = outside;
        } else {
          stay.add((v, op));
        }
      }
      definitions[id] = stay;
    }
    if (moved.isNotEmpty) _loops.before[header] = moved;
  }

  /// An access to a span whose address takes in what no trip changes of the
  /// index, by [join]. A counter that is multiplied for the rest scales.
  MirOp _gathered(MirOp op, ValueId? Function(ValueId, ValueId) join) {
    final ops = _loops.graph.ops;
    final (address, index) = switch (op) {
      ReadSpan(scale: 1, :final address, :final index) ||
      WriteSpan(scale: 1, :final address, :final index) => (address, index),
      _ => (null, null),
    };
    if (ops[index] case IntAdd(:final left, :final right)) {
      var base = join(address!, left), rest = right;
      if (base == null) (base, rest) = (join(address, right), left);
      if (base == null) return op;
      var scale = 1;
      if (ops[rest] case IntMultiply(:final left, :final right)) {
        if (ops[right] case IntLiteral(value: final by && (2 || 4 || 8))) {
          (rest, scale) = (left, by);
        }
      }
      return switch (op) {
        ReadSpan(:final owner, :final bytes, :final signed, :final constant) =>
          ReadSpan(
            owner,
            base,
            rest,
            bytes: bytes,
            scale: scale,
            signed: signed,
            constant: constant,
          ),
        WriteSpan(:final owner, :final value, :final bytes) => WriteSpan(
          owner,
          base,
          rest,
          value,
          bytes: bytes,
          scale: scale,
        ),
        _ => op,
      };
    }
    return op;
  }

  /// Whether [op], which computes the same on every iteration, is better kept
  /// in a register. If it takes the place of an operand, it always is.
  bool _moves(MirOp op, Set<BlockId> loop, {required bool calls}) {
    bool replaces() => op.inputs.any(
      (v) =>
          _loops.graph.ops[v] is! IntLiteral &&
          _loops.users[v]!.where(loop.contains).length == 1,
    );
    return switch (op) {
      IntMultiply() ||
      DoubleArithmetic() ||
      DoubleSqrt() ||
      DoubleProduct() ||
      IntToDouble() => !calls || replaces(),
      JoinedHalves() || LanesArithmetic() || LanesOp() || PayloadOf() => !calls,
      IntQuotient(:final right) || IntModulo(:final right) =>
        // A divisor is only known to be positive behind its check.
        _loops.graph.ops[right] is IntLiteral,
      IntAdd() || IntSubtract() || IntAnd() => replaces(),
      _ => false,
    };
  }
}

/// A value that a header's parameter takes over from a definition.
