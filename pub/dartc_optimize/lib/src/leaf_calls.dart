part of '../dartc_optimize.dart';

/// Inlines calls using the original MIR bodies available during library optimization.
final class LeafInliner(final Map<Declaration, MirFunction> _bodies) {
  final _leaves = <Declaration, _Leaf?>{};

  late final _uses = _callCounts();

  Map<Declaration, int> _callCounts() {
    final counts = <Declaration, int>{};
    for (final body in _bodies.values) {
      for (final b in body.blocks) {
        for (final (_, op) in b.definitions) {
          if (op
              case StaticCall(:final target) ||
                  FunctionReference(:final target)) {
            counts[target] = (counts[target] ?? 0) + 1;
          }
        }
      }
    }
    return counts;
  }

  _Leaf? _leaf(Declaration target) => _leaves.putIfAbsent(target, () {
    final body = _bodies[target];
    if (body == null ||
        body.blocks.any(
          (b) => b.definitions.any(
            (d) =>
                d.$2 is StaticCall ||
                d.$2 is Invoke ||
                d.$2 is FunctionReference,
          ),
        )) {
      return null;
    }
    return _Leaf(body.optimize());
  });

  /// Expose a fresh return value to placement at its only call site.
  /// No reference can escape a region containing only field reads.
  Map<Declaration, MirFunction> inlineProducts(
    Declaration root, {
    required int maxValues,
  }) {
    final expanded = <Declaration, MirFunction>{};
    final absorbed = <Declaration>{};
    for (final f in _bodies.values) {
      if (f.blocks.length != 1 || f.blocks.single.end is! Return) continue;
      final b = f.blocks.single;
      final reads = <ValueId>{};
      final other = <ValueId>{(b.end as Return).value};
      for (final (_, op) in b.definitions) {
        if (op case ReadField(:final receiver, reference: false)) {
          reads.add(receiver);
        } else {
          other.addAll(mirInputs(op));
        }
      }
      reads.removeAll(other);
      if (reads.isEmpty) continue;
      var next = f.valueLimit;
      final result = <(ValueId, MirOp)>[];
      for (final d in b.definitions) {
        final (id, op) = d;
        if (op is StaticCall &&
            reads.contains(id) &&
            op.target != root &&
            _uses[op.target] == 1) {
          final make = _product(op.target);
          if (make != null && next + make.body.valueLimit <= maxValues) {
            final (copies, _) = make.expand(
              op.arguments,
              next,
              destination: id,
            );
            result.addAll(copies);
            next += make.body.valueLimit;
            absorbed.add(op.target);
            continue;
          }
        }
        result.add(d);
      }
      if (next != f.valueLimit) {
        expanded[f.declaration] = f.withBlocks([
          BasicBlock(b.id, b.parameters, result, b.end),
        ]);
      }
    }
    if (expanded.isEmpty) return _bodies;
    return {
      for (final e in _bodies.entries)
        if (!absorbed.contains(e.key)) e.key: expanded[e.key] ?? e.value,
    };
  }

  _Leaf? _product(Declaration id) {
    final f = _bodies[id];
    if (f == null ||
        !f.signature.returnsReference ||
        f.signature.carriesRecords) {
      return null;
    }
    if (f.blocks
        case [
          BasicBlock(
            definitions: [
              ...final prefix,
              (final fresh, NewInstance(storage: .unlessEscaping)),
              (_, StaticCall(:final target, arguments: [final first, ...])),
            ],
            end: Return(:final value),
          ),
        ]
        when fresh == value &&
            first == fresh &&
            prefix.every((d) => _arithmetic(d.$2) || d.$2 is ReadField) &&
            _bodies[target]?.blocks.length == 1 &&
            _leaf(target)?.initializes == true) {
      return _Leaf(f);
    }
    return null;
  }

  final _readers = <(MirFunction, int), _Leaf?>{};

