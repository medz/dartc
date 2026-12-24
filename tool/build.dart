import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dartc/compiler_api.dart';
import 'package:dartc_sources/dartc_sources.dart';

import 'release.dart' show writeRelease;

const _nativeAssets = 'pub/dartc/native';

const _usage = '''
Usage: dartc-build --checkout=<path> [--with=<dartc>]
       [--release[=<target>]] [output]

Builds dartc with the given dartc, as one program that needs no other files,
at output (build/dartc, or build/dartc.exe on Windows). Without one, the
official dart on the path runs the compiler of the checkout, whose packages must
already be resolved.

With --release, it archives the compiler for every target that runs it, or for
the given one, with xz and builds its shared library:
build/standalone/<target>/dartc,
build/standalone/dartc-<target>.tar.xz, its .json manifest and $_nativeAssets/<target>/.''';

Future<void> main(List<String> arguments) async {
  List<String> values(String option) => [
    for (final a in arguments)
      if (a.startsWith(option)) a.substring(option.length),
  ];
  final seeds = values('--with='), checkouts = values('--checkout=');
  final hosts = Target.values.where((target) => target.makes(null));
  final releases = [
    if (arguments.contains('--release')) ...hosts,
    for (final name in values('--release='))
      ?hosts
          .where((host) => host.label == name.replaceAll('-', '_'))
          .firstOrNull,
  ];
  final options = arguments.where((a) => a.startsWith('--release')).length;
  final rest = [
    for (final a in arguments)
      if (!a.startsWith('--')) a,
  ];
  if (checkouts.length != 1 ||
      checkouts.single.isEmpty ||
      seeds.length > 1 ||
      seeds.firstOrNull == '' ||
      rest.length > 1 ||
      options > 1 ||
      options == 1 && releases.isEmpty ||
      1 + seeds.length + rest.length + options != arguments.length) {
    stderr.writeln(_usage);
    exit(64);
  }
  final seed = switch (seeds) {
    [final path] => [File(path).absolute.path],
    _ => ['dart', 'pub/dartc_command/bin/dartc.dart'],
  };
  if (seeds.isNotEmpty && !File(seed.first).existsSync()) {
    stderr.writeln('Seed dartc not found: ${seed.first}');
    exit(64);
  }
  final checkout = Directory(checkouts.single);
  if (!File.fromUri(checkout.uri.resolve('std/version')).existsSync()) {
    stderr.writeln('Not a dartc checkout: ${checkout.path}');
    exit(64);
  }
  Directory.current = checkout;
  if (!File('.dart_tool/package_config.json').existsSync()) {
    stderr.writeln(
      'Prepare the checkout with dart pub get and dart run patchwork apply.',
    );
    exit(64);
  }
  final output = rest.firstOrNull ?? 'build/${_programName(hostTarget)}';
  File(output).parent.createSync(recursive: true);
  final standard = stripLibraries(
    StandardLibraries.read(Directory.current.uri),
  );
  final linked = await linkLibraries(standard);
  final libraries =
      'final _libraries = unpackLibraries('
      '${_literal(packLibraries(standard))}, '
      'LinkedLibraries(${_literal(linked.version)}, ${_table(linked.cycles)}, ${_table(linked.files)}));';
  final command = _writeCommandEntry(libraries);
  stdout.writeln('Compiler entry ${command.path}');
  await _compile(seed, [command.path, '-o', output]);
  if (releases.isNotEmpty) {
    await _writeReleases(
      releases,
      File(output).absolute.path,
      libraries,
      command,
    );
  }
}

/// What the compiler is called on [host].
String _programName(Target? host) =>
    host?.system == .windows ? 'dartc.exe' : 'dartc';

/// Builds the compiler and its library with [compiler] for each of [targets].
Future<void> _writeReleases(
  List<Target> targets,
  String compiler,
  String libraries,
  File command,
) async {
  final library = _writeLibraryEntry(libraries);
  for (final target in targets) {
    final label = target.label, mac = target.system == .macos;
    final name = mac
        ? 'libdartc.dylib'
        : target.system == .windows
        ? 'dartc.dll'
        : 'libdartc.so';
    final assets = '$_nativeAssets/$label';
    final shared = '$assets/$name';
    final executable = 'build/standalone/$label/${_programName(target)}';
    for (final path in [shared, executable]) {
      File(path).parent.createSync(recursive: true);
    }
    await _compile(
      [compiler],
      [
        library.path,
        '--kind=shared',
        '--target=$label',
        '--symbols',
        if (mac) '--install-name=@rpath/$name',
        '-o',
        shared,
      ],
    );
    await _compile(
      [compiler],
      [command.path, '--target=$label', '--symbols', '-o', executable],
    );
    final bundle = 'build/standalone/dartc-$label';
    await writeRelease(File(executable), File(shared), File('$bundle.tar.xz'));
    await File('$bundle.json').copy('$assets/dartc-$label.json');
  }
}

/// Runs the command [compiler] with [arguments] and tells how long it took
/// and how large the output is.
Future<void> _compile(List<String> compiler, List<String> arguments) async {
  final watch = Stopwatch()..start();
  await _run(compiler.first, [...compiler.skip(1), ...arguments]);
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

String _table(Map<String, String> entries) => [
  'const {',
  for (final MapEntry(:key, :value) in entries.entries)
    '${_literal(key)}: ${_literal(value)},',
  '}',
].join('\n');

String _literal(String text) => jsonEncode(text).replaceAll(r'$', r'\$');

/// Writes [text] as the file [name] that its contents identify.
File _writeEntry(String name, String text) {
  final bytes = utf8.encode(text);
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

const _imports = '''
import 'package:dartc_command/dartc_command.dart';
import 'package:dartc_sources/dartc_sources.dart';''';

/// Writes the entry point of the standalone compiler, which holds [libraries].
File _writeCommandEntry(String libraries) => _writeEntry('main', '''
import 'dart:io';
$_imports

$libraries

Future<void> main(List<String> arguments) async {
  exitCode = await runCommand(arguments, _libraries, output: stdout, errors: stderr);
}
''');

/// Writes the entry point of the shared library behind the public interfaces,
/// which holds [libraries].
File _writeLibraryEntry(String libraries) => _writeEntry('library', '''
import 'dart:ffi';
import 'package:dartc/interop.dart';
$_imports

$libraries

@Export<Void Function(Pointer<Uint8>, IntPtr, Pointer<UintPtr>)>(
  symbol: 'dartc_invoke',
)
void invoke(Pointer<Uint8> request, int length, Pointer<UintPtr> out) =>
    invokeCompiler(request, length, out, _libraries);

@Export<Void Function(IntPtr, Pointer<Uint8>)>(symbol: 'dartc_take')
void take(int number, Pointer<Uint8> to) => takeAnswer(number, to);
''');
