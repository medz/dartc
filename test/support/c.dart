import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:test/test.dart';

import 'compile.dart';

/// Compiles C with [arguments]: with GCC where a Windows for x64 has it, on
/// other machines of Windows with what uses the libraries of Microsoft, and
/// else with the compiler of the system.
Future<void> compileC(List<String> arguments) async {
  final (compiler, more) = switch (Abi.current()) {
    .windowsX64 => (
      'gcc',
      [
        ...['-idirafter', 'test/windows/include'],
        // The library of GCC for it lacks what is new.
        '${Platform.environment['SystemRoot']}\\System32\\ws2_32.dll',
        '-static',
      ],
    ),
    .windowsArm64 => (
      'clang',
      ['-idirafter', 'test/windows/include', '-lws2_32'],
    ),
    _ => ('cc', ['-Wall', '-Werror', '-fPIC']),
  };
  final run = await Process.run(compiler, [
    ...arguments,
    ...more,
    if (compiler != 'clang') '-pthread',
  ]);
  expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
}

/// Compiles the C or object at [source] to the shared library [output], which
/// gives [exports] to others, or all that the C defines.
Future<void> compileSharedC(
  String source,
  String output, {
  List<String>? exports,
}) async {
  final definitions = '$output.def';
  if (Abi.current() == .windowsArm64) {
    // Only GCC exports what no list names.
    final names =
        exports ??
        [
          for (final name in RegExp(
            r'^(?!static|typedef|_|#)\w[\w *]*?\b(?!_)(\w+)\(',
            multiLine: true,
          ).allMatches(File(source).readAsStringSync()))
            name[1]!,
        ];
    File(definitions).writeAsStringSync(['EXPORTS', ...names].join('\n'));
  }
  await compileC([
    Platform.isMacOS ? '-dynamiclib' : '-shared',
    source,
    ...['-o', output],
    if (File(definitions).existsSync()) ...['-Xlinker', '/DEF:$definitions'],
  ]);
}

/// Builds the library at [source] into [directory] with its header, where SSA
/// has to give the functions called [bodies]. Gives what C links.
Future<String> buildForC(
  String source,
  LibraryKind kind, {
  required String directory,
  required CompileOptions options,
  required List<String> bodies,
}) async {
  final name = File(source).uri.pathSegments.last.split('.').first;
  final path = '$directory/$name.${kind.extension}';
  final (
    :bytes,
    :header,
    :linkedNames,
    backend: _,
    fallback: _,
  ) = await buildLibrary(
    source,
    kind,
    await packagedSdk(target),
    name: path,
    options: options,
    ssaContract: SsaObjectContract(
      requiredBodies: {
        for (final body in bodies) (library: '${Uri.file(source)}', name: body),
      },
    ),
  );
  writeLibrary(bytes, linkedNames, path, kind);
  File('$directory/$name.h').writeAsStringSync(header);
  return linkedBy(path);
}

/// What C links to call the library at [path].
String linkedBy(String path) => path.replaceFirst(RegExp(r'\.dll$'), '.lib');

extension LibraryNames on LibraryKind {
  /// What ends the names of such files on this host.
  String get extension => switch (this) {
    .object => Platform.isWindows ? 'obj' : 'o',
    .static => Platform.isWindows ? 'lib' : 'a',
    .shared =>
      Platform.isWindows
          ? 'dll'
          : Platform.isMacOS
          ? 'dylib'
          : 'so',
  };
}
