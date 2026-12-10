import 'dart:convert';
import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';

// The same driver that the standalone command uses with its embedded SDK.
const _command = '''
import 'dart:io';
import 'package:dartc_compiler/driver.dart';

Future<void> main(List<String> args) async {
  exitCode = await runCommand(args, output: stdout, errors: stderr, sdk: packagedSdkFor);
}
''';

/// A package config whose `dartc_lowering` drops one edge argument.
File _withBrokenLowering(Directory work) {
  final config = jsonDecode(workspacePackageConfig()) as Map<String, Object?>;
  final packages = (config['packages'] as List<Object?>)
      .cast<Map<String, Object?>>();
  const filename = 'dartc_lowering.dart';
  final lowering = packages.singleWhere(
    (package) => package['name'] == 'dartc_lowering',
  );
  final library = Uri.parse(lowering['rootUri'] as String)
      .resolve(lowering['packageUri'] as String);
  final source = File.fromUri(library.resolve(filename)).readAsStringSync();
  const edge = 'Edge(yes.block, arguments)';
  expect(RegExp(RegExp.escape(edge)).allMatches(source), hasLength(1));
  final overlay = work.uri.resolve('lowering/');
  lowering['rootUri'] = overlay.toString();
  File.fromUri(
      overlay.resolve(lowering['packageUri'] as String).resolve(filename),
    )
    ..createSync(recursive: true)
    ..writeAsStringSync(source.replaceFirst(edge, 'Edge(yes.block)'));
  return File.fromUri(work.uri.resolve('package_config.json'))
    ..writeAsStringSync(jsonEncode(config));
}

void main() {
  test('the compiler reports the broken lowering edge and how to rerun', () async {
    final work = writeSources({
      'command.dart': _command,
      'choose value.dart': '''
int choose(int a, int b, int n) => n < 0 ? a : b;
void main(List<String> args) => print(choose(4, 9, args.length));
''',
    });
    final source = File('${work.path}/choose value.dart');
    final output = Directory('${work.path}/output')..createSync();
    final arguments = [
      source.path,
      '--target=macos-arm64',
      '--require-ssa',
      '-o',
      '${output.path}/program',
    ];
    final result = await Process.run(
      Platform.resolvedExecutable,
      [
        '--packages=${_withBrokenLowering(work).path}',
        '${work.path}/command.dart',
        ...arguments,
      ],
      environment: {'DARTC_VERIFY_SSA': '1'},
    );
    expect(
      (result.exitCode, result.stdout),
      (1, ''),
      reason: '${result.stderr}',
    );
    final command = arguments.map((arg) => "'$arg'").join(' ');
    expect(
      result.stderr,
      matches(
        RegExp(
          '^Invalid SSA after lowering in ${RegExp.escape('${source.uri}')}::choose, '
          r'block \d+, value \d+: edge to \d+ passes 0 arguments, expected 1'
          '\nRerun: DARTC_VERIFY_SSA=1 dartc ${RegExp.escape(command)}\n\$',
        ),
      ),
    );
    expect(output.listSync(), isEmpty);
  });

  test('verifying SSA preserves pure and mixed executable bytes', () async {
    final mixed = writeSources({
      'main.dart': '''
int twice(int x) => x + x;
void main(List<String> args) {
  print(twice(args.length));
  print(args[0]);
}
''',
    });
    const options = CompileOptions(target: .macosArm64, experimentalSsa: true);
    final sdk = await packagedSdkFor(options);
    for (final (path, backend) in [
      ('test/driver/linked_step.dart', ExecutableBackend.ssa),
      ('${mixed.path}/main.dart', ExecutableBackend.mixed),
    ]) {
      final [baseline, checked] = [
        for (final verifies in [false, true])
          await buildExecutable(path, sdk, options, verifiesSsa: verifies),
      ];
      expect((baseline.backend, checked.backend), (backend, backend));
      expect(baseline.bytes, isNotEmpty);
      expect(checked.bytes, baseline.bytes, reason: path);
    }
  });
}
