import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _first = Declaration(library: 'test', name: 'first');
const _second = Declaration(library: 'test', name: 'second');
const _caller = Declaration(library: 'test', name: 'caller');
const _other = Declaration(library: 'test', name: 'other');
const _v = ValueId.new, _b = BlockId.new;

void main() {
  test('no choice leads to a function that nothing enters', _unentered);
  test('a loop keeps the call before one that nothing enters', _loopUnentered);
  test('an equal body can bring back a second caller', _twoCallers);
  test('paths that call equal functions are one', () {
    MirFunction callee(Declaration id, int number) => MirFunction(id, [
      BasicBlock(
        _b(0),
        [_v(0)],
        [
          (_v(1), IntLiteral(number)),
          (_v(2), StaticCall(_other, [_v(0), _v(1)])),
          (_v(3), StaticCall(_other, [_v(2), _v(1)])),
        ],
        Return(_v(2)),
      ),
    ]);
    for (final (number, branches) in [(7, 0), (8, 1)]) {
      final f = _optimized([
        callee(_first, 7),
        callee(_second, number),
        MirFunction(_caller, [
          BasicBlock(
            _b(0),
            [_v(0), _v(1), _v(2)],
            [],
            Branch(_v(1), Edge(_b(1)), Edge(_b(2))),
          ),
          BasicBlock(_b(1), [], [
            (_v(3), StaticCall(_first, [_v(0)])),
          ], Jump(Edge(_b(6), [_v(3)]))),
          // What this block chooses from is equal before it is itself.
          BasicBlock(_b(2), [], [], Branch(_v(2), Edge(_b(3)), Edge(_b(4)))),
          for (final (id, value) in [(3, 4), (4, 5)])
            BasicBlock(_b(id), [], [
              (_v(value), StaticCall(_second, [_v(0)])),
            ], Jump(Edge(_b(5), [_v(value)]))),
          BasicBlock(_b(5), [_v(6)], [], Jump(Edge(_b(6), [_v(6)]))),
          BasicBlock(
            _b(6),
            [_v(7)],
            [
              (_v(8), StaticCall(_first, [_v(7)])),
              (_v(9), StaticCall(_second, [_v(8)])),
            ],
            Return(_v(9)),
          ),
        ]),
      ]);
      expect(f.blocks.where((b) => b.end is Branch), hasLength(branches));
    }
  });

  test('a call leaves the fields that its function does not write', _writes);
  test('a call that can throw can read all fields', _throws);
  test('a call that only reads is made once until a store', _repeats);
  test('a caught call supplies a value only where it returned', _caught);
  test('a function that passes its call on is the one it calls', _passes);
  test('a call tells the class that its function always gives', _gives);
  test('nothing follows a call to a function that never returns', _stays);
  test('a loop takes in a check and what it leads to', _guards);
  test('a call that a known class decides is the call it leads to', _chosen);
}

