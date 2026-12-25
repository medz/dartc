import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

void main() {
  test('private reads need one reaching value', _privateCell);
  test('a loop passes the fields of what it makes anew', _madeAnew);
  test('an object that has two names after a loop stays one', _twoNames);
}

void _privateCell() {
  const v = ValueId.new, b = BlockId.new;
  const next = Declaration(library: 'test', name: 'next');
  MirFunction program({
    bool repeat = true,
    bool join = false,
    bool write = false,
    bool escape = false,
  }) => MirFunction(Declaration(library: 'test', name: 'private'), [
    BasicBlock(b(0), [v(0), v(1)], [], Branch(v(0), Edge(b(1)), Edge(b(5)))),
    BasicBlock(b(1), [], [
      (v(2), NewCells(1)),
      (v(3), WriteCell(v(2), 0, v(0))),
    ], Branch(v(1), Edge(b(3)), Edge(b(join ? 2 : 5)))),
    if (join)
      BasicBlock(b(2), [], [
        (v(4), WriteCell(v(2), 0, v(1))),
      ], Jump(Edge(b(3)))),
    BasicBlock(b(3), [], [
      (v(5), ReadCell(v(2), 0)),
    ], Branch(v(5), Edge(b(4)), Edge(b(5)))),
    if (!repeat)
      BasicBlock(b(4), [], [], Return(v(5)))
    else
      BasicBlock(b(4), [], [
        (v(6), StaticCall(next, [escape ? v(2) : v(5)])),
        if (write) (v(7), WriteCell(v(2), 0, v(1))),
      ], Branch(v(6), Edge(b(3)), Edge(b(5)))),
    BasicBlock(b(5), [], [], Return(v(1))),
  ]).optimize();

  final direct = program(repeat: false);
  expect(direct.operations.values.whereType<NewCells>(), isEmpty);
  expect(direct.blocks.where((b) => b.end is Branch), hasLength(2));

  final forwarded = program();
  final values = forwarded.operations.values;
  expect(values.whereType<NewCells>(), isEmpty);
  expect(values.whereType<StaticCall>().single.arguments, [v(0)]);
  expect(forwarded.blocks.where((b) => b.end is Branch), hasLength(3));
  for (final body in [
    program(repeat: false, join: true),
    program(write: true),
    program(escape: true),
  ]) {
    expect(body.operations[v(5)], isA<ReadCell>());
  }
}

/// Counts to the argument in an object that each trip makes, or in one that it
/// writes to or lets another function see. One that something sees only after
/// the loop is made there.
void _madeAnew() {
  const v = ValueId.new, b = BlockId.new;
  const see = Declaration(library: 'test', name: 'see');
  for (final (extra, after, objects) in <(MirOp?, MirOp?, int)>[
    (null, null, 0),
    (null, StaticCall(see, [v(3)]), 1),
    (WriteField(v(3), 0, v(0), size: 1), null, 2),
    (StaticCall(see, [v(3)]), null, 2),
    (StaticCall(see, [v(3)]), StaticCall(see, [v(3)]), 2),
    (WordEquals(v(3), v(2)), null, 2),
  ]) {
    final body = MirFunction(Declaration(library: 'test', name: 'count'), [
      BasicBlock(
        b(0),
        [v(0)],
        [
          (v(1), IntLiteral(5)),
          (v(2), NewInstance(7, 1, storage: .heap)),
          (v(12), WriteField(v(2), 0, v(1), size: 1)),
        ],
        Jump(Edge(b(1), [v(2)])),
      ),
      BasicBlock(
        b(1),
        [v(3)],
        [(v(4), ReadField(v(3), 0, size: 1)), (v(5), IntLess(v(4), v(0)))],
        Branch(v(5), Edge(b(2)), Edge(b(3))),
      ),
      BasicBlock(b(2), [], [
        if (extra != null) (v(6), extra),
        (v(7), IntLiteral(1)),
        (v(8), IntAdd(v(4), v(7))),
        (v(9), NewInstance(7, 1, storage: .heap)),
        (v(13), WriteField(v(9), 0, v(8), size: 1)),
      ], Jump(Edge(b(1), [v(9)]))),
      BasicBlock(b(3), [], [
        (v(10), ReadField(v(3), 0, size: 1)),
        if (after != null) (v(11), after),
      ], Return(v(10))),
    ]);
    final result = dissolveObjects(body, maxValues: 100);
    final values = result.operations.values;
    expect(values.whereType<NewInstance>(), hasLength(objects));
    if (objects == 0) expect(values.whereType<ReadField>(), isEmpty);
    if (objects == 1) {
      final [(made, _), (_, store), ...] = result.blocks.last.definitions;
      expect(store, isA<WriteField>().having((w) => w.receiver, 'of', made));
      expect(values.whereType<StaticCall>().single.arguments, [made]);
      // Whatever comes between the two may write to the field.
      expect((result.operations[v(10)] as ReadField).receiver, made);
    }
  }
}

/// Makes an object on each trip and lets another function see the last one,
/// while [_Name] may know the same object.
void _twoNames() {
  int objects(_Name other) {
    const v = ValueId.new, b = BlockId.new;
    const see = Declaration(library: 'test', name: 'see');
    List<(ValueId, MirOp)> made(int first) => [
      (v(first), NewInstance(7, 1, storage: .heap)),
      (v(first + 1), WriteField(v(first), 0, v(0), size: 1)),
    ];
    final outer = other == .outer || other == .next;
    final body = MirFunction(Declaration(library: 'test', name: 'names'), [
      BasicBlock(b(0), [v(0)], made(1), Jump(Edge(b(1), [v(1)]))),
      // Goes round only if there is an outer loop.
      BasicBlock(b(1), [v(3)], [], Jump(Edge(b(2), [v(3), v(3)]))),
      BasicBlock(
        b(2),
        [v(4), v(5)],
        [(v(6), ReadField(v(4), 0, size: 1))],
        Branch(v(6), Edge(b(3)), Edge(b(4))),
      ),
      BasicBlock(b(3), [], [
        ...made(7),
        ...made(9),
      ], Jump(Edge(b(2), [v(7), other == .previous ? v(4) : v(9)]))),
      BasicBlock(
        b(4),
        [],
        [
          (v(11), StaticCall(see, [v(4)])),
          (
            v(12),
            ReadField(
              switch (other) {
                .previous || .second => v(5),
                .first => v(1),
                _ => v(4),
              },
              0,
              size: 1,
            ),
          ),
        ],
        outer
            ? Branch(
                v(12),
                Edge(b(1), [other == .next ? v(4) : v(1)]),
                Edge(b(5)),
              )
            : Jump(Edge(b(5))),
      ),
      BasicBlock(b(5), [], [], Return(v(12))),
    ]);
    final values = dissolveObjects(body, maxValues: 100).operations.values;
    return values.whereType<NewInstance>().length;
  }

  expect(objects(.none), 1);
  for (final other in _Name.values.skip(1)) {
    expect(objects(other), greaterThan(1), reason: '$other');
  }
}

/// How else the last object of a loop is known: by no name, by that of the
/// first object, by a second parameter that starts with the same or follows
/// the first, or to the next trip of a loop around this one, which starts with
/// the first object again or with the last one.
enum _Name() {
  none,
  first,
  second,
  previous,
  outer,
  next,
}
