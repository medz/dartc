import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _sum = Declaration(library: 'test', name: 'sum');

void main() {
  test('a choice of two values stands in for its call', _chooses);

  test('an object that only calls take goes with them', _locals);
  test('a failure keeps the call of what describes it', _describes);
  test('only one internal edge removes both entry calls', _entries);

  test('a body that no other call needs moves into its caller', _moves);

  for (final brief in [false, true]) {
    test(
      'a loop holds a checked read that only calls where it fails, '
      'and so does any place for a brief one: $brief',
      () => _reads(brief: brief),
    );
  }
  test(
    'a body stands in for the only call that needs a frame',
    () => _reads(brief: false, alone: true),
  );
}

void _entries() {
  const v = ValueId.new, b = BlockId.new;
  const leaf = Declaration(library: 'test', name: 'smaller');
  const other = Declaration(library: 'test', name: 'other');
  final args = [v(0), v(1)];
  final smaller = MirFunction(leaf, [
    BasicBlock(b(0), args, [
      (v(2), IntLess(v(0), v(1))),
    ], Branch(v(2), Edge(b(1)), Edge(b(2)))),
    BasicBlock(b(1), [], [], Return(v(0))),
    BasicBlock(b(2), [], [(v(3), IntAdd(v(1), v(0)))], Return(v(3))),
  ]);
  MirFunction forward(Declaration id, Declaration target) => MirFunction(id, [
    BasicBlock(b(0), args, [(v(2), StaticCall(target, args))], Return(v(2))),
  ]);
  final caller = forward(_sum, leaf);
  Iterable<Declaration> calls(Set<Declaration> entries, [Declaration? from]) {
    final inliner = LeafInliner(
      {
        _sum: caller,
        leaf: smaller,
        if (from != null) other: forward(other, from),
      },
      returningEntries: entries,
      roots: entries,
    );
    return inliner.inline(caller, maxValues: 100).callees;
  }

  final both = {_sum, leaf};
  expect(calls(both), isEmpty);
  // Without an entry of its own the leaf has no other use.
  expect(calls({_sum}), isEmpty);
  expect(calls(both, leaf), [leaf]);
  expect(calls(both, _sum), [leaf]);
}

/// The callee chooses between its arguments. The caller goes on with the
/// result in a loop.
void _moves() {
  const v = ValueId.new, b = BlockId.new;
  const larger = Declaration(library: 'test', name: 'larger');
  final callee = MirFunction(larger, [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [(v(2), IntLess(v(0), v(1)))],
      Branch(v(2), Edge(b(1)), Edge(b(2))),
    ),
    BasicBlock(b(1), [], [(v(3), IntAdd(v(1), v(1)))], Return(v(3))),
    BasicBlock(b(2), [], [(v(4), IntAdd(v(0), v(0)))], Return(v(4))),
  ]);
  MirFunction caller({bool cold = false, int calls = 1}) => MirFunction(_sum, [
    BasicBlock(b(0), [v(0)], [], Jump(Edge(b(1), [v(0)]))),
    BasicBlock(
      b(1),
      [v(1)],
      [
        for (var i = 0; i < calls; i++)
          (v(2 + i), StaticCall(larger, [v(1), v(0)])),
      ],
      Branch(v(2), Edge(b(1), [v(2)]), Edge(b(2))),
      cold: cold,
    ),
    BasicBlock(b(2), [], [], Return(v(1))),
  ]);
  MirFunction inline(MirFunction f, [Set<Declaration>? roots]) => LeafInliner({
    _sum: f,
    larger: callee,
  }, roots: roots ?? {_sum}).inline(f, maxValues: 100);

  final moved = inline(caller());
  expect(moved.callees, isEmpty);
  // Only the back edge leads to an earlier or equal number.
  final back = [
    for (final block in moved.blocks)
      for (final edge in block.end.edges)
        if (edge.block.index <= block.id.index) edge.block,
  ];
  expect(back, [b(1)]);
  expect(inline(caller(cold: true)).callees, [larger]);
  expect(inline(caller(calls: 2)).callees, [larger]);
  expect(inline(caller(), {_sum, larger}).callees, [larger]);
}

