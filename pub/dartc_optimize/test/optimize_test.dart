import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _sum = (library: 'test', name: 'sum');

void main() {
  test('carry only private listener cells around a delivery loop', _cells);
  test(
    'only a balanced, unobserved callback lifetime can disappear',
    _callbacks,
  );
  test('borrow only the final use of a private String', _stringOutput);
  test('a test used only on the back edge keeps its operands', _backEdge);

  test('a block that only returned what the recursive arms add is removed '
      'once both arms loop', () {
    BasicBlock<MirOp> arm(int id, int added) => BasicBlock(
      BlockId(id),
      const [],
      [
        (ValueId(10 * id), IntLiteral(added)),
        (ValueId(10 * id + 1), IntSubtract(ValueId(0), ValueId(10 * id))),
        (ValueId(10 * id + 2), StaticCall(_sum, [ValueId(10 * id + 1)])),
        (ValueId(10 * id + 3), IntAdd(ValueId(10 * id), ValueId(10 * id + 2))),
      ],
      Jump(Edge(BlockId(3), [ValueId(10 * id + 3)])),
    );
    final optimized = MirFunction(_sum, [
      BasicBlock(
        BlockId(0),
        [ValueId(0)],
        const [],
        Branch(ValueId(0), Edge(BlockId(5)), Edge(BlockId(4))),
      ),
      BasicBlock(
        BlockId(5),
        const [],
        const [],
        Branch(ValueId(0), Edge(BlockId(1)), Edge(BlockId(2))),
      ),
      arm(1, 1),
      arm(2, 2),
      BasicBlock(BlockId(3), [ValueId(6)], const [], Return(ValueId(6))),
      BasicBlock(BlockId(4), const [], [
        (ValueId(7), IntLiteral(0)),
      ], Return(ValueId(7))),
    ]).optimize();
    expect(optimized.blocks.map((b) => b.id), isNot(contains(BlockId(3))));
  });

  test('a recurrence can keep high bits only until its first observer', _bits);
  test('a checked recurrence needs equal pure updates', _checked);
  test('observed affine steps can share one running difference', _prefixes);
  test('a reference stays live once the container escapes', _references);
  test('a new receiver is non-null after forwarding its field', _assertion);
  test('a dispatched read survives only independent stores', _dispatch);
  test('all paths must agree on a fresh field', _freshJoin);
  test('only a shared tag survives a constant join', _constantTags);
  test('only a process exit can cut the error continuation', _exits);
  test('an opaque call invalidates the binding at the back edge', _binding);
  test(
    'binding aliases follow dominance even in reverse block order',
    _reverseAliases,
  );
  test('a second writer can erase the products of an earlier row', _overlap);
}

void _cells() {
  const v = ValueId.new, b = BlockId.new;
  const root = (library: 'test', name: 'main');
  final storage = (v(1), StaticCall(callbackStorage, []));
  final loop = MirFunction(_sum, [
    BasicBlock(b(0), [v(0)], [], Jump(Edge(b(1)))),
    BasicBlock(b(1), [], [
      storage,
      (v(2), ReadCell(v(1), 0)),
      (v(3), IntAdd(v(2), v(0))),
      (v(4), WriteCell(v(1), 0, v(3))),
    ], Branch(v(3), Edge(b(1)), Edge(b(2)))),
    BasicBlock(b(2), [], [], Return(v(0))),
  ]);
  MirFunction run(ValueId result) => promoteListenerCaptures(loop, root, {
    _sum: loop,
    root: MirFunction(root, [
      BasicBlock(b(0), [v(0)], [storage], Return(result)),
    ]),
  }, maxValues: 100);
  final blocks = run(v(0)).blocks;
  expect(blocks.first.definitions.last.$2, isA<ReadCell>());
  expect(blocks[1].definitions.single.$2, isA<IntAdd>());
  expect(blocks.last.definitions.single.$2, isA<WriteCell>());
  expect(run(v(1)), same(loop));
}

