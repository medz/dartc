@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// Objects that the existing compiler makes cross into functions that `pub/`
/// builds, and come back.
void main() {
  setUpAll(setUpFixtures);
  late Directory host;
  setUpAll(() async {
    host = Directory.systemTemp.createTempSync('dartc-ownership-');
    addTearDown(() => host.deleteSync(recursive: true));
    final cc = await Process.run('cc', [
      '-Wall',
      '-Werror',
      '-fPIC',
      '-pthread',
      if (Platform.isMacOS) '-dynamiclib' else '-shared',
      'test/crossing/ownership.c',
      '-o',
      '${host.path}/owner',
    ]);
    expect(cc.exitCode, 0, reason: '${cc.stderr}');
  });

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
        'relayObject',
        'omitObject',
        'assign',
        'isPresent',
        'Holder.choose',
        'twice',
        'key',
        'trail',
        'remainder',
        'prefixes',
        'runningSum',
        'observedValue',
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
        const leaves = {'stamp', 'digit'};
        final separate = {
          ...bodies,
          if (options.optimizations.isEmpty) ...leaves,
        };
        final program = await buildMixed(
          caller,
          separate,
          calledFromLegacy: separate,
          guardedReservations: {'freshAdd': options.optimizations.isNotEmpty},
          inlinedFromLegacy: {
            if (options.optimizations.isNotEmpty)
              for (final name in leaves) ('relay', name),
          },
          options: options,
          callsToLegacy: const {
            ('work', 'relay'),
            ('trail', 'freshAdd'),
            ('route', 'Scale.apply'),
            ('transit', 'below'),
            ('relayObject', 'pick'),
            ('omitObject', 'pick'),
            ('twice', 'trap'),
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
      if (Platform.isLinux) {
        final imports = await Process.run('nm', [
          '-D',
          '--undefined-only',
          program,
        ]);
        expect(imports.exitCode, 0, reason: '${imports.stderr}');
        expect(
          imports.stdout,
          isNot(
            matches(RegExp(r'\b(pthread_getattr_np|getrlimit|prlimit64)\b')),
          ),
        );
      }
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
    test('weak edges across a mixed allocation$mode', () async {
      final exe = await buildMixed(
        'test/crossing/observations.dart',
        const {'fresh', 'across'},
        calledFromLegacy: const {'fresh', 'across'},
        callsToLegacy: const {('across', 'collectInCaller')},
        options: options,
      );
      await expectRuns(exe, output: 'observed\n');
    });
    test('native ownership across callbacks and shutdown$mode', () async {
      final exe = await buildMixed(
        'test/crossing/ownership.dart',
        const {'next', 'across', 'respond'},
        calledFromLegacy: const {'next', 'across', 'respond'},
        callsToLegacy: const {('across', 'register'), ('across', 'nativeCall')},
        options: options,
      );
      final run = await runTestProgram(exe, arguments: ['${host.path}/owner']);
      expect(run?.exitCode, 0, reason: run?.stderr);
      expect(run?.stdout, '924\nbalanced\n');
    });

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
      const path = 'test/crossing/objects.dart';
      const output = '616686296\n';
      final control = await build(path, options: options);
      await expectRuns(control, output: output);
      final dir = Directory.systemTemp.createTempSync('dartc-objects-');
      addTearDown(() => dir.deleteSync(recursive: true));
      // Only the outer caller uses a do loop. All dispatched methods, the
      // loop body and the objects it passes are shared with the SSA control.
      final source = File(path).readAsStringSync();
      final mixed = File('${dir.path}/caller.dart')
        ..writeAsStringSync(
          source.replaceFirst(
            'print(sum);',
            'do { print(sum); } while (false);',
          ),
        );
      const bodies = {'area', 'side', 'larger', 'second', 'link'};
      final exe = await buildMixed(
        mixed.resolveSymbolicLinksSync(),
        bodies,
        calledFromLegacy: bodies,
        options: options,
      );
      await expectRuns(exe, output: output);
    });
  }

  test('the weak key and C callback bodies run through SSA alone', () async {
    String uri(String name) =>
        File('test/crossing/$name.dart').absolute.uri.toString();
    final program = await build(
      'test/crossing/callback.dart',
      options: CompileOptions(target: target, collectsAlways: true),
      contract: SsaExecutableContract(
        requiredBodies: {
          (library: uri('observations'), name: 'fresh'),
          (library: uri('ownership'), name: 'respond'),
        },
      ),
    );
    await expectRuns(program, output: '22\n');
  });
}

