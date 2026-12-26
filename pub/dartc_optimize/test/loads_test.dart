import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _name = Declaration(library: 'test', name: 'sum');
const _call = Declaration(library: 'test', name: 'other');

void main() {
  test('a loop reads what it cannot change once and checks no index', () {
    final f = _sum(const []);
    final [entry, ...loop] = f.blocks;
    expect(_fields(entry), [2, 1]);
    expect(loop.expand(_fields), isEmpty);
    expect(f.blocks.where((b) => b.end is Branch), hasLength(1));
  });

  test('a loop reads again what a store or a call can change', () {
    // The other list may be the same one.
    final stored = _sum([(v(20), WriteField(v(1), 1, v(3)))]);
    expect(stored.blocks.skip(1).expand(_fields), [1]);
    final called = _sum([(v(20), StaticCall(_call, const []))]);
    expect(called.blocks.skip(1).expand(_fields), [2, 1]);
  });

  test('a loop reads ahead unless a test tells what the object is', _ahead);

  test('a loop reads before it what stands behind a test', _behindTest);

  test('a new object that nothing uses is dropped', _unusedObject);

  test('a flag from the trip before tells what set it', _carriedFlag);

  test('only an object made later is known to be another one', _laterObject);

  test('a path reads what the others know where they join', _joinedRead);

  test('only a rare call in a loop reads its field again', _coldRead);

  test('a loop leaves the stores to its end and to a rare call', _writtenBack);

  test('the collector can clear a weak field between two reads', _weakField);

  test('a root is not replaced by an untraced read of its slot', () {
    // Paths for two classes, one with an integer where the other has a
    // reference.
    final f = MirFunction(_name, [
      BasicBlock(
        b(0),
        [v(0)],
        [
          (v(1), ReadField(v(0), 1)),
          (v(2), ReadField(v(0), 1, reference: true)),
          (v(3), StaticCall(_call, [v(1)])),
        ],
        Return(v(2)),
      ),
    ], signature: const CallSignature(references: {0})).optimize();
    expect(f.blocks.expand(_fields), [1, 1]);
  });

  test('bytes are read again only where another write can reach them', _spans);

  test('a field stored on every iteration travels in a parameter', () {
    for (final (calls, reads) in [(false, 0), (true, 1)]) {
      final f = MirFunction(_name, [
        BasicBlock(
          b(0),
          [v(0), v(1)],
          [(v(2), IntLiteral(0)), (v(3), WriteField(v(0), 0, v(2)))],
          Jump(Edge(b(1))),
        ),
        BasicBlock(b(1), [], [
          (v(4), ReadField(v(0), 0)),
          (v(5), IntLess(v(4), v(1))),
        ], Branch(v(5), Edge(b(2)), Edge(b(3)))),
        BasicBlock(b(2), [], [
          (v(6), IntLiteral(1)),
          (v(7), IntAdd(v(4), v(6))),
          (v(8), WriteField(v(0), 0, v(7))),
          if (calls) (v(9), StaticCall(_call, const [])),
        ], Jump(Edge(b(1)))),
        BasicBlock(b(3), [], [], Return(v(4))),
      ], signature: const CallSignature(references: {0})).optimize();
      expect(f.blocks.expand(_fields), hasLength(reads));
      final stores = f.blocks.expand((b) => b.definitions);
      expect(stores.where((d) => d.$2 is WriteField), hasLength(2));
    }
  });
}

const v = ValueId.new, b = BlockId.new;

