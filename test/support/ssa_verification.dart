import 'dart:convert';
import 'dart:io';

import 'package:dartc_compiler/driver.dart';

const ssaVerificationPrep = 'dart run test/support/ssa_verification.dart';

/// The directory a single verifier fixture run is allowed to publish to.
final ssaVerificationDirectory = Directory(
  Platform.environment['DARTC_SSA_VERIFICATION_DIR'] ??
      'build/test/ssa_verification',
);

File _receipt(String mode) =>
    File('${ssaVerificationDirectory.path}/$mode.json');

String _currentHead() {
  final result = Process.runSync('git', ['rev-parse', 'HEAD']);
  if (result.exitCode != 0) throw StateError('${result.stderr}');
  return '${result.stdout}'.trim();
}

/// The result of preparing [mode] for this checkout.
Map<String, Object?> readSsaVerificationReceipt(String mode) {
  final receipt = _receipt(mode);
  final rerun = '$ssaVerificationPrep $mode';
  if (!receipt.existsSync()) {
    throw StateError('Missing ${receipt.path}; run $rerun.');
  }
  final data = jsonDecode(receipt.readAsStringSync()) as Map<String, Object?>;
  if (data['head'] != _currentHead()) {
    throw StateError('Stale ${receipt.path}; run $rerun.');
  }
  return data;
}

/// The artifact of an independent build with the requested verifier setting.
File ssaVerificationArtifact(String name, bool verifies) =>
    File('${ssaVerificationDirectory.path}/$name-$verifies.macho');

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

Future<Map<String, Object?>> _bytes(Directory work) async {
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
      ssaVerificationArtifact(name, verifies).writeAsBytesSync(build.bytes);
      builds['$name-$verifies'] = build.backend.name;
    }
  }
  return builds;
}

Future<void> main(List<String> args) async {
  final modes = switch (args) {
    [] => ['diagnostic', 'bytes'],
    ['diagnostic' || 'bytes'] => args,
    _ => throw ArgumentError('Usage: $ssaVerificationPrep [diagnostic|bytes]'),
  };
  final head = _currentHead();
  ssaVerificationDirectory.createSync(recursive: true);
  for (final mode in modes) {
    final watch = Stopwatch()..start();
    final receipt = _receipt(mode);
    if (receipt.existsSync()) receipt.deleteSync();
    final work = Directory(Directory.systemTemp.resolveSymbolicLinksSync())
        .createTempSync('dartc-verify-ssa-');
    try {
      final data = await (mode == 'diagnostic'
          ? _diagnostic(work)
          : _bytes(work));
      final staged = File('${receipt.path}.tmp')
        ..writeAsStringSync(jsonEncode({'head': head, ...data}));
      staged.renameSync(receipt.path);
      final builds = mode == 'diagnostic' ? 1 : data.length;
      stdout.writeln(
        'Prepared $mode in ${watch.elapsedMilliseconds} ms ($builds builds).',
      );
    } finally {
      work.deleteSync(recursive: true);
    }
  }
}
