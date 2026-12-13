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
    StaticCall(:final target) when target == self =>
      '(.call ${_values(mirInputs(op))})',
    StaticCall(target: startWorker) => other(3),
    StaticCall(target: finishWorker) => other(7),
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
  return '⟨$id, ${_frame(f)}, ${work.stackBytes}, $code, $loop⟩';
}

typedef _Defs = List<(ValueId, MirOp)>;

String _parallelDefs(_Defs defs) =>
    '[${[for (final (id, op) in defs) '(${id.index}, ${_parallelOp(op)})'].join(', ')}]';

/// Vary call arities, shared arguments and static and dynamic cost tests.
void _checkPair(StringBuffer out, Random rng, int i) {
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
  final caller = MirFunction(_self, [
    BasicBlock(
      BlockId(0),
      [p, q],
      [
        ...pre,
        (left, StaticCall(_a, xs)),
        ...between,
        (right, StaticCall(_b, ys)),
        ...post,
      ],
      Return(total),
    ),
  ]);
  final result = _schedulePair(bodies, caller, work);
  final pair =
      '⟨3, 1, ${_values(xs)}, ${_parallelDefs(early)}, 5, 2, ${_values(ys)}⟩';
  final facts =
      '[${[for (final f in bodies) _fact(f, work[f.declaration]!)].join(', ')}]';
  final tests = _values({x, y}..remove(big));
  final check =
      'accepts $pair [0, 1] ${_parallelDefs(pre)} ${_parallelDefs(between)} '
      '${_parallelDefs(late)} ${_parallelDefs(post)} '
      '6 ${caller.valueLimit} $_minimum $tests ${_leanBlocks(caller, _parallelOp)} '
      '${_leanBlocks(result, _parallelOp)}';
  out.writeln(
    'example : eligible $facts $_stack $pair = true := by decide +kernel',
  );
  out.writeln('example : $check = true := by decide +kernel');
  if (i < 2) _brokenPairs(out, facts, check, i);
}

MirFunction _schedulePair(
  List<MirFunction> bodies,
  MirFunction caller,
  Map<Declaration, ScalarWork> work,
) {
  final entries = <Declaration, int>{};
  final result = ParallelCalls(
    start: startWorker,
    finish: finishWorker,
    worker: (id) {
      final name = (library: 'worker', name: '${_functions.indexOf(id)}');
      entries[name] = 1;
      return name;
    },
    minimumIterations: _minimum,
    stackBytes: _stack,
    maxValues: 4096,
  ).schedule([...bodies, caller], work).last;
  _rewrote(entries.length, 'ParallelCalls.schedule');
  verifyMir(result, .functionOptimization, {
    for (final body in [...bodies, caller])
      body.declaration: body.parameters.length,
    ...entries,
    startWorker: 3,
    finishWorker: 2,
  }, closed: true);
  return result;
}

void _brokenPairs(StringBuffer out, String facts, String check, int i) {
  if (i == 1) {
    for (final bad in [
      facts.replaceFirst('(.frame [])', '(.new 1)'),
      facts.replaceFirst('(.read 1 0)', '(.read 0 0)'),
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
    check.replaceFirst('.write 7 1 ', '.write 7 0 '),
    check.replaceFirst('.other 6 []', '.other 10 []'),
    check.replaceFirst('.other 7 [', '.other 3 ['),
    check.replaceAll('.other 12 [0, 1]', '.other 12 [3, 1]'),
  ]) {
    out.writeln('example : $broken = false := by decide +kernel');
  }
}

Future<void> _checkParallel(String lean, String bin) async {
  final out = StringBuffer(
    'import dartc.optimize.parallel\nimport dartc.optimize.tails\nopen parallel mir\n',
  );
  final random = Random(392);
  const pairs = 24;
  for (var i = 0; i < pairs; i++) {
    _checkPair(out, random, i);
  }
  final file = File('$lean/.lake/Parallel.lean')..writeAsStringSync('$out');
  await _run(['$bin/lake', 'env', '$bin/lean', file.path], lean);
  stdout.writeln(
    'Lean accepts $pairs native call pairs and their scalar call trees.',
  );
}
