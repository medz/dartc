import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dartc/compiler_api.dart';
import 'package:dartc_compiler/driver.dart' show legacyTargets, sdkFor;
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';
import 'package:dartc_sources/dartc_sources.dart';

import 'release.dart' show writeRelease;

const _nativeAssets = 'pub/dartc/native';

const _usage =
    '''
Usage: dartc-build --checkout=<path> --with=<dartc> [--release] [--pub] [output]

Builds dartc with the given dartc, as one program that needs no other files,
at output (build/dartc). The checkout's packages must already be resolved.

With --release, it archives the compiler for every target with xz and builds
its shared library:
build/standalone/<target>/dartc,
build/standalone/dartc-<target>.tar.xz, its .json manifest and $_nativeAssets/<target>/libdartc.

With --pub, dartc is the command of pub/dartc_command, without src/.''';

Future<void> main(List<String> arguments) async {
  List<String> values(String option) => [
    for (final a in arguments)
      if (a.startsWith(option)) a.substring(option.length),
  ];
  final withOption = values('--with='), checkoutOption = values('--checkout=');
  final release = arguments.contains('--release');
  final pub = arguments.contains('--pub');
  final rest = [
    for (final a in arguments)
      if (!a.startsWith('--')) a,
  ];
  if (withOption.length != 1 ||
      checkoutOption.length != 1 ||
      withOption.single.isEmpty ||
      checkoutOption.single.isEmpty ||
      rest.length > 1 ||
      2 + rest.length + (release ? 1 : 0) + (pub ? 1 : 0) != arguments.length) {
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
  final compiler = pub ? _commandPackage() : _legacyCompiler();
  final command = _writeCommandEntry(compiler);
  stdout.writeln('Compiler entry ${command.path}');
  await _compile(seed.path, [command.path, '-o', output]);
  if (!release) return;
  final library = _writeLibraryEntry(compiler);
  // `src/` still builds the compiler itself.
  for (final target in legacyTargets) {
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

/// What an entry point needs of a compiler: its imports for the command and
/// for the library, a declaration that holds the `dart:` libraries, and how
/// each is called.
typedef _Compiler = ({
  String commandImport,
  String libraryImport,
  String libraries,
  String run,
  String invoke,
});

String _literal(String text) => jsonEncode(text).replaceAll(r'$', r'\$');

/// The compiler in `pub/` alone.
_Compiler _commandPackage() {
  final standard = StandardLibraries.read(Directory.current.uri);
  const import =
      "import 'package:dartc_command/dartc_command.dart';\n"
      "import 'package:dartc_sources/dartc_sources.dart';";
  return (
    commandImport: import,
    libraryImport: import,
    libraries:
        'final _libraries = '
        'unpackLibraries(${_literal(packLibraries(standard))});',
    run: 'arguments, _libraries, output: stdout, errors: stderr',
    invoke: 'request, length, out, _libraries',
  );
}

/// The compiler in `src/`, with `pub/` inside. It reads the sources in this
/// checkout, not those in the running compiler.
_Compiler _legacyCompiler() {
  final files = readSdkFiles(
    std: Directory('src/sdk/std'),
    native: Directory('src/sdk/native'),
    heap: Directory('src/lib/src/heap'),
  );
  final standard = StandardLibraries.read(Directory.current.uri);
  final archive = SdkArchive.pack([
    for (final target in Target.values) sdkFor(target, files, standard),
  ]);
  const import =
      "import 'package:dartc/compiler_api.dart';\n"
      "import 'package:dartc_compiler/source.dart';\n";
  return (
    // The rest of the driver is for where the libraries are files.
    commandImport:
        "${import}import 'package:dartc_compiler/src/driver/command.dart';",
    libraryImport:
        "${import}import 'package:dartc_compiler/src/driver/bridge.dart';",
    libraries:
        '''
final _sdk = SdkArchive(${_literal(archive)});
SdkSources embeddedSdk(CompileOptions options) =>
    _sdk.view(options.target.index).withEnvironment(options.environment);''',
    run: 'arguments, output: stdout, errors: stderr, sdk: embeddedSdk',
    invoke: 'request, length, out, embeddedSdk',
  );
}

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

/// Writes the entry point of the standalone compiler.
File _writeCommandEntry(_Compiler compiler) => _writeEntry('main', '''
import 'dart:io';
${compiler.commandImport}

${compiler.libraries}

Future<void> main(List<String> arguments) async {
  exitCode = await runCommand(${compiler.run});
}
''');

/// Writes the entry point of the shared library behind the public interfaces.
File _writeLibraryEntry(_Compiler compiler) => _writeEntry('library', '''
import 'dart:ffi';
import 'package:dartc/interop.dart';
${compiler.libraryImport}

${compiler.libraries}

@Export<Void Function(Pointer<Uint8>, IntPtr, Pointer<UintPtr>)>(
  symbol: 'dartc_invoke',
)
void invoke(Pointer<Uint8> request, int length, Pointer<UintPtr> out) =>
    invokeCompiler(${compiler.invoke});
''');
