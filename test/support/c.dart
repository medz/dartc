import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:test/test.dart';

/// Compiles C with [arguments]: with GCC where a Windows for x64 has it, on
/// other machines of Windows with what uses the libraries of Microsoft, and
/// else with the compiler of the system.
Future<void> compileC(List<String> arguments) async {
  final (compiler, more) = switch (Abi.current()) {
    .windowsX64 => (
      'gcc',
      [
        // The library of GCC for it lacks what is new.
        '${Platform.environment['SystemRoot']}\\System32\\ws2_32.dll',
        '-static',
      ],
    ),
    .windowsArm64 => ('clang', ['-I', 'test/windows/include', '-lws2_32']),
    _ => ('cc', ['-Wall', '-Werror', '-fPIC']),
  };
  final run = await Process.run(compiler, [
    ...arguments,
    ...more,
    if (compiler != 'clang') '-pthread',
  ]);
  expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
}

/// Compiles the C at [source] to the shared library [output], which gives all
/// that it defines for others.
Future<void> compileSharedC(String source, String output) async {
  final definitions = '$output.def';
  if (Abi.current() == .windowsArm64) {
    // Only GCC exports what no list names.
    final names = RegExp(
      r'^(?!static|typedef|_|#)\w[\w *]*?(\w+)\(',
      multiLine: true,
    ).allMatches(File(source).readAsStringSync());
    File(definitions)
        .writeAsStringSync(['EXPORTS', for (final n in names) n[1]].join('\n'));
  }
  await compileC([
    Platform.isMacOS ? '-dynamiclib' : '-shared',
    source,
    ...['-o', output],
    if (File(definitions).existsSync()) ...['-Xlinker', '/DEF:$definitions'],
  ]);
}
