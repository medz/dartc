part of 'formal.dart';

const _square = (library: 'formal', name: 'square');
const _a = (library: 'formal', name: 'a');
const _b = (library: 'formal', name: 'b');
const _functions = [_square, _a, _b];
const _stack = 4096;
const _minimum = 100;

int _frame(MirFunction body) => integerFrameBound(body.lower());

/// Equal scalar leaves that use different forms of private storage.
MirFunction _squareBody(int i) {
  const p = ValueId(0), area = ValueId(1), store = ValueId(2);
  const get = ValueId(3), result = ValueId(4);
  final value = i % 4 == 0 ? p : get;
  final _Defs storage = switch (i % 4) {
    1 => [
      (area, NewCells(1)),
      (store, WriteCell(area, 0, p)),
      (get, ReadCell(area, 0)),
    ],
    2 => [
      (area, NewInstance(1, 1)),
      (store, WriteField(area, 0, p)),
      (get, ReadField(area, 0)),
    ],
    3 => [
      (area, ConstructRecord([p, p])),
      (get, ProjectRecord(area, 1)),
    ],
    _ => [],
  };
  return MirFunction(_square, [
    BasicBlock(
      BlockId(0),
      [p],
      [...storage, (result, IntMultiply(value, value))],
      Return(result),
    ),
  ]);
}

/// Generate both a true tail transfer and the back edge formed from a sum.
/// One iteration can call another function. The ranking parameter may be
/// anywhere in the argument vector.
MirFunction _counted(
  StringBuffer out,
  Declaration target,
  int arity,
  int counter,
  int guard,
  bool sum,
) {
  final params = [for (var i = 0; i < arity; i++) ValueId(i)];
  final n = params[counter], limit = ValueId(arity), test = ValueId(arity + 1);
  final one = ValueId(arity + 2), next = ValueId(arity + 3);
  final square = ValueId(arity + 4), call = ValueId(arity + 5);
  final result = ValueId(arity + 6);
  final viaJoin = !sum && guard != 0;
  final stop = Edge(BlockId(1), [if (viaJoin) n]), again = Edge(BlockId(2));
  final body = MirFunction(target, [
    BasicBlock(BlockId(0), params, [
      (limit, IntLiteral(guard == 0 ? 1 : 0)),
      (
        test,
        switch (guard) {
          0 => IntLess(n, limit),
          1 => IntLess(limit, n),
          _ => WordEquals(n, limit),
        },
      ),
    ], guard == 1 ? Branch(test, again, stop) : Branch(test, stop, again)),
    BasicBlock(
      BlockId(1),
      [if (viaJoin) result],
      [],
      Return(viaJoin ? result : n),
    ),
    BasicBlock(BlockId(2), [], [
      (one, IntLiteral(1)),
      (next, IntSubtract(n, one)),
      (square, StaticCall(_square, [n])),
      (call, StaticCall(target, [...params]..[counter] = next)),
      if (sum) (result, IntAdd(square, call)),
    ], viaJoin ? Jump(Edge(BlockId(1), [call])) : Return(sum ? result : call)),
  ]);
  final optimized = body.optimize();
  if (viaJoin) {
    String encode(MirOp op) => _parallelOp(op, target);
    final before = _leanBlocks(body, encode);
    final after = _leanBlocks(optimized, encode);
    _rewrote(before == after ? 0 : 1, 'tail transfer');
    final wrong = after.replaceFirst(
      '(.ret ${call.index})',
      '(.ret ${n.index})',
    );
    out.writeln(
      'example : tails.accepts $before $after = true := by decide +kernel',
    );
    out.writeln(
      'example : tails.accepts $before $wrong = false := by decide +kernel',
    );
  }
  return optimized;
}