void _callbacks() {
  const v = ValueId.new;
  Map<Declaration, MirFunction> program({int close = 0, bool reads = false}) =>
      {
        _sum: MirFunction(_sum, [
          BasicBlock(const BlockId(0), [], [
            (v(0), IntLiteral(0)),
            (v(1), NullLiteral()),
            (v(2), StaticCall(openCallback, [v(0), v(1)])),
            (v(3), StaticCall(checkCallbackThread, [])),
            if (reads) (v(4), StaticCall(callbackKeepsAlive, [v(0)])),
            (v(5), IntLiteral(close)),
            (v(6), StaticCall(closeCallback, [v(5)])),
          ], Return(v(1))),
        ]),
      };
  expect(scopeCallbacks(_sum, program())[_sum]!.callees, {checkCallbackThread});
  for (final input in [program(close: 1), program(reads: true)]) {
    expect(scopeCallbacks(_sum, input), same(input));
  }
}

void _backEdge() {
  const v = ValueId.new, b = BlockId.new;
  final blocks = pruneUnusedTests([
    BasicBlock(b(0), [v(0)], [(v(1), IntLiteral(0))], Jump(Edge(b(1), [v(1)]))),
    BasicBlock(
      b(1),
      [v(2)],
      [
        (v(3), IntLiteral(7)),
        (v(4), IntLess(v(0), v(3))),
        (v(5), IntLiteral(9)),
        (v(6), WordEquals(v(0), v(5))),
      ],
      Branch(v(2), Edge(b(2)), Edge(b(1), [v(4)])),
    ),
    BasicBlock(b(2), [], [], Return(v(2))),
  ]);
  expect(blocks[1].definitions.map((d) => d.$1), [v(3), v(4)]);
}

void _overlap() {
  const v = ValueId.new, b = BlockId.new;
  // Row two marks six. If row three clears it before filling, the
  // traversal must keep the original first product of row three.
  MirFunction table(bool clear) => MirFunction(
    (library: 'test', name: 'marks'),
    [
      BasicBlock(
        b(0),
        [v(0)],
        [
          (v(1), IntLiteral(1)),
          (v(2), IntLiteral(2)),
          (v(3), IntAdd(v(0), v(1))),
          (v(13), IntLiteral(0)),
          (v(4), NewByteList(0, v(3))),
        ],
        Jump(Edge(b(1), [v(2), v(13)])),
      ),
      BasicBlock(
        b(1),
        [v(5), v(16)],
        [
          (v(15), ReadByte(v(4), v(0))),
          (v(17), IntAdd(v(16), v(15))),
          (v(6), IntLess(v(0), v(5))),
        ],
        Branch(v(6), Edge(b(6)), Edge(b(2))),
      ),
      BasicBlock(b(2), [], [
        (v(7), IntAdd(v(5), v(5))),
        if (clear) (v(14), WriteByte(v(4), v(0), v(13))),
      ], Jump(Edge(b(3), [v(7)]))),
      BasicBlock(
        b(3),
        [v(8)],
        [(v(9), IntLess(v(0), v(8)))],
        Branch(v(9), Edge(b(5)), Edge(b(4))),
      ),
      BasicBlock(b(4), [], [
        (v(10), FillBits(v(4), v(8), v(0), v(5), 1)),
      ], Jump(Edge(b(5)))),
      BasicBlock(b(5), [], [
        (v(11), IntLiteral(1)),
        (v(12), IntAdd(v(5), v(11))),
      ], Jump(Edge(b(1), [v(12), v(17)]))),
      BasicBlock(b(6), [], [], Return(v(17))),
    ],
  );
  final single = table(false), shared = table(true);
  expect(optimizeByteLoops(single), isNot(same(single)));
  expect(optimizeByteLoops(shared), same(shared));
}

