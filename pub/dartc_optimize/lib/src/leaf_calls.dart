part of '../dartc_optimize.dart';

/// Inlines calls using the original MIR bodies available during library optimization.
final class LeafInliner(
  final Map<Declaration, MirFunction> _bodies, {

  /// Entries that must regain control after their last call.
  final Set<Declaration> returningEntries = const {},
}) {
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

  /// Bring a fresh result into its sole caller before placement. Leave
  /// the producers themselves unchanged so a copied call retains its target.
  Map<Declaration, MirFunction> inlineProducts(
    Declaration root, {
    required int maxValues,
  }) {
    final makers = <Declaration, _Leaf>{};
    for (final f in _bodies.values) {
      final id = f.declaration;
      if (id == root ||
          !f.signature.returnsReference ||
          f.signature.carriesRecords ||
          _uses[id] != 1) {
        continue;
      }
      if (f.blocks
          case [BasicBlock(:final definitions, end: Return(:final value))]
          when definitions.any((d) => d.$1 == value && d.$2 is NewInstance)) {
        makers[id] = _Leaf(f);
      }
    }
    if (makers.isEmpty) return _bodies;
    final result = {..._bodies};
    for (final f in _bodies.values) {
      if (makers.containsKey(f.declaration)) continue;
      final calls = <ValueId, (StaticCall, _Leaf)>{
        for (final block in f.blocks)
          for (final (id, op) in block.definitions)
            if (op is StaticCall)
              if (makers[op.target] case final make?) id: (op, make),
      };
      if (calls.isEmpty) continue;
      // A forwarded address must remain visible to the thread planner.
      // Placement keeps a loop-carried product on the heap even after
      // its producer has been expanded into the step.
      for (final block in f.blocks) {
        for (final (_, op) in block.definitions) {
          if (op is! ReadField) mirInputs(op).forEach(calls.remove);
        }
        if (block.end case Jump(:final edge)
            when edge.block.index <= block.id.index) {
          continue;
        }
        block.end.inputs.forEach(calls.remove);
      }

      var next = f.valueLimit;
      final copies = <ValueId, List<(ValueId, MirOp)>>{};
      for (final MapEntry(key: id, value: (op, make)) in calls.entries) {
        if (next + make.body.valueLimit > maxValues) continue;
        copies[id] = make.expand(op.arguments, next, destination: id).$1;
        result.remove(op.target);
        next += make.body.valueLimit;
      }
      if (copies.isNotEmpty) {
        result[f.declaration] = _substitute(f, copies, next);
      }
    }
    return result;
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
      _inline(function, maxValues, (call) => _leaf(call.target));

  MirFunction _inline(
    MirFunction function,
    int maxValues,
    _Leaf? Function(StaticCall) select, {
    bool expose = false,
  }) {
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
      // Expose a loop recurrence when its arithmetic has one caller.
      // Inlining replaces the sole copy of the update.
      final carried = switch (block.end) {
        Jump(:final edge) when edge.block.index <= block.id.index =>
          edge.arguments,
        _ => const <ValueId>[],
      };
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
            when (expose ||
                    id != tail ||
                    op.signature.carriesRecords ||
                    op.arguments.any(localCells.contains)) &&
                (expose && _uses[op.target] == 1 ||
                    inner.length <= 2 + op.arguments.length ||
                    _uses[op.target] == 1 &&
                        carried.contains(id) &&
                        inner.every((d) => _arithmetic(d.$2)) ||
                    fresh != null &&
                        op.arguments.firstOrNull == fresh &&
                        callee.initializes &&
                        _uses[op.target] == 1)) {
          final (definitions, result) = callee.expand(op.arguments, nextValue);
          expansions[id] = definitions;
          aliases[id] = result;
          nextValue += callee.body.valueLimit;
        } else if (!expose &&
            id == tail &&
            callee.cost <= saved + _tailCost(op, function)) {
          tails[id] = callee.body;
          tailValues += callee.body.valueLimit;
        }
      }
    }
    if (aliases.isEmpty && tails.isEmpty) return function;
    return _substitute(
      function,
      expansions,
      nextValue,
      aliases: aliases,
      tails: tails,
    );
  }

  int _tailCost(StaticCall call, MirFunction caller) {
    // A last call between two such entries costs two ordinary calls
    // when this is the only internal edge to either. Expansion removes
    // the caller's call and folds the target's adapter into its body.
    if (returningEntries.contains(caller.declaration) &&
        returningEntries.contains(call.target) &&
        _uses[caller.declaration] == null &&
        _uses[call.target] == 1) {
      return 2 * (2 + call.arguments.length);
    }
    // One tail transfer plus arguments moved from their incoming slots.
    final parameters = caller.parameters;
    return 1 +
        call.arguments.indexed
            .where((arg) => arg.$2 != parameters.elementAtOrNull(arg.$1))
            .length;
  }
}

MirFunction _substitute(
  MirFunction function,
  Map<ValueId, List<(ValueId, MirOp)>> expansions,
  int offset, {
  Map<ValueId, ValueId> aliases = const {},
  Map<ValueId, MirFunction> tails = const {},
}) {
  ValueId use(ValueId value) {
    for (var parent = aliases[value]; parent != null; parent = aliases[value]) {
      final next = aliases[parent] ?? parent;
      aliases[value] = next;
      value = next;
    }
    return value;
  }

  MirOp rename(MirOp op) => aliases.isEmpty ? op : mapMirInputs(op, use);

  final blocks = <BasicBlock<MirOp>>[];
  var nextBlock = function.blockLimit;
  for (final block in function.blocks) {
    final definitions = [
      for (final (id, op) in block.definitions)
        if (expansions[id] case final inner?)
          for (final (value, instruction) in inner) (value, rename(instruction))
        else if (!aliases.containsKey(id) && !tails.containsKey(id))
          (id, rename(op)),
    ];
    final tail = tails[block.definitions.lastOrNull?.$1];
    if (tail == null) {
      blocks.add(
        BasicBlock(
          block.id,
          block.parameters,
          definitions,
          aliases.isEmpty ? block.end : mapTransfer(block.end, use, (id) => id),
          cold: block.cold,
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