void _ahead() {
  // The object that v(4) names is a field of v(0). Each trip tests one thing
  // of these before it reads a field of the object.
  final tests = <(MirOp, MirOp Function(ValueId)), bool>{
    (IntAdd(v(6), v(6)), (n) => IntBelow(n, v(3))): true,
    (ReadField(v(4), 1), (n) => IntBelow(v(6), n)): true,
    (ClassTag(v(1)), (n) => IntBelow(n, v(3))): true,
    (ClassTag(v(4)), (n) => IntBelow(n, v(3))): false,
    (ClassTag(v(0)), (n) => IntBelow(n, v(3))): false,
    (ReadField(v(4), 1), (n) => WordEquals(n, v(5))): true,
    (ReadField(v(4), 0), (n) => WordEquals(n, v(5))): false,
    (IntAdd(v(6), v(6)), (n) => IsNull(v(2))): false,
  };
  tests.forEach((test, isAhead) {
    final (first, decides) = test;
    final f = MirFunction(_name, [
      BasicBlock(
        b(0),
        [v(0), v(1), v(2), v(3)],
        [(v(4), ReadField(v(0), 0, reference: true)), (v(5), IntLiteral(0))],
        Jump(Edge(b(1), [v(5)])),
      ),
      BasicBlock(
        b(1),
        [v(6)],
        [(v(7), IntLess(v(6), v(3)))],
        Branch(v(7), Edge(b(2)), Edge(b(4))),
      ),
      BasicBlock(b(2), [], [
        (v(8), first),
        (v(9), decides(v(8))),
      ], Branch(v(9), Edge(b(3)), Edge(b(4)))),
      BasicBlock(b(3), [], [
        (v(10), ReadField(v(4), 2)),
        (v(11), IntAdd(v(6), v(10))),
      ], Jump(Edge(b(1), [v(11)]))),
      BasicBlock(b(4), [], [], Return(v(6))),
    ], signature: const CallSignature(references: {0, 1})).optimize();
    final inside = f.blocks.skip(1).expand(_fields);
    expect(inside.contains(2), !isAhead, reason: '$first');
  });
}

/// A flag that comes from the trip before tells what set it, but not what led
/// there.
void _carriedFlag() {
  MirFunction f(MirOp tested, {bool joins = false}) => MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0), v(1), v(2)],
      [(v(3), IntLess(v(1), v(2)))],
      Jump(Edge(b(1), [v(3), v(1)])),
    ),
    BasicBlock(b(1), [v(4), v(5)], [], Branch(v(4), Edge(b(2)), Edge(b(6)))),
    BasicBlock(
      b(2),
      [],
      [
        (v(6), ReadField(v(0), 2)),
        (v(7), IntAdd(v(5), v(6))),
        (v(8), tested),
        (v(9), IntBelow(v(8), v(2))),
        if (joins) ...[(v(10), IntLiteral(0)), (v(11), IntLiteral(1))],
      ],
      joins
          ? Branch(v(9), Edge(b(3), [v(10)]), Edge(b(3), [v(11)]))
          : Jump(Edge(b(3), [v(9)])),
    ),
    BasicBlock(b(3), [v(12)], [], Jump(Edge(b(1), [v(12), v(7)]))),
    BasicBlock(b(6), [], [], Return(v(5))),
  ], signature: const CallSignature(references: {0})).optimize();

  bool isAhead(MirFunction f) => !f.blocks.skip(1).expand(_fields).contains(2);
  expect(isAhead(f(IntAdd(v(5), v(5)))), isTrue);
  expect(isAhead(f(ClassTag(v(0)))), isFalse);
  expect(isAhead(f(ClassTag(v(0)), joins: true)), isFalse);
}

void _joinedRead() {
  // The path with [effect] has to read the field again, the other has not.
  List<List<int>> reads(MirOp effect) => [
    for (final block in MirFunction(_name, [
      BasicBlock(
        b(0),
        [v(0), v(1)],
        [(v(2), ReadField(v(0), 0))],
        Branch(v(2), Edge(b(1)), Edge(b(2))),
      ),
      BasicBlock(b(1), [], [(v(3), effect)], Jump(Edge(b(3)))),
      BasicBlock(b(2), [], [
        (
          v(4),
          StaticCall(
            _call,
            const [],
            writes: const (
              fields: {},
              elements: false,
              repeats: false,
              reads: {},
            ),
          ),
        ),
      ], Jump(Edge(b(3)))),
      BasicBlock(b(3), [], [(v(5), ReadField(v(0), 0))], Return(v(5))),
    ], signature: const CallSignature(references: {0})).optimize().blocks)
      [..._fields(block)],
  ];
  expect(reads(StaticCall(_call, const [])), [
    [0],
    [0],
    <int>[],
    <int>[],
  ]);
  expect(reads(WriteField(v(0), 0, v(1))).expand((r) => r), [0]);
}