  // Look through one dispatch to its leaf implementations. The inner
  // pass sees only original leaves, so it cannot recurse.
  _Leaf? _reader(MirFunction? body, int limit) {
    if (body == null ||
        body.blocks.length != 4 ||
        body.blocks.first.definitions.firstOrNull?.$2 is! ClassTag) {
      return null;
    }
    return _readers.putIfAbsent((body, limit), () {
      final projection = _projectRead(
        _inline(body, limit, (c) => _leaf(c.target)),
      );
      return projection == null ? null : _Leaf(projection);
    });
  }

  /// An adjacent difference is a leaf only where the counter is positive.
  Map<Declaration, MirFunction> inlineDifferences({required int maxValues}) {
    final forms = <Declaration, (int, _Leaf)>{
      for (final f in _bodies.values)
        if (f.blocks.length == 1 && f.blocks.single.end is Return)
          f.declaration: ?_difference(f, _bodies),
    };
    if (forms.isEmpty) return const {};
    final result = <Declaration, MirFunction>{};
    for (final f in _bodies.values) {
      if (!f.callees.any(forms.containsKey)) continue;
      final bounds = _bounds(f);
      final next = _inline(f, maxValues, (call) {
        final form = forms[call.target];
        if (form == null) return null;
        final (slot, leaf) = form;
        return (bounds[call.arguments[slot]]?.$1 ?? 0) > 0 ? leaf : null;
      });
      if (!identical(next, f)) result[f.declaration] = next;
    }
    return result;
  }

  /// Inlines small leaf bodies at ordinary and tail calls.
  MirFunction inline(MirFunction function, {required int maxValues}) =>
      _reader(function, maxValues)?.body ??
      _inline(
        function,
        maxValues,
        (call) =>
            _reader(_bodies[call.target], maxValues) ?? _leaf(call.target),
      );

  MirFunction _inline(
    MirFunction function,
    int maxValues,
    _Leaf? Function(StaticCall) select,
  ) {
    final aliases = <ValueId, ValueId>{};
    final expansions = <ValueId, List<(ValueId, MirOp)>>{};
    final tails = <ValueId, MirFunction>{};
    var nextValue = function.valueLimit, tailValues = 0;
    for (final block in function.blocks) {
      final tail = switch (block.end) {
        Return(:final value) when block.definitions.lastOrNull?.$1 == value =>
          value,
        _ => null,
      };
      // An ordinary call saves its argument bindings, call and return.
      // Expansion copies only the callee's definitions.
      var saved = 0;
      final localCells = <ValueId>{};
      ValueId? latest;
      for (final (id, op) in block.definitions) {
        final fresh = latest;
        latest = op is NewInstance ? id : null;
        if (op is NewCells) localCells.add(id);
        if (op is! StaticCall) continue;
        final callee = select(op);
        if (callee == null) continue;
        if (callee.parameter case final index?) {
          aliases[id] = op.arguments[index];
          saved += 2 + op.arguments.length;
        } else if (nextValue + tailValues + callee.body.valueLimit >
            maxValues) {
          continue;
        } else if (callee.body.blocks
            case [BasicBlock(definitions: final inner, end: Return())]
            when (id != tail ||
                    op.signature.carriesRecords ||
                    op.arguments.any(localCells.contains)) &&
                (inner.length <= 2 + op.arguments.length ||
                    fresh != null &&
                        op.arguments.firstOrNull == fresh &&
                        callee.initializes &&
                        _uses[op.target] == 1)) {
          final (definitions, result) = callee.expand(op.arguments, nextValue);
          expansions[id] = definitions;
          aliases[id] = result;
          nextValue += callee.body.valueLimit;
        } else if (id == tail &&
            callee.cost <= saved + _tailCost(op, function.parameters)) {
          tails[id] = callee.body;
          tailValues += callee.body.valueLimit;
        }
      }
    }
    if (aliases.isEmpty && tails.isEmpty) return function;
    return _substitute(function, aliases, tails, expansions, nextValue);
  }
}

