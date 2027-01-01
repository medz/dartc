part of '../dartc_optimize.dart';

/// Inlines calls to the bodies it is given. [update] makes the result for one
/// function the body that its callers see.
final class LeafInliner(
  final Map<Declaration, MirFunction> _bodies, {

  /// Entries that must regain control after their last call.
  final Set<Declaration> returningEntries = const {},

  /// Functions that something other than a call in a body can enter.
  final Set<Declaration> roots = const {},

  /// Functions that become a part of all that call them.
  final Set<Declaration> parts = const {},

  /// The functions of numbers alone, if threads can share their work. The
  /// planner of that takes a loop as a function, and a term of a recursive sum
  /// as one block, so those stay calls.
  final Set<Declaration> _scalars = const {},

  /// Functions that keep what a later phase could add to in others: no other
  /// one stands for them, and they become a part of a caller only without a
  /// loop, a call and a copy.
  final Set<Declaration> _apart = const {},

  /// What a function is loaded with, if it is not there from the start. Only
  /// functions with the same one stand for each other.
  final Object? Function(Declaration)? _home,

  /// Those that a value of any kind has, if the program has such values.
  final GeneralTags? _tags,
}) {
  final _leaves = <Declaration, _Leaf?>{}, _opens = <Declaration, _Leaf?>{};

  /// The first function of each form, and what others of that form became.
  late final _forms = _FirstOfForm(bodyOf, _home);
  final _equals = <Declaration, Declaration>{};

  /// The line of the call of each function that only passes its call on.
  final _passing = <Declaration, SourceLine>{};

  /// Functions that nothing calls any longer. They are most of a large program,
  /// and an equal function can still bring one back.
  final _unused = <Declaration, PackedFunction>{}, _packed = PackedForms();

  /// Functions that the word of an activation names.
  late final Set<Declaration> _activatedOnes;

  /// The calls that choices became, by the functions they are in.
  final _choices = <(Declaration, Declaration, Declaration)>{};

  /// Functions whose loops [DividedLoops] has seen.
  final _seen = <Declaration>{};

  /// Functions for a first argument of one class, by the tag of that.
  final _chosenBodies = <(Declaration, int), MirFunction?>{};

  late final _uses = {..._callers};
  late final _callers = _callCounts();
  late final _busy = _BusyFunctions(_callers);

  Map<Declaration, int> _callCounts() {
    final counts = <Declaration, int>{};
    for (final body in _bodies.values) {
      for (final target in _calls(body)) {
        counts[target] = (counts[target] ?? 0) + 1;
      }
    }
    _activatedOnes = _activated(_bodies.values);
    return counts;
  }

  List<Declaration> _calls(MirFunction body) => [
    for (final b in body.blocks)
      if (b.names)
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

  /// What calls with literals are judged by, by the callee and the literals.
  final _fitted = <_Leaf, Map<String, _Leaf>>{};

  /// The class of every object that each function returns.
  final _classes = <Declaration, int>{};

  /// Functions that no call returns from.
  final _failing = <Declaration>{};

  /// Functions that return nothing but null.
  final _nulls = <Declaration>{};

  /// Functions that nothing enters.
  final _never = <Declaration>{};

  /// How often the loops of functions of numbers run.
  final _counts = <Declaration, ScalarWork>{};

  /// Names in [body] the function that each one it names became, or that a
  /// choice always gives, and tells what each call can write and gives.
  MirFunction _named(MirFunction body) {
    if (body.callees.isEmpty) return body;
    _called(body).forEach(_settle);
    final only = <ValueId, Declaration>{
      for (final b in body.blocks)
        if (b.has(.selection))
          for (final (id, op) in b.definitions)
            if (op is SelectedFunction) id: ?_only(op.table),
    };
    MirOp named(MirOp op) => switch (op) {
      StaticCall(
        :final target,
        :final arguments,
        :final signature,
        :final fails,
        :final line,
      ) =>
        StaticCall(
          _equals[target] ?? target,
          arguments,
          signature: signature,
          writes: _writes[target],
          classTag: _classes[target],
          fails: fails || _failing.contains(target),
          line: _through(
            target,
            _equals[target] ?? target,
            line,
            _equals,
            _passing,
          ),
        ),
      Invoke(:final function, :final arguments, :final signature, :final line)
          when only.containsKey(function) =>
        named(
          StaticCall(
            only[function]!,
            arguments,
            signature: signature,
            line: line,
          ),
        ),
      _ => _naming(op, (id) => _equals[id] ?? id),
    };
    if (only.isEmpty &&
        !body.callees.any(
          (id) =>
              _equals.containsKey(id) ||
              _writes.containsKey(id) ||
              _classes.containsKey(id) ||
              _failing.contains(id),
        )) {
      return body;
    }
    return body.withBlocks([
      for (final b in body.blocks)
        b.names || only.isNotEmpty ? b.replacing((_, op) => named(op)) : b,
    ]);
  }

  /// The function that every class of [table] has, if there is only one. Those
  /// for different classes can turn out to be equal.
  Declaration? _only(Declaration table) => switch (TableOp.of(bodyOf(table)!)) {
    FunctionTable(:final targets) => {
      for (final target in targets) _equals[target] ?? target,
    }.singleOrNull,
    _ => null,
  };

  /// Tells the callers of [body] that come later what it does, and lets
  /// them call an equal function, or the one that it passes its call on to.
  void _unite(MirFunction body) {
    final id = body.declaration, uses = _uses;
    if (_writesOf(body) case final writes?) {
      _writes[id] = writes;
    } else {
      _giveUp(body);
    }
    if (_classOf(body) case final tag?) _classes[id] = tag;
    if (_wordResult(body.signature) &&
        body.blocks.every((b) => b.end is! Return || failureIn(b) != null)) {
      _failing.add(id);
    }
    if (_isNeverEntered(body)) _never.add(id);
    if (_givesNull(body)) _nulls.add(id);
    if (roots.contains(id) ||
        _activatedOnes.contains(id) ||
        _apart.contains(id)) {
      return;
    }
    final next = _passedOn(body), first = next ?? _forms.of(body);
    if (first == id) return;
    uses[first] = (uses[first] ?? 0) + (uses[id] ?? 0);
    _equals[id] = first;
    if (next != null) {
      if (_passedLine(body) case final line?) _passing[id] = line;
    }
    if (next == null) {
      // If the first body was unused, it inherits the calls of its equal.
      final shared = _knownToAll(bodyOf(first)!, body);
      if (_install(shared) == null) return;
    }
    for (final target in _calls(body)) {
      uses[target] = uses[target]! - 1;
    }
  }

  /// Makes [body] what the callers that come later see.
  void update(MirFunction body) {
    _replace(body);
    _unite(body);
    if (_scalars.isNotEmpty) _count(body);
  }

  /// Tells whether threads can share the work of [body], for which something
  /// has to tell how much that is.
  void _count(MirFunction body) {
    final id = body.declaration;
    if (!_scalars.contains(id) || !_local(body)) return;
    if (!body.callees.every((c) => c == id || _counts.containsKey(c))) return;
    if (_iterations(body, _counts) case _Count(
      :final counter,
      :final iterations,
    )) {
      _counts[id] = ScalarWork(0, counter: counter, iterations: iterations);
    }
  }

  /// A function that calls itself has no last copy to inline. One that looks
  /// at its own frame needs it.
  _Leaf? _leaf(Declaration target) => _leaves.putIfAbsent(target, () {
    final body = bodyOf(target);
    if (body == null ||
        _readsFrame(body) ||
        body.callees.any((id) => (_equals[id] ?? id) == target)) {
      return null;
    }
    final leaf = _Leaf(body);
    return _apart.contains(target) && leaf.repeats ? null : leaf;
  });

  static bool _readsFrame(MirFunction body) => body.has(.frame);

  /// Inlines bodies that take no more room than the call, or that no other
  /// call needs, and then what the loops call.
  MirFunction inline(MirFunction function, {required int maxValues}) {
    final named = _withoutUnreachable(_named(function), _never.contains);
    if (!named.has(.call)) return named;
    final next = _inline(
      _endFailures(named),
      maxValues,
      (call) => _fit(function, call),
    );
    final local = inlineLocals(next, {}, maxValues: maxValues);
    return local.has(.call) ? _inlineRepeated(local, maxValues) : local;
  }

  /// Puts guarded bodies into the loops that call them, and into any place
  /// where they take no more room than the call but for what rarely runs, or
  /// than the calls and the frame that only those need. None calls anything
  /// that a loop repeats, so one pass finds all. A busy function takes in more.
  MirFunction _inlineRepeated(MirFunction function, int maxValues) {
    final calls = <ValueId, MirFunction>{};
    late final repeated = _repeated(function);
    late final brief = _inBriefLoops(function);
    var values = function.valueLimit, room = _busy.roomIn(function);
    final self = _Leaf(function);
    // Callers take this one in as it is.
    if (room > 0 && (_wraps(function) || self.brief)) room = 0;
    for (final block in function.blocks) {
      if (block.cold || !block.has(.call)) continue;
      for (final (id, op) in block.definitions) {
        if (op is! StaticCall) continue;
        final caught = block.catches(id);
        final guarded = _guarded(op.target);
        final callee = guarded ?? _leaf(op.target);
        if (callee == null || values + callee.body.valueLimit > maxValues) {
          continue;
        }
        final conditional =
            !caught &&
            _nulls.contains(op.target) &&
            callee.guardsCall &&
            !callee.needsFrameIn(function, id) &&
            (!callee.multiplies || _multiplies(function));
        if (!conditional && (guarded == null || !guarded.brief)) {
          if (guarded == null && room <= 0) continue;
          if (_busy.hasGrown(op.target)) continue;
          if (guarded != null &&
              guarded.growth > 3 &&
              guarded.reads &&
              repeated.contains(block.id) &&
              !brief.contains(block.id)) {
            continue;
          }
          if (guarded == null || !repeated.contains(block.id)) {
            final more = max(1, callee.growth);
            if (!callee.light || more > room) continue;
            if (callee.needsFrameIn(function, id)) continue;
            if (callee.multiplies && !_multiplies(function)) continue;
            room -= more;
            _busy.grow(function);
          }
        }
        calls[id] = callee.body;
        values += callee.body.valueLimit;
      }
    }
    if (self.callBeside(calls) case (final id, StaticCall(:final target))
        when !function.blocks.any((b) => b.catches(id))) {
      if (_leaf(target) case final callee?
          when callee.replacesFrame(function, id) &&
              values + callee.body.valueLimit <= maxValues) {
        calls[id] = callee.body;
      }
    }
    final whole = calls.isEmpty ? function : _moveBodies(function, calls);
    return _withoutFrame(calls.isEmpty ? self : _Leaf(whole), maxValues) ??
        whole;
  }

  /// The body of [target] if it is guarded or only chooses a function, with
  /// those of the functions that it calls if all are guarded.
  _Leaf? _guarded(Declaration target) {
    final leaf = _leaf(target);
    if (leaf == null || leaf.guarded) return leaf;
    // Two copies take no more room than a function and two calls.
    if (leaf.chooses && _uses[target] == 2) return leaf;
    final whole = _withCallees(leaf);
    if (whole == null || leaf.onward.length == 1) return whole;
    final copies = _uses[target] ?? 1;
    return whole._room * copies <= _mostCopied ? whole : null;
  }

  /// What all copies of a body that calls several functions can take. One that
  /// the whole program calls would make it larger for little.
  static const _mostCopied = 512;

  _Leaf? _withCallees(_Leaf leaf) {
    if (leaf.isWhole) return leaf.whole;
    // Functions that call each other find nothing here.
    leaf.isWhole = true;
    final bodies = <ValueId, MirFunction>{};
    for (final (call, next) in leaf.onward) {
      final inner = _guarded(next);
      if (inner == null || !inner.guarded) return null;
      bodies[call] = inner.body;
    }
    if (bodies.isEmpty) return null;
    return leaf.whole = _Leaf(_moveBodies(leaf.body, bodies));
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

  /// Whether [body] can move into a function with so many [values]. The tables
  /// tell of each call what the whole frame holds, so a body with many calls
  /// stays out of a function that is large already.
  static bool _hasRoom(int values, MirFunction body, int maxValues) =>
      body.valueLimit <= maxValues ~/ 16 ||
      values + body.valueLimit <= maxValues * 5 ~/ 8;

  /// A straight body that fits in the space of its call, even where the
  /// caller must handle what it throws.
  bool _isStraight(
    _Leaf leaf,
    ValueId id,
    StaticCall call,
    BasicBlock<MirOp> block,
    Set<BlockId> Function() repeated,
  ) => switch (leaf.body.blocks) {
    [BasicBlock(end: Return())] => _isNoLarger(leaf, id, call, block, repeated),
    _ => false,
  };

  static ValueId? _tailOf(BasicBlock<MirOp> block) => switch (block.end) {
    Return(:final value) when block.definitions.lastOrNull?.$1 == value =>
      value,
    _ => null,
  };

  MirFunction _inline(
    MirFunction function,
    int maxValues,
    _Leaf? Function(StaticCall) select, {
    bool isLast = false,
  }) {
    final aliases = <ValueId, ValueId>{};
    final expansions = <ValueId, List<(ValueId, MirOp)>>{};
    final tails = <ValueId, MirFunction>{}, moved = <ValueId, MirFunction>{};
    var nextValue = function.valueLimit, tailValues = 0;
    final moving = _moves(function, isLast: isLast);
    late final repeated = _repeated(function);
    for (final block in function.blocks) {
      if (!block.has(.call)) continue;
      final tail = _tailOf(block);
      // An ordinary call saves its argument bindings, call and return.
      // Expansion copies only the callee's definitions.
      var saved = 0;
      final localCells = <ValueId>{};
      for (final (id, op) in block.definitions) {
        if (op is NewCells) localCells.add(id);
        if (op is! StaticCall) continue;
        final caught = block.catches(id);
        final callee = select(op);
        if (callee == null) continue;
        // What rarely runs stays out of the bodies that callers take.
        final moves = !block.cold && moving(id, op, callee);
        if (callee.parameter case final index? when !caught) {
          aliases[id] = op.arguments[index];
          saved += 2 + op.arguments.length;
        } else if (nextValue + tailValues + callee.body.valueLimit >
            maxValues) {
          continue;
        } else if (callee.body.blocks case [BasicBlock(end: Return())]
            when !caught &&
                (id != tail ||
                    op.signature.returnsLanes ||
                    op.arguments.any(localCells.contains)) &&
                (moves || _isNoLarger(callee, id, op, block, () => repeated))) {
          final (definitions, result) = callee.expand(op, nextValue);
          expansions[id] = definitions;
          aliases[id] = result;
          nextValue += callee.body.valueLimit;
        } else if (id == tail &&
            (moves || callee.cost <= saved + _tailCost(op, function))) {
          tails[id] = callee.body;
          tailValues += callee.body.valueLimit;
        } else if (id != tail &&
            (caught
                ? _isStraight(callee, id, op, block, () => repeated) ||
                      moves &&
                          callee.direct &&
                          !function.has(.suspension) &&
                          repeated.contains(block.id)
                : moves) &&
            _hasRoom(nextValue + tailValues, callee.body, maxValues)) {
          moved[id] = callee.body;
          tailValues += callee.body.valueLimit;
        }
      }
    }
    // A thread runs this only if it can run all that this calls.
    if (_scalars.contains(function.declaration) &&
        function.callees.contains(function.declaration) &&
        moved.values.every((b) => _counts.containsKey(b.declaration))) {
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

  /// The blocks of the loops that are short or usually call nothing but guarded
  /// bodies. In others a call more is a small part of a trip.
  Set<BlockId> _inBriefLoops(MirFunction function) {
    bool calls(MirOp op) => switch (op) {
      StaticCall(:final target) => _guarded(target) == null,
      MirOp(:final effects) => effects.calls || effects.collects,
    };
    final brief = <BlockId>{};
    for (final loop in function.dominators.loops.values) {
      final usual = [
        for (final id in loop)
          if (function.blockTable[id]! case final b when !b.cold)
            ...b.definitions,
      ];
      if (usual.length <= 16 || !usual.any((d) => calls(d.$2))) {
        brief.addAll(loop);
      }
    }
    return brief;
  }

  /// The blocks that run on every trip of a loop or on some of them, unless
  /// they lead to a failure.
  static Set<BlockId> _repeated(MirFunction function) {
    if (!_hasLoop(function)) return const {};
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
          _moved(b.definitions, value, tail.declaration, call),
          mapTransfer(b.end, value, (id) => ids[id]!),
          cold: b.cold || block.cold,
        ),
      );
    }
    offset += tail.valueLimit;
  }
  return function.withBlocks(blocks);
}
