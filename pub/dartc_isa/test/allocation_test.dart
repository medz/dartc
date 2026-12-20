import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_isa/allocation.dart';
import 'package:test/test.dart';

void main() {
  test('a suspended frame owns both its roots and the older register bank', () {
    const v = ValueId.new;
    const suspend = (library: 'example', name: 'suspend');
    final plan = RegisterAllocation(
      LirFunction(
        (library: 'example', name: 'outer'),
        [
          BasicBlock(
            const BlockId(0),
            [v(0)],
            [
              (v(1), CallDirect(suspend, [], collects: true, capture: null)),
              (v(2), CallAddress(v(1), [])),
            ],
            Return(v(0)),
          ),
        ],
        signature: const CallSignature(references: {0}, returnsReference: true),
      ),
      _bank,
    );
    expect(plan.saved, _bank.preserved);
    expect(plan.safepoints[v(1)]!.single.isRegister, isFalse);
  });

  test('a counted native call falls through to its next test', _nativeLoop);
  test('the updated arm reuses a loop value kept across a call', _loopJoin);

  test(
    'a loop value takes the saved register its exit keeps across a call',
    () {
      const v = ValueId.new, b = BlockId.new;
      const read = (library: 'example', name: 'read');
      final plan = RegisterAllocation(
        LirFunction(
          (library: 'example', name: 'run'),
          [
            // The address lives across a call, so a preserved register is
            // saved. The loop starts from a constant, which has no register.
            BasicBlock(
              b(0),
              [v(0)],
              [
                (v(1), CallDirect(read, [])),
                (v(8), StoreWord(v(0), v(1), .word)),
                (v(2), ConstI64(0)),
              ],
              Jump(Edge(b(1), [v(2)])),
            ),
            BasicBlock(b(1), [v(3)], [], Branch(v(3), Edge(b(2)), Edge(b(3)))),
            BasicBlock(b(2), [], [
              (v(4), AddI64(v(3), v(3))),
            ], Jump(Edge(b(1), [v(4)]))),
            BasicBlock(b(3), [], [], Jump(Edge(b(4), [v(3)]))),
            // What the loop leaves with lives across another call.
            BasicBlock(
              b(4),
              [v(5)],
              [(v(6), CallDirect(read, [])), (v(7), AddI64(v(5), v(6)))],
              Return(v(7)),
            ),
          ],
        ),
        _bank,
      );
      expect(plan.locations[v(3)], plan.locations[v(5)]);
      expect(plan.saved, hasLength(1));
    },
  );

  test(
    'a value read again sooner takes the register of one read once',
    _preferNextRead,
  );
}

void _loopJoin() {
  const v = ValueId.new, b = BlockId.new;
  const notify = (library: 'example', name: 'notify');
  final f = LirFunction(
    (library: 'test', name: 'sum'),
    [
      BasicBlock(b(0), [v(0)], [(v(1), ConstI64(0))], Jump(Edge(b(1), [v(1)]))),
      BasicBlock(
        b(1),
        [v(2)],
        [(v(3), LoadWord(v(0), .word))],
        Branch(v(3), Edge(b(3)), Edge(b(2))),
      ),
      BasicBlock(b(2), [], [
        (v(4), CallDirect(notify, [])),
      ], Jump(Edge(b(4), [v(2)]))),
      BasicBlock(b(3), [], [
        (v(5), AddI64(v(2), v(3))),
      ], Jump(Edge(b(4), [v(5)]))),
      BasicBlock(
        b(4),
        [v(6)],
        [(v(7), LoadWord(v(0), .word, 8))],
        Branch(v(7), Edge(b(1), [v(6)]), Edge(b(5))),
      ),
      BasicBlock(b(5), [], [
        (v(8), StoreWord(v(0), v(6), .word)),
      ], Return(v(7))),
    ],
  );
  final locations = RegisterAllocation(f, _bank).locations;
  expect(locations[v(2)]!.isRegister, isTrue);
  expect(locations[v(5)], locations[v(2)]);
  expect(locations[v(6)], locations[v(2)]);
}

void _nativeLoop() {
  const v = ValueId.new, b = BlockId.new;
  final f = LirFunction(
    (library: 'test', name: 'repeat'),
    [
      BasicBlock(
        b(0),
        [v(0), v(1)],
        [(v(2), ConstI64(0)), (v(3), ConstI64(1))],
        Jump(Edge(b(1), [v(1)])),
      ),
      BasicBlock(
        b(1),
        [v(4)],
        [(v(5), SubI64(v(4), v(3))), (v(6), EqualI64(v(5), v(2)))],
        Branch(v(6), Edge(b(3)), Edge(b(2))),
      ),
      BasicBlock(b(2), [], [
        (v(7), CallAddress(v(0), [v(5)])),
      ], Jump(Edge(b(1), [v(5)]))),
      BasicBlock(b(3), [], [], Return(v(5))),
    ],
  );
  final order = RegisterAllocation(f, _bank).layout();
  expect(order.map((block) => block.id), [b(0), b(2), b(1), b(3)]);
}

void _preferNextRead() {
  const v = ValueId.new, b = BlockId.new;
  const read = (library: 'example', name: 'read');
  final plan = RegisterAllocation(
    LirFunction(
      (library: 'example', name: 'run'),
      [
        // Four words live across calls, three preserved registers. The
        // word read once at the end gives its register to the one read
        // twice after the next call.
        BasicBlock(
          b(0),
          [v(0)],
          [
            (v(1), LoadWord(v(0), .word)),
            (v(2), CallDirect(read, [])),
            (v(3), CallDirect(read, [])),
            (v(4), CallDirect(read, [])),
            (v(5), CallDirect(read, [])),
            (v(6), AddI64(v(2), v(3))),
            (v(7), AddI64(v(6), v(4))),
            (v(8), AddI64(v(7), v(4))),
            (v(9), StoreWord(v(1), v(8), .word)),
          ],
          Return(v(5)),
        ),
      ],
    ),
    _bank,
  );
  expect(plan.locations[v(1)]!.isRegister, isFalse);
  expect(plan.locations[v(4)]!.isRegister, isTrue);
}

final _bank = RegisterFile(
  words: [0, 1, 2, 3, 4],
  doubles: [],
  preserved: [2, 3, 4],
  preservedDoubles: [],
  arguments: (args, _) => args.indexed.map((e) => (e.$2, e.$1)),
  result: (_) => 0,
);
