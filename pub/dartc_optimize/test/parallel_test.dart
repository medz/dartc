import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _loop = Declaration(library: 'test', name: 'loop');
const _caller = Declaration(library: 'test', name: 'caller');
const _outer = Declaration(library: 'test', name: 'outer');
const _run = Declaration(library: 'test', name: 'run');
const _worker = Declaration(library: 'test', name: 'worker');
const _n = ValueId(0), _one = ValueId(1), _test = ValueId(2);
const _a = ValueId(3), _b = ValueId(4), _c = ValueId(5);

MirFunction _countdown({int step = 1}) => MirFunction(_loop, [
  BasicBlock(
    BlockId(0),
    [_n],
    [(_one, IntLiteral(1)), (_test, IntLess(_n, _one))],
    Branch(_test, Edge(BlockId(1)), Edge(BlockId(2))),
  ),
  BasicBlock(BlockId(1), [], [], Return(_n)),
  BasicBlock(BlockId(2), [], [
    (_a, IntLiteral(step)),
    (_b, IntSubtract(_n, _a)),
    (_c, StaticCall(_loop, [_b])),
  ], Return(_c)),
]);

MirFunction _pair(Declaration id, Declaration callee) => MirFunction(id, [
  BasicBlock(
    BlockId(0),
    [_n],
    [
      (_a, StaticCall(callee, [_n])),
      (_b, StaticCall(callee, [_n])),
      (_c, IntAdd(_a, _b)),
    ],
    Return(_c),
  ),
]);

Map<Declaration, ScalarWork> _work(List<MirFunction> bodies) => scalarWork(
  bodies,
  scalars: {_loop, _caller, _outer},
  frameBytes: (_) => 32,
);

MirFunction _countUp({int step = 1, bool early = false}) {
  const b = BlockId.new, v = ValueId.new;
  return MirFunction(_loop, [
    BasicBlock(
      b(0),
      [_n],
      [(_one, IntLiteral(0))],
      Jump(Edge(b(1), [_one, _one])),
    ),
    BasicBlock(
      b(1),
      [_a, _b],
      [(_test, IntLess(_a, _n))],
      Branch(_test, Edge(b(2)), Edge(b(4))),
    ),
    BasicBlock(b(2), [], [
      (_c, IntLiteral(step)),
      (v(6), IntAdd(_b, _c)),
      (v(7), WordEquals(_a, _b)),
    ], Branch(v(7), Edge(b(3), [v(6)]), early ? Edge(b(4)) : Edge(b(3), [_b]))),
    BasicBlock(
      b(3),
      [v(8)],
      [(v(9), IntAdd(_a, _c))],
      Jump(Edge(b(1), [v(9), v(8)])),
    ),
    BasicBlock(b(4), [], [], Return(_b)),
  ]);
}

/// Counts to the bound, and in each step from there down to zero [by] some.
MirFunction _nested({required int by}) {
  const b = BlockId.new, v = ValueId.new;
  return MirFunction(_loop, [
    BasicBlock(
      b(0),
      [_n],
      [(_one, IntLiteral(0)), (_c, IntLiteral(1)), (v(20), IntLiteral(by))],
      Jump(Edge(b(1), [_one])),
    ),
    BasicBlock(
      b(1),
      [_a],
      [(_test, IntLess(_a, _n))],
      Branch(_test, Edge(b(2), [_n]), Edge(b(5))),
    ),
    BasicBlock(
      b(2),
      [v(21)],
      [(v(22), IntLess(_one, v(21)))],
      Branch(v(22), Edge(b(3)), Edge(b(4))),
    ),
    BasicBlock(b(3), [], [
      (v(23), IntSubtract(v(21), v(20))),
    ], Jump(Edge(b(2), [v(23)]))),
    BasicBlock(b(4), [], [(v(24), IntAdd(_a, _c))], Jump(Edge(b(1), [v(24)]))),
    BasicBlock(b(5), [], [], Return(_a)),
  ]);
}

/// Repeats while the next count is below the bound, unless [skips] adds a
/// path back that passes no test.
MirFunction _doCountUp({bool skips = false}) {
  const b = BlockId.new, v = ValueId.new;
  return MirFunction(_loop, [
    BasicBlock(
      b(0),
      [_n],
      [(_one, IntLiteral(0)), (_c, IntLiteral(1))],
      Jump(Edge(b(1), [_one])),
    ),
    BasicBlock(
      b(1),
      [_a],
      [(_b, IntAdd(_a, _c)), (v(6), WordEquals(_a, _n))],
      Branch(v(6), skips ? Edge(b(1), [_b]) : Edge(b(2)), Edge(b(2))),
    ),
    BasicBlock(b(2), [], [
      (_test, IntLess(_b, _n)),
    ], Branch(_test, Edge(b(1), [_b]), Edge(b(3)))),
    BasicBlock(b(3), [], [], Return(_a)),
  ]);
}