String _parallelOp(MirOp op, [Declaration? self]) {
  String other(int tag) => '(.other $tag ${_values(mirInputs(op))})';
  return switch (op) {
    IntLiteral(:final value) => '(.lit ($value))',
    IntAdd(:final left, :final right) => '(.add ${left.index} ${right.index})',
    IntLess() => other(0),
    WordEquals() => other(4),
    IntSubtract() => other(8),
    IntMultiply() => other(12),
    IntToDouble() => other(16),
    DoubleSqrt() => other(20),
    IsNull() => other(24),
    IntAnd() => other(28),
    IntShiftLeft() => other(52),
    StaticCall(:final target) when target == self =>
      '(.call ${_values(mirInputs(op))})',
    StaticCall(target: runRanges) => other(3),
    StaticCall(:final target) when _functions.contains(target) => other(
      4 * _functions.indexOf(target) + 1,
    ),
    FunctionReference(:final target) when target.library == 'worker' => other(
      4 * int.parse(target.name) + 2,
    ),
    NewCells() when self != null => '(.frame [])',
    NewInstance(storage: .frame) => '(.frame [])',
    ConstructRecord(:final fields) => '(.frame ${_values(fields)})',
    ProjectRecord(:final record, :final index) =>
      '(.read ${record.index} $index)',
    ReadField(:final receiver, :final field, reference: false) =>
      '(.read ${receiver.index} $field)',
    WriteField(:final receiver, :final field, :final value, reference: false) =>
      '(.write ${receiver.index} $field ${value.index})',
    ReadCell(:final area, :final slot) => '(.read ${area.index} $slot)',
    NewCells(:final count) => '(.new $count)',
    WriteCell(:final area, :final slot, :final value) =>
      '(.write ${area.index} $slot ${value.index})',
    _ => throw StateError('Missing parallel encoding of $op'),
  };
}

String _fact(MirFunction f, ScalarWork work) {
  final id = _functions.indexOf(f.declaration);
  final code = _leanBlocks(f, (op) => _parallelOp(op, f.declaration));
  final loop = work.counter == null ? 'none' : '(some ⟨0, 2, ${work.counter}⟩)';
  final widths = <String>[];
  for (final block in f.blocks) {
    for (final (id, op) in block.definitions) {
      final size = switch (op) {
        NewCells(:final count) => count,
        NewInstance(storage: .frame, :final fields) => fields,
        ConstructRecord(:final fields) => fields.length,
        _ => null,
      };
      if (size != null) widths.add('(${id.index}, $size)');
    }
  }
  return '⟨$id, ${_frame(f)}, ${work.stackBytes}, $code, $loop, $widths⟩';
}

String _facts(List<MirFunction> bodies, Map<Declaration, ScalarWork> work) =>
    [for (final f in bodies) _fact(f, work[f.declaration]!)].toString();

typedef _Defs = List<(ValueId, MirOp)>;

String _parallelDefs(_Defs defs) =>
    '[${[for (final (id, op) in defs) '(${id.index}, ${_parallelOp(op)})'].join(', ')}]';