void _coldRead() {
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0), v(1), v(2)],
      [(v(3), IntLiteral(0)), (v(4), WriteField(v(0), 0, v(3)))],
      Jump(Edge(b(1))),
    ),
    BasicBlock(b(1), [], [
      (v(5), ReadField(v(0), 0)),
      (v(6), IntLess(v(5), v(1))),
    ], Branch(v(6), Edge(b(2)), Edge(b(5)))),
    BasicBlock(b(2), [], [
      (v(7), IntAdd(v(5), v(2))),
      (v(8), WriteField(v(0), 0, v(7))),
      (v(9), WordEquals(v(7), v(2))),
    ], Branch(v(9), Edge(b(3)), Edge(b(4)))),
    BasicBlock(
      b(3),
      [],
      [(v(10), StaticCall(_call, const []))],
      Jump(Edge(b(4))),
      cold: true,
    ),
    BasicBlock(b(4), [], [], Jump(Edge(b(1)))),
    BasicBlock(b(5), [], [], Return(v(5))),
  ], signature: const CallSignature(references: {0})).optimize();
  final reading = f.blocks.where((block) => _fields(block).isNotEmpty);
  expect(reading.single.cold, isTrue);
}

void _writtenBack() {
  for (final rare in [true, false]) {
    final f = MirFunction(_name, [
      BasicBlock(b(0), [v(0), v(1)], [], Jump(Edge(b(1)))),
      BasicBlock(b(1), [], [
        (v(2), ReadField(v(0), 0)),
        (v(3), IntLess(v(2), v(1))),
      ], Branch(v(3), Edge(b(2)), Edge(b(5)))),
      BasicBlock(b(2), [], [
        (v(4), IntAdd(v(2), v(1))),
        (v(5), WriteField(v(0), 0, v(4))),
        (v(6), WordEquals(v(4), v(1))),
      ], Branch(v(6), Edge(b(3)), Edge(b(4)))),
      BasicBlock(
        b(3),
        [],
        [(v(7), StaticCall(_call, const []))],
        Jump(Edge(b(4))),
        cold: rare,
      ),
      BasicBlock(b(4), [], [], Jump(Edge(b(1)))),
      BasicBlock(b(5), [], [], Return(v(2))),
    ], signature: const CallSignature(references: {0})).optimize();
    final settled = f.settleLoops();
    final loop = settled.dominators.loops.values.single;
    final storing = {
      for (final block in settled.blocks)
        if (block.definitions.any((d) => d.$2 is WriteField)) block,
    };
    expect(storing.any((b) => loop.contains(b.id) && !b.cold), !rare);
    expect(storing, hasLength(rare ? 2 : 1));
  }
}

void _laterObject() {
  for (final (fresh, reads) in [(true, 0), (false, 1)]) {
    final f = MirFunction(_name, [
      BasicBlock(
        b(0),
        [v(0), v(1)],
        [
          (v(2), IntLiteral(0)),
          (v(3), WriteField(v(0), 0, v(2))),
          (v(4), NewInstance(7, 1, storage: .heap)),
          (v(5), WriteField(fresh ? v(4) : v(1), 0, v(1))),
          (v(6), ReadField(v(0), 0)),
          (v(7), StaticCall(_call, [v(4)])),
        ],
        Return(v(6)),
      ),
    ], signature: const CallSignature(references: {0, 1})).optimize();
    expect(f.blocks.expand(_fields), hasLength(reads));
  }
}

/// The length is read before the loop, and the storage behind the test of the
/// index, unless nothing tells that the object has it.
void _behindTest() {
  int inside({required int known, List<(ValueId, MirOp)> also = const []}) {
    final f = MirFunction(_name, [
      BasicBlock(
        b(0),
        [v(0), v(1)],
        [(v(2), ReadField(v(0), known)), (v(3), IntLiteral(0))],
        Jump(Edge(b(1), [v(3)])),
      ),
      BasicBlock(
        b(1),
        [v(4)],
        [(v(5), IntBelow(v(4), v(2)))],
        Branch(v(5), Edge(b(2)), Edge(b(3))),
      ),
      BasicBlock(b(2), [], [
        (v(6), ReadField(v(0), 1, reference: true)),
        (v(7), WriteElement(v(6), v(4), v(4), reference: false)),
        ...also,
        (v(8), IntLiteral(1)),
        (v(9), IntAdd(v(4), v(8))),
        (v(10), IntLess(v(9), v(1))),
      ], Branch(v(10), Edge(b(1), [v(9)]), Edge(b(3)))),
      BasicBlock(b(3), [], [], Return(v(4))),
    ], signature: const CallSignature(references: {0})).settleLoops();
    final loop = f.dominators.loops.values.single;
    return f.blocks
        .where((b) => loop.contains(b.id))
        .expand(_fields)
        .where((field) => field == 1)
        .length;
  }

  expect(inside(known: 2), 0);
  expect(inside(known: 0), 1);
  expect(inside(known: 2, also: [(v(20), WriteField(v(0), 1, v(1)))]), 1);
  expect(inside(known: 2, also: [(v(20), StaticCall(_call, const []))]), 1);
}