MirFunction _substitute(
  MirFunction function,
  Map<ValueId, ValueId> aliases,
  Map<ValueId, MirFunction> tails,
  Map<ValueId, List<(ValueId, MirOp)>> expansions,
  int offset,
) {
  ValueId use(ValueId value) {
    for (var parent = aliases[value]; parent != null; parent = aliases[value]) {
      final next = aliases[parent] ?? parent;
      aliases[value] = next;
      value = next;
    }
    return value;
  }

  final blocks = <BasicBlock<MirOp>>[];
  var nextBlock = function.blockLimit;
  for (final block in function.blocks) {
    final definitions = [
      for (final (id, op) in block.definitions)
        if (expansions[id] case final inner?)
          for (final (value, instruction) in inner)
            (value, mapMirInputs(instruction, use))
        else if (!aliases.containsKey(id) && !tails.containsKey(id))
          (id, mapMirInputs(op, use)),
    ];
    final tail = tails[block.definitions.lastOrNull?.$1];
    if (tail == null) {
      blocks.add(
        BasicBlock(
          block.id,
          block.parameters,
          definitions,
          mapTransfer(block.end, use, (id) => id),
        ),
      );
      continue;
    }
    final call = block.definitions.last.$2 as StaticCall;
    final ids = {for (final b in tail.blocks) b.id: BlockId(nextBlock++)};
    final arguments = {
      for (final (i, p) in tail.parameters.indexed) p: use(call.arguments[i]),
    };
    ValueId value(ValueId id) => arguments[id] ?? ValueId(offset + id.index);
    blocks.add(
      BasicBlock(
        block.id,
        block.parameters,
        definitions,
        Jump(Edge(ids[tail.blocks.first.id]!)),
      ),
    );
    for (final b in tail.blocks) {
      blocks.add(
        BasicBlock(
          ids[b.id]!,
          b == tail.blocks.first ? [] : b.parameters.map(value),
          [
            for (final (id, op) in b.definitions)
              (value(id), mapMirInputs(op, value)),
          ],
          mapTransfer(b.end, value, (id) => ids[id]!),
        ),
      );
    }
    offset += tail.valueLimit;
  }
  return function.withBlocks(blocks);
}

final class _Leaf(final MirFunction body) {
  // A single call just after allocation can absorb a sequence of stores.
  // The caller no longer has to clear these fields before entering a leaf.
  late final initializes = body.blocks.single.definitions.every(
    (d) => switch (d.$2) {
      IntLiteral() || NullLiteral() => true,
      WriteField(:final receiver, reference: false) =>
        receiver == body.parameters.first,
      _ => false,
    },
  );

  /// The callee's parameters already have values at the call site.
  (List<(ValueId, MirOp)>, ValueId) expand(
    List<ValueId> arguments,
    int offset, {
    ValueId? destination,
  }) {
    final block = body.blocks.single;
    final inputs = {
      for (final (i, p) in block.parameters.indexed) p: arguments[i],
    };
    if (destination != null) inputs[(block.end as Return).value] = destination;
    ValueId value(ValueId id) => inputs[id] ?? ValueId(offset + id.index);
    return (
      [
        for (final (id, op) in block.definitions)
          (value(id), mapMirInputs(op, value)),
      ],
      value((block.end as Return).value),
    );
  }

  late final int? parameter = switch (body.blocks) {
    [BasicBlock(definitions: [], end: Return(:final value))] =>
      body.parameters.indexOf(value),
    _ => null,
  };

  // Each definition and each control transfer contributes one unit of MIR.
  late final cost = body.blocks.fold(
    0,
    (sum, b) => sum + b.definitions.length + 1,
  );
}

/// One tail transfer plus arguments that differ from their incoming slots.
int _tailCost(StaticCall call, List<ValueId> parameters) =>
    1 +
    call.arguments.indexed
        .where((arg) => arg.$2 != parameters.elementAtOrNull(arg.$1))
        .length;