/// Vary call arities, shared arguments and static and dynamic cost tests.
void _checkGroup(StringBuffer out, Random rng, int i) {
  const p = ValueId(0), q = ValueId(1), big = ValueId(2);
  const left = ValueId(3), middle = ValueId(4), right = ValueId(5);
  const total = ValueId(6), extra = ValueId(7), scaled = ValueId(8);
  final bodies = [
    _squareBody(i),
    for (final (j, target) in [_a, _b].indexed)
      () {
        final width = 1 + rng.nextInt(6);
        return _counted(
          out,
          target,
          width,
          rng.nextInt(width),
          (i + j) % 3,
          j == i % 2,
        );
      }(),
  ];
  final work = scalarWork(
    bodies,
    scalars: _functions.toSet(),
    frameBytes: _frame,
  );
  final x = i % 4 == 0 ? big : p;
  final y = switch (i % 4) {
    0 || 1 => big,
    2 => x,
    _ => middle,
  };
  List<ValueId> args(MirFunction f, ValueId n) =>
      [for (final _ in f.parameters) rng.nextBool() ? p : q]
        ..[work[f.declaration]!.counter!] = n;
  final xs = args(bodies[1], x), ys = args(bodies[2], y);
  final _Defs pre = [(big, IntLiteral(2 * _minimum))];
  final _Defs early = [(middle, IntMultiply(p, q))];
  final _Defs late = [
    if (i.isOdd) ...[
      (extra, IntAdd(left, q)),
      (scaled, IntMultiply(extra, middle)),
    ],
  ];
  final between = [if (i.isOdd) late.first, ...early, if (i.isOdd) late.last];
  final _Defs post = [(total, IntAdd(i.isOdd ? scaled : left, right))];
  final _Defs more = [
    for (var k = 0; k < (i == 23 ? 12 : i % 4); k++)
      (ValueId(9 + k), StaticCall(_a, args(bodies[1], x))),
  ];
  final first = (left, StaticCall(_a, xs)),
      second = (right, StaticCall(_b, ys));
  final _Defs original = [first, ...between, second, ...more];
  final _Defs rest = [first, ...late, second, ...more];
  final caller = MirFunction(_self, [
    BasicBlock(
      BlockId(0),
      [p, q],
      [...pre, ...original, ...post],
      Return(total),
    ),
  ]);
  final result = _scheduleGroup(bodies, caller, work);
  final jobs = [
    for (final def in [first, second, ...more]) _job(def, work, big),
  ];
  final facts = _facts(bodies, work);
  final check =
      'accepts $facts $_stack $jobs [0, 1] ${_parallelDefs(pre)} ${_parallelDefs(original)} '
      '${_parallelDefs(early)} ${_parallelDefs(rest)} ${_parallelDefs(late)} '
      '${_parallelDefs(post)} 6 ${caller.valueLimit} $_minimum '
      '${_leanBlocks(caller, _parallelOp)} ${_leanBlocks(result, _parallelOp)}';
  out.writeln('example : $check = true := by decide +kernel');
  if (i < 2) _brokenGroups(out, facts, check, i);
}

String _job(
  (ValueId, MirOp) def,
  Map<Declaration, ScalarWork> work,
  ValueId constant,
) {
  final (id, op) = def;
  final call = op as StaticCall;
  final n = call.arguments[work[call.target]!.counter!];
  final test = n == constant ? 'none' : '(some ${n.index})';
  return '⟨${id.index}, ${_functions.indexOf(call.target)}, '
      '${_values(call.arguments)}, $test, none, none⟩';
}

MirFunction _scheduleGroup(
  List<MirFunction> bodies,
  MirFunction caller,
  Map<Declaration, ScalarWork> work, {
  Map<Declaration, SumRange> reductions = const {},
}) {
  final entries = <Declaration, int>{};
  final result = ParallelCalls(
    run: runRanges,
    reductions: reductions,
    worker: (id) {
      final name = (library: 'worker', name: '${_functions.indexOf(id)}');
      entries[name] = 1;
      return name;
    },
    minimumIterations: _minimum,
    stackBytes: _stack,
    maxValues: 4096,
  ).schedule(_byDeclaration([...bodies, caller]), work)[caller.declaration]!;
  _rewrote(entries.length, 'ParallelCalls.schedule');
  verifyMir(result, .functionOptimization, {
    for (final body in [...bodies, caller])
      body.declaration: body.parameters.length,
    ...entries,
    runRanges: 4,
  }, closed: true);
  return result;
}