void _binding() {
  const v = ValueId.new, b = BlockId.new;
  const get = (library: 'test', name: 'get');
  const unknown = (library: 'test', name: 'effect');
  const word = (getter: get, bound: false);
  final read = MirFunction(get, [
    BasicBlock(b(0), [], [(v(0), ReadBinding(word))], Return(v(0))),
  ]);
  MirFunction loop(bool effect) {
    final body = MirFunction(_sum, [
      BasicBlock(b(0), [v(0)], [], Jump(Edge(b(1), [v(0)]))),
      BasicBlock(b(1), [v(1)], [], Branch(v(1), Edge(b(2)), Edge(b(3)))),
      BasicBlock(b(2), [], [
        (v(2), StaticCall(get, [])),
        (v(3), IntLiteral(1)),
        (v(4), IntAdd(v(2), v(3))),
        (v(5), WriteBinding(word, v(4))),
        if (effect) (v(6), StaticCall(unknown, [])),
        (v(7), IntSubtract(v(1), v(3))),
      ], Jump(Edge(b(1), [v(7)]))),
      BasicBlock(b(3), [], [], Return(v(1))),
    ]);
    return LeafInliner({get: read, _sum: body})
        .inlineMembers(maxValues: 100, initialized: {get})[_sum]!;
  }

  final carried = loop(false).blocks;
  expect(carried.first.definitions.single.$2, isA<ReadBinding>());
  expect(carried[1].parameters, hasLength(2));
  expect((carried[2].end as Jump).edge.arguments, [v(7), v(4)]);
  final interrupted = loop(true).blocks;
  expect(interrupted.first.definitions, isEmpty);
  expect(interrupted[2].definitions.first.$2, isA<ReadBinding>());
}

void _references() {
  const v = ValueId.new;
  MirFunction chain(bool escape) => MirFunction(_sum, [
    BasicBlock(
      const BlockId(0),
      [v(0)],
      [
        (v(1), NewInstance(4, 1)),
        (v(2), WriteField(v(1), 0, v(0), reference: true)),
        (v(3), ReadField(v(1), 0, reference: true)),
        if (escape) (v(4), StaticCall(_sum, [v(1)])),
      ],
      Return(v(3)),
    ),
  ]);
  final local = promotePrivateFields(chain(false), {4}).blocks.single;
  expect(local.definitions, isEmpty);
  expect((local.end as Return).value, v(0));
  final escaped = chain(true);
  expect(promotePrivateFields(escaped, {4}), same(escaped));
}

void _assertion() {
  const v = ValueId.new, b = BlockId.new;
  MirFunction read(bool fresh) => MirFunction(_sum, [
    BasicBlock(
      b(0),
      [v(0)],
      [
        (v(1), NewInstance(4, 1)),
        if (fresh) (v(2), NewInstance(4, 1)),
        if (fresh) (v(3), WriteField(v(2), 0, v(0))),
        (v(4), WriteField(v(1), 0, fresh ? v(2) : v(0), reference: true)),
        (v(5), ReadField(v(1), 0, reference: true)),
        (v(6), IsNull(v(5))),
        (v(7), IntLiteral(0)),
        (v(8), WordEquals(v(6), v(7))),
      ],
      Branch(v(8), Edge(b(1)), Edge(b(2))),
    ),
    BasicBlock(b(1), [], [(v(9), ReadField(v(5), 0))], Return(v(9))),
    BasicBlock(b(2), [], [(v(10), IntLiteral(-1))], Return(v(10))),
  ]);
  final local = promotePrivateFields(read(true), {4}).blocks.single;
  expect(local.definitions, isEmpty);
  expect((local.end as Return).value, v(0));
  expect(promotePrivateFields(read(false), {4}).blocks, hasLength(3));
}

