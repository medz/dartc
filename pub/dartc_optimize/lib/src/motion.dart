part of '../dartc_optimize.dart';

/// Computes before a loop what every iteration would compute again.
MirFunction _moveOut(MirFunction body) {
  if (body.blocks.length < 3) return body;
  final loops = _Entered(body);
  if (loops.headers.isEmpty) return body;
  final motion = _Motion(loops);
  return loops.before.isEmpty ? body : loops.rebuild(motion.definitions);
}

/// Steps an index of a list that is a product with the counter of a loop,
/// instead of multiplying for it on every iteration.
MirFunction _stepProducts(MirFunction body) {
  if (body.blocks.length < 3) return body;
  final loops = _Entered(body);
  final steps = [for (final header in loops.headers) ?_Steps.of(loops, header)]
      .where((s) => s.carried.isNotEmpty)
      .toList();
  if (steps.isEmpty) return body;
  final aliases = <ValueId, ValueId>{}, byHeader = <BlockId, _Steps>{};
  final definitions = {for (final b in body.blocks) b.id: b.definitions};
  for (final s in steps) {
    byHeader[s.header.id] = s;
    definitions[s.latch.id] = [...definitions[s.latch.id]!, ...s.advances];
    for (final c in s.carried) {
      aliases[c.value] = c.parameter;
    }
  }
  final stepped = loops.rebuild(
    definitions,
    parameters: (header) => [
      for (final c in byHeader[header]?.carried ?? const <_Carried>[])
        c.parameter,
    ],
    arguments: (header, {required inside}) => [
      for (final c in byHeader[header]?.carried ?? const <_Carried>[])
        inside ? c.next : c.first,
    ],
  );
  final named = _substitute(
    stepped,
    const {},
    stepped.valueLimit,
    aliases: aliases,
  );
  return named.withBlocks(pruneScalars(named.blocks));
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

  MirFunction rebuild(
    Map<BlockId, List<(ValueId, MirOp)>> definitions, {
    List<ValueId> Function(BlockId)? parameters,
    List<ValueId> Function(BlockId, {required bool inside})? arguments,
  }) {
    var label = body.blockLimit;
    final entries = <BlockId, BasicBlock<MirOp>>{};
    final rebuilt = <BasicBlock<MirOp>>[];
    for (final b in body.blocks) {
      final own = [...definitions[b.id]!];
      Edge pass(Edge edge) {
        final loop = dominators.loops[edge.block];
        if (loop == null) return edge;
        final inside = loop.contains(b.id);
        final whole = Edge(edge.block, [
          ...edge.arguments,
          ...?arguments?.call(edge.block, inside: inside),
        ]);
        final extra = inside ? null : before[edge.block];
        if (extra == null) return whole;
        if (b.end is Jump) {
          own.addAll(extra);
          return whole;
        }
        final entry = BlockId(label++);
        entries[edge.block] = BasicBlock(entry, [], extra, Jump(whole));
        return Edge(entry);
      }

      final end = b.end.mapEdges(pass);
      rebuilt.add(
        b.changed(
          parameters: [...b.parameters, ...?parameters?.call(b.id)],
          definitions: own,
          end: end,
        ),
      );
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
final class _Carried(
  final ValueId value,
  final ValueId parameter, {
  required final ValueId first,
  required final ValueId next,
});

/// The products in one loop that grow by the same number on each iteration.
final class _Steps._(
  final _Entered _loops,
  final BasicBlock<MirOp> header,
  final BasicBlock<MirOp> latch,
) {
  final carried = <_Carried>[];
  final advances = <(ValueId, MirOp)>[];
  final _before = <(ValueId, MirOp)>[];

  /// The counters with their steps, and the sums and products of them.
  final _counters = <ValueId, ValueId>{}, _linear = <ValueId, bool>{};
  late final _loop = _loops.loop(header.id);
  late final _ops = _loops.graph.ops;

  static _Steps? of(_Entered loops, BlockId id) {
    final loop = loops.loop(id), graph = loops.graph;
    final latch = graph.incoming[id]!
        .where((b) => loop.contains(b.id))
        .singleOrNull;
    if (latch == null || loops.calls(id)) return null;
    return _Steps._(loops, graph.blocks[id]!, latch).._find();
  }

  Edge _edge(BasicBlock<MirOp> from) =>
      from.end.edges.firstWhere((e) => e.block == header.id);

  bool _fixed(ValueId v) =>
      _ops[v] is IntLiteral || !_loop.contains(_loops.homes[v]);

  void _find() {
    final back = _edge(latch).arguments;
    for (final (i, p) in header.parameters.indexed) {
      if (_ops[back[i]] case IntAdd(:final left, :final right)
          when left == p && _fixed(right)) {
        _counters[p] = right;
      }
    }
    if (_counters.isEmpty) return;
    final indices = <ValueId>{};
    for (final id in _loop) {
      for (final (_, op) in _loops.graph.blocks[id]!.definitions) {
        if (op
            case ReadElement(:final index) ||
                WriteElement(:final index) ||
                ReadByte(:final index) ||
                WriteByte(:final index)) {
          indices.add(index);
        }
      }
    }
    for (final id in _loops.dominators.inOrder(header.id)) {
      final always = _loops.dominators.dominates(id, latch.id);
      for (final (v, op) in _loops.graph.blocks[id]!.definitions) {
        final product = _multiplied(op);
        if (product == null) continue;
        if (product && always && indices.contains(v)) {
          _carry(v);
        } else {
          _linear[v] = product;
        }
      }
    }
    if (_before.isNotEmpty) {
      (_loops.before[header.id] ??= []).addAll(_before);
    }
  }

  /// Whether a product is part of [op], which is linear in the counters, or
  /// null if it is not linear.
  bool? _multiplied(MirOp op) {
    bool? part(ValueId v) =>
        _counters.containsKey(v) || _fixed(v) ? false : _linear[v];
    switch (op) {
      case IntAdd(:final left, :final right) ||
          IntSubtract(:final left, :final right):
        final a = part(left), b = part(right);
        return a == null || b == null ? null : a || b;
      case IntMultiply(:final left, :final right)
          when _fixed(left) || _fixed(right):
        return part(left) == null || part(right) == null
            ? null
            // A register can be scaled by a literal where it is used.
            : _ops[left] is! IntLiteral && _ops[right] is! IntLiteral;
      default:
        return null;
    }
  }

  void _carry(ValueId v) {
    final parameter = ValueId(_loops.next++);
    final first = _at(v, _before, start: true);
    final step = _at(v, _before, start: false);
    final next = _loops.define(advances, IntAdd(parameter, step));
    carried.add(_Carried(v, parameter, first: first, next: next));
    // Later sums can use it like a counter of its own.
    _counters[v] = step;
  }

  /// Each block makes the literals it needs.
  ValueId _ahead(ValueId v, List<(ValueId, MirOp)> out) => switch (_ops[v]) {
    final IntLiteral literal => _loops.define(out, literal),
    _ => v,
  };

  /// What [v] is on entry, or by how much it grows on each iteration.
  ValueId _at(ValueId v, List<(ValueId, MirOp)> out, {required bool start}) {
    if (_counters[v] case final step?) {
      if (!start) return _ahead(step, out);
      final i = header.parameters.indexOf(v);
      if (i >= 0) return _edge(_loops.entering(header.id)!).arguments[i];
      return carried.firstWhere((c) => c.value == v).first;
    }
    if (_fixed(v)) {
      return start ? _ahead(v, out) : _loops.define(out, IntLiteral(0));
    }
    final BinaryWord(:left, :right) = _ops[v]! as BinaryWord;
    return switch (_ops[v]) {
      IntMultiply() => _loops.define(
        out,
        IntMultiply(
          _at(left, out, start: start || _fixed(left)),
          _at(right, out, start: start || _fixed(right)),
        ),
      ),
      IntAdd() => _loops.define(
        out,
        IntAdd(_at(left, out, start: start), _at(right, out, start: start)),
      ),
      _ => _loops.define(
        out,
        IntSubtract(
          _at(left, out, start: start),
          _at(right, out, start: start),
        ),
      ),
    };
  }
}
