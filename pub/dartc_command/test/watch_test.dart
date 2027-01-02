@Tags(['native'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:test/test.dart';

/// The program and first arguments of `dartc`: the one that `DARTC` names, or
/// else that of this checkout.
final _command = switch (Platform.environment['DARTC']) {
  final built? => [built],
  null => [
    Platform.resolvedExecutable,
    File('bin/dartc.dart').existsSync()
        ? 'bin/dartc.dart'
        : 'pub/dartc_command/bin/dartc.dart',
  ],
};
late Directory _work;

void _write(String name, String text) =>
    File('${_work.path}/$name').writeAsStringSync(text);

/// What `dartc run --watch` and its programs write, in their order.
final class _Watched(final Process _process) {
  late final _lines = StreamIterator(
    _process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .where((line) => line.isNotEmpty),
  );
  late final _errors = StreamIterator(
    _process.stderr.transform(utf8.decoder).transform(const LineSplitter()),
  );

  static Future<_Watched> start(List<String> arguments, {String? cache}) async {
    final programs = Directory('${_work.path}/programs')..createSync();
    final process = await Process.start(
      _command.first,
      [..._command.skip(1), 'run', '--watch', ...arguments],
      environment: {
        for (final name in ['TMPDIR', 'TEMP', 'TMP']) name: programs.path,
        'DARTC_CACHE': ?cache,
      },
    );
    addTearDown(() async {
      process.kill(.sigkill);
      await process.exitCode;
    });
    return _Watched(process);
  }

  Future<void> says(String line) async {
    expect(await _lines.moveNext(), isTrue);
    expect(_lines.current, line);
  }

  /// Waits for an error with this [text].
  Future<void> tells(String text) async {
    while (await _errors.moveNext()) {
      if (_errors.current.contains(text)) return;
    }
    fail('nothing tells $text');
  }

  Future<int> end() {
    _process.kill();
    return _process.exitCode;
  }
}

Future<void> _testChanges() async {
  _write('main.dart', '''
import 'near.dart';
void main(List<String> arguments) => print('\$arguments \$near');
''');
  _write('near.dart', 'const near = 1;');
  final watched = await _Watched.start(['${_work.path}/main.dart', 'a']);
  await watched.says('[a] 1');
  await watched.tells('The program ended with 0. Waiting for a change.');
  _write('near.dart', 'final near = [1.5, "x"];');
  await watched.says('[a] [1.5, x]');
  await watched.tells('The program ended with 0.');
  _write('near.dart', 'const near = missing;');
  await watched.tells("no name 'missing' here");
  await watched.tells('Waiting for a change.');
  File('${_work.path}/near.dart').deleteSync();
  await watched.tells('near.dart');
  _write('near.dart', 'class A {} final near = A() is Object;');
  await watched.says('[a] true');
  await watched.tells('The program ended with 0.');
  for (final text in ['one', 'two']) {
    _write('main.dart', 'void main() => print("$text");');
    await watched.says(text);
    await watched.tells('The program ended with 0.');
  }
  if (Platform.isWindows) return;
  expect(await watched.end(), 0);
  expect(Directory('${_work.path}/programs').listSync(), isEmpty);
}

Future<void> _testNextProcess() async {
  _write('main.dart', '''
import 'near.dart';
void main() => print([for (final o in near) '\$o \${o is num}']);
''');
  // Others link all code each time and leave nothing.
  final leaves = Abi.current() == .linuxX64;
  final kept = Directory('${_work.path}/cache/programs');
  List<String> left() => [
    for (final entry in kept.listSync())
      entry.uri.pathSegments.reversed.elementAt(1),
  ];
  const steps = [
    ('final near = [1, "x"];', '[1 true, x false]'),
    ('final near = [1, "y", 2.5];', '[1 true, y false, 2.5 true]'),
    (
      'class A {} final near = <Object>{A(), 3};',
      "[Instance of 'A' false, 3 true]",
    ),
  ];
  _write('near.dart', steps.first.$1);
  for (final (i, (_, said)) in steps.indexed) {
    final watched = await _Watched.start([
      '${_work.path}/main.dart',
    ], cache: '${_work.path}/cache');
    await watched.says(said);
    await watched.tells('The program ended with 0.');
    // No process has a place that another one uses.
    if (leaves) expect(left().single, contains('.'));
    if (i + 1 < steps.length) {
      _write('near.dart', steps[i + 1].$1);
      await watched.says(steps[i + 1].$2);
      await watched.tells('The program ended with 0.');
    }
    if (Platform.isWindows) return;
    expect(await watched.end(), 0);
    if (leaves) expect(left().single, isNot(contains('.')));
  }
}

Future<void> _testGoingOn() async {
  String waiting(int exit) =>
      '''
import 'dart:async';
import 'dart:io';
void main() {
  if (!Platform.isWindows) ProcessSignal.sigterm.watch().listen((_) {
    print('end $exit');
    exitCode = $exit;
    exit($exit);
  });
  print('start $exit');
  Timer.periodic(const Duration(seconds: 1), (_) {});
}
''';
  _write('main.dart', waiting(3));
  final watched = await _Watched.start(['${_work.path}/main.dart']);
  await watched.says('start 3');
  _write('main.dart', 'void main() => missing();');
  // It goes on for as long as there is no other.
  await watched.tells('Waiting for a change.');
  _write('main.dart', waiting(4));
  if (!Platform.isWindows) await watched.says('end 3');
  await watched.says('start 4');
  if (Platform.isWindows) {
    // Ends the program too, which would outlive dartc here.
    _write('main.dart', 'void main() => print(5);');
    return watched.says('5');
  }
  final code = watched.end();
  await watched.says('end 4');
  expect(await code, 4);
  expect(Directory('${_work.path}/programs').listSync(), isEmpty);
}

void main() {
  setUp(() {
    _work = Directory.systemTemp.createTempSync('dartc-watch-test-');
    addTearDown(() => _work.deleteSync(recursive: true));
  });

  test('a program runs again each time that it changes', _testChanges);

  test(
    'the next one goes on from what the last one left',
    _testNextProcess,
    skip: _command.length > 1 ? 'The Dart VM has no snapshots.' : null,
  );

  test('a program that goes on ends for the next', _testGoingOn);
}
