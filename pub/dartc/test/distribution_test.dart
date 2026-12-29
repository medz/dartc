import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dartc/compiler.dart';
import 'package:test/test.dart';

void main() {
  final host = hostTarget;
  final libraryName = Platform.isMacOS
      ? 'libdartc.dylib'
      : Platform.isWindows
      ? 'dartc.dll'
      : 'libdartc.so';
  final built =
      host != null && File('native/${host.label}/$libraryName').existsSync();
  final skip = built
      ? false
      : 'Build the release libraries with tool/build.dart.';
  test('a build needs at least one thread', _checkThreads);
  test('the CLI asks a server for packages', _askServer, skip: skip);
  test('the CLI and compiler API use the bundled compiler', () async {
    final directory = Directory.systemTemp.createTempSync('dartc-package-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final source = await _source(directory);
    final options = CompileOptions(
      target: hostTarget!,
      define: _Environment({'COLOR': 'green'}),
    );
    // The two independent requests can reach the library from different isolates.
    final (program, library) = await (
      compileProgram(source.path, options),
      compileLibrary(source.path, .object, name: 'answer.o', options: options),
    ).wait;
    expect(library.bytes, isNotEmpty);
    expect(library.header, contains('int32_t answer(void)'));
    final executable = File.fromUri(
      directory.uri.resolve(Platform.isWindows ? 'hello.exe' : 'hello'),
    );
    final cli = await Process.run(Platform.resolvedExecutable, [
      ...['run', 'dartc', 'build', source.path, '-DCOLOR=green'],
      ...['-o', executable.path],
    ]);
    expect(cli.exitCode, 0, reason: cli.stderr.toString());
    expect(executable.readAsBytesSync(), program);
    final run = await Process.run(executable.path, const []);
    expect((run.exitCode, run.stdout), (0, 'green${Platform.lineTerminator}'));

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
  }, skip: skip);

  test(
    'a request that names no target is for this machine',
    _checkTargets,
    skip: skip,
    // Six builds take longer than the usual time on a slow machine.
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'the API makes the library for an app that the CLI makes',
    _compareLibraries,
    skip: skip,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

/// A server without packages answers the library, which starts no isolates.
Future<void> _askServer() async {
  final server = await HttpServer.bind('localhost', 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) {
    request.response
      ..statusCode = HttpStatus.notFound
      ..close();
  });
  final directory = Directory.systemTemp.createTempSync('dartc-package-');
  addTearDown(() => directory.deleteSync(recursive: true));
  final at = directory.uri;
  File.fromUri(at.resolve('pubspec.yaml')).writeAsStringSync("""
name: app
environment: {sdk: ^3.14.0}
dependencies:
  nowhere: {hosted: 'http://localhost:${server.port}', version: any}
""");
  final source = File.fromUri(at.resolve('app.dart'))
    ..writeAsStringSync('void main() {}');
  final run = await Process.run(Platform.resolvedExecutable, [
    ...['run', 'dartc', 'build', source.path, '-o', '${source.path}.exe'],
  ]);
  expect(run.exitCode, 1);
  expect(run.stderr, contains('nowhere from http://localhost'));
}

Future<void> _compareLibraries() async {
  final directory = Directory.systemTemp.createTempSync('dartc-package-');
  addTearDown(() => directory.deleteSync(recursive: true));
  final source = (await _source(directory))
    ..writeAsStringSync("""
import 'dart:ffi';
import 'package:dartc/interop.dart';
@Export<Int32 Function()>()
int answer() => 42;
""");
  for (final (target, kind) in [
    (Target.iosArm64, LibraryKind.static),
    (Target.iosSimulatorArm64, LibraryKind.static),
    (Target.androidArm64, LibraryKind.shared),
    (Target.androidX64, LibraryKind.shared),
  ]) {
    final file = File.fromUri(directory.uri.resolve('library'));
    final cli = await Process.run(Platform.resolvedExecutable, [
      ...['run', 'dartc', 'build', source.path, '--emit', kind.name],
      ...['--target', target.label, '-o', file.path],
    ]);
    expect(cli.exitCode, 0, reason: '${cli.stderr}');
    final library = await compileLibrary(
      source.path,
      kind,
      name: file.path,
      options: CompileOptions(target: target),
    );
    expect(library.bytes, file.readAsBytesSync());
  }
}

/// The format and the machine of what is made for each target.
const _kinds = {
  Target.macosArm64: ('Mach-O', 0x100000c),
  Target.macosX64: ('Mach-O', 0x1000007),
  Target.linuxArm64: ('ELF', 183),
  Target.linuxX64: ('ELF', 62),
  Target.windowsArm64: ('COFF', 0xaa64),
  Target.windowsX64: ('COFF', 0x8664),
};

void _checkThreads() {
  const options = CompileOptions(target: .linuxX64, threads: 0);
  expect(() => compileProgram('main.dart', options), throwsRangeError);
}

/// Requests a program and an object without a target and for another machine.
Future<void> _checkTargets() async {
  final directory = Directory.systemTemp.createTempSync('dartc-package-');
  addTearDown(() => directory.deleteSync(recursive: true));
  final path = (await _source(directory)).path;
  final other = hostTarget == .linuxX64 ? Target.macosArm64 : Target.linuxX64;
  for (final (options, target) in [
    (const CompileOptions(), hostTarget),
    (const CompileOptions(threads: 1), hostTarget),
    (CompileOptions(target: other), other),
  ]) {
    final program = await compileProgram(path, options);
    final library = await compileLibrary(
      path,
      .object,
      name: 'answer.o',
      options: options,
    );
    final kind = _kinds[target];
    expect((_kind(program), _kind(library.bytes)), (kind, kind));
  }
}

/// The format of an image or object, and the machine that it names.
(String, int) _kind(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  return switch (data.getUint32(0, .little)) {
    0xfeedfacf => ('Mach-O', data.getUint32(4, .little)),
    0x464c457f => ('ELF', data.getUint16(18, .little)),
    final start when start & 0xffff == 0x5a4d => (
      'COFF',
      data.getUint16(data.getUint32(0x3c, .little) + 4, .little),
    ),
    final start => ('COFF', start & 0xffff),
  };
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
  } on TlsException {
    return 42;
  }
}
void main() {
  if (answer() == 42) print(const String.fromEnvironment('COLOR'));
}
""");
}