/// [_first] checks an index and leads to [_second], which each have another
/// caller. Only a body that calls nothing in turn follows it into the loop.
void _guards() {
  const fail = Declaration(library: 'test', name: 'fail');
  const signature = CallSignature(references: {0});
  for (final calls in [false, true]) {
    final f = _optimized([
      MirFunction(_second, [
        BasicBlock(
          _b(0),
          [_v(0), _v(1)],
          [
            (_v(2), ReadField(_v(0), 0)),
            (_v(3), IntAdd(_v(2), _v(1))),
            (_v(4), ReadField(_v(0), 1)),
            (_v(5), IntMultiply(_v(3), _v(4))),
            (_v(6), WriteField(_v(0), 2, _v(5))),
            if (calls) (_v(7), StaticCall(_other, [_v(5)])),
          ],
          Return(_v(5)),
        ),
      ], signature: signature),
      MirFunction(_first, [
        BasicBlock(
          _b(0),
          [_v(0), _v(1)],
          [(_v(2), ReadField(_v(0), 3)), (_v(3), IntBelow(_v(1), _v(2)))],
          Branch(_v(3), Edge(_b(1)), Edge(_b(2))),
        ),
        BasicBlock(_b(1), [], [
          (_v(4), StaticCall(_second, [_v(0), _v(1)], signature: signature)),
        ], Return(_v(4))),
        BasicBlock(
          _b(2),
          [],
          [
            (_v(5), StaticCall(fail, [_v(1)])),
          ],
          Return(_v(5)),
          cold: true,
        ),
      ], signature: signature),
      MirFunction(_caller, [
        BasicBlock(
          _b(0),
          [_v(0), _v(1)],
          [
            (_v(2), IntLiteral(0)),
            for (final (i, target) in [_first, _second].indexed)
              (
                _v(10 + i),
                StaticCall(target, [_v(0), _v(1)], signature: signature),
              ),
          ],
          Jump(Edge(_b(1), [_v(2)])),
        ),
        BasicBlock(
          _b(1),
          [_v(3)],
          [(_v(4), IntLess(_v(3), _v(1)))],
          Branch(_v(4), Edge(_b(2)), Edge(_b(3))),
        ),
        BasicBlock(_b(2), [], [
          (_v(5), StaticCall(_first, [_v(0), _v(3)], signature: signature)),
          (_v(6), IntLiteral(1)),
          (_v(7), IntAdd(_v(3), _v(6))),
        ], Jump(Edge(_b(1), [_v(7)]))),
        BasicBlock(_b(3), [], [], Return(_v(3))),
      ], signature: signature),
    ]);
    final repeated = {for (final loop in f.dominators.loops.values) ...loop};
    final called = {
      for (final block in f.blocks)
        if (repeated.contains(block.id) && !block.cold)
          for (final (_, op) in block.definitions)
            if (op case StaticCall(:final target)) target,
    };
    expect(called, calls ? {_first} : isEmpty);
  }
}

void _chosen() {
  // Nothing tells the class of what comes from outside.
  for (final (tag, found) in [
    (3, {_other}),
    (9, {_second}),
    (null, {_other, _second}),
  ]) {
    final f = _optimized([
      MirFunction(_first, [
        BasicBlock(
          _b(0),
          [_v(0), _v(1)],
          [
            (_v(2), ClassTag(_v(0))),
            (_v(3), IntLiteral(5)),
            (_v(4), IntLess(_v(2), _v(3))),
          ],
          Branch(_v(4), Edge(_b(1)), Edge(_b(2))),
        ),
        BasicBlock(_b(1), [], [
          (_v(5), StaticCall(_other, [_v(1), _v(0)])),
        ], Jump(Edge(_b(3), [_v(5)]))),
        BasicBlock(_b(2), [], [
          (_v(6), StaticCall(_second, [_v(0), _v(1)])),
        ], Jump(Edge(_b(3), [_v(6)]))),
        BasicBlock(_b(3), [_v(7)], [], Return(_v(7))),
      ], signature: const CallSignature(references: {0})),
      MirFunction(_caller, [
        BasicBlock(
          _b(0),
          [_v(0)],
          [
            (_v(1), NewInstance(tag ?? 1, 1, storage: .heap)),
            (_v(2), StaticCall(_first, [tag == null ? _v(0) : _v(1), _v(1)])),
          ],
          Return(_v(2)),
        ),
      ], signature: const CallSignature(references: {0})),
    ]);
    expect(f.callees, found);
  }
}

void _stays() {
  final f = _optimized([
    MirFunction(_first, [
      BasicBlock(_b(0), [_v(0)], [], Jump(Edge(_b(1), [_v(0)]))),
      BasicBlock(
        _b(1),
        [_v(1)],
        [
          (_v(2), StaticCall(_other, [_v(1)])),
        ],
        Jump(Edge(_b(1), [_v(2)])),
      ),
    ]),
    MirFunction(_caller, [
      BasicBlock(
        _b(0),
        [_v(0)],
        [
          (_v(1), StaticCall(_first, [_v(0)])),
          (_v(2), StaticCall(_other, [_v(1)])),
        ],
        Return(_v(2)),
      ),
    ]),
  ]);
  expect(f.blocks.where((b) => b.end is Return), isEmpty);
}