/// A failure that a helper of the size of its call describes. The call takes
/// the least room in every copy of the function.
void _describes() {
  const v = ValueId.new, b = BlockId.new;
  const describe = Declaration(library: 'test', name: 'describe');
  const fail = Declaration(library: 'test', name: 'fail');
  final helper = MirFunction(describe, [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [
        (v(2), IntAdd(v(1), v(1))),
        (v(3), StaticCall(fail, [v(0), v(1), v(2)])),
      ],
      Return(v(3)),
    ),
  ]);
  Iterable<Declaration> callees({required bool fails}) {
    final f = MirFunction(_sum, [
      BasicBlock(
        b(0),
        [v(0), v(1)],
        [(v(2), IntLess(v(0), v(1)))],
        Branch(v(2), Edge(b(1)), Edge(b(2))),
      ),
      BasicBlock(b(1), [], [
        (v(3), StaticCall(describe, [v(0), v(1)])),
        (v(4), fails ? StaticCall(throwObject, [v(3)]) : IntAdd(v(3), v(0))),
      ], Return(v(4))),
      BasicBlock(b(2), [], [], Return(v(0))),
    ]);
    return LeafInliner(
      {_sum: f, describe: helper},
      roots: {_sum, describe},
    ).inline(f, maxValues: 100).callees;
  }

  expect(callees(fails: false), {fail});
  expect(
    callees(fails: true),
    allOf(contains(describe), isNot(contains(fail))),
  );
}

/// A new object that calls take, one of which can fail, and one of which hands
/// it on. The bodies stand in the caller unless something else gets the object.
void _locals() {
  const v = ValueId.new, b = BlockId.new;
  const make = Declaration(library: 'test', name: 'make');
  const next = Declaration(library: 'test', name: 'next');
  const pass = Declaration(library: 'test', name: 'pass');
  const fail = Declaration(library: 'test', name: 'fail');
  const signature = CallSignature(references: {0});
  final maker = _maker(make), passing = _passing(pass, next, signature);
  // Both ways that do not fail go on, so it is no guarded body.
  final user = MirFunction(next, [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [(v(2), ReadField(v(0), 0)), (v(3), IntLess(v(2), v(1)))],
      Branch(v(3), Edge(b(1)), Edge(b(2))),
    ),
    BasicBlock(b(1), [], [
      (v(4), IntAdd(v(2), v(1))),
      (v(5), WriteField(v(0), 0, v(4))),
    ], Return(v(4))),
    BasicBlock(b(2), [], [
      (v(6), WordEquals(v(2), v(1))),
    ], Branch(v(6), Edge(b(3)), Edge(b(4)))),
    BasicBlock(b(3), [], [], Return(v(2))),
    BasicBlock(b(4), [], [
      (v(7), StaticCall(fail, [v(1)])),
    ], Return(v(7))),
  ], signature: signature);
  final failing = MirFunction(fail, [
    BasicBlock(
      b(0),
      [v(0)],
      [
        (v(1), StaticCall(throwObject, [v(0)])),
      ],
      Return(v(1)),
    ),
  ]);
  for (final kept in [false, true]) {
    final caller = MirFunction(_sum, [
      BasicBlock(
        b(0),
        [v(0), v(1)],
        [
          (v(2), StaticCall(make, [v(0)], signature: maker.signature)),
          (v(3), StaticCall(next, [v(2), v(1)], signature: signature)),
          (v(4), StaticCall(pass, [v(2), v(3)], signature: signature)),
          if (kept) (v(5), KeepAlive(v(2))),
        ],
        Return(v(4)),
      ),
    ]);
    final bodies = {
      for (final f in [caller, maker, user, passing, failing]) f.declaration: f,
    };
    final inliner = LeafInliner(bodies, roots: {...bodies.keys});
    inliner.update(failing);
    inliner.update(inliner.inline(user, maxValues: 100));
    final local = dissolveObjects(
      inliner.inline(caller, maxValues: 100).optimize(),
      maxValues: 100,
    );
    expect(
      {make, next, pass}.intersection(local.callees.toSet()),
      kept ? {make, next, pass} : isEmpty,
    );
    expect(
      local.blocks.expand((b) => b.definitions).map((d) => d.$2),
      kept ? anything : everyElement(isNot(isA<InstanceOp>())),
    );
  }
}

/// Makes an object with its argument in the only field.
MirFunction _maker(Declaration id) {
  const v = ValueId.new, b = BlockId.new;
  return MirFunction(id, [
    BasicBlock(
      b(0),
      [v(0)],
      [
        (v(1), NewInstance(1, 1, storage: .heap)),
        (v(2), WriteField(v(1), 0, v(0))),
      ],
      Return(v(1)),
    ),
  ], signature: const CallSignature(returnsReference: true));
}