void main() {
  test('a test after the body bounds only the paths that pass it', () {
    expect(_work([_doCountUp()])[_loop]?.counter, 0);
    expect(_work([_doCountUp(skips: true)]), isEmpty);
  });

  test('a loop inside ends if its number falls while it is positive', () {
    expect(_work([_nested(by: 10)])[_loop]?.counter, 0);
    expect(_work([_nested(by: 0)]), isEmpty);
    expect(_work([_nested(by: -1)]), isEmpty);
  });

  test('a conditional accumulator preserves the count on every path', () {
    expect(_work([_countUp()])[_loop]?.counter, 0);
    expect(_work([_countUp(early: true)]), isEmpty);
    expect(_work([_countUp(step: 0)]), isEmpty);
    expect(_work([_countUp(step: 2)]), isEmpty);
  });

  test(
    'unknown calls, state and nondecreasing recursion disqualify callers',
    () {
      final caller = _pair(_caller, _loop);
      for (final op in [
        Invoke(_n, [_n]),
        ReadBinding((getter: _loop, lane: 0, traced: false)),
        NewInstance(1, 0, storage: .heap),
        StaticCall(Declaration(library: 'external', name: 'unknown'), [_n]),
      ]) {
        final body = MirFunction(_loop, [
          BasicBlock(BlockId(0), [_n], [(_a, op)], Return(_n)),
        ]);
        expect(_work([caller, body]), isEmpty, reason: '$op');
      }
      expect(_work([caller, _countdown(step: 0)]), isEmpty);
    },
  );

  test('a bounded pair borrows its frame once and cannot nest workers', _nest);
  test('calls whose counts are proved to be small stay as they are', _short);
  test('calls that share a count choose by it once', _shared);
  test('a long range is split whatever the counts beside it are', _fixed);
}

List<MirFunction> _schedule(
  List<MirFunction> bodies, {
  int stackBytes = 96,
  Map<Declaration, SumRange> reductions = const {},
}) =>
    ParallelCalls(
          reductions: reductions,
          run: _run,
          worker: (target) {
            expect(target, _loop);
            return _worker;
          },
          batch: (_, index) => Declaration(library: 'batch', name: '$index'),
          minimumIterations: 100,
          stackBytes: stackBytes,
          maxValues: 100,
        )
        .schedule({for (final f in bodies) f.declaration: f}, _work(bodies))
        .values
        .toList();

void _nest() {
  final bodies = [_pair(_outer, _caller), _pair(_caller, _loop), _countdown()];
  final ScalarWork(:stackBytes, :counter, :iterations) = _work(
    bodies,
  )[_caller]!;
  expect((stackBytes, counter, iterations), (64, 0, 0));
  expect(_schedule(bodies, stackBytes: 31), bodies);
  final [outer, pair, loop, batch] = _schedule(bodies);
  expect(outer, same(bodies.first));
  expect(loop, same(bodies.last));
  // Only the call decides whether the counts pay for threads.
  expect(pair.callees, {batch.declaration, _loop});
  expect(batch.callees, [_worker, _run]);
}

void _short() {
  List<MirFunction> masked(int mask) => _schedule([
    MirFunction(_caller, [
      BasicBlock(
        BlockId(0),
        [_n],
        [
          (_one, IntLiteral(mask)),
          (_test, IntAnd(_n, _one)),
          (_a, StaticCall(_loop, [_test])),
          (_b, StaticCall(_loop, [_test])),
          (_c, IntAdd(_a, _b)),
        ],
        Return(_c),
      ),
    ]),
    _countdown(),
  ]);
  expect(masked(63), hasLength(2));
  expect(masked(127), hasLength(3));
}

void _shared() {
  final [caller, _, batch] = _schedule([
    MirFunction(_caller, [
      BasicBlock(
        BlockId(0),
        [_n],
        [
          (_one, StaticCall(_loop, [_n])),
          (_test, StaticCall(_loop, [_n])),
          (_a, StaticCall(_loop, [_n])),
          (_b, IntAdd(_one, _test)),
          (_c, IntAdd(_b, _a)),
        ],
        Return(_c),
      ),
    ]),
    _countdown(),
  ]);
  expect(caller.callees, {batch.declaration, _loop});
  final ops = [
    for (final b in caller.blocks) ...b.definitions.map((d) => d.$2),
  ];
  expect(ops.whereType<IntLess>(), hasLength(1));
}

void _fixed() {
  final loop = _countdown();
  MirFunction beside(int count) => _schedule(
    [
      MirFunction(_caller, [
        BasicBlock(
          BlockId(0),
          [_n],
          [
            (_one, IntLiteral(count)),
            (_a, StaticCall(_loop, [_one])),
            (_b, StaticCall(_loop, [_n])),
            (_c, IntAdd(_a, _b)),
          ],
          Return(_c),
        ),
      ]),
      loop,
    ],
    reductions: {_loop: (body: loop, seed: null)},
  ).first;
  // Alone, 199 steps do not pay for a second thread and 200 do.
  expect(beside(199).callees, contains(_loop));
  expect(beside(200).callees, isNot(contains(_loop)));
}