void _repeats() {
  // The callee keeps what it finds for the next call, or it writes.
  for (final (memo, between, calls) in [
    (true, const <(ValueId, MirOp)>[], 1),
    (false, const <(ValueId, MirOp)>[], 2),
    (true, [(_v(9), WriteField(_v(0), 1, _v(1)))], 2),
  ]) {
    final f = _optimized([
      MirFunction(_first, [
        BasicBlock(
          _b(0),
          [_v(0)],
          [(_v(1), ReadField(_v(0), 0))],
          Branch(_v(1), Edge(_b(2), [_v(1)]), Edge(_b(1))),
        ),
        BasicBlock(_b(1), [], [
          (_v(2), IntLiteral(7)),
          (_v(3), WriteField(_v(0), 0, _v(2), memo: memo)),
        ], Jump(Edge(_b(2), [_v(2)]))),
        BasicBlock(_b(2), [_v(4)], [], Return(_v(4))),
      ]),
      MirFunction(_caller, [
        BasicBlock(
          _b(0),
          [_v(0)],
          [
            (_v(1), StaticCall(_first, [_v(0)])),
            ...between,
          ],
          Branch(_v(1), Edge(_b(1)), Edge(_b(2))),
        ),
        BasicBlock(_b(1), [], [
          (_v(2), StaticCall(_first, [_v(0)])),
          (_v(3), StaticCall(_first, [_v(2)])),
        ], Return(_v(3))),
        BasicBlock(_b(2), [], [], Return(_v(1))),
      ]),
    ]);
    // The last call has another argument.
    final found = f.blocks.expand((b) => b.definitions).map((d) => d.$2);
    expect(found.whereType<StaticCall>(), hasLength(calls + 1));
  }
}

void _caught() {
  StaticCall read() => StaticCall(
    _first,
    [_v(0)],
    writes: const (fields: {}, elements: false, repeats: true, reads: null),
  );
  final f = MirFunction(_caller, [
    BasicBlock(
      _b(0),
      [_v(0)],
      [(_v(1), read())],
      Catch(_v(1), Edge(_b(1)), Edge(_b(2))),
    ),
    BasicBlock(_b(1), [], [
      (_v(2), read()),
    ], Catch(_v(2), Edge(_b(3)), Edge(_b(4)))),
    BasicBlock(_b(2), [], [(_v(3), read())], Return(_v(3))),
    BasicBlock(_b(3), [], [], Return(_v(2))),
    BasicBlock(_b(4), [], [], Return(_v(0))),
  ]).optimize();
  // On success both the second call and its handler go away. The retry
  // after a throw must still call the function.
  expect(f.operations.values.whereType<StaticCall>(), hasLength(2));
  expect(f.blocks.where((b) => b.end is Catch), hasLength(1));
}

void _passes() {
  for (final (arguments, named) in [
    ([_v(0), _v(1)], _other),
    ([_v(1), _v(0)], _first),
  ]) {
    final f = _optimized([
      MirFunction(_first, [
        BasicBlock(
          _b(0),
          [_v(0), _v(1)],
          [(_v(2), StaticCall(_other, arguments))],
          Return(_v(2)),
        ),
      ]),
      MirFunction(_caller, [
        BasicBlock(_b(0), [], [
          (_v(0), FunctionReference(_first)),
        ], Return(_v(0))),
      ]),
    ]);
    expect(f.callees, {named});
  }
}

