@TestOn('!windows')
@Tags(['native'])
library;

import 'dart:convert';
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

/// A program that tells its number, waits for the signal that its argument
/// names, and then takes a moment to end.
const _server = r'''
import 'dart:io';
Future<void> main(List<String> arguments) async {
  final signal = arguments.single == 'INT'
      ? ProcessSignal.sigint
      : ProcessSignal.sigterm;
  final signals = signal.watch().first;
  print(pid);
  await signals;
  await Future<void>.delayed(const Duration(milliseconds: 200));
  print('closed');
  exitCode = 3;
}
''';

/// Starts `dartc run` with [arguments]. The program lies below [_work].
Future<Process> _run(String source, [List<String> arguments = const []]) {
  final path = '${_work.path}/main.dart';
  File(path).writeAsStringSync(source);
  final programs = Directory('${_work.path}/programs')..createSync();
  return Process.start(
    _command.first,
    [..._command.skip(1), 'run', path, ...arguments],
    environment: {'TMPDIR': programs.path},
  );
}

void _expectNothingLeft() =>
    expect(Directory('${_work.path}/programs').listSync(), isEmpty);

void main() {
  setUp(() {
    _work = Directory.systemTemp.createTempSync('dartc-run-test-');
    addTearDown(() => _work.deleteSync(recursive: true));
  });

  test('an interrupt lets the program end first', () async {
    final process = await _run(_server, ['INT']);
    final lines = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .asBroadcastStream();
    final last = lines.last, program = int.parse(await lines.first);
    // A terminal interrupts both.
    process.kill(.sigint);
    Process.killPid(program, .sigint);
    expect(await last, 'closed');
    expect(await process.exitCode, 3);
    _expectNothingLeft();
  });

  test('a program is asked to end when dartc is', () async {
    final process = await _run(_server, ['TERM']);
    final lines = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .asBroadcastStream();
    final last = lines.last;
    await lines.first;
    process.kill();
    expect(await last, 'closed');
    expect(await process.exitCode, 3);
    _expectNothingLeft();
  });

  test('a program is asked to end that has hardly started', () async {
    final process = await _run(
      "import 'dart:io'; void main() => sleep(const Duration(minutes: 1));",
    );
    // dartc makes the directory before it starts the program.
    final programs = Directory('${_work.path}/programs');
    while (programs.listSync().isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    process.kill();
    expect(await process.exitCode, 143);
    _expectNothingLeft();
  });

  for (final (name, source, code) in [
    (
      'that deletes itself',
      "import 'dart:io'; void main() { exitCode = 4; "
          'File(Platform.resolvedExecutable).parent'
          '.deleteSync(recursive: true); }',
      4,
    ),
    (
      'that a signal ends',
      "import 'dart:io'; void main() { "
          'Process.killPid(pid, .sigkill); sleep(const Duration(minutes: 1)); }',
      137,
    ),
    ('with an exception', "void main() => throw 'none';", 1),
    ('with an error', "void main() => none;", 1),
  ]) {
    test('nothing is left of a program $name', () async {
      final process = await _run(source);
      await process.stdout.drain<void>();
      await process.stderr.drain<void>();
      expect(await process.exitCode, code);
      _expectNothingLeft();
    });
  }
}
