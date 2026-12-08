@TestOn('mac-os')
@Tags(['native'])
@Timeout.factor(6)
library;

import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

/// A package whose build hook gives a library it bundles and one of the
/// system.
Map<String, String> _greet(String library) => {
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
      linkMode: DynamicLoadingSystem(Uri.file('libSystem.B.dylib')),
    ));
});
''',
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
  try {
    DynamicLibrary.codeAsset('package:greet/none');
  } on ArgumentError catch (error) {
    print(error.message);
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
  final host = Host.local!;

  test('build cli bundles what build hooks make', () async {
    final library = '${writeSources(const {}).path}/libgreet.dylib';
    host.buildLibrary('int add(int a, int b) { return a + b; }', library);
    final directory = writeSources(_greet(library));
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
    ]);
    expect(built.errors, isEmpty);
    expect(built.code, 0);
    expect(
      File('${directory.path}/out/bundle/lib/libgreet.dylib').existsSync(),
      isTrue,
    );

    // The bundle finds its libraries wherever it is.
    final moved = Directory('${directory.path}/out/bundle')
        .renameSync('${directory.path}/moved');
    final run = await host.run('${moved.path}/bin/app');
    expect(run.errors, isEmpty);
    expect(run.output, '''
42
true
true
No asset with id 'package:greet/none' found.
''');
  });

  test('build cli builds programs without hooks', () async {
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
    final built = await _command([
      'build',
      'cli',
      '--target=${directory.path}/bin/plain.dart',
      '--output=${directory.path}/out',
    ]);
    expect((built.code, built.errors), (0, ''));
    final run = await host.run('${directory.path}/out/bundle/bin/plain');
    expect(run.output, 'plain\n');
  });
}