void _dispatch() {
  const v = ValueId.new, b = BlockId.new;
  const method = (library: 'test', name: 'read');
  const effect = (library: 'test', name: 'opaque');
  const signature = CallSignature(references: {0});
  final read = MirFunction(method, [
    BasicBlock(
      b(0),
      [v(0)],
      [
        (v(1), ClassTag(v(0))),
        (v(2), IntLiteral(1)),
        (v(3), WordEquals(v(1), v(2))),
      ],
      Branch(v(3), Edge(b(1)), Edge(b(2))),
    ),
    BasicBlock(b(1), [], [(v(4), ReadField(v(0), 0))], Return(v(4))),
    BasicBlock(b(2), [], [(v(5), ReadField(v(0), 1))], Return(v(5))),
  ], signature: signature);
  final call = StaticCall(method, [v(0)], signature: signature);
  int reads(MirOp write) {
    final caller = MirFunction(_sum, [
      BasicBlock(
        b(0),
        [v(0), v(1)],
        [
          (v(2), call),
          (v(3), NewInstance(1, 1)),
          (v(4), write),
          (v(5), call),
          (v(6), IntAdd(v(2), v(5))),
        ],
        Return(v(6)),
      ),
    ], signature: const CallSignature(references: {0, 1}));
    final body = LeafInliner({method: read, _sum: caller})
        .inlineMembers(maxValues: 100)[_sum]!;
    return body
        .indexDefinitions()
        .values
        .whereType<StaticCall>()
        .where((op) => op.target == method)
        .length;
  }

  expect(reads(WriteField(v(3), 0, v(2))), 1);
  expect(reads(WriteField(v(1), 0, v(2))), 2);
  expect(reads(StaticCall(effect, [v(0)], signature: signature)), 2);
}

void _prefixes() {
  const v = ValueId.new, b = BlockId.new;
  final loop = MirFunction(_sum, [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [(v(2), IntLiteral(0))],
      Jump(Edge(b(1), [v(2), v(1), v(2)])),
    ),
    BasicBlock(
      b(1),
      [v(3), v(4), v(5)],
      [(v(6), IntLess(v(3), v(0)))],
      Branch(v(6), Edge(b(2)), Edge(b(3))),
    ),
    BasicBlock(b(2), [], [
      (v(7), IntLiteral(1)),
      (v(8), IntAdd(v(3), v(7))),
      (v(9), IntLiteral(31)),
      (v(10), IntMultiply(v(4), v(9))),
      (v(11), IntAdd(v(10), v(3))),
      (v(12), IntLiteral(255)),
      (v(13), IntAnd(v(11), v(12))),
      (v(14), IntAdd(v(5), v(13))),
    ], Jump(Edge(b(1), [v(8), v(13), v(14)]))),
    BasicBlock(b(3), [], [(v(15), IntAdd(v(4), v(5)))], Return(v(15))),
  ]);
  // The native runningSum fixture in test/crossing_test.dart compares both
  // target forms to a scalar result, including the last partial group.
  final grouped = loop.optimize(addShift: 3);
  expect(grouped.blocks, hasLength(6));
  expect(grouped.blocks[1].parameters, hasLength(4));
  // A shifted add can perform the scalar step with a shift of five.
  expect(loop.optimize(addShift: 5).blocks, hasLength(4));
}

void _bits() {
  const v = ValueId.new, b = BlockId.new;
  MirFunction loop(int mask, {bool expose = false}) => MirFunction(_sum, [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [(v(2), IntLiteral(0))],
      Jump(Edge(b(1), [v(2), v(1), v(2)])),
    ),
    BasicBlock(
      b(1),
      [v(3), v(4), v(5)],
      [(v(6), IntLess(v(3), v(0)))],
      Branch(v(6), Edge(b(2)), Edge(b(3))),
    ),
    BasicBlock(b(2), [], [
      (v(7), IntLiteral(1)),
      (v(8), IntAdd(v(3), v(7))),
      (v(9), IntMultiply(v(4), v(8))),
      (v(10), IntLiteral(mask)),
      (v(11), IntAnd(v(9), v(10))),
      (v(12), IntAdd(v(5), expose ? v(9) : v(11))),
    ], Jump(Edge(b(1), [v(8), v(11), v(12)]))),
    BasicBlock(b(3), [], [(v(13), IntAdd(v(4), v(5)))], Return(v(13))),
  ]);
  final result = loop(7).optimize();
  final carry = result.blocks[1].parameters.last;
  expect((result.blocks.first.end as Jump).edge.arguments.last, v(1));
  expect((result.blocks[2].end as Jump).edge.arguments.last, v(9));
  expect((result.indexDefinitions()[v(9)] as IntMultiply).left, carry);
  for (final counterexample in [loop(5), loop(7, expose: true)]) {
    expect(counterexample.optimize().blocks[1].parameters, [v(3), v(4), v(5)]);
  }
}

