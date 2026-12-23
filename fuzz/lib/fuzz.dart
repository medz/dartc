/// Differential testing of dartc against the official `dart`.
library;

import 'dart:async';
import 'dart:io';

import 'package:dartc/compiler_api.dart' show CompileFailure, hostTarget;
import 'package:dartc_compiler/driver.dart';

export 'generate.dart';

/// What dartc made of a program, compared with the official `dart`.
sealed class Verdict();

/// Both printed the same, also when dartc's collected at every allocation.
final class Agreed() extends Verdict;

/// dartc does not support the program yet, which is allowed.
final class Refused(final String reason) extends Verdict;

/// dartc disagrees with the official `dart`.
final class Disagreed(final String difference) extends Verdict;

/// The official `dart` rejected the program, so the generator is wrong.
final class Invalid(final String errors) extends Verdict;

/// Judges programs in [work], with the official `dart` that runs this.
final class Judge(final Directory work) {
  /// The host, which runs what dartc builds; `pub/` refuses hosts it does
  /// not build for yet.
  static final _target = hostTarget!;
  final _sdk = packagedSdk(_target);
  var _count = 0;

  Future<Verdict> judge(String source) async {
    final path = '${work.path}/p${_count++}.dart';
    File(path).writeAsStringSync(source);
    final official = await Process.run(Platform.resolvedExecutable, [
      'run',
      path,
    ]);
    if (official.exitCode != 0) return Invalid('${official.stderr}');
    final expected = official.stdout as String;
    final verdict = await _compare(path, expected, collectsAlways: false);
    return verdict is Agreed
        ? _compare(path, expected, collectsAlways: true)
        : verdict;
  }

  Future<Verdict> _compare(
    String path,
    String expected, {
    required bool collectsAlways,
  }) async {
    try {
      final built = await buildExecutable(
        path,
        await _sdk,
        CompileOptions(target: _target, collectsAlways: collectsAlways),
        onlySsa: true,
      );
      writeProgram(built.bytes, '$path.exe');
    } on CompileFailure catch (failure) {
      final unsupported = failure.problems.every(
        (problem) => problem.message.startsWith('Not supported yet: '),
      );
      final first = failure.problems.first.message;
      return unsupported
          ? Refused(first.substring(0, first.indexOf(' (')))
          : Disagreed('dartc reported:\n$failure');
    } on Object catch (error, stack) {
      return Disagreed('dartc crashed: $error\n$stack');
    }
    final run = await _run('$path.exe');
    return (run.exitCode, run.stdout) == (0, expected)
        ? Agreed()
        : Disagreed(
            'official dart printed:\n$expected'
            'dartc${collectsAlways ? ', always collecting,' : ''} exited ${run.exitCode} after printing:\n${run.stdout}'
            '${run.stderr}',
          );
  }

  Future<ProcessResult> _run(String executable) async {
    final process = await Process.start(executable, const []);
    final output = process.stdout.transform(systemEncoding.decoder).join();
    final errors = process.stderr.transform(systemEncoding.decoder).join();
    final code = await process.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    return ProcessResult(process.pid, code, await output, await errors);
  }

  /// [source] without each line that the disagreement remains without.
  Future<String> reduce(String source) async {
    var lines = source.split('\n');
    for (var changed = true; changed;) {
      changed = false;
      for (var i = lines.length - 1; i >= 0; i--) {
        final candidate = [...lines]..removeAt(i);
        if (await judge(candidate.join('\n')) is Disagreed) {
          lines = candidate;
          changed = true;
        }
      }
    }
    return lines.join('\n');
  }
}
