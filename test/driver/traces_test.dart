@TestOn('mac-os')
@Tags(['native'])
@Timeout.factor(8)
library;

import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

/// Throws in functions, methods, closures, `async` functions, what
/// `Future.wait` waits for and `async*` generators, and ends with what nothing
/// catches.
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

Stream<int> numbers() async* {
  yield 1;
  await null;
  throw 'n';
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
  try {
    await Future.wait([later()]);
  } catch (e, s) {
    print(s);
  }
  try {
    await for (final _ in numbers()) {}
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

/// Writes a trace in a worker whose future is returned by an async wrapper.
const _flattenedSource = r'''
Future<void> later() async {
  await null;
  throw 'z';
}

Future<void> immediate() async => later();

Future<void> delayed() async {
  await null;
  return later();
}

Future<void> main() async {
  try {
    await immediate();
  } catch (_, trace) {
    print(trace);
  }
  try {
    await delayed();
  } catch (_, trace) {
    print(trace);
  }
}
''';

/// Takes a trace before a long list of future continuations can run.
const _longChainSource = r'''
import 'dart:io';

Future<void> later() async {
  await null;
  print(StackTrace.current);
  exit(0);
}

Future<void> main() async {
  final first = later();
  var pending = first;
  for (var i = 0; i < 32768; i++) {
    pending = pending.then((_) {});
  }
  first.then((_) {});
  await pending;
}
''';

/// Takes a trace in a zone that wraps callbacks.
const _zoneSource = r'''
import 'dart:async';

Future<void> worker() async {
  await null;
  print(StackTrace.current);
}

Future<void> outer() async {
  await worker();
}

void main() {
  runZoned(
    () => outer(),
    zoneSpecification: ZoneSpecification(
      registerUnaryCallback: <R, T>(self, parent, zone, f) =>
          parent.registerUnaryCallback(zone, (T x) => f(x)),
    ),
  );
}
''';

/// Takes a trace while futures wait for each other.
const _cycleSource = r'''
import 'dart:async';

Future<void> worker() async {
  await Future.delayed(Duration.zero);
  print(StackTrace.current);
}

Future<void> second(Completer<Object?> gate) async {
  await gate.future;
}

void main() {
  final gate = Completer<Object?>();
  final first = worker();
  final next = second(gate);
  gate.complete(Future.wait([first, next]));
}
''';

/// Takes a trace while a future waits for itself.
const _selfSource = r'''
import 'dart:async';

Future<void> worker() async {
  await Future.delayed(Duration.zero);
  print(StackTrace.current);
}

void main() {
  final first = worker();
  final gate = Completer<Object?>();
  final cycle = gate.future.then((value) => value);
  gate.complete(cycle);
  @pragma('vm:awaiter-link')
  final target = cycle;
  first.then((_) => print(target));
}
''';

/// Makes calls with private runtime names and calls from initializers and casts.
const _callSitesSource = r'''
void _markThrown() => throw 'app';
void _startAsync() => _markThrown();
void _resumeAsync() => _startAsync();

class Parent {
  Parent() {
    throw 'parent';
  }
}

class Child extends Parent {
  Child()
      : super();
}

class Redirect {
  Redirect()
      : this.target();

  Redirect.target() {
    throw 'redirect';
  }
}

int checked(dynamic value) =>
    value;

void show(void Function() action) {
  try {
    action();
  } catch (_, trace) {
    print(trace);
  }
}

void main() {
  show(_resumeAsync);
  show(() => Child());
  show(() => Redirect());
  show(() => checked('bad'));
}
''';

void _testFrames(
  String name,
  String source,
  List<String> frames, {
  bool lines = false,
  int? stackKiB,
}) {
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
      final run = await host.run(program, stackKiB: stackKiB);
      final names = RegExp(r'^#\d+\s+(.+?) \(file:.*:(\d+)\)$', multiLine: true)
          .allMatches(run.output)
          .map((match) => lines ? '${match[1]}:${match[2]}' : match[1]!);
      expect(run.code, 0, reason: '${host.target}\n${run.errors}');
      expect(names, frames, reason: '${host.target}\n${run.output}');
    }
  });
}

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
    _testFrames(name, source, frames);
  }
  _testFrames(
    'traces follow futures returned by async wrappers',
    _flattenedSource,
    ['later:3', 'main:15', 'later:3', 'main:20'],
    lines: true,
  );
  // official: stops at the callback that the zone wraps, though `outer` waits.
  _testFrames('traces go on through callbacks that zones wrap', _zoneSource, [
    'worker',
    'outer',
  ]);
  // official: never ends, walking the cycle until memory runs out.
  _testFrames('traces end where futures wait for each other', _cycleSource, [
    'worker',
    'second',
  ]);
  _testFrames('traces end where a future waits for itself', _selfSource, [
    'worker',
    'main.<anonymous closure>',
  ]);
  _testFrames('traces follow long future chains', _longChainSource, [
    'later',
    'main',
  ], stackKiB: 1024);
  // The lines match official AOT with the compiler's constructor names.
  _testFrames('traces keep application call sites', _callSitesSource, [
    '_markThrown:1',
    '_startAsync:2',
    '_resumeAsync:3',
    'show:30',
    'main:37',
    'Parent.new:7',
    'Child.new:13',
    'main.<anonymous closure>:38',
    'show:30',
    'main:38',
    'Redirect.target:21',
    'Redirect.new:18',
    'main.<anonymous closure>:39',
    'show:30',
    'main:39',
    'checked:26',
    'main.<anonymous closure>:40',
    'show:30',
    'main:40',
  ], lines: true);

  _testOfficial();
}

/// Checks that [_source] tells what the official runtime tells.
void _testOfficial() {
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
