@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// Objects that the existing compiler makes cross into functions that `pub/`
/// builds, and come back.
void main() {
  test(
    'declarations, arguments, effects and exceptions across Dart calls',
    () async {
      final dir = Directory.systemTemp.createTempSync('dartc-calls-');
      addTearDown(() => dir.deleteSync(recursive: true));
      Future<String> write(String name, {required bool mixed}) async {
        final file = File('${dir.path}/$name.dart');
        await file.writeAsString(_source(mixed: mixed));
        return file.resolveSymbolicLinksSync();
      }

      final control = await write('control', mixed: false);
      final caller = await write('caller', mixed: true);
      const bodies = {
        'work',
        'join',
        'route',
        'Add.apply',
        'checked',
        'transit',
        'report',
      };
      for (final strict in [false, true]) {
        final exe = '${dir.path}/control';
        final result = await command([
          control,
          if (strict) '--only-ssa',
          '--report-backend',
          '-o',
          exe,
        ]);
        expect(result, (
          code: 0,
          output: 'backend=ssa target=${target.label.replaceAll('_', '-')}\n',
          errors: '',
        ));
        await _check(exe);
      }
      for (final options in [
        CompileOptions(target: target),
        CompileOptions(
          target: target,
          optimizations: const {},
          collectsAlways: true,
        ),
      ]) {
        final program = await buildMixed(
          caller,
          bodies,
          calledFromLegacy: bodies,
          options: options,
          callsToLegacy: const {
            ('work', 'relay'),
            ('route', 'Scale.apply'),
            ('transit', 'below'),
          },
        );
        await _check(program);
      }
    },
  );

  test(
    'a mixed caller publishes the list built by SSA and reads it back',
    () async {
      final program = await buildMixed(
        'test/crossing/publish.dart',
        const {'install', 'build', 'sum'},
        calledFromLegacy: const {'install', 'sum'},
        callsToLegacy: const {('install', 'publish')},
      );
      await expectRuns(program, output: '20060080000\n');
    },
  );

  test(
    'the main stack guard follows the process limit across mixed calls',
    () async {
      final program = await buildMixed(
        'test/crossing/stack.dart',
        const {'advance'},
        calledFromLegacy: const {'advance'},
      );
      Future<int> depth(int kib) async {
        final run = await Process.run('/bin/sh', [
          '-c',
          r'ulimit -S -s "$1" && exec "$2"',
          'stack',
          '$kib',
          program,
        ]);
        expect(run.exitCode, 0, reason: '${run.stderr}');
        return int.parse(run.stdout as String);
      }

      final small = await depth(512);
      expect(small, greaterThan(0));
      expect(await depth(1536), greaterThan(small));
    },
  );

  for (final stress in [false, true]) {
    final mode = stress ? ', collecting at each allocation' : '';
    final options = CompileOptions(target: target, collectsAlways: stress);
    test('values cross in both directions$mode', () async {
      const bodies = {
        'outer',
        'choose',
        'number',
        'flag',
        'text',
        'optional',
        'recordValue',
        'callback',
      };
      final exe = await buildMixed(
        'test/crossing/values.dart',
        bodies,
        calledFromLegacy: bodies,
        callsToLegacy: const {('outer', 'append')},
        options: options,
      );
      await expectRuns(exe, output: 'ok\n');
    });

    test('SSA allocations and mixed roots survive$mode', () async {
      final exe = await buildMixed(
        'test/crossing/heap.dart',
        const {'combine', 'update', 'first'},
        calledFromLegacy: const {'combine', 'update', 'first'},
        options: options,
      );
      await expectRuns(exe, output: '16809984\n');
    });
    test('an inlined constructor can change dispatch$mode', () async {
      final exe = await buildMixed(
        'test/crossing/inlined.dart',
        const {'make'},
        calledFromLegacy: const {'make'},
        options: options,
      );
      await expectRuns(exe, output: '11\n22\n');
    });
    test('dispatch and aliases across mixed calls$mode', () async {
      const bodies = {'area', 'side', 'larger', 'second', 'link'};
      final exe = await buildMixed(
        'test/crossing/objects.dart',
        bodies,
        calledFromLegacy: bodies,
        options: options,
      );
      await expectRuns(exe, output: '616686296\n');
    });
  }
}

Future<void> _check(String program) async {
  for (final n in [0, 1, 5]) {
    final result = await runTestProgram(
      program,
      arguments: List.filled(n, 'x'),
    );
    if (result == null) return;
    expect(result.exitCode, 0, reason: result.stderr);
    // Argument effects append 2 then 1 in source order, the callee appends
    // 6. Binding by name puts the 1 in the tens place of the arguments.
    final expected = [
      1000 * n + 3341,
      3216,
      1000 * n + 7341,
      7216,
      101 * n + 41,
      n + 3,
      2 * n + 4,
      5 * n + 8,
      n < 2 ? n + 100 : n + 3,
      n == 0 ? 190 : n + 50,
      n + 400,
      n + 401,
    ];
    expect(result.stdout, '${expected.join('\n')}\n');
  }
}

/// The caller observes each print through its own zone. Both variants
/// compute the same answer. The mixed callees use a single-trip do loop.
String _source({required bool mixed}) {
  String once(String effect) =>
      mixed ? 'do { $effect } while (false);' : effect;
  const calls = '''
  final n = args.length;
  print(work(n));
  print(state);
  state = 7;
  print(work(n));
  print(state);
  print(join(n, low: n + 1));
  final a = Add(3);
  print(a.apply(n));
  print(route(a, n));
  print(route(Scale(4), n));
  try { print(checked(n)); } on int catch (e) { print(e + 100); }
  try { print(transit(n)); } on int catch (e) { print(e + 200); }
  print(report(n + 400));
''';
  final caller = mixed
      ? '''
  var observed = 0;
  runZoned(() {
    $calls
  }, zoneSpecification: ZoneSpecification(print: (self, parent, zone, line) {
    observed++;
    parent.print(zone, line);
  }));
  if (observed != 12) throw observed;
'''
      : calls;
  return '''
${mixed ? "import 'dart:async';" : ''}
int state = 3;
int note(int x) { state = state * 10 + x; return x; }
int join(int n, {int high = 4, required int low}) => 100*n + high*10 + low;
int relay(int n, [int extra = 5]) {
  ${once('state = state * 10 + 6;')}
  return n * 10 + extra;
}
int work(int n) => relay(join(n, low: note(2), high: note(1))) + state;

abstract class Op() { int apply(int x); }
final class Add(final int k) implements Op {
  @override
  int apply(int n) => k + n;
}
final class Scale(final int k) implements Op {
  @override
  int apply(int n) { ${once('n++;')} return k * n; }
}
int route(Op op, int n) => op.apply(n + 1) + n;

int checked(int n) {
  if (n < 2) throw n;
  return n + 3;
}
int below(int n) {
  ${once('if (n < 1) throw n - 10;')}
  return n;
}
int transit(int n) => below(n) + 50;
int report(int n) { print(n); return n + 1; }
void main(List<String> args) {
  $caller
}
''';
}