void _brokenGroups(StringBuffer out, String facts, String check, int i) {
  if (i == 1) {
    for (final bad in [
      facts.replaceFirst('(.frame [])', '(.new 1)'),
      facts.replaceFirst('(.read 1 0)', '(.read 0 0)'),
      facts.replaceFirst('(.read 1 0)', '(.read 1 1)'),
      facts.replaceFirst('(.write 1 0 0)', '(.write 1 1 0)'),
      facts.replaceFirst('(.write 1 0 0)', '(.write 0 0 0)'),
    ]) {
      out.writeln(
        'example : scalars.accepts $bad = false := by decide +kernel',
      );
    }
    final broken = check.replaceAll('.other 12 [0, 1]', '.other 12 [7, 1]');
    out.writeln('example : $broken = false := by decide +kernel');
    return;
  }
  for (final broken in [
    facts.replaceFirst('.other 8 ', '.other 12 '),
    facts.replaceFirst('.other 12 ', '.other 11 '),
    facts.replaceFirst('.other 1 ', '.other 21 '),
  ]) {
    out.writeln(
      'example : scalars.accepts $broken = false := by decide +kernel',
    );
  }
  for (final broken in [
    check.replaceFirst('.write 11 0 ', '.write 11 2 '),
    check.replaceFirst('.other 6 []', '.other 10 []'),
    check.replaceFirst('.other 3 [', '.other 7 ['),
    check.replaceFirst('.read 11 1', '.read 11 0'),
    check.replaceAll('.other 12 [0, 1]', '.other 12 [3, 1]'),
  ]) {
    out.writeln('example : $broken = false := by decide +kernel');
  }
}

/// Validate the caller's table separately from the range body. Each
/// parameter has a distinct value so swapped slots are observable.
void _checkRangeCall(
  StringBuffer out,
  List<MirFunction> bodies,
  Map<Declaration, ScalarWork> work,
  SumRange range,
  int counter, {
  int? seed,
}) {
  final arity = bodies.last.parameters.length;
  final params = [for (var i = 0; i < arity; i++) ValueId(i)];
  final result = ValueId(arity);
  final _Defs defs = [(result, StaticCall(_a, params))];
  final caller = MirFunction(_self, [
    BasicBlock(BlockId(0), params, defs, Return(result)),
  ]);
  final emitted = _scheduleGroup(bodies, caller, work, reductions: {_a: range});
  final args = _values(params);
  final slot = seed == null ? 'none' : 'some $seed';
  final jobs = '[⟨$arity, 1, $args, some $counter, some $counter, $slot⟩]';
  final code = _parallelDefs(defs);
  final facts = _facts(bodies, work);
  final schedule =
      'accepts $facts $_stack $jobs $args [] $code [] $code [] [] $arity ${caller.valueLimit} $_minimum '
      '${_leanBlocks(caller, _parallelOp)}';
  final after = _leanBlocks(emitted, _parallelOp);
  out.writeln('example : $schedule $after = true := by decide +kernel');
  if (seed == null && arity == 2) {
    // Even a table consistent with its metadata must use the callee's index.
    final proof = 'eligible $facts $_stack';
    final known = jobs.replaceFirst('some $counter,', 'none,');
    final wrong = 1 - counter;
    out.writeln('example : $proof $known = true := by decide +kernel');
    for (final bad in [
      jobs.replaceFirst('some $counter,', 'some $wrong,'),
      jobs.replaceAll('some $counter,', 'some $wrong,'),
      known.replaceFirst('some $counter,', 'some $wrong,'),
    ]) {
      out.writeln('example : $proof $bad = false := by decide +kernel');
    }
  }
  final at = caller.valueLimit + 3;
  for (final wrong in [
    after.replaceFirst('.write $at 2 $counter', '.write $at 2 $arity'),
    if (seed != null) after.replaceFirst('(.add $seed ', '(.add $counter '),
    if (arity > (seed == null ? 1 : 2))
      after.replaceFirst('.write $at 4 ', '.write $at 5 '),
  ]) {
    out.writeln('example : $schedule $wrong = false := by decide +kernel');
  }
}

