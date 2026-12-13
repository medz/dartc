import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dartc/compiler_api.dart';
import 'package:dartc_compiler/driver.dart' show sdkFor;
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';

import 'release.dart' show writeRelease;

const _nativeAssets = 'pub/dartc/native';

const _usage = '''
Usage: dartc-build --checkout=<path> --with=<dartc> [--release] [output]

Builds dartc with the given dartc, as one program that needs no other files,
at output (build/dartc). The checkout's packages must already be resolved.

With --release, it archives the compiler for every target with xz and builds
its shared library:
build/standalone/<target>/dartc,
build/standalone/dartc-<target>.tar.xz, its .json manifest and $_nativeAssets/<target>/libdartc.''';

Future<void> main(List<String> arguments) async {
  List<String> values(String option) => [
    for (final a in arguments)
      if (a.startsWith(option)) a.substring(option.length),
  ];
  final withOption = values('--with='), checkoutOption = values('--checkout=');
  final release = arguments.contains('--release');
  final rest = [
    for (final a in arguments)
      if (!a.startsWith('--')) a,
  ];
  if (withOption.length != 1 ||
      checkoutOption.length != 1 ||
      withOption.single.isEmpty ||
      checkoutOption.single.isEmpty ||
      rest.length > 1 ||
      2 + rest.length + (release ? 1 : 0) != arguments.length) {
    stderr.writeln(_usage);
    exit(64);
  }
  final seed = File(withOption.single).absolute;
  if (!seed.existsSync()) {
    stderr.writeln('Seed dartc not found: ${seed.path}');
    exit(64);
  }
  final checkout = Directory(checkoutOption.single);
  if (!File.fromUri(checkout.uri.resolve('src/sdk/std/version')).existsSync()) {
    stderr.writeln('Not a dartc checkout: ${checkout.path}');
    exit(64);
  }
  Directory.current = checkout;
  if (!File('.dart_tool/package_config.json').existsSync() ||
      !File('.dart_tool/package_graph.json').existsSync()) {
    stderr.writeln(
      'Prepare the checkout with dart pub get and dart run patchwork apply analyzer.',
    );
    exit(64);
  }
  final output = rest.firstOrNull ?? 'build/dartc';
  File(output).parent.createSync(recursive: true);
  final archive = _sdkArchive();
  final command = await _writeCommandEntry(archive);
  stdout.writeln('Compiler entry ${command.path}');
  await _buildCompiler(seed.path, command.path, output);
  if (!release) return;
  final library = await _writeLibraryEntry(archive);
  for (final target in Target.values) {
    final label = target.label;
    final mac = target.system == OperatingSystem.macos;
    final name = mac ? 'libdartc.dylib' : 'libdartc.so';
    final assets = '$_nativeAssets/$label';
    final shared = '$assets/$name';
    final executable = 'build/standalone/$label/dartc';
    for (final path in [shared, executable]) {
      File(path).parent.createSync(recursive: true);
    }
    await _compile(output, [
      library.path,
      '--kind=shared',
      '--target=$label',
      '--symbols',
      if (mac) '--install-name=@rpath/$name',
      '-o',
      shared,
    ]);
    await _compile(output, [
      command.path,
      '--parallel',
      '--target=$label',
      '--symbols',
      '-o',
      executable,
    ]);
    final bundle = 'build/standalone/dartc-$label';
    await writeRelease(File(executable), File(shared), File('$bundle.tar.xz'));
    await File('$bundle.json').copy('$assets/dartc-$label.json');
  }
}

/// Older seeds can build the new compiler but cannot yet generate its
/// native workers. In that case let it rebuild itself once. The compiler
/// replaces the output atomically, including when it is running.
Future<void> _buildCompiler(String seed, String source, String output) async {
  Future<bool> supports(String path) async {
    final help = await Process.run(File(path).absolute.path, ['--help']);
    return (help.stdout as String).contains('--parallel');
  }

  final enabled = await supports(seed);
  await _compile(seed, [source, if (enabled) '--parallel', '-o', output]);
  if (!enabled && await supports(output)) {
    await _compile(output, [source, '--parallel', '-o', output]);
  }
}

