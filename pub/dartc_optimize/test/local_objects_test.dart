import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

Declaration _id(String name) => Declaration(library: 'test', name: name);
const _v = ValueId.new;

/// A function of numbered definitions, the last of which it returns or, if it
/// writes a field, the object with that.
MirFunction _function(String name, int parameters, List<MirOp> operations) {
  final last = operations.last;
  final end = ValueId(parameters + operations.length - 1);
  return MirFunction(_id(name), [
    BasicBlock(
      const BlockId(0),
      [for (var i = 0; i < parameters; i++) _v(i)],
      [for (final (i, op) in operations.indexed) (_v(parameters + i), op)],
      Return(last is WriteField ? last.receiver : end),
    ),
  ]);
}

/// Too much for the place of a call.
List<MirOp> _work(int from) => [
  for (var i = 0; i < 6; i++) IntMultiply(_v(from + i), _v(from + i)),
];

/// Makes an object with what it computes from a number.
final _make = _function('make', 1, [
  ..._work(0),
  NewInstance(7, 1, storage: .heap),
  WriteField(_v(7), 0, _v(6)),
]);

/// Gives the object that [callee] makes from what it computes.
MirFunction _through(String name, String callee) => _function(name, 1, [
  ..._work(0),
  StaticCall(_id(callee), [_v(6)]),
]);

/// Computes with what an object holds.
final _read = _function('read', 1, [ReadField(_v(0), 0), ..._work(1)]);

/// What is left once [caller] and the functions that it calls are optimized as
/// the driver does it, with room for [maxValues].
List<MirOp> _left(
  MirFunction caller,
  List<MirFunction> callees, {
  required int maxValues,
}) {
  final inliner = LeafInliner({
    for (final f in [...callees, caller]) f.declaration: f,
  });
  MirFunction optimized(MirFunction f) =>
      dissolveObjects(f.optimize(), maxValues: maxValues).optimize();
  callees.forEach(inliner.update);
  var next = inliner.inline(caller, maxValues: maxValues);
  final inlined = <Declaration>{};
  MirFunction whole;
  do {
    whole = numberValues(optimized(next));
    next = inliner.inlineAgain(whole, inlined, maxValues: maxValues);
  } while (!identical(next, whole));
  return [...whole.operations.values];
}

void main() {
  test('an object that comes through several functions is its fields', () {
    // Two calls of each, as the only one would take the body in any case.
    final caller = _function('caller', 1, [
      StaticCall(_id('outer'), [_v(0)]),
      StaticCall(_id('read'), [_v(1)]),
      StaticCall(_id('outer'), [_v(2)]),
      StaticCall(_id('read'), [_v(3)]),
      IntAdd(_v(2), _v(4)),
    ]);
    final left = _left(caller, [
      _make,
      _through('middle', 'make'),
      _through('outer', 'middle'),
      _read,
    ], maxValues: 1000);
    expect(left.whereType<StaticCall>(), isEmpty);
    expect(left.whereType<NewInstance>(), isEmpty);
  });

  test('a function without room for all objects takes more once it shrank', () {
    const times = 12;
    final caller = _function('caller', 1, [
      for (var i = 0; i < times; i++) ...[
        StaticCall(_id('make'), [_v(2 * i)]),
        StaticCall(_id('read'), [_v(2 * i + 1)]),
      ],
      IntAdd(_v(2 * times), _v(0)),
    ]);
    for (final maxValues in [1000, 170]) {
      final left = _left(caller, [_make, _read], maxValues: maxValues);
      expect(left.whereType<StaticCall>(), isEmpty, reason: '$maxValues');
      expect(left.whereType<NewInstance>(), isEmpty, reason: '$maxValues');
    }
  });

  test('functions that each call the one before twice do not add up', () {
    const levels = 24;
    final callees = [
      _make,
      _read,
      for (var i = 0; i < levels; i++)
        _function('level$i', 1, [
          ..._work(0),
          StaticCall(_id(i == 0 ? 'make' : 'level${i - 1}'), [_v(6)]),
          ReadField(_v(7), 0),
          StaticCall(_id(i == 0 ? 'make' : 'level${i - 1}'), [_v(8)]),
        ]),
    ];
    final caller = _function('caller', 1, [
      StaticCall(_id('level${levels - 1}'), [_v(0)]),
      StaticCall(_id('read'), [_v(1)]),
    ]);
    // Each level that takes the calls below has twice the operations.
    final left = _left(caller, callees, maxValues: 1000);
    expect(left.length, lessThan(1000));
  });
}