void _gives() {
  const reference = CallSignature(returnsReference: true);
  for (final (tag, tests) in [(7, 0), (9, 1)]) {
    final f = _optimized([
      MirFunction(_first, [
        BasicBlock(_b(0), [_v(0)], [], Branch(_v(0), Edge(_b(1)), Edge(_b(2)))),
        BasicBlock(_b(1), [], [
          (_v(1), NewInstance(7, 1, storage: .heap)),
          (_v(2), WriteField(_v(1), 0, _v(0))),
        ], Return(_v(1))),
        BasicBlock(_b(2), [], [
          (_v(3), NewInstance(tag, 1, storage: .heap)),
        ], Return(_v(3))),
      ], signature: reference),
      MirFunction(_caller, [
        BasicBlock(
          _b(0),
          [_v(0), _v(1)],
          [
            (_v(2), StaticCall(_first, [_v(0)], signature: reference)),
            (_v(3), StaticCall(_first, [_v(1)], signature: reference)),
            (_v(4), ClassTag(_v(2))),
            (_v(5), StaticCall(_other, [_v(3), _v(4)])),
          ],
          Return(_v(5)),
        ),
      ]),
    ]);
    final all = f.blocks.expand((b) => b.definitions).map((d) => d.$2);
    expect(all.whereType<ClassTag>(), hasLength(tests));
  }
}

void _throws() {
  // What throws can come to run after what calls it was looked at.
  final value = ValueId(0), signature = CallSignature(returnsReference: true);
  MirFunction calling(Declaration id, List<Declaration> targets) =>
      MirFunction(id, [
        BasicBlock(
          BlockId(0),
          [value],
          [
            for (final (i, target) in targets.indexed)
              (ValueId(i + 1), StaticCall(target, [value])),
          ],
          Return(value),
        ),
      ], signature: signature);
  const thrower = Declaration(library: 'test', name: 'thrower');
  const unknown = Declaration(library: 'test', name: 'unknown');
  const caller = Declaration(library: 'test', name: 'caller');
  const start = Declaration(library: 'test', name: 'start');
  final body = calling(caller, [thrower, throwObject]);
  final first = calling(start, [caller, caller]);
  final inliner = LeafInliner(
    {
      start: first,
      caller: body,
      thrower: calling(thrower, [thrower, throwObject]),
      throwObject: calling(throwObject, [unknown]),
    },
    roots: {start},
  );
  inliner.inline(first, maxValues: 100);
  final named = inliner.inline(body, maxValues: 100);
  final call = named.blocks.single.definitions.first.$2 as StaticCall;
  expect(call.target, thrower);
  expect(call.writes!.reads, isNull);
}

void _writes() {
  // The object is new, so the argument that came before it is another one. A
  // function that calls itself writes no more than one that does not.
  for (final (argument, reads, again) in [
    (_v(0), 0, false),
    (_v(2), 1, false),
    (_v(0), 0, true),
    (_v(2), 1, true),
  ]) {
    final f = _optimized([
      MirFunction(_first, [
        BasicBlock(
          _b(0),
          [_v(0), _v(1)],
          [
            (_v(2), WriteField(_v(0), 0, _v(1))),
            (_v(3), WriteField(_v(0), 1, _v(1))),
            (_v(4), WriteField(_v(0), 2, _v(1))),
            (_v(5), WriteField(_v(0), 3, _v(1))),
            (_v(6), NullLiteral()),
          ],
          again ? Branch(_v(1), Edge(_b(1)), Edge(_b(2))) : Return(_v(6)),
        ),
        if (again) ...[
          BasicBlock(_b(1), [], [
            (_v(7), StaticCall(_first, [_v(0), _v(1)])),
            (_v(8), WriteField(_v(0), 1, _v(7))),
          ], Return(_v(6))),
          BasicBlock(_b(2), [], [], Return(_v(6))),
        ],
      ], signature: const CallSignature(references: {0})),
      MirFunction(_caller, [
        BasicBlock(
          _b(0),
          [_v(0), _v(1)],
          [
            (_v(2), NewInstance(1, 4, storage: .heap)),
            (_v(3), WriteField(_v(2), 0, _v(1))),
            (_v(4), StaticCall(_first, [argument, _v(1)])),
            (_v(5), StaticCall(_first, [argument, _v(1)])),
            (_v(6), ReadField(_v(2), 0)),
            (_v(7), IntAdd(_v(6), _v(1))),
            (_v(8), WriteField(_v(0), 0, _v(2), reference: true)),
          ],
          Return(_v(7)),
        ),
      ], signature: const CallSignature(references: {0})),
    ]);
    final all = f.blocks.expand((b) => b.definitions).map((d) => d.$2);
    expect(all.whereType<ReadField>(), hasLength(reads));
  }
}

