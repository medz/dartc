@Tags(['native'])
library;

import 'dart:io';

import 'package:dartc_command/dartc_command.dart'
    show Rebuilds, writeExecutable;
import 'package:test/test.dart';

import 'support/compile.dart';

const _stack =
    'stack in a function that can suspend, or with a count that is no small '
    'constant';
const _place = 'addressOf with what is no field or element of this type';

/// Declarations that ask for memory in a way that has no meaning.
const _refused = [
  ('void f(int n) => print(stack<Int32>(n));', _stack),
  ('void f(int n) => print(stack<Int32>(-1));', _stack),
  ('void f(int n) => print(stack<Int32>(1 << 20));', _stack),
  ('Future<void> f(int n) async => print(stack<Int32>());', _stack),
  ('Iterable<int> f(int n) sync* { yield stack<Int32>().value; }', _stack),
  (r"void f(int n) => print(text('a$n'));", 'text of what is no constant'),
  ('void f(int n) => print(addressOf<Int64>(s.ref.a));', _place),
  ('void f(int n) => print(addressOf<Uint32>(s.ref.a));', _place),
  ('void f(int n) => print(addressOf<Pointer<Int32>>(s.ref.b));', _place),
  ('void f(int n) => print(addressOf(s.ref.a));', _place),
  ('void f(int n) => print(addressOf<Int8>(s.ref.c));', _place),
  ('void f(int n) => print(addressOf<Int8>(n));', _place),
  (
    'void f(int n) => print(a); @Static() external int get a;',
    'using an external function',
  ),
  (
    'void f(int n) => print(a); @Static(-1) external Pointer<Int8> get a;',
    'using an external function',
  ),
];

void main() {
  late Directory work;
  setUpAll(() {
    work = Directory.systemTemp.createTempSync('dartc-memory-');
    addTearDown(() => work.deleteSync(recursive: true));
  });

  test('memory of a program says what it cannot be', () async {
    for (final (declaration, told) in _refused) {
      final source = File('${work.path}/main.dart')
        ..writeAsStringSync(
          "import 'dart:ffi'; import 'dartc:memory';\n"
          'void main() { f(1); }\n$declaration\n'
          'final class S extends Struct { @Int32() external int a; '
          'external Pointer<Int8> b; @Array(3) external Array<Int8> c; }\n'
          'Pointer<S> s = nullptr;\n',
        );
      final result = await command([
        ...['build', source.path, '-o', '${work.path}/program'],
      ]);
      expect(result.errors, contains('main.dart:3:'), reason: declaration);
      expect(result.errors, contains(': not supported yet: $told'));
      expect(result.code, 1);
    }
  });

  test('a program has memory of its own without a runtime', () async {
    final source = File('${work.path}/main.dart')
      ..writeAsStringSync('''
import 'dart:ffi';
import 'dartc:memory';

final class Node extends Struct {
  external Pointer<Node> next;
  @Int64()
  external int key;
}

@Static(1 << 12)
external Pointer<Uint8> get buffer;

@heapless
Pointer<Node> build(Arena arena, int count) {
  Pointer<Node> first = nullptr;
  for (var i = 0; i < count; i++) {
    final node = arena<Node>();
    node.ref
      ..next = first
      ..key = i;
    first = node;
  }
  return first;
}

@heapless
void main() {
  final arena = Arena.over(Slice(buffer, 1 << 12));
  final counts = stack<Int32>(4)..clear(4);
  final name = text('dartc');
  for (var node = build(arena, 200); node != nullptr; node = node.ref.next) {
    counts[node.ref.key % 4] += name[node.ref.key % name.length];
  }
  // So many fit only once.
  build(arena, 200);
}
''');
    final program = await buildByCommand(source.path);
    final result = await runTestProgram(program);
    expect(result!.exitCode, 1);
    expect(
      result.stderr,
      startsWith('Unhandled exception:\nThere is no such memory.\n#0 _lacking'),
    );
    if (Platform.isLinux) expect(File(program).lengthSync(), lessThan(3000));
  });

  test('each change of memory of a program is noticed', () async {
    final main = '${work.path}/changes.dart';
    final program = '${work.path}/changes.exe';
    final builds = Rebuilds(main, libraries, CompileOptions(target: target));
    for (final (count, type, text, wanted) in [
      (1, 'Int8', 'one', '[1, one]'),
      (70000, 'Int8', 'one', '[70000, one]'),
      (70000, 'Int32', 'other', '[280000, other]'),
      (1, 'Int8', 'one', '[1, one]'),
    ]) {
      File('${work.path}/values.dart').writeAsStringSync('''
import 'dart:ffi';
import 'dartc:memory';
@Static($count) external Pointer<$type> get own;
@Static() external Pointer<Int8> get after;
Slice<Uint8> name() => text('$text');
int bytes() {
  final local = stack<$type>($count)..clear($count), last = own + $count;
  (last - 1).value = 7;
  return after.value == 0 && (local + $count - 1).value == 0
      ? last.address - own.address : -1;
}
''');
      File(main).writeAsStringSync('''
import 'dart:ffi';
import 'dartc:memory';
import 'values.dart';
void main() {
  final said = name();
  print([bytes(), String.fromCharCodes(said.start.asTypedList(said.length))]);
}
''');
      await writeExecutable((await builds.build()).stream, program);
      await expectRuns(program, output: '$wanted\n');
    }
  });
}
