@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// Declarations with the function `f`, and why no thread can run that.
const _refused = [
  (
    'void f(int n) { print(n); }',
    "3:6: error: 'f' runs in a thread, but prints",
  ),
  (
    'void f(int n) { all.add(n); } final all = <int>[];',
    "3:6: error: 'f' runs in a thread",
  ),
  (
    'void f(int n) { try { g(n); } finally { g(1); } } '
        'void g(int n) { if (n == 0) throw n; }',
    "3:6: error: 'f' runs in a thread, but catches what is thrown",
  ),
  (
    "void f(int n) { print(n); throw 'bad'; }",
    "3:6: error: 'f' runs in a thread, but prints when it is about to fail",
  ),
  (
    "void f(int n) { print(n.toString()); throw 'bad'; }",
    "3:6: error: 'f' runs in a thread, but prints when it is about to fail",
  ),
  (
    "void f(int n) { final text = n.toString(); "
        "Pointer<Uint8>.fromAddress(n).asTypedList(1)[0] = 7; throw text; }",
    "3:6: error: 'f' runs in a thread, but makes a list on memory when",
  ),
  (
    "final class S extends Struct { @Int64() external int x; } "
        "void f(int n) { final text = n.toString(); "
        "Pointer<S>.fromAddress(n).ref.x = 7; throw text; }",
    "3:64: error: 'f' runs in a thread, but writes to memory when",
  ),
  (
    "void f(int n) { Pointer<Int64>.fromAddress(n & ~7).value = n; if (n.isOdd) { "
        "final text = n.toString(); f(n + 7); throw text; } }",
    "3:6: error: 'f' runs in a thread, but writes to memory when",
  ),
  (
    "void f(int n) { final text = n.toString(); g(n); throw text; } "
        "void g(int n) { Thread.start(h, n); } void h(int n) {}",
    "3:6: error: 'f' runs in a thread, but starts or joins a thread "
        'when it is about to fail',
  ),
  (
    'void f(int n) => n;',
    "3:6: error: 'f' runs in a thread, but makes an object of its result",
  ),
  (
    'void Function(int) get f => [g, h][DateTime.now().second ~/ 60]; '
        'void g(int n) {} void h(int n) {}',
    '2:15: error: not supported yet: '
        'Thread.start with a function that is generic or that only a run tells',
  ),
  (
    'void f<T>(int n) {}',
    '2:15: error: not supported yet: '
        'Thread.start with a function that is generic or that only a run tells',
  ),
];

void main() {
  for (final (declarations, told) in _refused) {
    test(told, () async {
      final work = Directory.systemTemp.createTempSync('dartc-threads-');
      addTearDown(() => work.deleteSync(recursive: true));
      final source = File('${work.path}/main.dart')
        ..writeAsStringSync(
          "import 'dart:ffi'; import 'dartc:memory'; import 'dartc:thread';\n"
          'void main() { Thread.start(f, 1).join(); }\n'
          '$declarations\n',
        );
      for (final flags in [
        <String>[],
        ['--no-optimize'],
      ]) {
        final result = await command([
          ...['build', source.path, ...flags],
          ...['-o', '${work.path}/program'],
        ]);
        expect(result.code, 1);
        expect(result.errors, contains('main.dart:$told'));
      }
    });
  }

  for (final flags in [
    <String>[],
    ['--no-optimize'],
  ]) {
    test('threads share memory $flags', () async {
      await expectRuns(
        await buildByCommand('test/threads/work.dart', flags: flags),
        output: '200000\ntrue\n7000\ntrue\ncaught\ndone\n',
      );
    });
  }

  for (final (program, checks) in const [
    (
      'handover',
      'bytes, words, half words, doubles, pairs, data, addresses, sums, writes',
    ),
    (
      'neighbors',
      'chosen bytes, added bytes, chosen words, every second, few bytes, '
          'large bytes, large words, negative halves, large doubles',
    ),
  ]) {
    test('lists on shared memory: $program', () async {
      for (final flags in [
        <String>[],
        ['--no-optimize'],
      ]) {
        await expectRuns(
          await buildByCommand('test/threads/$program.dart', flags: flags),
          output: [for (final check in checks.split(', ')) '$check 0\n'].join(),
        );
      }
    });
  }

  test('threads call functions of C, also beside isolates', () async {
    await expectRuns(
      await buildByCommand(
        'test/threads/calls.dart',
        flags: ['--no-hooks', '--asset', 'system=process'],
      ),
      output: '99.0\n[99.0, 99.0, 99.0, 99.0, 99.0, 99.0, 99.0, 99.0]\n',
    );
  });

  test('what a thread runs still ends with an isolate', () async {
    for (final flags in [
      <String>[],
      ['--no-optimize'],
    ]) {
      await expectRuns(
        await buildByCommand('test/threads/kill.dart', flags: flags),
        output: 'ended\nended\n',
      );
    }
  });

  test('a thread that fails tells why and ends the process', () async {
    final program = await buildByCommand('test/threads/failures.dart');
    for (final (body, text, place) in const [
      ('divide', 'IntegerDivisionByZeroException', '_divide (failures.dart:6)'),
      ('tell', 'nothing here', '_tell (failures.dart:11)'),
      ('check', 'not ready', '_nested (failures.dart:17)'),
      ('convert', 'Infinity or NaN toInt', 'double.'),
    ]) {
      final result = await runTestProgram(program, arguments: [body]);
      expect(result!.exitCode, 1);
      expect(result.stdout, isEmpty);
      expect(
        result.stderr,
        startsWith('Unhandled exception in a thread:\n$text\n#0 $place'),
      );
    }
    // Only Windows tells of the exhausted stack of a thread yet.
    // A dump has all that the process reserved for its heap, 13 GB. Where a
    // program takes the dumps, only a limit of one byte prevents one.
    final result = Platform.isLinux
        ? await runTestProgram(
            'prlimit',
            arguments: ['--core=1', program, 'descend'],
          )
        : await runTestProgram(program, arguments: ['descend']);
    // The signal tells that the program itself has ended so.
    expect(result!.exitCode, Platform.isLinux ? -11 : isNot(0));
    expect(result.stdout, isEmpty);
  });
}
