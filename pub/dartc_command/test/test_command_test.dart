import 'dart:io';
import 'dart:isolate';

import 'package:dartc_command/src/options.dart';
import 'package:dartc_command/src/test_files.dart';
import 'package:test/test.dart';

late Directory _work;

void _write(String path, String text) => File('${_work.path}/$path')
  ..createSync(recursive: true)
  ..writeAsStringSync(text);

void main() {
  setUp(() {
    _work = Directory.systemTemp.createTempSync('dartc-test-test-');
    addTearDown(() => _work.deleteSync(recursive: true));
  });

  test('a selector holds as its operators say', () {
    const names = {'vm', 'linux', 'posix'};
    for (final (text, holds) in [
      ('vm', true),
      ('browser', false),
      ('!windows', true),
      ('vm && !linux', false),
      ('browser || vm && posix', true),
      ('(browser || vm) && mac-os', false),
      ('windows ? browser : vm', true),
      ('linux ? browser : vm', false),
      ('!(vm&&windows)', true),
    ]) {
      expect(Selector(text).matches(names), holds, reason: text);
    }
  });

  test('a file says at its top how its tests run', _reads);

  test('the files below a directory are those that end in _test.dart', () {
    _write('test/b_test.dart', '');
    _write('test/a/c_test.dart', '');
    _write('test/help.dart', '');
    final test = '${_work.path}/test';
    expect(
      [
        for (final file in TestFile.below([test, '$test/help.dart'])) file.path,
      ],
      ['$test/a/c_test.dart', '$test/b_test.dart', '$test/help.dart'],
    );
    expect(() => TestFile.below(['$test/none']), throwsA(isA<UsageError>()));
  }, testOn: '!windows');

  test(
    'each file runs in a process of its own',
    _runs,
    timeout: const Timeout(Duration(minutes: 4)),
    tags: 'native',
  );
}

void _reads() {
  TestFile read(String top) {
    _write('some_test.dart', '$top\nvoid main() {}');
    return TestFile('${_work.path}/some_test.dart');
  }

  expect(read('').skipped, isNull);
  expect(read("import 'a.dart';").skipped, isNull);
  expect(read("@Skip('too slow') library;").skipped, 'too slow');
  expect(read('@Skip()\nlibrary;').skipped, 'skipped');
  expect(
    read("@TestOn('browser') import 'a.dart';").skipped,
    'only for browser',
  );
  expect(read("@TestOn(r'windows ? a : b') library;").skipped, isNotNull);
  expect(read("@TestOn('''vm''') library;").skipped, isNull);
  expect(read("@TestOn('vm' ' && no') library;").skipped, 'only for vm && no');
  expect(read("@TestOn(/* a */ 'web' /**/) library;").skipped, isNotNull);
  expect(read("@Tags(['a']) @TestOn('vm') library;").skipped, isNull);
  final limited = read(
    "@test.Timeout.factor(2)\n@Tags(['a'])\nimport 'a.dart' as test;",
  );
  expect(limited.timeout, 'Timeout.factor(2)');
  expect(read('@Timeout.none library;').timeout, 'Timeout.none');
  expect(
    read('@Timeout.factor(3) @Timeout.none library;').timeout,
    'Timeout.none',
  );
  expect(
    read('@Timeout.factor(3) @test.other library;').timeout,
    'Timeout.factor(3)',
  );
  // It is not in front of a directive.
  expect(read('@Skip() int a = 1;').skipped, isNull);
}

/// Gives the package to test the packages of this one.
Future<void> _copyPackages() async {
  final packages = await Isolate.packageConfig;
  final tool = Directory('${_work.path}/.dart_tool')..createSync();
  for (final name in ['package_config.json', 'package_graph.json']) {
    File.fromUri(packages!.resolve(name)).copySync('${tool.path}/$name');
  }
}

/// Writes files whose tests pass, fail, end and are not for here.
void _writeTests() {
  _write('test/passes_test.dart', '''
import 'dart:io';
import 'dart:isolate';
import 'package:test/test.dart';
Future<void> main(List<String> arguments) async {
  await null;
  test('finds packages', () async {
    final library = Uri.parse('package:test/test.dart');
    final found = await Isolate.resolvePackageUri(library);
    expect(File.fromUri(found!).existsSync(), isTrue);
  });
  test('asserts', () => expect(() { assert(1 > 2); }, throwsA(isA<Error>())));
  // It does not keep the process.
  test('leaves a server', () => ServerSocket.bind('localhost', 0));
}
''');
  _write('test/fails_test.dart', '''
@Timeout(Duration(milliseconds: 100)) // Not long.
library;
import 'dart:async';
import 'package:test/test.dart';
void main() => test('waits', () => Completer<void>().future);
''');
  _write('test/ends_test.dart', '''
import 'dart:io';
import 'package:test/test.dart';
void main() => test('ends', () => exit(0));
''');
  _write('test/throws_test.dart', '''
void dig(int depth) => depth == 0 ? throw 'early' : dig(depth - 1);
void main() => dig(2);
''');
  _write('test/expects_test.dart', '''
import 'package:test/test.dart';
void main() => test('is true', () {
  expect(1 > 0, isTrue);
  expect(1 > 2, isTrue);
});
''');
  // The tests of another package run in its directory.
  _write('other/pubspec.yaml', 'name: other');
  _write('other/test/place_test.dart', '''
import 'dart:io';
import 'package:test/test.dart';
void main() => test('is there', () {
  expect(File('test/place_test.dart').existsSync(), isTrue);
});
''');
  _write('test/web_test.dart', '''
@TestOn('browser')
import 'package:nowhere/nowhere.dart';
''');
}

/// Runs the tests of [_writeTests].
Future<void> _runs() async {
  await _copyPackages();
  _writeTests();
  final built = Platform.environment['DARTC'];
  final run = await Process.run(built ?? Platform.resolvedExecutable, [
    if (built == null)
      File(
        Directory('bin').existsSync()
            ? 'bin/dartc.dart'
            : 'pub/dartc_command/bin/dartc.dart',
      ).absolute.path,
    ...['test', 'test', 'other'],
  ], workingDirectory: _work.path);
  expect(run.stderr, isEmpty);
  final lines = '${run.stdout}'.split('\n').map((line) => line.trimRight());
  final path = Platform.isWindows ? r'test\' : 'test/';
  expect(
    lines,
    containsAll([
      '${path}passes_test.dart: +3: All tests passed!',
      '${Platform.isWindows ? r'other\test\' : 'other/test/'}'
          'place_test.dart: +1: All tests passed!',
      '${path}ends_test.dart: The process ended with exit code 0 before '
          'its tests did.',
      '${path}web_test.dart: skipped, only for browser',
      'early',
      matches(r'^#0 dig \(file://.*/test/throws_test\.dart:1\)$'),
      matches(r'^  test/expects_test\.dart 4 +main\.<fn>$'),
      '4 of 6 files failed:',
      '  ${path}ends_test.dart',
      '  ${path}expects_test.dart',
      '  ${path}fails_test.dart',
      '  ${path}throws_test.dart',
    ]),
  );
  expect('${run.stdout}', contains('Test timed out after 0.1 seconds.'));
  expect(run.exitCode, 1);
}
