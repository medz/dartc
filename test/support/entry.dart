/// Runs the command `dartc` with a server of packages.
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../../pub/dartc_packages/test/support/server.dart';

final builtDartc = Platform.environment['DARTC'];

/// The program and first arguments of `dartc`: the one that `DARTC` names, or
/// else that of this checkout.
final _command = switch (builtDartc) {
  final built? => [built],
  null => [
    Platform.resolvedExecutable,
    File('pub/dartc_command/bin/dartc.dart').absolute.path,
  ],
};
late Directory work;
late PackageServer server;

/// Where packages come from, also once the [server] is closed.
late String url;

void write(String name, String text) => File('${work.path}/$name')
  ..createSync(recursive: true)
  ..writeAsStringSync(text);

/// What dartc says to [arguments] in [directory], and its exit code. Nobody
/// answers what it asks.
Future<(int, String, String)> dartc(
  List<String> arguments, {
  String directory = 'app',
  Map<String, String> environment = const {},
}) async {
  final result = await Process.run(
    _command.first,
    [..._command.skip(1), ...arguments],
    workingDirectory: '${work.path}/$directory',
    environment: {
      'PUB_HOSTED_URL': url,
      'PUB_CACHE': '${work.path}/pub',
      'DARTC_CACHE': '${work.path}/cache',
      ...environment,
    },
  );
  return (result.exitCode, '${result.stdout}', '${result.stderr}');
}

/// Offers a package whose [programs] each tell their name, its version and
/// their arguments.
void offer(
  String name,
  String version,
  List<String> programs, {
  Map<String, String?> executables = const {},
}) => server.add(
  name,
  version,
  archive: archiveOf({
    'pubspec.yaml': jsonEncode({
      'name': name,
      'version': version,
      'environment': {'sdk': '^3.0.0'},
      'executables': executables,
    }),
    'lib/$name.dart': 'const version = "$version";\n',
    for (final program in programs)
      'bin/$program.dart':
          'import "package:$name/$name.dart";\n'
          'void main(List<String> all) => print("$program \$version \$all");\n',
  }),
);

const environment = 'environment: {sdk: ^3.14.0}\n';
const app = 'name: app\n$environment';

/// Starts the server for one test, with a directory to work in.
Future<void> startServer() async {
  final made = Directory.systemTemp.createTempSync('dartc-entry-');
  work = Directory(made.resolveSymbolicLinksSync());
  Directory('${work.path}/none').createSync();
  server = await PackageServer.start();
  url = server.url;
  addTearDown(() async {
    await server.close();
    work.deleteSync(recursive: true);
  });
}

/// Offers a `package:test` that runs `main` and nothing else.
void offerTest() {
  server
    ..add(
      'test',
      '1.0.0',
      archive: archiveOf({
        'pubspec.yaml': 'name: test\nversion: 1.0.0\n$environment',
        'lib/test.dart': '''
class Timeout {}
void group(String name, void Function() body, {Timeout? timeout}) => body();
''',
      }),
    )
    ..add(
      'test_core',
      '1.0.0',
      archive: archiveOf({
        'pubspec.yaml': 'name: test_core\nversion: 1.0.0\n$environment',
        'lib/src/direct_run.dart': '''
Future<bool> directRunTests(Future<void> Function() run) =>
    run().then((_) => true);
''',
      }),
    );
}
