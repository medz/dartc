@TestOn('mac-os')
@Tags(['native'])
@Timeout.factor(8)
library;

import 'dart:io';

import 'package:dartc/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

/// Throws in functions, methods, closures and `async` functions, and ends with
/// what nothing catches.
const _source = r'''
int f(int n) => n == 0 ? throw StateError('x') : f(n - 1);

class C {
  void m() => throw ArgumentError('y');
  int get g => throw 'g';
}

Future<void> later() async {
  await null;
  throw 'z';
}

Future<void> deeper() async {
  await later();
}

void leaf() => throw 'leaf';

void middle() => leaf();

void show(void Function() f) {
  try {
    f();
  } catch (e, s) {
    print(s);
  }
}

void main() async {
  show(() => f(2));
  show(() => C().m());
  show(() => C().g);
  print(StackTrace.current);
  try {
    await deeper();
  } catch (e, s) {
    print(s);
  }
  show(middle);
  try {
    throw 'here';
  } catch (e, s) {
    print(s);
  }
  f(1);
}
''';

/// Waits for a future that `then` makes from that of an `async` function.
const _chainedSource = r'''
Future<void> later() async {
  await null;
  throw 'z';
}

Future<void> chained() async {
  await later().then((_) {});
}

void main() async {
  try {
    await chained();
  } catch (e, s) {
    print(s);
  }
}
''';

void main() {
  // The official runtime also tells the callback of `then`, under the name
  // of whatever function its compiler folded that code into.
  test('traces go on through futures that `then` makes', () async {
    final directory = writeSources({'main.dart': _chainedSource});
    final program = '${directory.path}/program';
    for (final host in Host.all) {
      writeProgram(
        await compileProgram(
          '${directory.path}/main.dart',
          CompileOptions(target: host.target),
        ),
        program,
      );
      final run = await host.run(program);
      final names = RegExp(
        r'^#\d+\s+(\w+)',
        multiLine: true,
      ).allMatches(run.output).map((match) => match[1]);
      expect(names, ['later', 'chained', 'main'], reason: '${host.target}');
    }
  });

  test('traces tell what the official runtime tells', () async {
    final directory = writeSources({'main.dart': _source});
    final path = '${directory.path}/main.dart';
    final official = '${directory.path}/official';
    final compiled = Process.runSync('$hostSdk/bin/dart', [
      'compile',
      'exe',
      path,
      '-o',
      official,
    ]);
    expect(compiled.exitCode, 0, reason: '${compiled.stderr}');
    final expected = Process.runSync(official, const []);
    final program = '${directory.path}/program';
    for (final host in Host.all) {
      writeProgram(
        await compileProgram(path, CompileOptions(target: host.target)),
        program,
      );
      final run = await host.run(program);
      expect(run.output, expected.stdout, reason: '${host.target}');
      expect(run.errors, expected.stderr, reason: '${host.target}');
      expect(run.code, expected.exitCode, reason: '${host.target}');
    }
  });
}
