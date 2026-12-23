part of '../dartc_optimize.dart';

/// Inlines calls to the bodies it is given. [update] makes the result for one
/// function the body that its callers see.
final class LeafInliner(
  final Map<Declaration, MirFunction> _bodies, {

  /// Entries that must regain control after their last call.
  final Set<Declaration> returningEntries = const {},

  /// Functions that something other than a call in a body can enter.
  final Set<Declaration> roots = const {},

  /// Whether the terms of a recursive sum stay calls. The thread planner
  /// reads a term as one block.
  final bool plansThreads = false,

  /// What a function is loaded with, if it is not there from the start. Only
  /// functions with the same one stand for each other.
  final Object? Function(Declaration)? _home,
}) {
  final _leaves = <Declaration, _Leaf?>{}, _makers = <Declaration, _Leaf?>{};

  /// The first function of each form, and what others of that form became.
  final _forms = <_Form, Declaration>{};
  final _equals = <Declaration, Declaration>{};

  /// Functions that the word of an activation names.
  late final _activated = {
    for (final body in _bodies.values)
      for (final b in body.blocks)
        for (final (_, op) in b.definitions)
          if (op is Activate) op.target,
  };

  /// The calls that choices became, by the functions they are in.
  final _choices = <(Declaration, Declaration, Declaration)>{};

  late final _uses = _callCounts();

  Map<Declaration, int> _callCounts() {
    final counts = <Declaration, int>{};
    for (final body in _bodies.values) {
      for (final target in _calls(body)) {
        counts[target] = (counts[target] ?? 0) + 1;
      }
    }
    return counts;
  }

  Iterable<Declaration> _calls(MirFunction body) => [
    for (final b in body.blocks)
      for (final (_, op) in b.definitions)
        if (op case StaticCall(:final target))
          _equals[target] ?? target
        else if (op case FunctionOp(:final named))
          for (final target in named) _equals[target] ?? target,
  ];

  /// What a call to each function can write.
  final _writes = {..._runtimeWrites};

  /// Functions that this was asked of before.
  final _settled = <Declaration>{};

  /// The class of every object that each function returns.
  final _classes = <Declaration, int>{};

  /// Functions that no call returns from.
  final _failing = <Declaration>{};

  /// Names in [body] the function that each one it names became, and tells
  /// what each call can write and gives.
  MirFunction _named(MirFunction body) {
    MirOp named(MirOp op) => switch (op) {
      StaticCall(:final target, :final arguments, :final signature) =>
        StaticCall(
          _equals[target] ?? target,
          arguments,
          signature: signature,
          writes: _writes[target],
          classTag: _classes[target],
          fails: _failing.contains(target),
        ),
      FunctionReference(:final target) => FunctionReference(
        _equals[target] ?? target,
      ),
      SelectedFunction(:final index, :final table) => SelectedFunction(
        index,
        _equals[table] ?? table,
      ),
      FunctionTable(:final places, :final targets) => FunctionTable(
        places,
        targets.map((id) => _equals[id] ?? id),
      ),
      _ => op,
    };
    _called(body).forEach(_settle);
    if (!body.callees.any(
      (id) =>
          _equals.containsKey(id) ||
          _writes.containsKey(id) ||
          _classes.containsKey(id) ||
          _failing.contains(id),
    )) {
      return body;
    }
    return body.withBlocks([
      for (final b in body.blocks) b.replacing((_, op) => named(op)),
    ]);
  }

  /// The function that [body] only calls with its own parameters.
  static Declaration? _passedOn(MirFunction body) => switch (body.blocks) {
    [
      BasicBlock(
        :final parameters,
        definitions: [
          (
            final id,
            StaticCall(:final target, :final arguments, :final signature),
          ),
        ],
        end: Return(:final value),
      ),
    ]
        when value == id &&
            target != body.declaration &&
            signature == body.signature &&
            arguments.length == parameters.length &&
            arguments.indexed.every((a) => a.$2 == parameters[a.$1]) =>
      target,
    _ => null,
  };

  /// Tells the callers of [body] that come later what it does, and lets
  /// them call an equal function, or the one that it passes its call on to.
  void _unite(MirFunction body) {
    final id = body.declaration, uses = _uses;
    if (_writesOf(body) case final writes?) _writes[id] = writes;
    if (_classOf(body) case final tag?) _classes[id] = tag;
    if (_wordResult(body.signature) &&
        body.blocks.every((b) => b.end is! Return || failureIn(b) != null)) {
      _failing.add(id);
    }
    if (roots.contains(id) || _activated.contains(id)) return;
    final form = _Form(
      body.blocks,
      signature: (body.signature, _home?.call(id)),
      self: id,
    );
    final next = _passedOn(body);
    final first = next ?? _forms.putIfAbsent(form, () => id);
    if (first == id) return;
    if (next == null) _share(first, body);
    uses[first] = (uses[first] ?? 0) + (uses[id] ?? 0);
    _equals[id] = first;
    for (final target in _calls(body)) {
      uses[target] = uses[target]! - 1;
    }
  }

  /// Lets [first] run in place of its equal [body] too.
  void _share(Declaration first, MirFunction body) {
    final kept = _bodies[first]!;
    _bodies[first] = kept.withBlocks([
      for (final (i, b) in kept.blocks.indexed) _knownToBoth(b, body.blocks[i]),
    ]).atRest;
    _leaves.remove(first);
  }

  /// Makes [body] what the callers that come later see.
  void update(MirFunction body) {
    _replace(body);
    _unite(body);
  }

  /// Replaces the body of a function. One that nothing names any longer takes
  /// its own calls with it.
  void _replace(MirFunction body) {
    // The counts include the calls of the old body, so they come first.
    final id = body.declaration, old = _bodies[id]!, uses = _uses;
    _bodies[id] = body.atRest;
    _leaves.remove(id);
    _makers.remove(id);
    for (final target in _calls(body)) {
      uses[target] = (uses[target] ?? 0) + 1;
    }
    final released = [..._calls(old)];
    while (released.isNotEmpty) {
      final target = released.removeLast();
      final left = uses[target] = uses[target]! - 1;
      if (left == 0 && !roots.contains(target)) {
        if (_bodies[target] case final unused?) released.addAll(_calls(unused));
      }
    }
  }

  /// A function that calls itself has no last copy to inline. One that looks
  /// at its own frame needs it.
  _Leaf? _leaf(Declaration target) => _leaves.putIfAbsent(target, () {
    final body = _bodies[target];
    return body == null || body.callees.contains(target) || _readsFrame(body)
        ? null
        : _Leaf(body);
  });

  /// The body of [target], with that of the only function it usually calls if
  /// that is one block that makes an object.
  _Leaf? _making(Declaration target) => _makers.putIfAbsent(target, () {
    final leaf = _leaf(target);
    if (leaf == null) return null;
    final (call, next) = leaf.onward ?? (null, null);
    final inner = next == null ? null : _leaf(next);
    if (inner == null || !inner.makes || inner.body.blocks.length > 1) {
      return leaf;
    }
    final body = leaf.body, free = body.valueLimit;
    final arguments = body.operations[call!]!.inputs;
    final (definitions, object) = inner.expand(arguments, free);
    return _Leaf(
      _substitute(
        body,
        {call: definitions},
        free + inner.body.valueLimit,
        aliases: {call: object},
      ),
    );
  });

  static bool _readsFrame(MirFunction body) =>
      body.blocks.any((b) => b.definitions.any((d) => d.$2 is FrameRecord));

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
          f.signature.returnsLanes ||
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
          if (op is! ReadField) op.inputs.forEach(calls.remove);
        }
        if (block.end case Catch(:final call)) calls.remove(call);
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

  /// Whether the call to [callee] is the only way into it, so that inlining
  /// moves the body and saves the call. A loop can run on other threads as a
  /// function.
  bool _movable(StaticCall call, _Leaf callee) =>
      _uses[call.target] == 1 &&
      !roots.contains(call.target) &&
      !(callee.loops && plansThreads);

  /// Inlines bodies that take no more room than the call, or that no other
  /// call needs, and then what the loops call.
  MirFunction inline(MirFunction function, {required int maxValues}) =>
      _inlineRepeated(
        inlineLocals(
          _inline(
            _endFailures(_named(function)),
            maxValues,
            (call) => _leaf(call.target),
          ),
          {},
          maxValues: maxValues,
        ),
        maxValues,
      );

  /// Puts guarded bodies into the loops that call them, and into any place
  /// where they take no more room than the call but for what rarely runs. None
  /// calls anything that a loop repeats, so one pass finds all.
  MirFunction _inlineRepeated(MirFunction function, int maxValues) {
    final calls = <ValueId, MirFunction>{};
    late final repeated = _repeated(function);
    var values = function.valueLimit;
    for (final block in function.blocks) {
      for (final (id, op) in block.definitions) {
        if (op is! StaticCall || block.catches(id)) continue;
        final callee = _guarded(op.target);
        if (callee == null ||
            values + callee.body.valueLimit > maxValues ||
            block.cold ||
            !callee.brief && !repeated.contains(block.id)) {
          continue;
        }
        calls[id] = callee.body;
        values += callee.body.valueLimit;
      }
    }
    return calls.isEmpty ? function : _moveBodies(function, calls);
  }

  /// The body of [target] if it is guarded or only chooses a function, with that of the only function
  /// that it calls if both are.
  _Leaf? _guarded(Declaration target) {
    final leaf = _leaf(target);
    if (leaf == null || leaf.guarded) return leaf;
    // Two copies take no more room than a function and two calls.
    if (leaf.chooses && _uses[target] == 2) return leaf;
    if (leaf.onward case (final call, final next)?) {
      if (_leaf(next) case final inner? when inner.guarded) {
        return _Leaf(_moveBodies(leaf.body, {call: inner.body}));
      }
    }
    return null;
  }

  /// Whether callers take [function] in place of a call, so that it has to
  /// stay as small as it is.
  bool _wraps(MirFunction function) =>
      (_uses[function.declaration] ?? 0) > 1 &&
      function.blocks.length == 1 &&
      _size([
            for (final (id, op) in function.blocks.single.definitions)
              if (op is! StaticCall || _leaf(op.target)?.parameter == null)
                (id, op),
          ]) <=
          2 + function.parameters.length;

  MirFunction _inline(
    MirFunction function,
    int maxValues,
    _Leaf? Function(StaticCall) select, {
    bool expose = false,
  }) {
    final aliases = <ValueId, ValueId>{};
    final expansions = <ValueId, List<(ValueId, MirOp)>>{};
    final tails = <ValueId, MirFunction>{}, moved = <ValueId, MirFunction>{};
    var nextValue = function.valueLimit, tailValues = 0;
    late final wraps = _wraps(function);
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
      for (final (id, op) in block.definitions) {
        if (op is NewCells) localCells.add(id);
        if (op is! StaticCall || block.catches(id)) continue;
        final callee = select(op);
        if (callee == null) continue;
        // What rarely runs stays out of the bodies that callers take.
        final moves = !expose && _movable(op, callee) && !block.cold && !wraps;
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
                    op.signature.returnsLanes ||
                    op.arguments.any(localCells.contains)) &&
                (expose && _uses[op.target] == 1 ||
                    moves ||
                    _size(inner) <=
                        (block.cold ? 1 : 2 + op.arguments.length))) {
          final (definitions, result) = callee.expand(op.arguments, nextValue);
          expansions[id] = definitions;
          aliases[id] = result;
          nextValue += callee.body.valueLimit;
        } else if (!expose &&
            id == tail &&
            (moves || callee.cost <= saved + _tailCost(op, function))) {
          tails[id] = callee.body;
          tailValues += callee.body.valueLimit;
        } else if (moves && id != tail) {
          moved[id] = callee.body;
          tailValues += callee.body.valueLimit;
        }
      }
    }
    if (plansThreads && function.callees.contains(function.declaration)) {
      moved.clear();
    }
    final small = aliases.isEmpty && tails.isEmpty
        ? function
        : _substitute(
            function,
            expansions,
            nextValue,
            aliases: aliases,
            tails: tails,
          );
    return moved.isEmpty ? small : _moveBodies(small, moved);
  }

  /// What [definitions] cost, one for each. A small number to add, to compare
  /// with or to shift by is part of the instruction that reads it, unless it is
  /// also [passed] on.
  static int _size(
    List<(ValueId, MirOp)> definitions, {
    Iterable<ValueId> passed = const [],
  }) {
    final small = {
      for (final (id, op) in definitions)
        if (op case IntLiteral(:final value) when value.bitLength <= 12) id,
    }..removeAll(passed);
    for (final (_, op) in definitions) {
      small.removeAll(switch (op) {
        IntAdd(:final left) ||
        IntSubtract(:final left) ||
        IntLess(:final left) ||
        WordEquals(:final left) ||
        IntShiftLeft(:final left) ||
        IntShiftRight(:final left) => [left],
        _ => op.inputs,
      });
    }
    return definitions.length - small.length;
  }

  /// The blocks that run on every trip of a loop or on some of them, unless
  /// they lead to a failure.
  static Set<BlockId> _repeated(MirFunction function) {
    final cold = {
      for (final b in function.blocks)
        if (b.cold) b.id,
    };
    return {for (final loop in function.dominators.loops.values) ...loop}
        .difference(cold);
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

  MirOp rename(MirOp op) => aliases.isEmpty ? op : op.withInputs(use);

  final blocks = <BasicBlock<MirOp>>[];
  var nextBlock = function.blockLimit;
  for (final block in function.blocks) {
    if (!block.definitions.any(
      (d) =>
          aliases.containsKey(d.$1) ||
          expansions.containsKey(d.$1) ||
          tails.containsKey(d.$1),
    )) {
      blocks.add(aliases.isEmpty ? block : block.reading(use));
      continue;
    }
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
        block.changed(
          definitions: definitions,
          end: aliases.isEmpty ? block.end : mapTransfer(block.end, use),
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
      block.changed(
        definitions: definitions,
        end: Jump(Edge(ids[tail.blocks.first.id]!)),
      ),
    );
    for (final b in tail.blocks) {
      blocks.add(
        BasicBlock(
          ids[b.id]!,
          b == tail.blocks.first ? [] : b.parameters.map(value),
          [
            for (final (id, op) in b.definitions)
              (value(id), op.withInputs(value)),
          ],
          mapTransfer(b.end, value, (id) => ids[id]!),
          cold: b.cold || block.cold,
        ),
      );
    }
    offset += tail.valueLimit;
  }
  return function.withBlocks(blocks);
}