/// Runs the compiler [compiler] with [arguments] and tells how long it took
/// and how large the output is.
Future<void> _compile(String compiler, List<String> arguments) async {
  final watch = Stopwatch()..start();
  await _run(File(compiler).absolute.path, arguments);
  final output = File(arguments[arguments.indexOf('-o') + 1]);
  final seconds = (watch.elapsedMilliseconds / 1000).toStringAsFixed(1);
  final mib = (output.lengthSync() / (1 << 20)).toStringAsFixed(1);
  stdout.writeln('Built ${output.path}: $mib MiB in $seconds s.');
}

Future<void> _run(String executable, List<String> arguments) async {
  final process = await Process.start(
    executable,
    arguments,
    mode: ProcessStartMode.inheritStdio,
  );
  final status = await process.exitCode;
  if (status != 0) {
    stderr.writeln('Failed: $executable ${arguments.join(' ')}');
    exit(1);
  }
}

/// Reads the sources in this checkout, not those in the running compiler.
String _sdkArchive() {
  final files = readSdkFiles(
    std: Directory('src/sdk/std'),
    native: Directory('src/sdk/native'),
    heap: Directory('src/lib/src/heap'),
  );
  return SdkArchive.pack([
    for (final target in Target.values) sdkFor(target, files),
  ]);
}

/// Writes an entry point that carries the libraries for every target.
Future<File> _writeEmbedded(
  String name,
  String archive,
  String imports,
  String body,
) async {
  String literal(Object value) => jsonEncode(value).replaceAll(r'$', r'\$');
  final bytes = utf8.encode('''
import 'package:dartc/compiler_api.dart';
import 'package:dartc_compiler/source.dart';
$imports
final _sdk = SdkArchive(${literal(archive)});
SdkSources embeddedSdk(CompileOptions options) =>
    _sdk.view(options.target.index).withEnvironment(options.environment);

$body''');
  final entries = Directory('.dart_tool/dartc')..createSync(recursive: true);
  final entry = Directory('${entries.path}/${sha256.convert(bytes)}');
  final file = File('${entry.path}/$name.dart');
  if (entry.existsSync()) return file;
  final staged = entries.createTempSync('entry-');
  try {
    File('${staged.path}/$name.dart').writeAsBytesSync(bytes);
    staged.renameSync(entry.path);
  } on FileSystemException {
    // A concurrent build may already have published the same entry.
    if (!entry.existsSync()) rethrow;
  } finally {
    if (staged.existsSync()) staged.deleteSync(recursive: true);
  }
  return file;
}

/// Writes the entry point of the standalone compiler.
Future<File> _writeCommandEntry(String archive) => _writeEmbedded(
  'main',
  archive,
  '''
import 'dart:io';

// The rest of the driver is for where the libraries are files.
import 'package:dartc_compiler/src/driver/command.dart';
''',
  '''
Future<void> main(List<String> arguments) async {
  exitCode = await runCommand(
    arguments,
    output: stdout,
    errors: stderr,
    sdk: embeddedSdk,
  );
}
''',
);

/// Writes the entry point of the shared library behind the public interfaces.
Future<File> _writeLibraryEntry(String archive) => _writeEmbedded(
  'library',
  archive,
  '''
import 'dart:ffi';
import 'package:dartc/interop.dart';
import 'package:dartc_compiler/src/driver/bridge.dart';
''',
  '''
@Export<Void Function(Pointer<Uint8>, IntPtr, Pointer<UintPtr>)>(
  symbol: 'dartc_invoke',
)
void invoke(Pointer<Uint8> request, int length, Pointer<UintPtr> out) =>
    invokeCompiler(request, length, out, embeddedSdk);
''',
);
