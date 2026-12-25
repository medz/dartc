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
  // neither is the last thing that the caller does.
  final caller = _body(
    'caller',
    [_v(0), _v(1)],
    [
      (_v(2), StaticCall(_id('callee'), [_v(0), _v(1)])),
      (_v(3), StaticCall(_id('callee'), [_v(1), _v(0)])),
      (_v(4), WordEquals(_v(2), _v(3))),
    ],
  );
  final inliner = LeafInliner({
    for (final f in [callee, caller]) f.declaration: f,
  });
  return inliner
      .inline(caller, maxValues: 100)
      .operations
      .values
      .any((op) => op is StaticCall);
}

void main() {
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
