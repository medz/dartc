import 'dart:convert';
import 'dart:io';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_driver/dartc_driver.dart' show packRuntime;
import 'package:dartc_digest/dartc_digest.dart';
import 'package:dartc_sources/dartc_sources.dart';

import 'release.dart' show writeRelease;
import 'seed.dart';

const _nativeAssets = 'pub/dartc/native';

const _usage = '''
Usage: dartc-build --checkout=<path> [--with=<dartc>]
       [--release[=<target>]] [--for-tests] [--stress=<chunks>]
       [--shares=types|records|all] [output]

Builds dartc with the given dartc, as one program that needs no other files,
at output (build/dartc, or build/dartc.exe on Windows). Without one, the
official dart on the path runs the compiler of the checkout, whose packages must
already be resolved.

With --for-tests, dartc checks its assertions and answers the tests of the
checkout, which start what DARTC names.

With --stress, what dartc builds collects garbage all the time and leaves nothing
that looks like an object behind. That is a test of the collector, and slow. With
one chunk of new objects a program collects at each allocation, with 32 it still
gets something done. The dartc that this builds does so itself only if the given
one was built with --stress too.

With --shares, what dartc builds shares code as if it had too many combinations
of type arguments: the functions do for all types, the records of numbers have
none of their own, or both. That is a test of what few programs need.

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
  final forTests = arguments.contains('--for-tests');
  final stresses = values('--stress='), shares = values('--shares=');
  final rest = [
    for (final a in arguments)
      if (!a.startsWith('--')) a,
  ];
  final given = [...seeds, ...stresses, ...shares, ...rest];
  if (checkouts.length != 1 ||
      checkouts.single.isEmpty ||
      seeds.firstOrNull == '' ||
      options > 1 ||
      options == 1 && releases.isEmpty ||
      (forTests || stresses.isNotEmpty || shares.isNotEmpty) && options > 0 ||
      !const {'', 'types', 'records', 'all'}.contains(shares.join()) ||
      [seeds, stresses, rest].any((given) => given.length > 1) ||
      stresses.any((chunks) => (int.tryParse(chunks) ?? 0) < 1) ||
      1 + given.length + options + (forTests ? 1 : 0) != arguments.length) {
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
  if (!File.fromUri(checkout.uri.resolve('pub/dartc_libraries/pubspec.yaml'))
      .existsSync()) {
    stderr.writeln('Not a dartc checkout: ${checkout.path}');
    exit(64);
  }
  Directory.current = checkout;
  if (!File('.dart_tool/package_config.json').existsSync()) {
    stderr.writeln('Prepare the checkout with dart pub get.');
    exit(64);
  }
  final output = rest.firstOrNull ?? 'build/${_programName(hostTarget)}';
  File(output).parent.createSync(recursive: true);
  final libraries = await _packedLibraries();
  final command = _writeCommandEntry(libraries, forTests: forTests);
  stdout.writeln('Compiler entry ${command.path}');
  await _compile(seed, [
    if (seeds.isEmpty) 'build' else ...buildCommandOf(seed.first),
    command.path,
    ..._definitions,
    if (forTests) '--enable-asserts',
    for (final chunks in stresses) '-Ddartc.stress=$chunks',
    for (final what in shares) '-Ddartc.shares=$what',
    ...['-o', output],
  ]);
  if (releases.isNotEmpty) {
    await _writeReleases(
      releases,
      File(output).absolute.path,
      libraries,
      command,
    );
  }
}

/// The declaration of the libraries and the code of the runtime in the compiler.
Future<String> _packedLibraries() async {
  final checkout = Directory.current.uri;
  final runtime = await packRuntime(StandardLibraries.read(checkout));
  final packed = packLibraries(checkout, runtime);
  return 'final _libraries = unpackLibraries(${_literal(packed)});';
}

/// The version that the package dartc has, and that it leaves out what getting
/// packages does not need of TLS.
List<String> get _definitions {
  final text = File('pub/dartc/pubspec.yaml').readAsStringSync();
  final version = RegExp(r'^version: (\S+)$', multiLine: true).firstMatch(text);
  return ['-Ddartc.version=${version![1]}', '-Dtls.compact=true'];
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
  final library = _writeLibraryEntry(libraries), definitions = _definitions;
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
        'build',
        library.path,
        ...definitions,
        '--emit=shared',
        '--target=$label',
        '--symbols',
        if (mac) '--install-name=@rpath/$name',
        '-o',
        shared,
      ],
    );
    await _compile(
      [compiler],
      [
        'build',
        command.path,
        ...definitions,
        '--target=$label',
        '--symbols',
        '-o',
        executable,
      ],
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

String _literal(String text) => jsonEncode(text).replaceAll(r'$', r'\$');

/// Writes [text] as the file [name] that its contents identify.
File _writeEntry(String name, String text) {
  final bytes = utf8.encode(text);
  final entries = Directory('.dart_tool/dartc')..createSync(recursive: true);
  final entry = Directory('${entries.path}/${hexOf(sha256(bytes))}');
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
///
/// One that is [forTests] also answers a request of `package:dartc`: it prints
/// the facts and writes what it built to the file that it is given.
File _writeCommandEntry(String libraries, {required bool forTests}) =>
    _writeEntry('main', '''
${forTests ? "import 'dart:convert';" : ''}
import 'dart:io';
$_imports

$libraries

Future<void> main(List<String> arguments) async {
${forTests ? _answering : ''}
  final code = await runCommand(arguments, _libraries, output: stdout, errors: stderr);
  exitCode = code;
  if (code == 0) return;
  // After a failure, isolates may still wait for servers.
  await stdout.flush();
  await stderr.flush();
  exit(code);
}
''');

const _answering = '''
  if (arguments case ['--answer', final request, final output]) {
    final asked = jsonDecode(request) as Map<String, Object?>;
    final (facts, file) = await answerRequest(asked, _libraries);
    if (file != null) File(output).writeAsBytesSync(file);
    stdout.write(jsonEncode(facts));
    return;
  }''';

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
