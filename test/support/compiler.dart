import 'dart:io';

import 'package:dartc/compiler_api.dart' show Optimization;
import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/source.dart';
import 'package:dartc_compiler/translate.dart';
import 'package:test/test.dart';

import 'hosts.dart';

/// Builds the native fixtures consumed by the record projection tests.
Future<void> main() async {
  final source = Directory('test/driver/record_projection')
      .resolveSymbolicLinksSync();
  const output = 'build/test/record_projection';
  final host = Host.native;
  if (host == null || host.target != .macosArm64) {
    throw UnsupportedError(
      'The record projection fixtures require macOS ARM64.',
    );
  }
  final sdk = await packagedSdk(host.target);
  for (final optimized in [false, true]) {
    final mode = '$output/mir-$optimized';
    final options = CompileOptions(
      target: host.target,
      experimentalSsa: true,
      optimizations: {
        for (final pass in Optimization.values)
          if (optimized || pass != .simplifyMir) pass,
      },
    );
    for (final (name, body) in [('direct', 'directSum'), ('local', 'sum')]) {
      final input = File('$source/$name.dart');
      final work = Directory('$mode/$name')..createSync(recursive: true);
      final object = await buildLibrary(
        input.path,
        .object,
        sdk,
        name: 'sum.o',
        options: options,
        ssaContract: SsaObjectContract(
          requiredBodies: {(library: '${input.uri}', name: body)},
        ),
      );
      File('${work.path}/sum.o').writeAsBytesSync(object.bytes);
      File('${work.path}/sum.h').writeAsStringSync(object.header);
      final link = host.compileC([
        '-Wall',
        '-Werror',
        '-I.',
        '$source/caller.c',
        'sum.o',
        '-o',
        'caller',
      ], work.path);
      if (link.exitCode != 0) throw StateError('$name: ${link.stderr}');
    }
    for (final (name, owner) in [
      ('effects', ExecutableBackend.ssa),
      ('throwing', ExecutableBackend.legacy),
      ('escape', ExecutableBackend.legacy),
    ]) {
      final input = File('$source/$name.dart');
      final program = await buildExecutable(
        input.path,
        sdk,
        options,
        contract: owner == .ssa
            ? SsaExecutableContract(
                requiredBodies: {(library: '${input.uri}', name: 'main')},
              )
            : null,
      );
      if (program.backend != owner) {
        throw StateError(
          '$mode/$name: expected ${owner.name}, got ${program.backend.name}',
        );
      }
      writeProgram(program.bytes, '$mode/$name');
      stdout.writeln('$mode/$name: ${program.backend.name}');
    }
  }
}

/// The SDK running the tests.
final String hostSdk = File(Platform.resolvedExecutable).parent.parent.path;

/// Writes [files] to a fresh directory, removed after the test.
Directory writeSources(Map<String, String> files) {
  final directory = Directory(
    Directory.systemTemp
        .createTempSync('dartc-source-')
        .resolveSymbolicLinksSync(),
  );
  addTearDown(() => directory.deleteSync(recursive: true));
  files.forEach((name, text) {
    File('${directory.path}/$name')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(text);
  });
  return directory;
}

/// A directory with [files] that can use this package.
Directory writePackageSources(Map<String, String> files) {
  final config = File('.dart_tool/package_config.json').readAsStringSync();
  return writeSources({
    ...files,
    '.dart_tool/package_config.json': config.replaceFirst(
      '"rootUri": "../"',
      '"rootUri": "${Directory.current.uri}"',
    ),
  });
}

Future<SourceProgram> load(String source) async {
  final directory = writeSources({'main.dart': source});
  return loadProgram('${directory.path}/main.dart', sdk: await packagedSdk());
}

Future<HirModule> translate(String source) async =>
    translateProgram(await load(source));

/// Matches a failure whose problems print as [problems] after their file name.
Matcher failsWith(List<String> problems) => throwsA(
  isA<CompileFailure>().having(
    (failure) => [
      for (final problem in failure.problems)
        '$problem'.substring(problem.path.lastIndexOf('/') + 1),
    ],
    'problems',
    problems,
  ),
);
