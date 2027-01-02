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

/// Whether a call to a function of [definitions] with two parameters stays,
/// which a loop makes if [repeated].
bool _staysCall(List<(ValueId, MirOp)> definitions, {bool repeated = false}) {
  final callee = _body('callee', [_v(0), _v(1)], definitions);
  // Two calls, as the only one would take the body whatever its size, and
  // neither is the last thing that the caller does, which has a frame anyway.
  final caller = MirFunction(_id('caller'), [
    BasicBlock(_b(0), [_v(0), _v(1)], const [], Jump(Edge(_b(1)))),
    BasicBlock(_b(1), const [], [
      (_v(2), StaticCall(_id('callee'), [_v(0), _v(1)])),
      (_v(3), StaticCall(_id('callee'), [_v(1), _v(0)])),
      (_v(4), StaticCall(_id('other'), [_v(0)])),
      (_v(5), WordEquals(_v(2), _v(3))),
    ], Branch(_v(5), Edge(_b(repeated ? 1 : 2)), Edge(_b(2)))),
    BasicBlock(_b(2), const [], const [], Return(_v(0))),
  ]);
  final inliner = LeafInliner({
    for (final f in [callee, caller]) f.declaration: f,
  });
  return inliner
      .inline(caller, maxValues: 100)
      .operations
      .values
      .any((op) => op is StaticCall && op.target == callee.declaration);
}

