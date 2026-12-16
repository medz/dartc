part of 'formal.dart';

/// Opaque effects retain all payloads. Symbolic arguments and the order
/// of observations are checked separately in Lean.
String _differenceBody(
  MirFunction body,
  Declaration callee,
  Map<Object, int> effects,
) => _leanBlocks(body, (op) {
  final key = switch (op) {
    FunctionReference(:final target) => ('address', target),
    NewInstance(:final classTag, :final fields, :final storage) => (
      classTag,
      fields,
      storage,
    ),
    WriteField(:final field, :final reference) => ('store', field, reference),
    ReadField(:final field, :final reference) => ('load', field, reference),
    StaticCall(:final target, :final signature) when target != callee => (
      target,
      signature,
    ),
    _ => null,
  };
  if (key != null) {
    final tag = effects.putIfAbsent(key, () => 64 + effects.length);
    return '(.other $tag ${_values(mirInputs(op))})';
  }
  return op is NullLiteral ? '(.other 44 [])' : _parallelOp(op, callee);
});

Future<void> _differences(StringBuffer out) async {
  final cases = _DifferenceChecks(out);
  await cases.programs();
  final random = Random(364);
  for (final guard in ['lt', 'gt', 'eq']) {
    for (final swap in [false, true]) {
      for (final index in [false, true]) {
        final (sum, wrapper, caller) = _differenceInputs(
          random,
          guard,
          swap,
          index,
        );
        cases.validate(
          sum,
          wrapper,
          caller,
          guard: guard,
          swapped: swap,
          byIndex: index,
        );
      }
    }
  }
  final _DifferenceChecks(:accepted, :rejected) = cases;
  _rewrote(accepted, 'LeafInliner.inlineDifferences');
  stdout.writeln(
    'Checking $accepted first differences and $rejected counterexamples.',
  );
}

final class _DifferenceChecks(final StringBuffer out) {
  static const limit = arm.maxValues ~/ 2;
  var accepted = 0, rejected = 0;

  Future<void> programs() async {
    final dir = Directory.systemTemp.createTempSync('dartc-differences-');
    try {
      for (final name in ['callback', 'events']) {
        final suite = name == 'callback' ? 'crossing' : 'collection';
        final entry = File('test/$suite/$name.dart').absolute;
        final source = File('${dir.path}/$name.dart')
          ..writeAsStringSync(repeatedOperation(name, entry, 32768));
        final all = await _userMir(source.path);
        final root = all.keys.singleWhere((d) => d.name == 'main');
        final reached = scopeRegistrations(_userCalls(all, root));
        final products = LeafInliner(reached)
            .inlineProducts(root, maxValues: limit);
        final placed = placeInstances(products);
        final leaves = LeafInliner(placed);
        MirFunction prepared(String id) => leaves
            .inline(
              placed.values.singleWhere((f) => f.declaration.name == id),
              maxValues: limit,
            )
            .optimize();
        validate(
          prepared('sum'),
          prepared('respond'),
          prepared('exercise'),
          real: true,
        );
      }
    } finally {
      dir.deleteSync(recursive: true);
    }
  }

