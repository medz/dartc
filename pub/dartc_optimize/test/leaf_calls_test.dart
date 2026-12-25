import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

Declaration _id(String name) => Declaration(library: 'test', name: name);
const _v = ValueId.new, _b = BlockId.new;

MirFunction _body(
  String name,
  List<ValueId> parameters,
  List<(ValueId, MirOp)> definitions,
) => MirFunction(_id(name), [
  BasicBlock(_b(0), parameters, definitions, Return(definitions.last.$1)),
]);

/// A function that calls `inner` [times] times, too large to be inlined.
MirFunction _calls(String name, int times) => _body(
  name,
  [_v(0)],
  [
    for (var i = 0; i < times; i++)
      (_v(i + 1), StaticCall(_id('inner'), [_v(i)])),
  ],
);

/// What is left of a function that calls the one of its table for the class
/// of its parameter, where the table holds [targets].
Iterable<MirOp> _chosen(List<MirFunction> targets) {
  final table = _body('table', const [], [
    (
      _v(0),
      FunctionTable(
        [for (final (i, _) in targets.indexed) i],
        [for (final f in targets) f.declaration],
      ),
    ),
  ]);
  final caller = _body(
    'caller',
    [_v(0)],
    [
      (_v(1), ClassTag(_v(0))),
      (_v(2), SelectedFunction(_v(1), _id('table'))),
      (_v(3), Invoke(_v(2), [_v(0)])),
    ],
  );
  final inliner = LeafInliner({
    for (final f in [...targets, table, caller]) f.declaration: f,
  });
  targets.forEach(inliner.update);
  return inliner.inline(caller, maxValues: 100).operations.values;
}

/// Whether a call to a function of [definitions] with two parameters stays.
bool _staysCall(List<(ValueId, MirOp)> definitions) {
  final callee = _body('callee', [_v(0), _v(1)], definitions);
  // Two calls, as the only one would take the body whatever its size, and
  // neither is the last thing that the caller does, which has a frame anyway.
  final caller = _body(
    'caller',
    [_v(0), _v(1)],
    [
      (_v(2), StaticCall(_id('callee'), [_v(0), _v(1)])),
      (_v(3), StaticCall(_id('callee'), [_v(1), _v(0)])),
      (_v(4), StaticCall(_id('other'), [_v(0)])),
      (_v(5), WordEquals(_v(2), _v(3))),
    ],
  );
  final inliner = LeafInliner({
    for (final f in [callee, caller]) f.declaration: f,
  });
  return inliner
      .inline(caller, maxValues: 100)
      .operations
      .values
      .any((op) => op is StaticCall && op.target == callee.declaration);
}

/// How many of two calls stay that read an element of a list and compute [more]
/// values from it. With [other], the caller also calls a function that nothing
/// is known of, so that it keeps its frame. With [last], it ends with a call to
/// one that returns null, and returns null itself.
int _readsThatStay({int more = 0, bool other = false, bool last = false}) {
  final read = MirFunction(_id('read'), [
    BasicBlock(
      _b(0),
      [_v(0), _v(1)],
      [(_v(2), ReadField(_v(0), 1)), (_v(3), IntBelow(_v(1), _v(2)))],
      Branch(_v(3), Edge(_b(2)), Edge(_b(1))),
    ),
    BasicBlock(
      _b(1),
      [],
      [
        (_v(4), StaticCall(_id('bad'), [_v(1)])),
      ],
      Return(_v(4)),
      cold: true,
    ),
    BasicBlock(_b(2), [], [
      (_v(5), ReadField(_v(0), 0, reference: true)),
      (_v(6), ReadField(_v(0), 2)),
      (_v(7), IntLiteral(4)),
      (_v(8), IntMultiply(_v(1), _v(7))),
      (_v(9), ReadSpan(_v(5), _v(6), _v(8), bytes: 4)),
      for (var i = 9; i < 9 + more; i++) (_v(i + 1), IntMultiply(_v(i), _v(i))),
    ], Return(_v(9 + more))),
  ]);
  const signature = CallSignature(returnsReference: true);
  final ending = MirFunction(_id('ending'), [
    BasicBlock(
      _b(0),
      [_v(0)],
      [
        for (var i = 0; i < 9; i++) (_v(i + 1), IntMultiply(_v(i), _v(i))),
        (_v(10), StaticCall(_id('other'), [_v(9)])),
        (_v(11), NullLiteral()),
      ],
      Return(_v(11)),
    ),
  ], signature: signature);
  final caller = MirFunction(_id('caller'), [
    BasicBlock(
      _b(0),
      [_v(0), _v(1)],
      [
        (_v(2), StaticCall(_id('read'), [_v(0), _v(1)])),
        (_v(3), StaticCall(_id('read'), [_v(0), _v(2)])),
        if (other) (_v(4), StaticCall(_id('other'), [_v(1)])),
        (_v(5), IntAdd(_v(2), _v(3))),
        if (last) ...[
          (_v(6), StaticCall(_id('ending'), [_v(5)], signature: signature)),
          (_v(7), NullLiteral()),
        ],
      ],
      Return(_v(last ? 7 : 5)),
    ),
  ], signature: last ? signature : const CallSignature());
  // Another call keeps the body of `ending` out of the caller.
  final beside = _body(
    'beside',
    [_v(0)],
    [
      (_v(1), StaticCall(_id('ending'), [_v(0)], signature: signature)),
    ],
  );
  final inliner = LeafInliner({
    for (final f in [read, ending, caller, beside]) f.declaration: f,
  })..update(ending);
  return inliner
      .inline(caller, maxValues: 1000)
      .operations
      .values
      .whereType<StaticCall>()
      .where((op) => op.target == _id('read'))
      .length;
}