/// Reads an element of a list and computes [more] values from it. The error if
/// there is none has arguments that are left out.
MirFunction _read({int more = 0}) => MirFunction(_id('read'), [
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
      for (var i = 50; i < 56; i++) (_v(i), NullLiteral()),
      (_v(4), StaticCall(_id('bad'), [_v(1), _v(50)])),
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

/// How many of two calls stay that read an element of a list and compute [more]
/// values from it. With [other], the caller also calls a function that nothing
/// is known of, so that it keeps its frame. With [last], it ends with a call to
/// one that returns null, and returns null itself.
int _readsThatStay({int more = 0, bool other = false, bool last = false}) {
  final read = _read(more: more);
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

/// Whether a loop calls a function that reads an element or fails, or that only
/// [computes], if a trip has [more] operations and also makes an unknown call
/// if it [calls].
bool _loopCallsRead(int more, {required bool calls, bool computes = false}) {
  final caller = MirFunction(_id('caller'), [
    BasicBlock(_b(0), [_v(0), _v(1)], const [], Jump(Edge(_b(1), [_v(1)]))),
    BasicBlock(
      _b(1),
      [_v(2)],
      [
        (_v(3), StaticCall(_id('read'), [_v(0), _v(2)])),
        if (calls) (_v(4), StaticCall(_id('other'), [_v(3)])),
        for (var i = 5; i < 5 + more; i++) (_v(i), IntMultiply(_v(2), _v(2))),
        (_v(5 + more), IntLess(_v(3), _v(1))),
      ],
      Branch(_v(5 + more), Edge(_b(1), [_v(3)]), Edge(_b(2))),
    ),
    BasicBlock(_b(2), const [], const [], Return(_v(2))),
  ]);
  // Another caller, as an only one would take the body whatever its size.
  final beside = _body(
    'beside',
    [_v(0)],
    [
      (_v(1), StaticCall(_id('read'), [_v(0), _v(0)])),
    ],
  );
  final read = computes
      ? _body(
          'read',
          [_v(0), _v(1)],
          [for (var i = 2; i < 12; i++) (_v(i), IntMultiply(_v(i - 1), _v(0)))],
        )
      : _read(more: 4);
  final inliner = LeafInliner({
    for (final f in [read, caller, beside]) f.declaration: f,
  });
  return inliner
      .inline(caller, maxValues: 1000)
      .callees
      .contains(read.declaration);
}

/// How many calls stay where `make` gives the first object of a loop, which
/// makes the next ones itself and lets `see` have the last. If [seen], every
/// trip lets it have one.
int _callsAround({required bool seen}) {
  const see = 'inner';
  List<(ValueId, MirOp)> made(int first, ValueId value) => [
    (_v(first), NewInstance(7, 1, storage: .heap)),
    (_v(first + 1), WriteField(_v(first), 0, value, size: 1)),
  ];
  final make = MirFunction(_id('make'), [
    BasicBlock(
      _b(0),
      [_v(0)],
      [
        for (var i = 1; i < 12; i++) (_v(i), IntAdd(_v(i - 1), _v(0))),
        ...made(12, _v(11)),
      ],
      Return(_v(12)),
    ),
  ]);
  final loop = MirFunction(_id('loop'), [
    BasicBlock(
      _b(0),
      [_v(0)],
      [
        (_v(1), StaticCall(make.declaration, [_v(0)])),
      ],
      Jump(Edge(_b(1), [_v(1)])),
    ),
    BasicBlock(
      _b(1),
      [_v(2)],
      [(_v(3), ReadField(_v(2), 0, size: 1)), (_v(4), IntLess(_v(3), _v(0)))],
      Branch(_v(4), Edge(_b(2)), Edge(_b(3))),
    ),
    BasicBlock(_b(2), const [], [
      if (seen) (_v(5), StaticCall(_id(see), [_v(2)])),
      (_v(6), IntAdd(_v(3), _v(3))),
      ...made(7, _v(6)),
    ], Jump(Edge(_b(1), [_v(7)]))),
    BasicBlock(_b(3), const [], [
      (_v(9), StaticCall(_id(see), [_v(2)])),
      (_v(10), StaticCall(make.declaration, [_v(9)])),
      (_v(11), StaticCall(_id(see), [_v(10)])),
    ], Return(_v(11))),
  ]);
  final inliner = LeafInliner({make.declaration: make, loop.declaration: loop});
  return inliner
      .inline(loop, maxValues: 1000)
      .operations
      .values
      .whereType<StaticCall>()
      .length;
}

/// Whether a call stays in a function that [callers] others call, to one that
/// takes [more] operations than the call.
bool _staysWith(int callers, {required int more}) {
  // A call of one argument takes three operations.
  final callee = _body(
    'callee',
    [_v(0)],
    [for (var i = 0; i < more + 3; i++) (_v(i + 1), IntAdd(_v(i), _v(0)))],
  );
  final busy = _body(
    'busy',
    [_v(0)],
    [
      (_v(1), StaticCall(callee.declaration, [_v(0)])),
      (_v(2), StaticCall(_id('inner'), [_v(1)])),
      (_v(3), StaticCall(_id('inner'), [_v(2)])),
      (_v(4), IntAdd(_v(3), _v(1))),
    ],
  );
  final others = [
    _calls('other', 2),
    _body(
      'last',
      [_v(0)],
      [
        (_v(1), StaticCall(callee.declaration, [_v(0)])),
        for (var i = 0; i < callers; i++)
          (_v(i + 2), StaticCall(busy.declaration, [_v(i + 1)])),
      ],
    ),
  ];
  final inliner = LeafInliner({
    for (final f in [callee, busy, ...others]) f.declaration: f,
  });
  return inliner
      .inline(busy, maxValues: 100)
      .callees
      .contains(callee.declaration);
}

/// Whether `sole`, which has only one call and calls others itself, moves
/// there. The call [rarely] runs, `sole` [multiplies] doubles, or the call
/// [ends] a caller that needs no frame, or one that needs it for [more]. With
/// [callers] this is asked before the last round, where more than one join can
/// follow the call.
bool _moves({
  bool rarely = false,
  bool multiplies = false,
  bool ends = false,
  bool more = false,
  int? callers,
}) {
  final sole = _body(
    'sole',
    [_v(0)],
    [
      for (var i = 0; i < 9; i++)
        (_v(i + 1), StaticCall(_id('inner'), [_v(i)])),
      if (multiplies) ...[
        (_v(10), IntToDouble(_v(0))),
        (_v(11), DoubleProduct(.values.first, _v(10), _v(10), _v(10))),
        (_v(12), DoubleToInt(.values.first, _v(11))),
      ],
    ],
  );
  final caller = MirFunction(_id('caller'), [
    BasicBlock(
      _b(0),
      [_v(0)],
      [
        if (more) (_v(1), StaticCall(_id('inner'), [_v(0)])),
        (_v(2), IntLess(_v(0), _v(0))),
      ],
      Branch(_v(2), Edge(_b(1)), Edge(_b(2))),
    ),
    BasicBlock(
      _b(1),
      const [],
      [
        (_v(3), StaticCall(sole.declaration, [_v(0)])),
        if (!ends) (_v(4), IntAdd(_v(3), _v(0))),
      ],
      Jump(Edge(_b(3), [_v(ends ? 3 : 4)])),
      cold: rarely,
    ),
    BasicBlock(_b(2), const [], const [], Return(_v(0))),
    BasicBlock(_b(3), [_v(5)], const [], Jump(Edge(_b(4), [_v(5)]))),
    BasicBlock(_b(4), [_v(6)], const [], Return(_v(6))),
  ]);
  final others = [
    for (var i = 0; i < (callers ?? 0); i++)
      _body(
        'other $i',
        [_v(0)],
        [
          (_v(1), StaticCall(caller.declaration, [_v(0)])),
        ],
      ),
  ];
  final inliner = LeafInliner({
    for (final f in [sole, caller, ...others]) f.declaration: f,
  });
  final after = callers == null
      ? inliner.inlineSole(caller, maxValues: 100)
      : inliner.inline(caller, maxValues: 100);
  return !after.callees.contains(sole.declaration);
}

void _grown() {
  test('a call of what turned out to fail ends its path', () {
    final fails = _body(
      'fails',
      [_v(0)],
      [
        (_v(1), StaticCall(throwObject, [_v(0)])),
      ],
    );
    final caller = MirFunction(_id('caller'), [
      BasicBlock(
        _b(0),
        [_v(0)],
        [(_v(1), IntLess(_v(0), _v(0)))],
        Branch(_v(1), Edge(_b(1)), Edge(_b(2))),
      ),
      BasicBlock(_b(1), const [], [
        (_v(2), StaticCall(fails.declaration, [_v(0)])),
      ], Jump(Edge(_b(2)))),
      BasicBlock(_b(2), const [], const [], Return(_v(0))),
    ]);
    final inliner = LeafInliner({
      for (final f in [fails, caller]) f.declaration: f,
    });
    inliner.update(fails);
    final block = inliner.inlineSole(caller, maxValues: 100).blocks[1];
    expect(block.cold, isTrue);
    expect(block.end, isA<Return>());
    expect(block.definitions.single.$2, isA<StaticCall>());
  });

  test('what turned out to do nothing moves to each of its calls', () {
    final literal = _body('literal', const [], [(_v(0), IntLiteral(0))]);
    final caller = _body(
      'caller',
      [_v(0)],
      [
        for (var i = 1; i <= 2; i++)
          (_v(i), StaticCall(literal.declaration, const [])),
        (_v(3), IntAdd(_v(1), _v(2))),
      ],
    );
    final inliner = LeafInliner({
      for (final f in [literal, caller]) f.declaration: f,
    });
    expect(inliner.inlineSole(caller, maxValues: 100).callees, isEmpty);
  });

  test('a function that many call takes in what adds little', () {
    expect(_staysWith(4, more: 1), isTrue);
    expect(_staysWith(5, more: 1), isFalse);
    expect(_staysWith(8, more: 3), isTrue);
    expect(_staysWith(9, more: 3), isFalse);
    expect(_staysWith(99, more: 8), isFalse);
    expect(_staysWith(99, more: 9), isTrue);
  });

  test('a function moves to its only call', () {
    expect(_moves(), isTrue);
    expect(_moves(rarely: true), isFalse);
    // The caller would get two bodies.
    expect(_moves(multiplies: true), isFalse);
    // The other way would get a frame, unless it has one.
    expect(_moves(ends: true), isFalse);
    expect(_moves(ends: true, more: true), isTrue);
    // Before the last round this matters only if several call the function.
    expect(_moves(ends: true, callers: 7), isTrue);
    expect(_moves(ends: true, callers: 8), isFalse);
    expect(_moves(callers: 8), isTrue);
  });
}

void _costs() {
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

  test('a call in a body costs more where no loop repeats it', () {
    List<(ValueId, MirOp)> calls(int sums) => [
      (_v(2), StaticCall(_id('inner'), [_v(0)])),
      for (var i = 0; i < sums; i++) (_v(i + 3), IntAdd(_v(i + 2), _v(1))),
    ];
    expect(_staysCall(calls(2)), isFalse);
    expect(_staysCall(calls(3)), isTrue);
    expect(_staysCall(calls(3), repeated: true), isFalse);
    expect(_staysCall(calls(4), repeated: true), isTrue);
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

void main() {
  group('what callers take in or get moved', _grown);
  group('what a body costs', _costs);

  test('a loop takes in a small function with all that it calls', () {
    expect(_loopCalls(1), isFalse);
    expect(_loopCalls(40), isTrue);
  });

  test('a loop takes in what makes the object it starts with', () {
    expect(_callsAround(seen: true), 5);
    expect(_callsAround(seen: false), 3);
  });

  test('a loop takes in a read unless that is a small part of a trip', () {
    expect(_loopCallsRead(4, calls: true), isFalse);
    expect(_loopCallsRead(40, calls: false), isFalse);
    expect(_loopCallsRead(40, calls: true), isTrue);
    expect(_loopCallsRead(40, calls: true, computes: true), isFalse);
  });

  test('a loop calls a long function', () {
    expect(_loopCalls(1, size: 64), isFalse);
    expect(_loopCalls(1, size: 65), isTrue);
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
}
