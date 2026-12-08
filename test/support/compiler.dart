import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/source.dart';
import 'package:dartc_compiler/translate.dart';
import 'package:test/test.dart';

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