void _unusedObject() {
  final f = MirFunction(_name, [
    BasicBlock(
      b(0),
      [v(0)],
      [(v(1), NewInstance(7, 1, storage: .heap))],
      Return(v(0)),
    ),
  ]).optimize();
  expect(f.blocks.single.definitions, isEmpty);
}

void _weakField() {
  for (final (weak, reads) in [(true, 2), (false, 1)]) {
    ReadField read() => ReadField(v(0), 0, reference: true, weak: weak);
    final f = MirFunction(_name, [
      BasicBlock(
        b(0),
        [v(0)],
        [
          (v(1), read()),
          (v(2), NewInstance(7, 1, storage: .heap)),
          (v(3), read()),
          (v(4), StaticCall(_call, [v(1), v(2), v(3)])),
        ],
        Return(v(4)),
      ),
    ], signature: const CallSignature(references: {0})).optimize();
    expect(f.blocks.expand(_fields), hasLength(reads));
  }
}

Iterable<int> _fields(BasicBlock<MirOp> block) => [
  for (final (_, op) in block.definitions)
    if (op is ReadField) op.field,
];

/// Adds the elements of the list in the first argument, with [effect] in
/// each iteration.
MirFunction _sum(List<(ValueId, MirOp)> effect) => MirFunction(_name, [
  BasicBlock(
    b(0),
    [v(0), v(1)],
    [(v(2), IntLiteral(0))],
    Jump(Edge(b(1), [v(2), v(2)])),
  ),
  BasicBlock(
    b(1),
    [v(3), v(4)],
    [(v(5), ReadField(v(0), 2)), (v(6), IntLess(v(3), v(5)))],
    Branch(v(6), Edge(b(2)), Edge(b(4))),
  ),
  BasicBlock(b(2), [], [
    (v(7), ReadField(v(0), 2)),
    (v(8), IntBelow(v(3), v(7))),
  ], Branch(v(8), Edge(b(3)), Edge(b(5)))),
  BasicBlock(b(3), [], [
    (v(9), ReadField(v(0), 1, reference: true)),
    (v(10), ReadElement(v(9), v(3), reference: false)),
    (v(11), IntAdd(v(4), v(10))),
    ...effect,
    (v(12), IntLiteral(1)),
    (v(13), IntAdd(v(3), v(12))),
  ], Jump(Edge(b(1), [v(13), v(11)]))),
  BasicBlock(b(4), [], [], Return(v(4))),
  BasicBlock(b(5), [], [(v(14), IntLiteral(-1))], Return(v(14))),
], signature: const CallSignature(references: {0, 1})).optimize();

void _spans() {
  // Any address can be the same place, and each width gives other words.
  for (final (between, width, reads) in [
    (const <(ValueId, MirOp)>[], 4, 1),
    (const <(ValueId, MirOp)>[], 2, 2),
    ([(v(5), WriteSpan(v(0), v(2), v(3), v(3), bytes: 1))], 4, 2),
    ([(v(5), StaticCall(_call, const []))], 4, 2),
  ]) {
    final f = MirFunction(_name, [
      BasicBlock(
        b(0),
        [v(0), v(1), v(2), v(3)],
        [(v(4), ReadSpan(v(0), v(1), v(3), bytes: 4)), ...between],
        Branch(v(4), Edge(b(1)), Edge(b(2))),
      ),
      BasicBlock(b(1), [], [
        (v(6), ReadSpan(v(0), v(1), v(3), bytes: width)),
      ], Return(v(6))),
      BasicBlock(b(2), [], [], Return(v(3))),
    ], signature: const CallSignature(references: {0})).optimize();
    final spans = f.blocks.expand((b) => b.definitions).map((d) => d.$2);
    expect(spans.whereType<ReadSpan>(), hasLength(reads));
  }
}