void _reverseAliases() {
  const v = ValueId.new, b = BlockId.new;
  const word = (getter: (library: 'test', name: 'get'), bound: false);
  final body = MirFunction(_sum, [
    BasicBlock(b(0), [v(7)], [(v(0), IntLiteral(7))], Jump(Edge(b(1)))),
    BasicBlock(b(2), [], [
      (v(4), ProjectRecord(v(3), 1)),
      (v(5), WriteBinding(word, v(4))),
      (v(6), ReadBinding(word)),
    ], Return(v(6))),
    BasicBlock(b(1), [], [
      (v(1), WriteBinding(word, v(0))),
      (v(2), ReadBinding(word)),
      (v(3), ConstructRecord([v(7), v(2)])),
    ], Jump(Edge(b(2)))),
  ]);
  final optimized = body.optimize();
  expect(optimized.indexDefinitions().values.whereType<ReadBinding>(), isEmpty);
  expect((optimized.blocks[1].end as Return).value, v(0));
}

void _freshJoin() {
  const v = ValueId.new, b = BlockId.new;
  MirFunction read(bool replace) => MirFunction(_sum, [
    BasicBlock(
      b(0),
      [v(0), v(1)],
      [(v(2), NewInstance(4, 1)), (v(3), WriteField(v(2), 0, v(0)))],
      Branch(v(1), Edge(b(1)), Edge(b(2))),
    ),
    BasicBlock(b(1), [], [
      if (replace) (v(4), WriteField(v(2), 0, v(1))),
    ], Jump(Edge(b(2)))),
    BasicBlock(b(2), [], [(v(5), ReadField(v(2), 0))], Return(v(5))),
  ]).optimize();
  expect((read(false).blocks.last.end as Return).value, v(0));
  expect((read(true).blocks.last.end as Return).value, v(5));
}

void _exits() {
  const v = ValueId.new, b = BlockId.new;
  const fail = (library: 'test', name: 'fail');
  const stop = (library: 'test', name: 'stop');
  final bodies = {
    fail: MirFunction(fail, [
      BasicBlock(
        b(0),
        [v(0)],
        [
          (v(1), StaticCall(stop, [v(0)])),
          (v(2), KeepAlive(v(0))),
        ],
        Return(v(1)),
      ),
    ]),
    _sum: MirFunction(_sum, [
      BasicBlock(b(0), [v(0)], [], Branch(v(0), Edge(b(2)), Edge(b(1)))),
      BasicBlock(b(2), [], [
        (v(1), StaticCall(fail, [v(0)])),
      ], Jump(Edge(b(1)))),
      BasicBlock(b(1), [], [(v(2), IntLiteral(42))], Return(v(2))),
    ]),
  };
  for (final exits in [false, true]) {
    forwardVoidExits(
      bodies,
      returnsNull: {},
      terminates: stop,
      exitsProcess: exits,
    );
    final blocks = bodies[_sum]!.indexBlocks();
    expect(blocks[b(2)]!.end, exits ? isA<Return>() : isA<Jump>());
    expect(blocks[b(2)]!.cold, exits);
    expect(blocks[b(1)]!.cold, isFalse);
    expect(bodies[fail]!.blocks.single.definitions.last.$2, isA<KeepAlive>());
  }
}

void _constantTags() {
  const v = ValueId.new, b = BlockId.new;
  final f = MirFunction(_sum, [
    BasicBlock(
      b(0),
      [v(0)],
      [(v(1), ConstantReference('a')), (v(2), ConstantReference('b'))],
      Branch(v(0), Edge(b(1), [v(1)]), Edge(b(1), [v(2)])),
    ),
    BasicBlock(b(1), [v(3)], [(v(4), ClassTag(v(3)))], Return(v(4))),
  ]);
  MirOp joined(int? other) => projectGeneralWords(
    f,
    {},
    (s) => s == 'a' ? 3 : other,
  ).indexDefinitions()[v(4)]!;
  expect((joined(3) as IntLiteral).value, 3);
  expect(joined(7), isA<ClassTag>());
  expect(joined(null), isA<ClassTag>());
}