Future<void> _check(String program) async {
  for (final n in [0, 1, 4, 5, 17]) {
    final result = await runTestProgram(
      program,
      arguments: List.filled(n, 'x'),
    );
    if (result == null) return;
    expect(result.exitCode, 0, reason: result.stderr);
    // Argument effects append 2 then 1 in source order, the callee appends
    // 6 for null or 7 from the object. Matching by name puts 1 in the tens.
    final last = n == 0 ? 6 : 7;
    final expected = [
      1000 * n + 3335 + last,
      3210 + last,
      1000 * n + 7335 + last,
      7210 + last,
      101 * n + 41,
      n + 3,
      2 * n + 4,
      5 * n + 8,
      n < 2 ? n + 100 : n + 3,
      n == 0 ? 190 : n + 50,
      n + 400,
      n + 401,
      1,
      n == 0 ? 1 : 0,
      n == 0 ? 112 : 2 * n + 1,
      1,
      13 * (n + 1),
      n + 42,
      n * (n + 1) ~/ 2,
      (n - (1 << 62) - (1 << 62)) % 1000000007,
      _prefixes(n),
      _runningSum(n),
      n == 0 ? 1 : 0,
    ];
    expect(result.stdout, '${expected.join('\n')}\n');
  }
}

// A group and its tail must expose every low word to the sum. Start
// outside the mask and compute each residue in unbounded arithmetic.
int _prefixes(int n) {
  var h = BigInt.from(-9223372036854775807);
  var sum = 0;
  for (var i = 0; i < n; i++) {
    h = (h * BigInt.from(37) + BigInt.from(1 - 13 * i)) % BigInt.from(4096);
    sum += h.toInt();
  }
  return sum + h.toInt();
}

// The first difference depends on the loop counter. Compute the
// residues directly for both the scalar and grouped native bodies.
int _runningSum(int n) {
  var x = 17, total = 0;
  for (var i = 0; i < n; i++) {
    x = (31 * x + i) % 256;
    total += x;
  }
  return x + total;
}

/// The caller observes each print through its own zone. Both variants
/// compute the same answer. The mixed callees use a single-trip do loop.
String _source({required bool mixed}) {
  String once(String effect) =>
      mixed ? 'do { $effect } while (false);' : effect;
  final caller = (mixed ? _mixedCaller : _calls).replaceFirst(
    'observedValue(n)',
    mixed ? 'observedValue(n) as int' : 'observedValue(n)',
  );
  return '''
${mixed ? "import 'dart:async';" : ''}
int state = 3;
int note(int x) { state = state * 10 + x; return x; }
int stamp(int value, int last) => value * 10 + last;
int digit(Add? item) => item == null ? 6 : item.k;
int join(int n, {int high = 4, required int low}) => 100*n + high*10 + low;
int relay(int n, [int extra = 5]) {
  ${once('state = stamp(state, digit(n < 100 ? null : Add(7)));')}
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
  @override
  int get hashCode => k * 13;
}
int key(Op op) => op.hashCode;
${mixed ? 'void' : 'int'} observedValue(int n) => n + 42;
Add freshAdd(int i) { ${once('return Add(i);')} }
$_loops
int route(Op op, int n) => op.apply(n + 1) + n;

Object? pick({Object? z, bool swap = true, required Object? a}) {
  ${once('if (swap) return a;')}
  return z;
}
$_referenceCalls
int checked(int n) {
  if (n < 2) throw n;
  return n + 3;
}
int below(int n) {
  ${once('if (n < 1) throw n - 10;')}
  return n;
}
int transit(int n) => below(n) + 50;
int trap(int n) {
  try { return below(n); } ${mixed ? '' : 'on int'} catch (_) { return 111; }
}
int twice(int n) => trap(n) + trap(n + 1);
int report(int n) { print(n); return n + 1; }
void main(List<String> args) {
  $caller
}
''';
}

