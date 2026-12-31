@Tags(['native'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/c.dart';
import 'support/compile.dart';

/// Where `tool/build.dart --library` or a release put the library of dartc.
final _built = Platform.environment['DARTC_LIBRARY'];

late final Directory _work;

/// What the code of dartc needs of Windows besides what every program links.
const _ofWindows = ['-liphlpapi', '-ldnsapi', '-lbcrypt', '-lntdll'];

/// C programs compile Dart with the library of dartc, in every form of it.
void main() {
  group('the library of dartc', () {
    setUpAll(() async {
      _work = Directory.systemTemp.createTempSync('dartc-compiler-library-');
      _write('hello.dart', "void main() => print('hello');\n");
      _write('wrong.dart', 'void main() => missing();\n');
      for (final kind in LibraryKind.values) {
        // The host finds a shared library beside itself.
        final directory = Directory(_path(kind.name))..createSync();
        for (final file in Directory(_built!).listSync()) {
          if (file is! File) continue;
          final name = file.uri.pathSegments.last;
          if (name == _nameOf(kind) || name == 'dartc.lib') {
            file.copySync('${directory.path}/$name');
          }
        }
        await compileC([
          ...['-I', 'tool/library', 'test/compiler_library/host.c'],
          linkedBy('${directory.path}/${_nameOf(kind)}'),
          ...['-o', '${directory.path}/host.exe'],
          if (kind == .shared && !Platform.isWindows)
            '-Wl,-rpath,${directory.path}',
          if (Platform.isWindows) ..._ofWindows,
        ]);
      }
    });
    tearDownAll(() => _work.deleteSync(recursive: true));
    for (final kind in LibraryKind.values) {
      group('as ${kind.name}', () => _calls(kind));
    }
    test('is loaded and unloaded', _loads);
    test('fails where no thread is left', _crowded, testOn: 'linux');
    test('compiles with its example', _example);
  }, skip: _built == null ? 'DARTC_LIBRARY names no directory.' : false);
}

void _calls(LibraryKind kind) {
  Future<String> host(List<String> arguments) =>
      _run('${_path(kind.name)}/host.exe', arguments);

  test('compiles, and says what is wrong', () async {
    final output = _path('${kind.name}/hello.exe');
    expect(
      await host(['twice', 'build', _path('hello.dart'), '-o', output]),
      '''
exit 0
exit 0
''',
    );
    await expectRuns(output, output: 'hello\n');
    final told = await host([
      ...['twice', 'check', _path('wrong.dart'), '--diagnostics=json'],
    ]);
    final [first, code, second, again] = const LineSplitter().convert(told);
    expect((code, again, second), ('exit 1', 'exit 1', first));
    expect(first, startsWith('2: {'));
    final problem = jsonDecode(first.substring(3)) as Map<String, Object?>;
    expect((problem['line'], problem['column']), (1, 16));
  });

  test('has only what a library needs', () async {
    expect(await host(['twice', '--help']), contains('  check '));
    for (final arguments in [
      <String>[],
      ['run', _path('hello.dart')],
      ['create', _path('new')],
    ]) {
      expect(
        await host(['twice', ...arguments]),
        allOf(startsWith('2: The library of dartc has only'), endsWith('64\n')),
      );
    }
    expect(Directory(_path('new')).existsSync(), isFalse);
  });

  test('works without anyone to tell, and not inside of a call', () async {
    expect(await host(['nowhere', '--version']), 'returned\n');
    expect(await host(['inside', '--version']), 'inside 70\nexit 0\n');
  });

  test('compiles one project to one file on four threads', () async {
    _write('${kind.name}/app/pubspec.yaml', '''
name: app
environment: {sdk: ^3.14.0}
''');
    _write('${kind.name}/app/bin/app.dart', "void main() => print('app');\n");
    final app = _path('${kind.name}/app');
    final output = '$app/app.exe';
    expect(
      await host(['threads', 'build', '$app/bin/app.dart', '-o', output]),
      'joined\n',
    );
    await expectRuns(output, output: 'app\n');
    // Nothing is left of what they wrote on the way.
    expect([
      for (final file in Directory(app).listSync(recursive: true))
        if (file.path.contains('.tmp-')) file.path,
    ], isEmpty);
  });

  test('compiles in a host that ignores its children', () async {
    final output = _path('${kind.name}/childless');
    expect(
      await host(['childless', 'build', _path('hello.dart'), '-o', output]),
      'exit 0\n',
    );
    await expectRuns(output, output: 'hello\n');
  }, testOn: '!windows');
}

Future<void> _loads() async {
  final loader = _path('loader.exe');
  await compileC([
    ...['-I', 'tool/library', 'test/compiler_library/loader.c', '-o', loader],
    if (Platform.isLinux) '-ldl',
  ]);
  final library = '$_built/${_nameOf(.shared)}';
  expect(
    await _run(loader, [
      ...[library, 'build', _path('hello.dart'), '-o', _path('loaded.exe')],
    ]),
    'exit 0\nexit 0\nexit 0\nunloaded\n',
  );
  // Nobody answers what it asks, and what waited for that does not stay.
  _write('lost/pubspec.yaml', '''
name: lost
environment: {sdk: ^3.14.0}
dependencies: {a: any, b: any, c: any}
''');
  _write('lost/bin/lost.dart', 'void main() {}\n');
  final server = await ServerSocket.bind('localhost', 0);
  final url = 'http://localhost:${server.port}';
  await server.close();
  expect(
    await _run(
      loader,
      [library, 'build', _path('lost/bin/lost.dart'), '-o', _path('lost.exe')],
      environment: {'PUB_HOSTED_URL': url, 'PUB_CACHE': _path('cache')},
    ),
    'exit 1\nexit 1\nexit 1\nunloaded\n',
  );
}

/// The next call works, once there are threads again.
Future<void> _crowded() async {
  final host = _path('crowded.exe');
  await compileC([
    ...['-I', 'tool/library', '-DCROWDED', '-Wl,--wrap=pthread_create'],
    ...['test/compiler_library/host.c', '$_built/${_nameOf(.static)}'],
    ...['-o', host],
  ]);
  final told = await _run(host, ['crowded', '--version']);
  expect(told, startsWith('IsolateSpawnException'));
  expect(told, matches(r'\nexit 70\n1: dartc \S+\nexit 0\n$'));
}

Future<void> _example() async {
  final example = '${_path('static')}/example.exe';
  await compileC([
    ...['-I', 'tool/library', 'tool/library/example.c'],
    ...['${_path('static')}/${_nameOf(.static)}', '-o', example],
    if (Platform.isWindows) ..._ofWindows,
  ]);
  final output = _path('example.exe');
  await _run(example, [_path('hello.dart'), output]);
  await expectRuns(output, output: 'hello\n');
}

String _path(String name) => '${_work.path}/$name';

void _write(String name, String text) => File(_path(name))
  ..createSync(recursive: true)
  ..writeAsStringSync(text);

/// What `tool/build.dart` calls the library of this machine.
String _nameOf(LibraryKind kind) => switch (kind) {
  .object => Platform.isWindows ? 'dartc.obj' : 'dartc.o',
  .static => Platform.isWindows ? 'dartc-static.lib' : 'libdartc.a',
  .shared => '${Platform.isWindows ? '' : 'lib'}dartc.${kind.extension}',
};

/// Runs [program] and gives its output, with the line ends of others.
Future<String> _run(
  String program,
  List<String> arguments, {
  Map<String, String>? environment,
}) async {
  final run = await Process.run(
    program,
    arguments,
    environment: environment,
  ).timeout(const Duration(minutes: 2));
  expect((run.exitCode, run.stderr), (0, ''), reason: '${run.stdout}');
  return '${run.stdout}'.replaceAll('\r\n', '\n');
}