void _checked() {
  const v = ValueId.new, b = BlockId.new;
  const effect = (library: 'test', name: 'effect');
  MirFunction loop({bool call = false, bool differ = false}) =>
      MirFunction(_sum, [
        BasicBlock(
          b(0),
          [v(0), v(1), v(2)],
          [(v(3), IntLiteral(0))],
          Jump(Edge(b(1), [v(3), v(1), v(2)])),
        ),
        BasicBlock(
          b(1),
          [v(4), v(5), v(6)],
          [(v(7), IntLess(v(4), v(0)))],
          Branch(v(7), Edge(b(2)), Edge(b(4))),
        ),
        BasicBlock(b(2), [], [
          (v(8), IntAdd(v(5), v(4))),
          (v(9), differ ? IntSubtract(v(6), v(4)) : IntAdd(v(6), v(4))),
          if (call) (v(10), StaticCall(effect, [v(4)])),
          (v(11), WordEquals(v(8), v(9))),
        ], Branch(v(11), Edge(b(3)), Edge(b(4)))),
        BasicBlock(b(3), [], [
          (v(12), IntLiteral(1)),
          (v(13), IntAdd(v(4), v(12))),
        ], Jump(Edge(b(1), [v(13), v(8), v(9)]))),
        BasicBlock(b(4), [], [], Return(v(4))),
      ]).optimize();

  final entry = loop().blocks.first;
  final guard = entry.end as Branch;
  final equal = entry.definitions.last.$2 as WordEquals;
  expect([equal.left, equal.right], [v(1), v(2)]);
  expect(guard.no.block, b(1));
  expect(guard.no.arguments, [v(3), v(1), v(2)]);
  expect(loop(call: true).blocks.first.end, isA<Jump>());
  expect(loop(differ: true).blocks.first.end, isA<Jump>());
}

void _stringOutput() {
  const v = ValueId.new, b = BlockId.new;
  const tags = (
    none: 0,
    boolean: 1,
    integer: 2,
    floating: 3,
    narrow: 4,
    wide: 5,
  );
  const send = (library: 'test', name: 'send');
  const ref = CallSignature(references: {0});
  final writer = MirFunction(send, [
    BasicBlock(
      b(0),
      [v(0)],
      [
        (v(1), ConstantReference('prefix', text: '\ud834')),
        (v(2), JoinStrings([v(1), v(0)], tags)),
        (v(3), WriteString(v(2), error: true)),
      ],
      Return(v(3)),
    ),
  ], signature: ref);

  List<MirOp> output({bool shared = false, bool fits = true}) {
    final caller = MirFunction(
      (library: 'test', name: 'show'),
      [
        BasicBlock(
          b(0),
          [v(0)],
          [
            (v(1), ConstantReference('low', text: '\udd1e')),
            (
              v(2),
              StaticCall(integerString, [
                v(0),
              ], signature: stringSignatures[integerString]!),
            ),
            (v(3), JoinStrings([v(1), v(2)], tags)),
            if (shared) (v(4), WriteString(v(3))),
            (v(5), StaticCall(send, [v(3)], signature: ref)),
          ],
          Return(v(5)),
        ),
      ],
    );
    return projectStringOutputs(caller, {
      send: writer,
    }, reserve: (_) => fits).indexDefinitions().values.toList();
  }

  final [text, write] = output();
  expect((text as IntegerText).literals, ['𝄞', '']);
  expect(text.values, [v(0)]);
  expect((write as StaticCall).target, commandError);
  expect((output(shared: true).last as StaticCall).target, send);
  expect((output(fits: false).last as StaticCall).target, send);
}