/// Hands its object on to [next] and stores into it on one of two ways.
MirFunction _passing(
  Declaration id,
  Declaration next,
  CallSignature signature,
) {
  const v = ValueId.new, b = BlockId.new;
  return MirFunction(id, [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [
        (v(2), StaticCall(next, [v(0), v(1)], signature: signature)),
        (v(3), WordEquals(v(2), v(1))),
      ],
      Branch(v(3), Edge(b(1)), Edge(b(2))),
    ),
    BasicBlock(b(1), [], [(v(4), IntAdd(v(2), v(1)))], Return(v(4))),
    BasicBlock(b(2), [], [(v(5), WriteField(v(0), 0, v(1)))], Return(v(2))),
  ], signature: signature);
}

/// The lesser of two numbers takes less room than a call. A way that computes
/// something is more than a choice.
void _chooses() {
  const v = ValueId.new, b = BlockId.new;
  const least = Declaration(library: 'test', name: 'least');
  Iterable<Declaration> callees({required bool computes}) {
    final f = MirFunction(_sum, [
      BasicBlock(
        b(0),
        [v(0), v(1)],
        [
          (v(2), StaticCall(least, [v(0), v(1)])),
          (v(3), StaticCall(least, [v(2), v(1)])),
          (v(4), IntAdd(v(2), v(3))),
        ],
        Return(v(4)),
      ),
    ]);
    final body = MirFunction(least, [
      BasicBlock(
        b(0),
        [v(0), v(1)],
        [(v(2), IntLess(v(0), v(1)))],
        Branch(v(2), Edge(b(1)), Edge(b(2))),
      ),
      BasicBlock(b(1), [], [], Return(v(0))),
      BasicBlock(b(2), [], [
        if (computes) (v(3), IntAdd(v(1), v(0))),
      ], Return(v(computes ? 3 : 1))),
    ]);
    return LeafInliner(
      {_sum: f, least: body},
      roots: {_sum, least},
    ).inline(f, maxValues: 100).callees;
  }

  expect(callees(computes: false), isEmpty);
  expect(callees(computes: true), {least});
}

/// Reads a field after a check. Two callers, one of them in a loop. The other
/// also takes what is as small as the call.
void _reads({required bool brief, bool alone = false}) {
  const v = ValueId.new, b = BlockId.new;
  const read = Declaration(library: 'test', name: 'read');
  const other = Declaration(library: 'test', name: 'other');
  const signature = CallSignature(references: {0});
  final callee = MirFunction(read, [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [
        (v(2), ReadField(v(0), 0, reference: false)),
        (v(3), IntLess(v(1), v(2))),
      ],
      Branch(v(3), Edge(b(1)), Edge(b(2))),
    ),
    BasicBlock(b(1), [], [
      (v(4), ReadField(v(0), 1, reference: false)),
      if (!brief) ...[
        (v(6), IntAdd(v(4), v(1))),
        (v(7), IntMultiply(v(6), v(6))),
      ],
    ], Return(v(brief ? 4 : 7))),
    BasicBlock(b(2), [], [
      (v(5), StaticCall(throwObject, [v(0)], signature: signature)),
    ], Return(v(5))),
  ], signature: signature).optimize();
  expect([for (final block in callee.blocks) block.cold], [false, false, true]);
  final caller = MirFunction(_sum, [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [
        (v(2), StaticCall(read, [v(0), v(1)], signature: signature)),
        // Another call needs the frame of the first one anyway.
        if (!alone) ...[
          (v(5), StaticCall(read, [v(0), v(2)], signature: signature)),
          (v(6), StaticCall(other, [v(0)], signature: signature)),
        ],
      ],
      Jump(Edge(b(1), [v(alone ? 2 : 5)])),
    ),
    BasicBlock(
      b(1),
      [v(3)],
      [
        (v(4), StaticCall(read, [v(0), v(3)], signature: signature)),
      ],
      Branch(v(4), Edge(b(1), [v(4)]), Edge(b(2))),
    ),
    BasicBlock(b(2), [], [], Return(v(3))),
  ], signature: signature);
  final inlined = LeafInliner(
    {_sum: caller, read: callee},
    roots: {_sum},
  ).inline(caller, maxValues: 100).optimize();
  Iterable<Declaration> calls(BasicBlock<MirOp> block) =>
      block.definitions.expand((d) => d.$2.callees).where((id) => id == read);
  expect(calls(inlined.blocks.first), brief || alone ? isEmpty : [read, read]);
  expect(inlined.blocks.skip(1).where((b) => !b.cold).expand(calls), isEmpty);
  // No path goes on after the throw.
  expect(
    inlined.blocks.where((b) => b.cold).map((b) => b.end),
    everyElement(isA<Return>()),
  );
}
