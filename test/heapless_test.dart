@Tags(['native'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';
import 'support/observer.dart';

/// Declarations that `@heapless` refuses, calls of these, and what it says.
const _refused = [
  (
    'int f(int n) => [n].length;',
    'f(1)',
    "'f' is heapless, but makes an object",
  ),
  (
    "int f(int n) => 'a\$n'.length;",
    'f(1)',
    "'f' is heapless, but makes a String",
  ),
  (
    'int f(int n) => total += n; int total = 0;',
    'f(1)',
    "'f' is heapless, but uses the variable 'total'",
  ),
  (
    'int f(int n) => numbers[n]; final numbers = [1, 2, 3];',
    'f(1)',
    "'f' is heapless: it calls 'numbers' (main.dart:3), but that uses the "
        "variable 'numbers'",
  ),
  (
    'int f(int n) { try { return g(n); } catch (_) { return 0; } } '
        'int g(int n) => n > 9 ? g(n - 1) : 9 % n;',
    'f(1)',
    "'f' is heapless, but catches what is thrown",
  ),
  (
    'int f(int n) => abs(n); '
        "@Native<Int32 Function(Int32)>(symbol: 'abs') external int abs(int n);",
    'f(1)',
    "'f' is heapless, but calls a function of C that is no leaf",
  ),
  (
    'int f(String text) => 1;',
    "f('')",
    "'f' is heapless, but has a value of the type String",
  ),
  (
    'num f(int n) => n;',
    'f(1)',
    "'f' is heapless, but has a value of the type num",
  ),
  (
    "@Native<Int32 Function(Int32)>(symbol: 'abs') external int f(int n);",
    'f(1)',
    "'f' is heapless, but is a function of C that is no leaf",
  ),
  (
    'void g() { const it = 1; @it @heapless int f(int n) => n; print(f(1)); }',
    'g()',
    "'g.f' is heapless, but is inside of another function",
  ),
  (
    'int f(N n) => n.key; '
        'final class N extends Struct { @Int32() external int key; }',
    'f(nullptr.cast<N>().ref)',
    "'f' is heapless, but has a value of the type N. Take a "
        'Pointer<N>.',
  ),
  ('Future<void> f() async {}', 'f()', "'f' is heapless, but can suspend"),
  (
    'int f(int n) => _next(n) + 1;\n'
        'int _next(int n) => n > 9 ? _last(n) : n;\n'
        'int _last(int n) => [n].length;',
    'f(1)',
    "'f' is heapless: it calls '_next' (main.dart:4), which calls '_last' "
        '(main.dart:5), but that makes an object',
  ),
];

void main() {
  late Directory work;
  setUpAll(() {
    work = Directory.systemTemp.createTempSync('dartc-heapless-');
    addTearDown(() => work.deleteSync(recursive: true));
  });

  for (final (declarations, call, told) in _refused) {
    test(told, () async {
      final source = File('${work.path}/main.dart')
        ..writeAsStringSync(
          "import 'dart:ffi'; import 'dartc:memory';\n"
          'void main() { $call; }\n'
          '${declarations.contains('@heapless') ? '' : '@heapless '}'
          '$declarations\n',
        );
      // How a program is optimized does not change what is allowed.
      for (final flags in [
        <String>[],
        ['--no-optimize'],
      ]) {
        final result = await command([
          ...['build', source.path, ...flags],
          ...['-o', '${work.path}/program'],
        ]);
        expect(result.code, 1);
        // The path of the file is not the same everywhere.
        final path = RegExp(r'[^\s(]*main\.dart');
        final errors = result.errors.replaceAll(path, 'main.dart');
        expect(errors, startsWith('main.dart:3:'));
        expect(errors, contains(told));
      }
    });
  }

  test('a heapless function takes, keeps and gives pointers', () async {
    final source = File('${work.path}/main.dart')
      ..writeAsStringSync('''
import 'dart:ffi';
import 'dartc:memory';

@heapless
Pointer<Int32> last(Pointer<Pointer<Int32>> lists, int count) {
  var best = lists[0];
  for (var i = 1; i < count; i++) {
    final Pointer<Int32> own = lists[i];
    if (own != nullptr && own.value > best.value) best = own;
  }
  best[1] = count;
  return best + 1;
}

void main() {
  final memory = Address.allocate(64);
  final lists = Pointer<Pointer<Int32>>.fromAddress(memory.value);
  final numbers = Pointer<Int32>.fromAddress(memory.value + 32);
  numbers[0] = 5;
  numbers[2] = 7;
  lists[0] = numbers;
  lists[1] = nullptr;
  lists[2] = numbers + 2;
  final result = last(lists, 3);
  print('\${result == numbers + 3} \${result.value}');
  memory.free();
}
''');
    await expectRuns(await buildByCommand(source.path), output: 'true 3\n');
  });

  test('a heapless function uses structs, unions and arrays', () async {
    final source = File('${work.path}/main.dart')
      ..writeAsStringSync('''
import 'dart:ffi';
import 'dartc:memory';

final class Inner extends Struct {
  @Int16()
  external int first;
  @Int32()
  external int second;
}

final class Either extends Union {
  @Int32()
  external int whole;
  @Float()
  external double real;
}

final class Node extends Struct {
  external Pointer<Node> next;
  @Int32()
  external int key;
  external Inner inner;
  external Either either;
  @Array(4)
  external Array<Int32> numbers;
  @Array(2, 2)
  external Array<Array<Uint8>> grid;
  @Array(2)
  external Array<Inner> many;
  @Array(2)
  external Array<Pointer<Node>> links;
}

@heapless
void push(Pointer<Node> node, Pointer<Node> next, int key) {
  final it = node.ref
    ..next = next
    ..key = key;
  it.inner.second = key * 2;
  it.grid[1][1] = 9;
  it.links[1] = next;
  final numbers = it.numbers;
  for (var i = 0; i < 4; i++) {
    numbers[i] = i + key;
  }
  node.ref.either.real = 1.0;
  node.ref.many[1].second += 5;
  next.ref = node.ref;
}

@heapless
int sum(Pointer<Node> first) {
  var total = 0;
  for (var node = first; node != nullptr; node = node.ref.next) {
    final inner = node.ref.inner;
    total += (node.ref).key + inner.second;
  }
  return total;
}

@heapless
int look(Pointer<Node> nodes, int i) =>
    nodes[i].numbers[3] +
    nodes[i].grid[1][1] * 10 +
    nodes[i].many[1].second * 1000 +
    nodes[i].links[1].address;

void main() {
  final memory = Address.allocate(3 * sizeOf<Node>())
    ..fill(3 * sizeOf<Node>());
  final nodes = Pointer<Node>.fromAddress(memory.value);
  push(nodes, nodes + 1, 3);
  push(nodes + 1, nodes + 2, 4);
  nodes[2].next = nullptr;
  print([sum(nodes), look(nodes, 1) - (nodes + 2).address]);
  print(nodes.ref.either.whole);
  memory.free();
}
''');
    await expectRuns(
      await buildByCommand(source.path),
      output: '[33, 10097]\n1065353216\n',
    );
  });

  test('a program whose main is heapless has no runtime', () async {
    final source = File('${work.path}/main.dart')
      ..writeAsStringSync('''
import 'dart:ffi';
import 'dartc:memory';

@heapless
int share(Pointer<Int64> of, int among) {
  return of[1] ~/ among;
}

@heapless
int depth(int n) => n < 2 ? 1 : 1 + depth(n ~/ 2) + depth(n - 2);

@heapless
void main() {
  final memory = Address.allocate(64);
  final numbers = Pointer<Int64>.fromAddress(memory.value);
  numbers[1] = depth(20);
  numbers[0] = share(numbers, 2);
  numbers[2] = 0;
  share(numbers, numbers[2]);
}
''');
    final program = await buildByCommand(source.path, flags: ['--symbols']);
    await expectResult(program, (
      exitCode: 1,
      stdout: '',
      stderr:
          'Unhandled exception:\nIntegerDivisionByZeroException\n'
          '#0 share (main.dart:5)\n',
    ));
    // Windows has the names of functions in no program.
    if (!Platform.isWindows) {
      final content = latin1.decode(File(program).readAsBytesSync());
      expect(content, contains('dartc:runtime.failThread'));
      for (final name in ['collect', 'throwObject', 'watchStack']) {
        expect(content, isNot(contains('dartc:runtime.$name')));
      }
    }
    final alone = File(await buildByCommand(source.path)).lengthSync();
    source.writeAsStringSync(
      source.readAsStringSync().replaceFirst(
        '@heapless\nvoid main',
        'void main',
      ),
    );
    final usual = File(await buildByCommand(source.path)).lengthSync();
    expect(alone * 3, lessThan(usual * 2));
    if (Platform.isLinux) expect(alone, lessThan(2560));
  });

  test('a kill waits for a heapless function', () async {
    await expectRuns(
      await buildByCommand('test/isolates/heapless.dart'),
      output: '0\n1\n',
    );
  });

  test('no thread shares the work of a heapless function', () async {
    final observe = await Observer.start(work.path);
    final program = await build(
      'test/parallel/heapless.dart',
      options: CompileOptions(target: target),
    );
    await observe(
      program,
      '[8388608, true, 5663956184590455808, -6922028968652605952]\n',
      serial: true,
    );
  });
}