/// Exercise the guard rewrite, including the join introduced for a
/// conditional expression. A single call can now occupy a whole team.
void _checkReduction(StringBuffer out, String guard, MirOp term) {
  const n = ValueId(0), limit = ValueId(1), test = ValueId(2);
  const zero = ValueId(3), value = ValueId(4), one = ValueId(5);
  const next = ValueId(6),
      call = ValueId(7),
      sum = ValueId(8),
      ret = ValueId(9);
  const factor = ValueId(10);
  final extra = mirInputs(term).contains(factor);
  final stop = Edge(BlockId(1)), step = Edge(BlockId(2));
  final body = MirFunction(_a, [
    BasicBlock(
      BlockId(0),
      [if (extra) factor, n],
      [
        (limit, IntLiteral(guard == 'lt' ? 1 : 0)),
        (
          test,
          switch (guard) {
            'gt' => IntLess(limit, n),
            'lt' => IntLess(n, limit),
            _ => WordEquals(n, limit),
          },
        ),
      ],
      guard == 'gt' ? Branch(test, step, stop) : Branch(test, stop, step),
    ),
    BasicBlock(BlockId(1), [], [
      (zero, IntLiteral(0)),
    ], Jump(Edge(BlockId(3), [zero]))),
    BasicBlock(BlockId(2), [], [
      (value, term),
      (one, IntLiteral(1)),
      (next, IntSubtract(n, one)),
      (call, StaticCall(_a, [if (extra) factor, next])),
      (sum, IntAdd(value, call)),
    ], Jump(Edge(BlockId(3), [sum]))),
    BasicBlock(BlockId(3), [ret], [], Return(ret)),
  ]).optimize();
  final bodies = [_squareBody(0), body];
  final work = scalarWork(bodies, scalars: {_square, _a}, frameBytes: _frame);
  final range = sumRange(body, _b, work: work)!;
  verifyMir(range.body, .functionOptimization, {
    _b: range.body.parameters.length,
    _square: 1,
  }, closed: true);
  final facts = _facts(bodies, work);
  final before = _leanBlocks(body, _parallelOp);
  final after = _leanBlocks(range.body, _parallelOp);
  _rewrote(before == after ? 0 : 1, 'sumRange');
  final prefix =
      'reductions.accepts .$guard ${_parallelOp(term)} $facts $before';
  out.writeln('example : $prefix $after = true := by decide +kernel');
  final k = extra ? 20 : 18;
  for (final broken in [
    after
        .replaceFirst('[$k, ${k + 3}]', '[${k + 3}, $k]')
        .replaceFirst('[${k + 3}, $k]', '[${k + 3}, 0]'),
    after.replaceFirst('(.add ${k - 4} 4)', '(.add ${k - 4} 6)'),
    after.replaceFirst('(.lit (0))', '(.lit (1))'),
    after.replaceFirst('(.ret ${k + 4})', '(.ret ${k + 3})'),
    after.replaceFirst('(.jump 2 [6, ${k - 3}])', '(.jump 2 [0, ${k - 3}])'),
    if (extra) after.replaceFirst('(.read 25 0)', '(.read 25 1)'),
  ]) {
    out.writeln('example : $prefix $broken = false := by decide +kernel');
  }
  _checkRangeCall(out, bodies, work, range, extra ? 1 : 0);
}

/// A self call with live frame storage cannot release its frame on entry.
void _framedTail(StringBuffer out, MirFunction f, ScalarWork work) {
  final step = f.blocks.last, area = ValueId(f.valueLimit);
  final body = f.withBlocks([
    ...f.blocks.take(f.blocks.length - 1),
    BasicBlock(step.id, step.parameters, [
      (area, NewCells(1)),
      (ValueId(f.valueLimit + 1), WriteCell(area, 0, f.parameters.first)),
      ...step.definitions,
    ], step.end),
  ]);
  if (scalarWork([body], scalars: {_a}, frameBytes: _frame).isNotEmpty) {
    throw StateError('A tail call would retain its frame');
  }
  final claim = _fact(body, (
    stackBytes: _frame(body),
    counter: work.counter,
    iterations: 0,
  ));
  out.writeln(
    'example : scalars.accepts [$claim] = false := by decide +kernel',
  );
}

