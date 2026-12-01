import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dartc/compiler.dart';
import 'package:test/test.dart';

void main() {
  final host = hostTarget;
  final libraryName = Platform.isMacOS ? 'libdartc.dylib' : 'libdartc.so';
  final built =
      host != null && File('native/${host.label}/$libraryName').existsSync();
  test(
    'the CLI and compiler API use the bundled compiler',
    () async {
      final directory = Directory.systemTemp.createTempSync('dartc-package-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final source = await _source(directory);
      final options = CompileOptions(
        target: hostTarget!,
        tlsProvider: .boringSsl,
        environment: _Environment({'COLOR': 'green'}),
      );
      // The two independent requests can reach the library from different isolates.
      final (program, library) = await (
        compileProgram(source.path, options),
        compileLibrary(
          source.path,
          .object,
          name: 'answer.o',
          options: options,
        ),
      ).wait;
      expect(library.bytes, isNotEmpty);
      expect(latin1.decode(library.bytes), contains('BoringSSL, revision '));
      expect(library.header, contains('int32_t answer(void)'));
      final executable = File.fromUri(directory.uri.resolve('hello'));
      final cli = await Process.run(Platform.resolvedExecutable, [
        'run',
        'dartc',
        source.path,
        '-DCOLOR=green',
        '--tls-provider=boringssl',
        '-o',
        executable.path,
      ]);
      expect(cli.exitCode, 0, reason: cli.stderr.toString());
      expect(executable.readAsBytesSync(), program);
      final run = await Process.run(executable.path, const []);
      expect((run.exitCode, run.stdout), (0, 'green\n'));

      source.writeAsStringSync('void main() => missing();');
      await expectLater(
        compileProgram(source.path, options),
        throwsA(
          isA<CompileFailure>().having(
            (failure) => failure.problems.first,
            'diagnostic',
            isA<SourceProblem>()
                .having((problem) => problem.line, 'line', 1)
                .having((problem) => problem.column, 'column', 16)
                .having(
                  (problem) => problem.message,
                  'message',
                  contains('missing'),
                ),
          ),
        ),
      );
    },
    skip: built || Platform.environment['DARTC_DISTRIBUTION'] == '1'
        ? false
        : 'Build the release libraries to test the distribution.',
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

// A caller's map can belong to its isolate. Only the entries travel.
@pragma('vm:isolate-unsendable')
final class _Environment(super.map) extends MapView<String, String>;

Future<File> _source(Directory directory) async {
  // This is a consumer project with only the public package in scope.
  final interop = (await Isolate.resolvePackageUri(
    Uri.parse('package:dartc/interop.dart'),
  ))!;
  File.fromUri(directory.uri.resolve('.dart_tool/package_config.json'))
    ..createSync(recursive: true)
    ..writeAsStringSync(
      jsonEncode({
        'configVersion': 2,
        'packages': [
          {
            'name': 'dartc',
            'rootUri': interop.resolve('../').toString(),
            'packageUri': 'lib/',
            'languageVersion': '3.14',
          },
        ],
      }),
    );
  return File.fromUri(directory.uri.resolve('source.dart'))
    ..writeAsStringSync("""
import 'dart:ffi';
import 'dart:io';
import 'package:dartc/interop.dart';
@Export<Int32 Function()>()
int answer() {
  try {
    SecurityContext().usePrivateKeyBytes([]);
    return 0;
  } on ArgumentError {
    return 42;
  }
}
void main() {
  if (answer() == 42) print(const String.fromEnvironment('COLOR'));
}
""");
}
