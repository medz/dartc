@TestOn('mac-os')
@Tags(['native'])
@Timeout.factor(6)
library;

import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

/// A package whose build hook gives two libraries it bundles, the first of
/// which links to the second, and libraries of the system: [system] has
/// `getpid`, and [broken] is not there.
Map<String, String> _greet(
  String library,
  String base, {
  required String system,
  required String broken,
}) => {
  'greet/pubspec.yaml': '''
name: greet
environment:
  sdk: ^3.14.0
dependencies:
  code_assets: ^2.2.0
  hooks: ^2.2.0
''',
  'greet/lib/greet.dart': '''
import 'dart:ffi';

@Native<Int32 Function(Int32, Int32)>()
external int add(int a, int b);

@Native<Int32 Function()>(assetId: 'package:greet/system', symbol: 'getpid')
external int systemPid();

@Native<Void Function()>(assetId: 'package:greet/broken', symbol: 'add')
external void broken();

@Native<Void Function()>(assetId: 'package:greet/none', symbol: 'dartc_none')
external void none();
''',
  'greet/hook/build.dart':
      '''
import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

void main(List<String> arguments) => build(arguments, (input, output) async {
  if (!input.config.buildCodeAssets) return;
  output.assets.code
    ..add(CodeAsset(
      package: 'greet',
      name: 'greet.dart',
      linkMode: DynamicLoadingBundled(),
      file: Uri.file('$library'),
    ))
    ..add(CodeAsset(
      package: 'greet',
      name: 'system',
      linkMode: DynamicLoadingSystem(Uri.file('$system')),
    ))
    ..add(CodeAsset(
      package: 'greet',
      name: 'broken',
      linkMode: DynamicLoadingSystem(Uri.file('$broken')),
    ))
    ..add(CodeAsset(
      package: 'greet',
      name: 'base',
      linkMode: DynamicLoadingBundled(),
      file: Uri.file('$base'),
    ));
});
''',
};

/// A program that uses the package of [_greet].
const _app = {
  'app/pubspec.yaml': '''
name: app
environment:
  sdk: ^3.14.0
dependencies:
  greet:
    path: ../greet
''',
  'app/bin/app.dart': '''
import 'dart:ffi';
import 'dart:io';

import 'package:greet/greet.dart';

void main() {
  print(add(40, 2));
  print(systemPid() == pid);
  final greet = DynamicLibrary.codeAsset('package:greet/greet.dart');
  print(greet.providesSymbol('add'));
  for (final fails in [
    () => DynamicLibrary.codeAsset('package:greet/none'),
    broken,
    none,
  ]) {
    try {
      fails();
    } on ArgumentError catch (error) {
      print(error.message);
    }
  }
}
''',
};

Future<({int code, String output, String errors})> _command(
  List<String> arguments,
) async {
  final output = StringBuffer(), errors = StringBuffer();
  final code = await runCommand(
    arguments,
    output: output,
    errors: errors,
    sdk: packagedSdkFor,
  );
  return (code: code, output: '$output', errors: '$errors');
}

void main() {
  for (final host in Host.all) {
    final target = host.target.label;
    final [os, architecture] = target.split('_');
    final options = ['--target-os', os, '--target-arch', architecture];
    final (suffix, system, broken) = host.isLinux
        ? ('so', 'libc.so.6', 'libdartc_none.so')
        : ('dylib', 'libSystem.B.dylib', 'libdartc_none.dylib');

    test('build cli bundles what build hooks make, $target', () async {
      final libraries = writeSources(const {
        'base.c': 'int base(void) { return 40; }',
        'greet.c': 'int base(void); int add(int a, int b) { return a + b + base() - 40; }',
      }).path;
      for (final arguments in [
        ['-shared', '-fPIC', '-o', 'libbase.$suffix', 'base.c'],
        [
          '-shared',
          '-fPIC',
          '-o',
          'libgreet.$suffix',
          'greet.c',
          '-L.',
          '-lbase',
          // Linux finds a library that another needs only where it is told.
          if (host.isLinux) r'-Wl,-rpath,$ORIGIN',
        ],
      ]) {
        final compiled = host.compileC(arguments, libraries);
        expect(compiled.exitCode, 0, reason: '${compiled.stderr}');
      }
      final directory = writeSources({
        ..._greet(
          '$libraries/libgreet.$suffix',
          '$libraries/libbase.$suffix',
          system: system,
          broken: broken,
        ),
        ..._app,
      });
      final app = '${directory.path}/app';
      final got = await Process.run('$hostSdk/bin/dart', [
        'pub',
        'get',
        '--offline',
      ], workingDirectory: app);
      expect(got.exitCode, 0, reason: '${got.stderr}');

      final built = await _command([
        'build',
        'cli',
        '-t',
        '$app/bin/app.dart',
        '-o',
        '${directory.path}/out',
        ...options,
      ]);
      expect(built.errors, isEmpty);
      expect(built.code, 0);
      expect(
        File('${directory.path}/out/bundle/lib/libgreet.$suffix').existsSync(),
        isTrue,
      );

      // The bundle finds its libraries wherever it is, also where they were
      // built is gone.
      for (final name in ['libgreet.$suffix', 'libbase.$suffix']) {
        File('$libraries/$name').deleteSync();
      }
      final moved = Directory('${directory.path}/out/bundle')
          .renameSync('${directory.path}/moved');
      final run = await host.run('${moved.path}/bin/app');
      expect(run.errors, isEmpty);
      const assets =
          'Available native assets: package:greet/greet.dart, '
          'package:greet/system, package:greet/broken, package:greet/base.';
      final lines = run.output.split('\n');
      expect(lines.take(4), [
        '42',
        'true',
        'true',
        "No asset with id 'package:greet/none' found. $assets",
      ]);
      // What follows comes from the system's loader.
      expect(
        lines[4],
        startsWith(
          "Couldn't resolve native function 'add' in 'package:greet/broken' : "
          "Failed to load dynamic library '$broken': ",
        ),
      );
      expect(
        run.output,
        contains(
          "Couldn't resolve native function 'dartc_none' in "
          "'package:greet/none' : "
          "No asset with id 'package:greet/none' found. $assets "
          'Attempted to fallback to process lookup. ',
        ),
      );
      if (!host.isLinux) {
        expect(run.output, contains('dlsym(RTLD_DEFAULT, dartc_none)'));
      }
    });

    test('build cli builds programs without hooks, $target', () async {
      final directory = writeSources(const {
        'pubspec.yaml': 'name: plain\nenvironment:\n  sdk: ^3.14.0\n',
        'bin/plain.dart': "void main() => print('plain');",
      });
      final got = await Process.run('$hostSdk/bin/dart', [
        'pub',
        'get',
        '--offline',
      ], workingDirectory: directory.path);
      expect(got.exitCode, 0, reason: '${got.stderr}');
      // A missing entry point leaves the output as it is.
      final kept = File('${directory.path}/out/kept')
        ..createSync(recursive: true);
      final missing = await _command([
        'build',
        'cli',
        '--target=${directory.path}/bin/none.dart',
        '-o${directory.path}/out',
        ...options,
      ]);
      expect((missing.code, kept.existsSync()), (255, true));
      expect(missing.errors, endsWith('none.dart: file not found.\n'));

      final built = await _command([
        'build',
        'cli',
        '--target=${directory.path}/bin/plain.dart',
        '-o${directory.path}/out',
        ...options,
      ]);
      expect((built.code, built.errors), (0, ''));
      final run = await host.run('${directory.path}/out/bundle/bin/plain');
      expect(run.output, 'plain\n');
    });
  }
}
