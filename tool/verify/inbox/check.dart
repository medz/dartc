import 'dart:io';

import '../support.dart';

const _tlc = '28db9aefb82351b746c3d87cfab58a9c82ae704ebcc9ee7544b79e68462d6f1b';

/// Checks the bounded inbox model, and which invariant rejects each fault.
///
/// Usage: `dart tool/verify/inbox/check.dart <tla2tools.jar>`
void main(List<String> arguments) {
  if (arguments.length != 1) fail('Usage: check.dart <tla2tools.jar>');
  final jar = File(arguments.single).absolute;
  requireDigest(jar, _tlc);
  final here = File.fromUri(Platform.script).parent.path;
  final config = File('$here/Inbox.cfg').readAsStringSync();
  final work = Directory.systemTemp.createTempSync('dartc-inbox-');
  try {
    for (final (fault, invariant) in [
      ('none', null),
      ('lockOrder', 'Drained'),
      ('omitRelease', 'Ownership'),
      ('failedWake', 'Wake'),
    ]) {
      final cfg = File('${work.path}/$fault.cfg')
        ..writeAsStringSync(config.replaceFirst('"none"', '"$fault"'));
      final run = Process.runSync(Platform.environment['JAVA'] ?? 'java', [
        '-XX:+UseParallelGC',
        '-cp',
        jar.path,
        'tlc2.TLC',
        '-workers',
        '1',
        '-fp',
        '0',
        '-noGenerateSpecTE',
        '-metadir',
        '${work.path}/$fault',
        '-config',
        cfg.path,
        '$here/Inbox.tla',
      ], workingDirectory: work.path);
      final log = '${run.stdout}${run.stderr}';
      if (invariant == null) {
        if (run.exitCode != 0 ||
            !log.contains(
              'Model checking completed. No error has been found.',
            ) ||
            !log.contains('Finished checking temporal properties')) {
          fail(log);
        }
        stdout.writeln(
          RegExp(
            r'\d+ states generated, \d+ distinct states found, 0 states left on queue\.',
          ).firstMatch(log)![0],
        );
        continue;
      }
      if (run.exitCode != 12 ||
          !log.contains('Invariant $invariant is violated.')) {
        fail(log);
      }
      final trace = [
        for (final step in RegExp(
          r'^State \d+: <(\w+)',
          multiLine: true,
        ).allMatches(log))
          step[1]!,
      ];
      const replay = ['Register', 'Enqueue', 'Withdraw', 'Drain', 'Release'];
      if (fault == 'omitRelease' &&
          trace.where(replay.contains).join() != replay.join()) {
        fail('The counterexample no longer matches the native replay: $trace');
      }
      stdout.writeln('$fault: $invariant violated after ${trace.join(' -> ')}');
    }
  } finally {
    work.deleteSync(recursive: true);
  }
}
