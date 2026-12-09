import 'dart:convert';
import 'dart:io';

import 'package:dartc_compiler/driver.dart';

const ssaVerificationCommand = 'dart run test/support/ssa_verification.dart';
const _testFile = 'test/driver/ssa_verification_test.dart';
const _directoryVariable = 'DARTC_SSA_VERIFICATION_DIR';

enum SsaVerificationCase(final String testName) {
  diagnostic('the compiler reports the broken lowering edge and how to rerun'),
  bytes('verifying SSA preserves pure and mixed executable bytes');

  String get command => '$ssaVerificationCommand $name';
}

Directory get _assertionDirectory {
  final path = Platform.environment[_directoryVariable];
  if (path == null || path.isEmpty) {
    throw StateError('Run $ssaVerificationCommand from the repository root.');
  }
  return Directory(path);
}

File _receipt(Directory directory, SsaVerificationCase mode) =>
    File('${directory.path}/${mode.name}.json');

String _currentHead() {
  final result = Process.runSync('git', ['rev-parse', 'HEAD']);
  if (result.exitCode != 0) throw StateError('${result.stderr}');
  return '${result.stdout}'.trim();
}

/// The result of preparing [mode] for this checkout.
Map<String, Object?> readSsaVerificationReceipt(SsaVerificationCase mode) {
  final receipt = _receipt(_assertionDirectory, mode);
  if (!receipt.existsSync()) {
    throw StateError('Missing ${receipt.path}; run ${mode.command}.');
  }
  final data = jsonDecode(receipt.readAsStringSync()) as Map<String, Object?>;
  if (data['head'] != _currentHead()) {
    throw StateError('Stale ${receipt.path}; run ${mode.command}.');
  }
  return data;
}

/// The artifact of an independent build with the requested verifier setting.
File ssaVerificationArtifact(String name, bool verifies) =>
    _artifact(_assertionDirectory, name, verifies);

File _artifact(Directory directory, String name, bool verifies) =>
    File('${directory.path}/$name-$verifies.macho');

List<String> brokenLoweringArguments(String source, String output) => [
  source,
  '--target=macos-arm64',
  '--require-ssa',
  '-o',
  output,
];

// This is the same driver that the standalone command uses with its embedded SDK.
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
  const edge = 'Edge(yes.block, arguments)';
  if (RegExp(RegExp.escape(edge)).allMatches(source).length != 1) {
    throw StateError('Expected exactly one lowering edge to break.');
  }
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

Future<Map<String, Object?>> _diagnostic(Directory work) async {
  final command = File.fromUri(work.uri.resolve('command.dart'))
    ..writeAsStringSync(_command);
  final source = File.fromUri(work.uri.resolve('choose%20value.dart'))
    ..writeAsStringSync('''
int choose(int a, int b, int n) => n < 0 ? a : b;
void main(List<String> args) => print(choose(4, 9, args.length));
''');
  final config = _withBrokenLowering(work);
  final output = Directory.fromUri(work.uri.resolve('output/'))..createSync();
  final artifact = File.fromUri(output.uri.resolve('program'));
  final result = await Process.run(
    Platform.resolvedExecutable,
    [
      '--packages=${config.path}',
      command.path,
      ...brokenLoweringArguments(source.path, artifact.path),
    ],
    environment: {'DARTC_VERIFY_SSA': '1'},
  );
  return {
    'source': source.path,
    'output': artifact.path,
    'code': result.exitCode,
    'stdout': result.stdout,
    'stderr': result.stderr,
    'created': [for (final entry in output.listSync()) entry.path],
  };
}

Future<Map<String, Object?>> _bytes(Directory work, Directory fixtures) async {
  final mixed = File.fromUri(work.uri.resolve('mixed.dart'))
    ..writeAsStringSync('''
int twice(int x) => x + x;
void main(List<String> args) {
  print(twice(args.length));
  print(args[0]);
}
''');
  const options = CompileOptions(target: .macosArm64, experimentalSsa: true);
  final sdk = await packagedSdkFor(options);
  final builds = <String, Object?>{};
  for (final (name, path) in [
    ('pure', 'test/driver/linked_step.dart'),
    ('mixed', mixed.path),
  ]) {
    for (final verifies in [false, true]) {
      final build = await buildExecutable(
        path,
        sdk,
        options,
        verifiesSsa: verifies,
      );
      _artifact(fixtures, name, verifies).writeAsBytesSync(build.bytes);
      builds['$name-$verifies'] = build.backend.name;
    }
  }
  return builds;
}

Future<void> _prepare(SsaVerificationCase mode, Directory fixtures) async {
  final head = _currentHead();
  final watch = Stopwatch()..start();
  final work = fixtures.createTempSync('input-');
  final data = await switch (mode) {
    .diagnostic => _diagnostic(work),
    .bytes => _bytes(work, fixtures),
  };
  _receipt(
    fixtures,
    mode,
  ).writeAsStringSync(jsonEncode({'head': head, ...data}));
  final builds = mode == .diagnostic ? 1 : data.length;
  stdout.writeln(
    'Prepared ${mode.name} in ${watch.elapsedMilliseconds} ms; builds: $builds.',
  );
}

Future<void> main(List<String> args) async {
  if (!File(_testFile).existsSync()) {
    throw StateError('Run $ssaVerificationCommand from the repository root.');
  }
  final mac = hostTarget?.name == 'macosArm64';
  final modes = switch (args) {
    [] => [SsaVerificationCase.diagnostic, if (mac) SsaVerificationCase.bytes],
    ['diagnostic'] => [SsaVerificationCase.diagnostic],
    ['bytes'] when mac => [SsaVerificationCase.bytes],
    ['bytes'] => throw UnsupportedError('The byte check requires macOS ARM64.'),
    _ => throw ArgumentError(
      'Usage: $ssaVerificationCommand [diagnostic|bytes]',
    ),
  };
  final fixtures = Directory(Directory.systemTemp.resolveSymbolicLinksSync())
      .createTempSync('dartc-verify-ssa-');
  try {
    for (final mode in modes) {
      await _prepare(mode, fixtures);
    }
    final names = modes.map((mode) => RegExp.escape(mode.testName)).join('|');
    final tests = await Process.start(
      Platform.resolvedExecutable,
      ['test', _testFile, '--reporter', 'expanded', '--name', '^(?:$names)\$'],
      environment: {_directoryVariable: fixtures.path},
      mode: ProcessStartMode.inheritStdio,
    );
    exitCode = await tests.exitCode;
  } finally {
    fixtures.deleteSync(recursive: true);
  }
}
