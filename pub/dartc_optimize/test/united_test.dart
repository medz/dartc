import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

Declaration _id(String name) => Declaration(library: 'test', name: name);
const _v = ValueId.new, _b = BlockId.new;

MirFunction _calls(String name, List<String> targets) =>
    MirFunction(_id(name), [
      BasicBlock(
        _b(0),
        [_v(0)],
        [
          for (final (i, target) in targets.indexed)
            (_v(i + 1), StaticCall(_id(target), [_v(i)])),
        ],
        Return(_v(targets.length)),
      ),
    ]);

/// The names that the functions which `main` reaches have and call.
Map<String, List<String>> _united(
  List<MirFunction> functions, {
  Set<String> known = const {},
  Object? Function(Declaration)? home,
}) => uniteEqual(
  {for (final f in functions) f.declaration: f},
  [for (final f in functions) f.declaration],
  roots: [_id('main')],
  known: {for (final name in known) _id(name)},
  home: home ?? (_) => null,
).map((id, f) => MapEntry(id.name, [for (final c in f.callees) c.name]));

void main() {
  final functions = [
    _calls('a', ['x', 'x']),
    _calls('b', ['x', 'x']),
    _calls('toB', ['b']),
    _calls('main', ['a', 'b', 'toB']),
  ];

  test('equal functions and those that pass a call on are one', () {
    expect(_united(functions), {
      'a': ['x'],
      'main': ['a'],
    });
  });

  test('what others know by name or load apart stays', () {
    expect(_united(functions, known: {'b'}).keys, ['a', 'b', 'main']);
    expect(_united(functions, home: (id) => id.name == 'b').keys, [
      'a',
      'b',
      'toB',
      'main',
    ]);
  });

  test('functions that only pass a call around keep one of them', () {
    final names = _united([
      _calls('a', ['b']),
      _calls('b', ['c']),
      _calls('c', ['a']),
      _calls('main', ['a', 'c']),
    ]);
    expect(names, hasLength(2));
    final kept = names.keys.singleWhere((name) => name != 'main');
    expect(names, {
      kept: [kept],
      'main': [kept],
    });
  });
}
