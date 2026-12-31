import 'dart:convert';
import 'dart:io';

import 'package:dartc/compiler.dart';
import 'package:test/test.dart';

/// The dartc that the tests of the checkout start, and the functions with them.
final _dartc = Platform.environment['DARTC'];

/// This package, wherever the tests start.
final _package = File('pub/dartc/pubspec.yaml').existsSync()
    ? Directory('pub/dartc').absolute.uri
    : Directory.current.uri;

late final Directory _work;

String _path(String name) => _work.uri.resolve(name).toFilePath();

/// The command and the functions of the package do what `dartc build` does.
void main() {
  setUpAll(() {
    _work = Directory.systemTemp.createTempSync('dartc-compiler-');
    File(_path('.dart_tool/package_config.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync(
        jsonEncode({
          'configVersion': 2,
          'packages': [
            {
              'name': 'dartc',
              'rootUri': '$_package',
              'packageUri': 'lib/',
              'languageVersion': '3.14',
            },
          ],
        }),
      );
    File(_path('source.dart')).writeAsStringSync('''
import 'dart:ffi';
import 'package:dartc/ffi.dart';
@Export<Int32 Function()>()
int answer() => 42;
void main() => print(const String.fromEnvironment('COLOR'));
''');
  });
  tearDownAll(() => _work.deleteSync(recursive: true));

  test('a build needs at least one thread', () async {
    await expectLater(
      compileProgram('main.dart', 'main', const .new(threads: 0)),
      throwsRangeError,
    );
  });

  group('with a dartc,', () {
    test('a program is what the command builds', _program);
    test('a library is what the command builds', _library);
    test('problems of the source and of the build are told apart', _problems);
    test('the command hands on arguments, output and exit code', _command);
  }, skip: _dartc == null ? 'DARTC names no dartc.' : false);
}

Future<void> _program() async {
  final source = _path('source.dart');
  for (final (options, flags) in [
    (const CompileOptions(define: {'COLOR': 'green'}), ['-DCOLOR=green']),
    (
      const CompileOptions(
        optimize: false,
        enableAsserts: true,
        symbols: true,
        threads: 2,
      ),
      ['--no-optimize', '--enable-asserts', '--symbols', '--threads', '2'],
    ),
    (CompileOptions(target: _other), ['--target', _other.label]),
  ]) {
    await compileProgram(source, _path('ours'), options);
    final run = await _dartcDoes([source, '-o', _path('theirs'), ...flags]);
    expect(run.exitCode, 0, reason: '${run.stderr}');
    expect(_bytes('ours'), _bytes('theirs'));
  }
}

Future<void> _library() async {
  final source = _path('source.dart');
  for (final (target, kind, output, importLibrary) in [
    (hostTarget!, LibraryKind.object, 'answer.o', null),
    (Target.iosArm64, LibraryKind.static, 'answer.a', null),
    (Target.androidArm64, LibraryKind.shared, 'answer.so', null),
    (Target.windowsX64, LibraryKind.shared, 'answer.dll', 'answer.lib'),
  ]) {
    final library = await compileLibrary(
      source,
      kind,
      _path(output),
      options: CompileOptions(target: target),
    );
    expect(library.header, contains('int32_t answer(void)'));
    final names = importLibrary == null ? null : _path(importLibrary);
    expect(library.importLibrary, names);
    final ours = [_bytes(output), if (names != null) _bytes(importLibrary!)];
    final run = await _dartcDoes([
      ...[source, '-o', _path(output), '--emit', kind.name],
      ...['--target', target.label],
    ]);
    expect(run.exitCode, 0, reason: '${run.stderr}');
    expect(ours, [_bytes(output), if (names != null) _bytes(importLibrary!)]);
  }
}

Future<void> _problems() async {
  final wrong = File(_path('wrong.dart'))
    ..writeAsStringSync('void main() => missing();');
  await expectLater(
    compileProgram(wrong.path, _path('wrong')),
    throwsA(
      isA<CompileFailure>().having(
        (failure) => failure.problems.single,
        'problem',
        isA<SourceProblem>()
            .having((problem) => problem.line, 'line', 1)
            .having((problem) => problem.column, 'column', 16)
            .having((problem) => problem.length, 'length', 7)
            .having((problem) => problem.text, 'text', contains('missing()'))
            .having((e) => e.message, 'message', contains('missing')),
      ),
    ),
  );
  await expectLater(
    compileProgram(_path('source.dart'), _path('wrong.dart/program')),
    throwsA(
      isA<ProcessException>()
          .having((error) => error.message, 'message', isNotEmpty)
          .having((error) => error.errorCode, 'exit code', isNot(0)),
    ),
  );
}

Future<void> _command() async {
  // Another dartc builds it, as `dart install` has the official one do.
  final command = _path(Platform.isWindows ? 'command.exe' : 'command');
  await compileProgram(
    _package.resolve('bin/dartc.dart').toFilePath(),
    command,
  );
  final help = await Process.run(command, ['--help']);
  final theirs = await Process.run(_dartc!, ['--help']);
  expect((help.exitCode, help.stdout), (0, theirs.stdout));
  final wrong = await Process.run(command, ['build', _path('none.dart')]);
  expect(wrong.exitCode, isNot(0));
  expect(wrong.stderr, contains('none.dart'));
  // The one that it would start could be itself.
  final own = await Process.run(
    command,
    ['--version'],
    environment: {'DARTC': command},
  );
  expect((own.exitCode, own.stdout), (1, ''));
  expect(own.stderr, contains('which is no dartc that runs here'));
}

final _other = hostTarget == .linuxX64 ? Target.macosArm64 : Target.linuxX64;

List<int> _bytes(String name) => File(_path(name)).readAsBytesSync();

Future<ProcessResult> _dartcDoes(List<String> arguments) =>
    Process.run(_dartc!, ['build', ...arguments]);
