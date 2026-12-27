import 'package:dartc_ir/mir.dart' show ClassTag, MirFunction, StaticCall;
import 'package:dartc_ir/ssa.dart' show Branch, Unreachable;
import 'package:test/test.dart';

import 'support/build.dart';

/// What the front end builds for each member of the program [source], by name.
Future<Map<String, MirFunction>> _membersOf(String source) async {
  final (:library, facts: _, :functions) = await build(source);
  return {
    for (final f in functions)
      if (f.declaration.library == library)
        f.declaration.name.split('<').first: f,
  };
}

/// Whether [f] only says that nothing enters it.
bool _isNeverEntered(MirFunction f) =>
    f.blocks.single.definitions.isEmpty && f.blocks.single.end is Unreachable;

void main() {
  test('a member that no object can enter leads to nothing', () async {
    final members = await _membersOf('''
abstract class Node { int visit(); }
final class Leaf extends Node { int visit() => 1; }
final class Branch extends Node { int visit() => Helper().help(); }
final class Helper { int help() => Branch().visit(); }
void main() { print(<Node>[Leaf()].first.visit()); }
''');
    expect(_isNeverEntered(members['Leaf.visit']!), isFalse);
    expect(_isNeverEntered(members['Branch.visit']!), isTrue);
    expect(members, isNot(contains('Helper.help')));
  });

  test('a class that only a later member makes is entered', () async {
    final members = await _membersOf('''
abstract class Node { int visit(); }
final class First extends Node { int visit() => Second().other(); }
final class Second extends Node {
  int visit() => 2;
  int other() => <Node>[Third()].first.visit();
}
final class Third extends Node { int visit() => 3; }
void main() { print(<Node>[First()].first.visit()); }
''');
    for (final name in ['First', 'Second', 'Third']) {
      expect(_isNeverEntered(members['$name.visit']!), isFalse, reason: name);
    }
  });

  test('what only a field that is null leads to is not there', _nulls);

  test('a closure knows the class of a new object that it captured', _captures);

  test('an inherited forwarder keeps the class of its receiver', _forward);

  test('a function ends with the call that is the last operand', _ends);

  test('a list of objects is no list of lanes', _lanes);

  test('the code of a class has no others among its receivers', () async {
    const names = ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J'];
    final classes = [
      for (final n in names) 'class $n extends Low<int> { $n() : super(1); }',
    ].join('\n');
    final objects = names.map((n) => '$n()').join(', ');
    final (:functions, facts: _, library: _) = await build('''
abstract class Shelf<T> {
  int get room;
  int twice() => room + room;
}
class Low<T> extends Shelf<T> { final int room; Low(this.room); }
$classes
final class Empty extends Shelf<Never> { int get room => 3; }
void main() {
  final shelves = <Shelf<int>>[Low<int>(1), $objects, Empty()];
  for (final s in shelves) print(s.twice());
}
''');
    // An Empty is a Shelf<int>, but it runs the code of Shelf<Never>.
    final room = functions.singleWhere(
      (f) => f.declaration.name.contains(RegExp(r'^\*Shelf.*getter room')),
    );
    expect(
      room.blocks.expand((b) => b.definitions).map((d) => d.$2),
      everyElement(isNot(isA<ClassTag>())),
    );
  });
}

Future<void> _lanes() async {
  final (:functions, facts: _, library: _) = await build('''
import 'dart:typed_data';
final class Node { final int value; Node(this.value); }
void main() {
  final lanes = Int32x4List(2);
  final nodes = [Node(1), Node(2)], fixed = List.filled(2, Node(3));
  for (final list in [nodes, fixed]) print(list[1].value);
  print(lanes[1].x);
}
''');
  final read = functions.singleWhere(
    (f) => f.declaration.name.startsWith(RegExp(r'\*List<\*>.*method \[\]\[')),
  );
  expect(
    read.blocks.expand((b) => b.definitions).map((d) => d.$2),
    everyElement(isNot(isA<ClassTag>())),
  );
}

Future<void> _nulls() async {
  const source = '''
final class Request { final String? host; final String? log; Request(this.host, {this.log}); }
final class Client { int run() => 1; }
final class Server { int run() => 2; }
int tell(String text) => text.length;
int open(Request r) {
  if (r.log case final log?) tell(log);
  return switch (r.host) { null => Server().run(), _ => Client().run() };
}
''';
  final client = await _membersOf(
    "$source void main() { print(open(Request('a'))); }",
  );
  expect(client, contains('Client.run'));
  expect(client, isNot(contains('Server.run')));
  expect(client, isNot(contains('tell')));

  // The last statement makes the only server.
  final both = await _membersOf(
    "$source void main() { print(open(Request('a'))); later(); }"
    "void later() { print(open(Request(null, log: 'b'))); }",
  );
  expect(both, contains('Client.run'));
  expect(both, contains('Server.run'));
  expect(both, contains('tell'));
}

Future<void> _captures() async {
  final members = await _membersOf('''
int walk(int from) {
  final all = <int>[], seen = Set<int>.identity();
  final names = <int, String>{}..[0] = 'none';
  void visit(int n) {
    if (n == 0 || !seen.add(n)) return;
    all.add(n);
    names[n] = 'n';
    visit(n - 1);
  }
  visit(from);
  return all.length + names.length;
}
void main() {
  for (final Iterable<int> each in [List.filled(1, 1), <int>[], {1}]) {
    print(each.contains(walk(3)));
  }
}
''');
  final visit = members.entries.singleWhere((e) => e.key.startsWith('walk.'));
  final called = [
    for (final b in visit.value.blocks)
      for (final (_, op) in b.definitions)
        if (op is StaticCall) op.target.name.split('[').first,
  ];
  expect(called.where((name) => name.startsWith('*')), isEmpty);
  expect(called, containsAll(['HashedSet.add', '_GrowableList.add']));
}

Future<void> _forward() async {
  final (:functions, facts: _, library: _) = await build('''
abstract class Cell {
  int read() => value();
  int value();
}
class First extends Cell { int value() => 1; }
class Second extends Cell { int value() => 2; }
void main() { print(First().read() + Second().read()); }
''');
  final calls = [
    for (final f in functions)
      if (f.declaration.name.startsWith('Cell.read<'))
        f.callees.single.name.split('<').first,
  ];
  expect(calls, unorderedEquals(['First.value', 'Second.value']));
}

Future<void> _ends() async {
  final members = await _membersOf('''
bool ends(int n) => n == 0 || n > 1 && ends(n - 2);
bool tests(int n) => n == 0 || !(n > 1 && tests(n - 2));
void main() { print(ends(4) == tests(4)); }
''');
  for (final (name, isTested) in [('ends', false), ('tests', true)]) {
    final f = members[name]!;
    final calls = {
      for (final b in f.blocks)
        for (final (id, op) in b.definitions)
          if (op is StaticCall) id,
    };
    expect(calls, hasLength(1), reason: name);
    expect(
      f.blocks.any(
        (b) => switch (b.end) {
          Branch(:final condition) => calls.contains(condition),
          _ => false,
        },
      ),
      isTested,
      reason: name,
    );
  }
}