void _checkSeeded(StringBuffer out, String guard, bool swapped, int captures) {
  const n = ValueId(0),
      seed = ValueId(1),
      limit = ValueId(2),
      test = ValueId(3);
  const one = ValueId(4),
      next = ValueId(5),
      term = ValueId(6),
      sum = ValueId(7);
  const call = ValueId(8);
  final stop = Edge(BlockId(1)), step = Edge(BlockId(2));
  const factor = ValueId(9), bias = ValueId(10), biased = ValueId(11);
  final extra = [factor, bias].take(captures);
  final value = captures == 2 ? biased : term;
  List<ValueId> args(ValueId a, ValueId b) =>
      swapped ? [b, ...extra, a] : [a, b, ...extra];
  final body = MirFunction(_a, [
    BasicBlock(BlockId(0), args(n, seed), [
      (limit, IntLiteral(guard == 'lt' ? 1 : 0)),
      (
        test,
        switch (guard) {
          'gt' => IntLess(limit, n),
          'lt' => IntLess(n, limit),
          _ => WordEquals(n, limit),
        },
      ),
    ], guard == 'gt' ? Branch(test, step, stop) : Branch(test, stop, step)),
    BasicBlock(BlockId(1), [], [], Return(seed)),
    BasicBlock(BlockId(2), [], [
      (one, IntLiteral(1)),
      (next, IntSubtract(n, one)),
      (term, IntMultiply(n, captures > 0 ? factor : n)),
      if (captures == 2) (biased, IntAdd(term, bias)),
      (sum, swapped ? IntAdd(value, seed) : IntAdd(seed, value)),
      (call, StaticCall(_a, args(next, sum))),
    ], Return(call)),
  ]);
  final work = scalarWork([body], scalars: {_a}, frameBytes: _frame);
  final range = sumRange(body, _b, work: work)!;
  verifyMir(range.body, .functionOptimization, {
    _b: range.body.parameters.length,
  }, closed: true);
  if (!swapped && guard == 'lt' && captures == 0) {
    _framedTail(out, body, work[_a]!);
  }
  final facts = '[${_fact(body, work[_a]!)}]';
  final before = _leanBlocks(body, (op) => _parallelOp(op, _a));
  final after = _leanBlocks(range.body, _parallelOp);
  _rewrote(before == after ? 0 : 1, 'tail reduction');
  final prefix = 'reductions.seeded .$guard $swapped $captures $facts $before';
  out.writeln('example : $prefix $after = true := by decide +kernel');
  for (final broken in [
    after.replaceFirst('(.lit (0))', '(.lit (1))'),
    after.replaceFirst('(.ret ${body.valueLimit + 4})', '(.ret 12)'),
    after.replaceFirst(
      '.other 12 [0, ${captures > 0 ? 9 : 0}]',
      '.other 12 [0, 1]',
    ),
    if (captures == 1) after.replaceFirst('(.read 15 0)', '(.read 15 1)'),
    if (captures == 2)
      after
          .replaceFirst('(.read 17 1)', '(.read 17 0)')
          .replaceFirst('(.read 17 0)', '(.read 17 1)'),
  ]) {
    out.writeln('example : $prefix $broken = false := by decide +kernel');
  }

  final params = args(n, seed);
  _checkRangeCall(
    out,
    [body],
    work,
    range,
    params.indexOf(n),
    seed: params.indexOf(seed),
  );
}

Future<void> _checkParallel(String lean, String bin) async {
  final out = StringBuffer(
    'import dartc.optimize.parallel\nimport dartc.optimize.tails\nimport dartc.optimize.differences\nopen parallel mir\n',
  );
  final random = Random(392);
  const groups = 24;
  for (var i = 0; i < groups; i++) {
    _checkGroup(out, random, i);
  }
  const n = ValueId(0);
  for (final guard in ['lt', 'gt', 'eq']) {
    for (final capture in [0, 1, 2]) {
      _checkSeeded(out, guard, false, capture);
      _checkSeeded(out, guard, true, capture);
    }
    for (final term in [
      IntAdd(n, n),
      IntSubtract(n, n),
      IntMultiply(n, n),
      IntMultiply(n, ValueId(10)),
      StaticCall(_square, [n]),
    ]) {
      _checkReduction(out, guard, term);
    }
  }
  await _differences(out);
  final file = File('$lean/.lake/Parallel.lean')..writeAsStringSync('$out');
  await _run(['$bin/lake', 'env', '$bin/lean', file.path], lean);
  stdout.writeln('Lean accepts $groups native call groups and 33 reductions.');
}