  void validate(
    MirFunction sum,
    MirFunction wrapper,
    MirFunction input, {
    String guard = 'lt',
    bool swapped = false,
    bool byIndex = true,
    bool real = false,
  }) {
    MirFunction? result(MirFunction f, MirFunction g) {
      final bodies = {
        for (final b in [sum, f, g]) b.declaration: b,
      };
      return LeafInliner(bodies)
          .inlineDifferences(maxValues: limit)[g.declaration];
    }

    final actual = result(wrapper, input)!;
    verifyMir(actual, .functionOptimization, {
      sum.declaration: sum.parameters.length,
      wrapper.declaration: wrapper.parameters.length,
      input.declaration: input.parameters.length,
    }, structured: true);
    final atoms = <Object, int>{};
    String serialize(MirFunction f, Declaration c) =>
        _differenceBody(f, c, atoms);
    void check({
      MirFunction? recurrence,
      MirFunction? difference,
      MirFunction? before,
      MirFunction? after,
      bool ok = false,
    }) {
      out.writeln(
        'example : differences.accepts ⟨.$guard, $swapped, $byIndex⟩ '
        '${serialize(recurrence ?? sum, sum.declaration)} '
        '${serialize(difference ?? wrapper, sum.declaration)} '
        '${serialize(before ?? input, wrapper.declaration)} '
        '${serialize(after ?? actual, wrapper.declaration)} '
        '= $ok := by decide +kernel',
      );
      if (ok) {
        accepted++;
      } else {
        rejected++;
      }
    }

    check(ok: true);
    if (!real) return;
    final output = actual.indexDefinitions().values;
    final stores = output.whereType<WriteField>();
    if (stores.isNotEmpty) {
      final w = stores.firstWhere((w) => w.reference);
      check(after: _change(actual, w, null));
      check(
        after: _change(actual, w, WriteField(w.receiver, w.field, w.value)),
      );
      return;
    }
    final added = output.whereType<IntAdd>().last;
    check(after: _change(actual, added, IntSubtract(added.left, added.right)));
    final step = sum.indexDefinitions().values.whereType<IntLiteral>().last;
    check(recurrence: _change(sum, step, IntLiteral(2)));
    for (final f in _badDifferences(wrapper)) {
      if (result(f, input) != null) {
        throw StateError('Unsound first difference.');
      }
      check(difference: f);
    }
    final start = input.indexDefinitions().values.whereType<IntLiteral>().first;
    final first = output.whereType<IntLiteral>().first;
    for (final n in [-1, -2, 0x7fffffffffffffff]) {
      final before = _change(input, start, IntLiteral(n));
      if (result(wrapper, before) != null) {
        throw StateError('Invalid signed bound.');
      }
      check(before: before, after: _change(actual, first, IntLiteral(n)));
    }
  }
}

List<MirFunction> _badDifferences(MirFunction wrapper) {
  final ops = wrapper.indexDefinitions().values;
  final terms = ops.whereType<IntSubtract>();
  final step = terms.first, difference = terms.last;
  final seed = ops.whereType<IntLiteral>().last;
  return [
    _change(wrapper, seed, IntLiteral(1)),
    _change(
      wrapper,
      difference,
      IntSubtract(difference.right, difference.left),
    ),
    _change(wrapper, step, IntAdd(step.left, step.right)),
  ];
}

// Vary both parameter positions, the addend and each supported guard.
(MirFunction, MirFunction, MirFunction) _differenceInputs(
  Random random,
  String guard,
  bool swap,
  bool index,
) {
  const n = ValueId(0),
      seed = ValueId(1),
      bound = ValueId(2),
      test = ValueId(3),
      one = ValueId(4),
      prev = ValueId(5),
      next = ValueId(6),
      call = ValueId(7),
      term = ValueId(8);
  const entry = BlockId(0), done = BlockId(1), step = BlockId(2);
  List<ValueId> args(ValueId i, ValueId s) => [
    if (swap) ...[s, i] else ...[i, s],
    if (!index) term,
  ];
  final stop = Edge(done), more = Edge(step);
  final sum = MirFunction(_a, [
    BasicBlock(entry, args(n, seed), [
      (bound, IntLiteral(guard == 'lt' ? 1 : 0)),
      (
        test,
        switch (guard) {
          'lt' => IntLess(n, bound),
          'gt' => IntLess(bound, n),
          _ => WordEquals(n, bound),
        },
      ),
    ], guard == 'gt' ? Branch(test, more, stop) : Branch(test, stop, more)),
    BasicBlock(done, [], [], Return(seed)),
    BasicBlock(step, [], [
      (one, IntLiteral(1)),
      (prev, IntSubtract(n, one)),
      (next, IntAdd(seed, index ? n : term)),
      (call, StaticCall(_a, args(prev, next))),
    ], Return(call)),
  ]);
  final wrapper = MirFunction(_b, [
    BasicBlock(
      entry,
      [n],
      [
        (seed, IntLiteral(random.nextInt(128))),
        if (!index) (term, IntLiteral(-1 - random.nextInt(128))),
        (bound, StaticCall(_a, args(n, seed))),
        (one, IntLiteral(1)),
        (prev, IntSubtract(n, one)),
        (next, StaticCall(_a, args(prev, seed))),
        (call, IntSubtract(bound, next)),
      ],
      Return(call),
    ),
  ]);
  final caller = MirFunction(_self, [
    BasicBlock(
      entry,
      [n],
      [
        (seed, IntLiteral(swap ? 1 : 0x7fffffffffffffff)),
        (bound, StaticCall(_b, [seed])),
      ],
      Return(bound),
    ),
  ]);
  return (sum, wrapper, caller);
}