const _referenceCalls = '''
Object? relayObject(Object? first, {required Object? second}) =>
    pick(a: second, z: first);
Object? omitObject(Object? first) => pick(a: first, swap: false);

String? forward(String? text) => text;
bool isPresent(String? text, bool replace) {
  String? value;
  try {
    if (replace) value = forward(text);
  } catch (_) {
    return false;
  }
  return value != null;
}

int assign(Add? value, Add? next, bool replace) {
  try {
    if (replace && (value = next) == null) throw 7;
  } on int catch (e) {
    return value == null ? e : 0;
  }
  return value == null ? 0 : value.k;
}

final class Holder(final int n) {
  Object? choose(Object? first, {required Object? other}) =>
      n == 0 ? other : first;
}
''';

const _loops = '''
int remainder(int n) => (-9223372036854775808 + n) % 1000000007;
int runningSum(int n, int h) {
  var total = 0;
  for (var i = 0; i < n; i++) {
    h = (h * 31 + i) & 255;
    total += h;
  }
  return total + h;
}
int prefixes(int n) {
  var h = -9223372036854775807;
  var sum = 0;
  for (var i = 0; i < n; i++) {
    h = (h * 37 - i * 13 + 1) & 4095;
    sum += h;
  }
  return sum + h;
}
enum Mark { first, last }
int trail(int n) {
  Add? previous;
  var sum = 0;
  for (var i = 0; i < n + 2; i++) {
    final item = freshAdd(i);
    if (previous != null) sum += previous.k;
    previous = item;
  }
  return sum;
}
''';

const _calls = '''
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
  final b = Scale(9);
  print(identical(relayObject(a, second: b), b) ? 1 : 0);
  // Exercise the same declared Object? entry both ways with several
  // representations. The caller owns the words throughout a mixed call.
  if (!identical(relayObject(b, second: '水'), '水')) throw 1;
  if (!identical(relayObject(false, second: n), n)) throw 2;
  if (!identical(relayObject(n, second: -0.0), -0.0)) throw 3;
  if (!identical(relayObject(-0.0, second: true), true)) throw 4;
  if (relayObject(true, second: null) != null) throw 5;
  if (omitObject(b) != null) throw 6;
  if (assign(a, null, false) != 3 ||
      assign(a, null, true) != 7 ||
      assign(null, a, true) != 3) throw 7;
  if (!isPresent('水', true) ||
      isPresent('水', false) ||
      isPresent(null, true)) throw 8;
  print(identical(Holder(n).choose(a, other: b), b) ? 1 : 0);
  print(twice(n));
  print(key(a) == a.hashCode ? 1 : 0);
  print(key(Scale(n + 1)));
  print(observedValue(n));
  print(trail(n));
  print(remainder(n));
  print(prefixes(n));
  print(runningSum(n, 17));
  final mark = n == 0 ? Mark.first : Mark.last;
  print(identical(mark, Mark.first) ? 1 : 0);
''';

const _mixedCaller =
    '''
  var observed = 0;
  runZoned(() {
    $_calls
  }, zoneSpecification: ZoneSpecification(print: (self, parent, zone, line) {
    observed++;
    parent.print(zone, line);
  }));
  if (observed != 23) throw observed;
''';
