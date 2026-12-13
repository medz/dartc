import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _loop = (library: 'test', name: 'loop');
const _caller = (library: 'test', name: 'caller');
const _outer = (library: 'test', name: 'outer');
const _start = (library: 'test', name: 'start');
const _finish = (library: 'test', name: 'finish');
const _worker = (library: 'test', name: 'worker');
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

void main() {
  test(
    'unknown calls, state and nondecreasing recursion disqualify callers',
    () {
      final caller = _pair(_caller, _loop);
      for (final op in [
        Invoke(_n, [_n]),
        ReadBinding((getter: _loop, bound: false)),
        NewInstance(1, 0, storage: .heap),
        StaticCall((library: 'external', name: 'unknown'), [_n]),
      ]) {
        final body = MirFunction(_loop, [
          BasicBlock(BlockId(0), [_n], [(_a, op)], Return(_n)),
        ]);
        expect(_work([caller, body]), isEmpty, reason: '$op');
      }
      expect(_work([caller, _countdown(step: 0)]), isEmpty);
    },
  );

  test('a bounded pair borrows its frame once and cannot nest workers', () {
    final bodies = [
      _pair(_outer, _caller),
      _pair(_caller, _loop),
      _countdown(),
    ];
    final work = _work(bodies);
    expect(work[_caller], (stackBytes: 64, counter: 0, iterations: 0));
    List<MirFunction> schedule(int bytes) => ParallelCalls(
      start: _start,
      finish: _finish,
      worker: (target) {
        expect(target, _loop);
        return _worker;
      },
      minimumIterations: 100,
      stackBytes: bytes,
      maxValues: 100,
    ).schedule(bodies, work);

    expect(schedule(31), bodies);
    final [outer, pair, loop] = schedule(96);
    expect(outer, same(bodies.first));
    expect(loop, same(bodies.last));
    expect(pair.callees, [_worker, _start, _loop, _finish]);
  });
}
