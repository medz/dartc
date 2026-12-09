import 'dart:io';

import 'package:dartc_compiler/driver.dart';

/// Replays the pending message at shutdown in two isolated native processes.
Future<void> main() async {
  final here = File.fromUri(Platform.script).parent;
  final sdk = File(Platform.resolvedExecutable).parent.parent;
  final work = Directory.systemTemp.createTempSync('inbox-replay-');
  try {
    final library = '${work.path}/sender';
    final cc = await Process.run('cc', [
      '-std=c11',
      '-Wall',
      '-Wextra',
      '-Werror',
      '-pthread',
      if (Platform.isMacOS) '-dynamiclib' else ...['-shared', '-fPIC'],
      '-I${sdk.path}/include',
      '${here.path}/sender.c',
      '-o',
      library,
    ]);
    if (cc.exitCode != 0) throw StateError('${cc.stderr}');
    final files = await packagedSdkFiles();
    const path = 'native/isolate/from_c.dart';
    const release =
        'case _external || _unmodifiable:\n          _finalizeExternal(copy);';
    final source = files[path]!;
    if (release.allMatches(source).length != 1) {
      throw StateError('cannot identify the pending external-message release');
    }
    final options = CompileOptions(target: hostTarget!);
    for (final omit in [false, true]) {
      final input = sdkFor(options.target, {
        ...files,
        if (omit)
          path: source.replaceFirst(
            release,
            'case _external || _unmodifiable:\n          break;',
          ),
      });
      final image = await buildProgram(
        '${here.path}/probe.dart',
        input,
        options,
      );
      final program = '${work.path}/probe';
      writeProgram(image, program);
      final run = await Process.run(program, [library]);
      final expected = 'closed post=0, releases=${omit ? 0 : 1}';
      if (run.exitCode != 0 ||
          run.stderr != '' ||
          run.stdout != '$expected\n') {
        throw StateError(
          'expected $expected; got ${run.exitCode}: ${run.stdout}${run.stderr}',
        );
      }
      stdout.writeln('${omit ? "omitted release" : "current"}: $expected');
    }
  } finally {
    work.deleteSync(recursive: true);
  }
}
