import 'dart:convert';
import 'dart:io';

import 'package:dartc_packages/dartc_packages.dart';
import 'package:test/test.dart';

import 'server.dart';

late PackageServer server;
late Directory work;

String path(String name) => '${work.path}/$name';
String read(String name) => File(path(name)).readAsStringSync();
void write(String name, String text) => File(path(name))
  ..createSync(recursive: true)
  ..writeAsStringSync(text);

/// Writes a package that depends on [needs].
void package(
  String at,
  String name,
  Map<String, Object?> needs, [
  Map<String, Object?> more = const {},
]) => write(
  '$at/pubspec.yaml',
  jsonEncode({
    'name': name,
    'environment': {'sdk': '^3.14.0'},
    'dependencies': needs,
    ...more,
  }),
);
Object hosted([String version = 'any']) => {
  'hosted': server.url,
  'version': version,
};

/// Gets the packages of the one at [at], after [change], and gives what changed
/// and how many there are.
Future<List<String>> get({
  String at = 'app',
  bool keepsLock = false,
  bool needsLock = false,
  Change change = const Change(),
}) async {
  final Outcome(:named, :others, :count) = await getPackages(
    path(at),
    language: '3.14',
    keepsLock: keepsLock,
    needsLock: needsLock,
    change: change,
    cache: path('cache'),
  );
  return [...named, ...others, '$count'];
}

Matcher fails(Object message) =>
    throwsA(isA<Exception>().having((it) => '$it', 'text', message));

/// The root of each package, and its version of the language.
Map<String, (String, String)> configured([String at = 'app']) => {
  for (final package
      in (jsonDecode(read('$at/.dart_tool/package_config.json'))
              as Map<String, Object?>)['packages']!
          as List<Object?>)
    if (package case {
      'name': final String name,
      'rootUri': final String root,
      'languageVersion': final String language,
    })
      name: (root, language),
};

/// Gives each test a [server] and an empty directory to [work] in.
void useProject() {
  setUp(() async {
    server = await PackageServer.start();
    // What a system calls its directory for this can be a link.
    final made = Directory.systemTemp.createTempSync('dartc_packages_');
    work = Directory(made.resolveSymbolicLinksSync());
  });

  tearDown(() async {
    await server.close();
    work.deleteSync(recursive: true);
  });
}
