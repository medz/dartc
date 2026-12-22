@TestOn('windows')
@Timeout(Duration(minutes: 6))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:dartc_command/dartc_command.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

import 'support/parallel_outputs.dart';

/// Programs that need what no library of Windows exports, `snprintf`, or
/// arguments.
const _others = {'foreign.dart', 'packages.dart'};

const _libraryTests = [
  'convert',
  'developer',
  'elementary',
  'math',
  'typed_data',
  'io/http',
  'io/sockets',
  'io/tls',
  'io/tls_versions',
  'io/watching',
  'io/web_sockets',
  'io/zlib',
];

/// The programs that the suites of the other hosts run, which reach `pub/`
/// through `src/`. That knows no Windows. Each prints what its `.out` file
/// holds or nothing.
void main() {
  final checkout = Directory.current.uri;
  final libraries = StandardLibraries.read(checkout);

  _callbacks(checkout, libraries);
  _parallel(checkout, libraries);
  _libraries(checkout, libraries);

  // What these say on the Dart VM, as `test/libraries_test.dart` has it.
  for (final name in _libraryTests) {
    test(name, () async {
      final source = File.fromUri(
        checkout.resolve('pub/dartc_libraries/test/vm/$name.dart'),
      ).readAsStringSync();
      final checks = checkout.resolve('test/support/checks.dart');
      // Below a package whose configuration names what the program imports.
      final place = Directory.fromUri(checkout.resolve('.dart_tool/'))
          .createTempSync('libraries-');
      addTearDown(() => place.deleteSync(recursive: true));
      final program = File('${place.path}\\main.dart')
        ..writeAsStringSync(
          source
              .replaceAll('package:dartc_libraries/io/io.dart', 'dart:io')
              .replaceAll('package:dartc_libraries/math/math.dart', 'dart:math')
              .replaceAll('package:test/test.dart', '$checks'),
        );
      await _check(libraries, program.path);
    });
  }

  for (final directory in [
    'test/isolates',
    'test/objects',
    'test/programs',
    'test/suspension',
    'pub/dartc_libraries/test/programs',
    'test/windows',
  ]) {
    for (final file in Directory.fromUri(
      checkout.resolve('$directory/'),
    ).listSync()) {
      final path = file.absolute.path;
      if (!path.endsWith('.dart')) continue;
      final name = file.uri.pathSegments.last;
      if (_others.contains(name)) continue;
      test('$directory/$name', () async {
        final expected = File(path.replaceFirst(RegExp(r'dart$'), 'out'));
        await _check(
          libraries,
          path,
          expected: expected.existsSync() ? expected.readAsStringSync() : '',
        );
      });
    }
  }
}

/// Calls between programs and C, from the threads of both.
void _callbacks(Uri checkout, StandardLibraries libraries) {
  test('callbacks', () async {
    final sources = Directory.fromUri(checkout.resolve('test/callbacks/'));
    final work = Directory.systemTemp.createTempSync('dartc-callbacks-');
    addTearDown(() => work.deleteSync(recursive: true));
    for (final name in ['host', 'api']) {
      _compile(checkout, [
        '-shared',
        ..._exports(work, File('${sources.path}$name.c')),
        '${sources.path}$name.c',
        '-o',
        '${work.path}\\$name.dll',
      ]);
    }
    final failed = <String>[];
    for (final file in sources.listSync()) {
      if (!file.path.endsWith('.out')) continue;
      final program = file.path.replaceFirst(RegExp(r'out$'), 'dart');
      try {
        await _check(
          libraries,
          program,
          expected: (file as File).readAsStringSync(),
          directory: work.path,
        );
      } on TestFailure catch (failure) {
        failed.add('$program: ${failure.message}');
      }
    }
    expect(failed, isEmpty);
  });
}

/// Programs that share independent work with helpers print the same as others.
void _parallel(Uri checkout, StandardLibraries libraries) {
  const n = '24000000';
  for (final (program, runs) in [
    (
      'loops',
      [
        ([n, '24000001'], sum),
        ([n, 'then', '24000001'], '1910840427'),
        ([n, 'tails', '1000000'], '3634911744'),
      ],
    ),
    (
      'contexts',
      [
        for (final MapEntry(:key, :value) in contextOutputs.entries)
          ([key, n], value.join('\n')),
      ],
    ),
    (
      'services',
      [
        for (final MapEntry(:key, :value) in serviceOutputs.entries)
          ([key, n], value),
      ],
    ),
    (
      'isolates',
      [
        ([n], sum),
        ([n, 'many'], '{$sum}'),
        ([n, 'exhausted'], sum),
      ],
    ),
  ]) {
    test('parallel $program', () async {
      final executable = await _build(
        libraries,
        checkout.resolve('test/parallel/$program.dart').toFilePath(),
        const ['--parallel'],
      );
      for (final (arguments, expected) in runs) {
        await _run(executable, '$expected\n', arguments: arguments);
      }
    });
  }
}