/// The last of [bodies], each optimized after those it calls.
MirFunction _optimized(List<MirFunction> bodies) {
  final inliner = LeafInliner(
    {for (final body in bodies) body.declaration: body},
    roots: {bodies.last.declaration},
  );
  late MirFunction result;
  for (final body in bodies) {
    result = inliner.inline(body, maxValues: 1000).optimize();
    result = inliner.inlineAgain(result, {}, maxValues: 1000).optimize();
    inliner.update(result);
  }
  return result;
}

void _twoCallers() {
  MirFunction call(Declaration id, MirOp argument) => MirFunction(id, [
    BasicBlock(_b(0), [], [
      (_v(0), argument),
      (_v(1), StaticCall(_other, [_v(0)])),
    ], Return(_v(1))),
  ]);
  final other = MirFunction(_other, [
    BasicBlock(
      _b(0),
      [_v(0)],
      [(_v(1), IntLiteral(0)), (_v(2), WordEquals(_v(0), _v(1)))],
      Return(_v(2)),
    ),
  ]);
  final first = call(_first, IntLiteral(1));
  final second = call(_second, IntLiteral(1));
  final before = call(_caller, FunctionReference(_first));
  final after = call(_caller, FunctionReference(_second));
  final inliner = LeafInliner({
    for (final f in [other, first, second, before]) f.declaration: f,
  });
  inliner
    ..update(first)
    ..update(after)
    ..update(second);
  // The first body went away, then took the place of the second. Both
  // that body and the caller still need the function they call.
  final result = inliner.inlineSole(after, maxValues: 100);
  expect(result.callees, contains(_other));
}

void _unentered() {
  // What the arm does before cannot be seen, but a call can throw.
  for (final (before, branches) in [
    (IntAdd(_v(0), _v(0)), 0),
    (StaticCall(_other, [_v(0)]), 1),
  ]) {
    final f = _optimized([
      MirFunction(_first, [
        BasicBlock(_b(0), [_v(0)], [], Unreachable()),
      ]),
      MirFunction(_caller, [
        BasicBlock(
          _b(0),
          [_v(0), _v(1)],
          [],
          Branch(_v(1), Edge(_b(1)), Edge(_b(2))),
        ),
        BasicBlock(_b(1), [], [
          (_v(2), before),
          (_v(3), StaticCall(_first, [_v(2)])),
        ], Jump(Edge(_b(3), [_v(3)]))),
        BasicBlock(_b(2), [], [
          (_v(4), StaticCall(_other, [_v(0)])),
        ], Jump(Edge(_b(3), [_v(4)]))),
        BasicBlock(_b(3), [_v(5)], [], Return(_v(5))),
      ]),
    ]);
    expect(f.blocks.where((b) => b.end is Branch), hasLength(branches));
    expect(f.callees, isNot(contains(_first)));
  }
}

void _loopUnentered() {
  final f = _optimized([
    MirFunction(_first, [
      BasicBlock(_b(0), [_v(0)], [], Unreachable()),
    ]),
    MirFunction(_caller, [
      BasicBlock(_b(0), [_v(0), _v(1)], [], Jump(Edge(_b(1), [_v(0)]))),
      BasicBlock(
        _b(1),
        [_v(2)],
        [(_v(3), IntLess(_v(2), _v(1)))],
        Branch(_v(3), Edge(_b(2)), Edge(_b(3))),
      ),
      BasicBlock(_b(2), [], [
        (_v(4), StaticCall(_other, [_v(2)])),
        (_v(5), StaticCall(_first, [_v(4)])),
      ], Jump(Edge(_b(1), [_v(5)]))),
      BasicBlock(_b(3), [], [], Return(_v(2))),
    ]),
  ]);
  expect(f.callees, [_other]);
  expect(f.blocks.where((b) => b.end is Branch), hasLength(1));
}
