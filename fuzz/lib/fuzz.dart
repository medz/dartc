/// Differential testing of dartc against the official `dart`.
library;

import 'dart:async';
import 'dart:io';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_command/dartc_command.dart';
import 'package:dartc_sources/dartc_sources.dart';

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
  /// The host, which runs what dartc builds.
  static final _target = hostTarget!;
  final _libraries = StandardLibraries.read(
    Directory.current.uri.resolve('../'),
  );
  late final _sources = Sources(
    work.resolveSymbolicLinksSync(),
    _libraries,
    packages: Directory.current.uri
        .resolve('../.dart_tool/package_config.json')
        .toFilePath(),
  );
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
        _libraries,
        CompileOptions(target: _target, collectsAlways: collectsAlways),
        program: await _sources.load(File(path).resolveSymbolicLinksSync()),
      );
      writeProgram(built.bytes, '$path.exe');
    } on CompileFailure catch (failure) {
      final unsupported = failure.problems.every(
        (problem) => problem.message.startsWith('Not supported yet: '),
      );
      final first = failure.problems.first.message;
      return unsupported
          ? Refused(first)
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

  /// [source] without the lines that the disagreement remains without, at
  /// first many at a time.
  Future<String> reduce(String source) async {
    var lines = source.split('\n');
    for (var size = lines.length ~/ 2; size > 0;) {
      var changed = false;
      for (var i = lines.length - size; i >= 0; i -= size) {
        final candidate = [...lines]..removeRange(i, i + size);
        if (await judge(candidate.join('\n')) is Disagreed) {
          lines = candidate;
          changed = true;
        }
      }
      if (size > 1 || !changed) size ~/= 2;
    }
    return lines.join('\n');
  }
}
