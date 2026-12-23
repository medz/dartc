part of '../dartc_optimize.dart';

/// Computes behind a join what every way to it computes for one parameter.
MirFunction _computeBehind(MirFunction body) {
  if (body.blocks.length < 3) return body;
  final joined = _JoinedValues(body);
  body.blocks.forEach(joined.join);
  return joined.changed();
}

final class _JoinedValues(final MirFunction _body) {
  late final _uses = _useCounts(_body);
  late final _ops = _body.operations;
  late var _next = _body.valueLimit;

  /// What no way computes any more, and the joins that do.
  final _moved = <ValueId>{};
  final _joins = <BlockId, BasicBlock<MirOp>>{};

  void join(BasicBlock<MirOp> b) {
    final ways = _body.incoming[b.id];
    if (b.parameters.isEmpty || ways == null || ways.length < 2) return;
    if (!ways.every((w) => w.end is Jump && w.id.index < b.id.index)) return;
    final kept = <ValueId>[], computed = <ValueId, (ValueId, MirOp)>{};
    for (final (i, p) in b.parameters.indexed) {
      final values = [for (final w in ways) w.end.edges.single.arguments[i]];
      if (_areAlike(ways, values)) {
        _move(values, p, computed);
      } else {
        kept.add(p);
      }
    }
    if (computed.isEmpty) return;
    _joins[b.id] = b.changed(
      parameters: kept,
      definitions: [
        for (final (v, _) in ways.first.definitions) ?computed[v],
        ...b.definitions,
      ],
    );
  }

  /// Whether each of [ways] computes its one of [values] for nothing but the
  /// join, by the same operations on the same operands.
  bool _areAlike(List<BasicBlock<MirOp>> ways, List<ValueId> values) {
    final op = _ops[values.first];
    if (op == null || op.inputs.isEmpty) return false;
    for (final (i, v) in values.indexed) {
      if (_uses[v] != 1 || _ops[v]?.form != op.form) return false;
      if (!_canFollow(ways[i], v)) return false;
    }
    return op.inputs.indexed.every((input) {
      final inputs = [for (final v in values) _ops[v]!.inputs[input.$1]];
      return inputs.every((v) => v == input.$2) || _areAlike(ways, inputs);
    });
  }

  /// Adds to [computed] what makes [result], by its name on the first way.
  void _move(
    List<ValueId> values,
    ValueId result,
    Map<ValueId, (ValueId, MirOp)> computed,
  ) {
    final op = _ops[values.first]!, own = <ValueId, ValueId>{};
    for (final (i, input) in op.inputs.indexed) {
      final inputs = [for (final v in values) _ops[v]!.inputs[i]];
      if (inputs.every((v) => v == input)) continue;
      _move(inputs, own[input] = ValueId(_next++), computed);
    }
    computed[values.first] = (result, op.withInputs((v) => own[v] ?? v));
    _moved.addAll(values);
  }

  MirFunction changed() {
    if (_joins.isEmpty) return _body;
    Edge pass(Edge e) => _joins.containsKey(e.block)
        ? Edge(e.block, e.arguments.where((a) => !_moved.contains(a)))
        : e;
    return _body.withBlocks([
      for (final b in _body.blocks.map((b) => _joins[b.id] ?? b))
        b.changed(
          definitions: b.definitions.where((d) => !_moved.contains(d.$1)),
          end: b.end.mapEdges(pass),
        ),
    ]);
  }
}

/// Whether [value] can be computed behind [block], which defines it, as well.
bool _canFollow(BasicBlock<MirOp> block, ValueId value) {
  bool isFree(MirOp op) => _repeats(op) && !op.effects.collects;
  final from = block.definitions.skipWhile((d) => d.$1 != value);
  return from.isNotEmpty &&
      from.first.$2.effects.result == .value &&
      from.every((d) => isFree(d.$2));
}
