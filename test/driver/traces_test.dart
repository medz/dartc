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

/// Takes the trace in a `sync*` generator, which goes on synchronously.
const _generatorSource = r'''
Iterable<int> numbers() sync* {
  yield 1;
  throw 'n';
}

void main() {
  try {
    numbers().toList();
  } catch (e, s) {
    print(s);
  }
}
''';

void main() {
  // The official runtime tells the files of its libraries differently, and
  // also the callback of `then`, under the name of whatever function its
  // compiler folded that code into. So only the frames of the program count.
  for (final (name, source, frames) in [
    (
      'traces go on through futures that `then` makes',
      _chainedSource,
      ['later', 'chained', 'main'],
    ),
    (
      'traces go on through `sync*` generators',
      _generatorSource,
      ['numbers', 'main'],
    ),
  ]) {
    test(name, () async {
      final directory = writeSources({'main.dart': source});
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
          r'^#\d+\s+(\S+) \(file:',
          multiLine: true,
        ).allMatches(run.output).map((match) => match[1]);
        expect(names, frames, reason: '${host.target}\n${run.output}');
      }
    });
  }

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
