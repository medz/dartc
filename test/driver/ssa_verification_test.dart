import 'dart:convert';
import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

const _rerun =
    'DARTC_VERIFY_SSA=1 dart test test/driver/ssa_verification_test.dart';

// The standalone executable uses the same command with its embedded SDK.
const _command = '''
import 'dart:io';
import 'package:dartc_compiler/driver.dart';

Future<void> main(List<String> args) async {
  exitCode = await runCommand(args, output: stdout, errors: stderr, sdk: packagedSdkFor);
}
''';

File _withBrokenLowering(Directory work) {
  final workspace = File('.dart_tool/package_config.json').absolute;
  final config =
      jsonDecode(workspace.readAsStringSync()) as Map<String, Object?>;
  final packages = (config['packages'] as List<Object?>)
      .cast<Map<String, Object?>>();
  for (final package in packages) {
    final root = workspace.uri.resolve(package['rootUri'] as String);
    package['rootUri'] = Directory.fromUri(root).uri.toString();
  }
  const filename = 'dartc_lowering.dart';
  final lowering = packages.singleWhere(
    (package) => package['name'] == 'dartc_lowering',
  );
  final library = Uri.parse(lowering['rootUri'] as String)
      .resolve(lowering['packageUri'] as String);
  final source = File.fromUri(library.resolve(filename)).readAsStringSync();
  const edge = 'end = Jump(Edge(yes.block, arguments));';
  expect(
    RegExp(RegExp.escape(edge)).allMatches(source),
    hasLength(1),
    reason: _rerun,
  );
  final overlay = work.uri.resolve('lowering/');
  lowering['rootUri'] = overlay.toString();
  File.fromUri(
      overlay.resolve(lowering['packageUri'] as String).resolve(filename),
    )
    ..createSync(recursive: true)
    ..writeAsStringSync(
      source.replaceFirst(edge, 'end = Jump(Edge(yes.block));'),
    );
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
    final config = _withBrokenLowering(work);
    final source = File.fromUri(work.uri.resolve('choose value.dart'));
    final output = File.fromUri(work.uri.resolve('program'));
    final args = [
      source.path,
      '--target=macos-arm64',
      '--require-ssa',
      '-o',
      output.path,
    ];
    final result = await Process.run(
      Platform.resolvedExecutable,
      ['--packages=${config.path}', '${work.path}/command.dart', ...args],
      environment: {'DARTC_VERIFY_SSA': '1'},
    );
    expect(
      (result.exitCode, result.stdout),
      (1, ''),
      reason: '${result.stderr}\n$_rerun',
    );
    final command = args.map((arg) => "'$arg'").join(' ');
    expect(
      result.stderr,
      matches(
        RegExp(
          '^Invalid SSA after lowering in ${RegExp.escape('${source.uri}')}::choose, '
          r'block \d+, value \d+: edge to \d+ passes 0 arguments, expected 1'
          '\nRerun: DARTC_VERIFY_SSA=1 dartc ${RegExp.escape(command)}\n\$',
        ),
      ),
      reason: _rerun,
    );
    expect(output.existsSync(), isFalse);
  });

  for (final host in Host.all.where((host) => host.target == .macosArm64)) {
    test('verifying SSA preserves pure and mixed executable bytes', () async {
      final source = writeSources({
        'mixed.dart': '''
int twice(int x) => x + x;
void main(List<String> args) {
  print(twice(args.length));
  print(args[0]);
}
''',
      });
      final options = CompileOptions(
        target: host.target,
        experimentalSsa: true,
      );
      final sdk = await packagedSdkFor(options);
      for (final (path, backend) in [
        ('test/driver/linked_step.dart', ExecutableBackend.ssa),
        ('${source.path}/mixed.dart', ExecutableBackend.mixed),
      ]) {
        final baseline = await buildExecutable(
          path,
          sdk,
          options,
          verifiesSsa: false,
        );
        final verified = await buildExecutable(
          path,
          sdk,
          options,
          verifiesSsa: true,
        );
        expect(
          (baseline.backend, verified.backend),
          (backend, backend),
          reason: _rerun,
        );
        expect(verified.bytes, baseline.bytes, reason: _rerun);
      }
    });
  }
}
