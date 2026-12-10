import 'dart:io';

import 'package:test/test.dart';

import 'process.dart';

void main() {
  final place = Directory.systemTemp.path;

  test('a command gets its input and reports output and status', () async {
    final run = await runBounded(
      ['/bin/sh', '-c', r'read line; echo "out $line"; echo err >&2; exit 3'],
      workingDirectory: place,
      input: 'in\n',
    );
    expect(run, (code: 3, output: 'out in\n', errors: 'err\n'));
  });

  test('a signal gives a negative code', () async {
    final run = await runBounded([
      '/bin/sh',
      '-c',
      r'kill -ABRT $$',
    ], workingDirectory: place);
    expect(run.code, -ProcessSignal.sigabrt.signalNumber);
  });

  test('startup and the deadline are bounded', () async {
    await expectLater(
      runBounded(['/nonexistent/dartc-test'], workingDirectory: place),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          allOf(contains('Startup failed'), contains('Rerun:')),
        ),
      ),
    );
    await expectLater(
      runBounded(
        ['/bin/sleep', '30'],
        workingDirectory: place,
        input: 'x' * 131072,
        limit: const Duration(milliseconds: 200),
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('an exited parent cannot leave a descendant running', () async {
    final directory = Directory.systemTemp.createTempSync();
    addTearDown(() => directory.deleteSync(recursive: true));
    final heartbeat = File('${directory.path}/beat');
    await expectLater(
      runBounded([
        '/bin/sh',
        '-c',
        r'(while :; do printf x >> "$1"; sleep 0.05; done) & sleep 0.2',
        'fixture',
        heartbeat.path,
      ], workingDirectory: place),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('surviving descendant'),
        ),
      ),
    );
    final before = heartbeat.readAsBytesSync();
    expect(before, isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(heartbeat.readAsBytesSync(), before);
  });

  test('standard output can start full and nonblocking', () async {
    final run = await runBounded(
      ['/bin/echo', 'dropped'],
      workingDirectory: place,
      fullStdout: true,
    );
    expect(run.code, isNot(0));
    expect(run.output, isEmpty);
    expect(run.errors, contains('Resource temporarily unavailable'));
  });
}