/// C programs call libraries of every kind, by the names in the import library
/// if they are shared.
void _libraries(Uri checkout, StandardLibraries libraries) {
  final sources = Directory.fromUri(checkout.resolve('test/library/')).path;
  for (final (program, caller) in [
    ('steps', 'caller'),
    ('pairs', 'threads'),
    ('reentry', 'reentry'),
    ('numbers', 'numbers'),
    ('throws', 'throws'),
    ('features', 'features'),
  ]) {
    for (final (kind, extension) in [
      ('object', 'obj'),
      ('static', 'lib'),
      ('shared', 'dll'),
    ]) {
      test('C calls $program from $kind output', () async {
        final work = Directory.systemTemp.createTempSync('dartc-library-');
        addTearDown(() => work.deleteSync(recursive: true));
        final output = '${work.path}\\$program.$extension';
        final told = StringBuffer();
        final built = await runCommand(
          [
            ...['$sources$program.dart', '-o', output, '--kind', kind],
            ...['--header', '${work.path}\\$program.h'],
          ],
          libraries,
          output: told,
          errors: told,
        );
        expect(built, 0, reason: '$told');
        final linked = kind == 'object' ? output : '${work.path}\\$program.lib';
        final executable = '${work.path}\\caller.exe';
        _compile(checkout, [
          ...['-iquote', work.path, '$sources$caller.c', linked],
          ...['-o', executable],
        ]);
        final run = await Process.run(executable, const []);
        expect(
          (run.exitCode, '${run.stdout}'.replaceAll('\r\n', '\n')),
          (0, File('$sources$program.out').readAsStringSync()),
          reason: '${run.stderr}',
        );
      });
    }
  }
}

/// Tells the linker of Microsoft what [source] defines for others. That of GCC
/// exports all.
List<String> _exports(Directory work, File source) {
  if (Abi.current() == .windowsX64) return const [];
  final names = RegExp(
    r'^(?!static|typedef|_|#)\w[\w *]*?(\w+)\(',
    multiLine: true,
  ).allMatches(source.readAsStringSync());
  final definitions = File('${work.path}\\exports.def')
    ..writeAsStringSync(
      ['EXPORTS', for (final name in names) name[1]].join('\n'),
    );
  return ['-Xlinker', '/DEF:${definitions.path}'];
}

/// Runs the C compiler for this machine: that of GCC where there is one, or the
/// one that uses the libraries of Microsoft.
void _compile(Uri checkout, List<String> arguments) {
  final result = Abi.current() == .windowsX64
      ? Process.runSync('gcc', [
          ...arguments,
          // The library of GCC for it lacks what is new.
          '${Platform.environment['SystemRoot']}\\System32\\ws2_32.dll',
          ...['-pthread', '-static'],
        ])
      : Process.runSync('clang', [
          ...['-I', checkout.resolve('test/windows/include').toFilePath()],
          ...arguments,
          '-lws2_32',
        ]);
  expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
}

/// Builds the program at [path] and runs it.
Future<void> _check(
  StandardLibraries libraries,
  String path, {
  String expected = '',
  String? directory,
}) async => _run(
  await _build(libraries, path, const ['--enable-asserts']),
  expected,
  directory: directory,
);

/// Gives the executable of the program at [path].
Future<String> _build(
  StandardLibraries libraries,
  String path,
  List<String> options,
) async {
  final work = Directory.systemTemp.createTempSync('dartc-windows-');
  addTearDown(() => work.deleteSync(recursive: true));
  final executable = '${work.path}\\program.exe';
  final told = StringBuffer();
  final built = await runCommand(
    [path, ...options, '-o', executable],
    libraries,
    output: told,
    errors: told,
  );
  expect(built, 0, reason: '$told');
  return executable;
}

Future<void> _run(
  String executable,
  String expected, {
  List<String> arguments = const [],
  String? directory,
}) async {
  final process = await Process.start(
    executable,
    arguments,
    workingDirectory: directory,
  );
  final output = process.stdout.transform(utf8.decoder).join();
  final errors = process.stderr.transform(utf8.decoder).join();
  final watch = Timer(const Duration(minutes: 1), process.kill);
  final code = await process.exitCode;
  watch.cancel();
  // Only `print` ends its lines as Windows does.
  final printed = (await output).replaceAll('\r\n', '\n');
  expect(code, 0, reason: '$arguments $printed${await errors}');
  expect(printed, expected, reason: '$arguments');
}