/// Whether a loop calls something, if it calls a function that only calls one
/// with [size] operations four times, and [others] calls outside of the loop do
/// the same.
bool _loopCalls(int others, {int size = 9}) {
  final part = _body(
    'part',
    [_v(0)],
    [for (var i = 0; i < size; i++) (_v(i + 1), IntMultiply(_v(i), _v(i)))],
  );
  ValueId call(List<(ValueId, MirOp)> into, String target, ValueId argument) {
    final id = _v(argument.index + 1);
    into.add((id, StaticCall(_id(target), [argument])));
    return id;
  }

  final parts = <(ValueId, MirOp)>[];
  var result = _v(0);
  for (var i = 0; i < 4; i++) {
    result = call(parts, 'part', result);
  }
  final before = <(ValueId, MirOp)>[];
  var last = _v(0);
  for (var i = 0; i < others; i++) {
    last = call(before, 'wrapper', last);
  }
  final next = others + 1;
  final caller = MirFunction(_id('caller'), [
    BasicBlock(_b(0), [_v(0)], before, Jump(Edge(_b(1), [last]))),
    BasicBlock(
      _b(1),
      [_v(next)],
      [(_v(next + 1), IntLess(_v(next), _v(0)))],
      Branch(_v(next + 1), Edge(_b(2)), Edge(_b(3))),
    ),
    BasicBlock(_b(2), [], [
      (_v(next + 2), StaticCall(_id('wrapper'), [_v(next)])),
    ], Jump(Edge(_b(1), [_v(next + 2)]))),
    BasicBlock(_b(3), [], [], Return(_v(next))),
  ]);
  final functions = [
    part,
    _body('wrapper', [_v(0)], parts),
    caller,
  ];
  final inliner = LeafInliner({for (final f in functions) f.declaration: f});
  final f = inliner.inline(caller, maxValues: 1000);
  final repeated = {for (final loop in f.dominators.loops.values) ...loop};
  return f.blocks.any(
    (b) =>
        repeated.contains(b.id) && b.definitions.any((d) => d.$2 is StaticCall),
  );
}

void main() {
  test('a loop takes in a small function with all that it calls', () {
    expect(_loopCalls(1), isFalse);
    expect(_loopCalls(40), isTrue);
  });

  test('a loop calls a long function that others call too', () {
    expect(_loopCalls(1, size: 16), isFalse);
    expect(_loopCalls(1, size: 17), isTrue);
    expect(_loopCalls(0, size: 17), isFalse);
  });

  test('a function takes in reads of elements if it then needs no frame', () {
    expect(_readsThatStay(), 0);
    expect(_readsThatStay(more: 1), 2);
    expect(_readsThatStay(other: true), 2);
    // A call at the end needs none.
    expect(_readsThatStay(last: true), 0);
    expect(_readsThatStay(last: true, more: 1), 2);
  });

  test('a table of equal functions gives way to a call of one', () {
    final left = _chosen([_calls('a', 9), _calls('b', 9)]);
    expect(left.whereType<Invoke>(), isEmpty);
    expect(left.whereType<StaticCall>().single.target, _id('a'));
  });

  test('a table of different functions stays', () {
    final left = _chosen([_calls('a', 9), _calls('b', 8)]);
    expect(left.whereType<Invoke>(), hasLength(1));
    expect(left.whereType<StaticCall>(), isEmpty);
  });

  test('a record of what a small callee reads costs nothing', () {
    List<(ValueId, MirOp)> sums(int n) => [
      for (var i = 0; i < n; i++) (_v(i + 2), IntAdd(_v(i), _v(i + 1))),
    ];
    expect(_staysCall(sums(4)), isFalse);
    expect(
      _staysCall([
        ...sums(4),
        (_v(6), ConstructRecord([_v(4), _v(5)])),
      ]),
      isFalse,
    );
    expect(_staysCall(sums(5)), isTrue);
  });

  test('the high half of a product costs nothing beside the low one', () {
    List<(ValueId, MirOp)> halves(ValueId other) => [
      (_v(2), IntMultiply(_v(0), _v(1))),
      (_v(3), IntMultiplyHigh(_v(0), other)),
      (_v(4), IntAdd(_v(2), _v(0))),
      (_v(5), IntAdd(_v(3), _v(1))),
      (_v(6), IntAdd(_v(4), _v(5))),
    ];
    expect(_staysCall(halves(_v(1))), isFalse);
    expect(_staysCall(halves(_v(0))), isTrue);
  });

  test('a small number to compare with costs nothing', () {
    expect(
      _staysCall([
        (_v(2), IntAdd(_v(0), _v(1))),
        (_v(3), IntAdd(_v(2), _v(1))),
        (_v(4), IntAdd(_v(3), _v(1))),
        (_v(5), IntLiteral(7)),
        (_v(6), IntBelow(_v(4), _v(5))),
      ]),
      isFalse,
    );
  });
}
