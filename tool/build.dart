import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dartc/compiler_api.dart';
import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';

const _nativeAssets = 'pub/dartc/native';

const _usage = '''
Usage: dart run tool/build.dart [--with=<dartc>] [--release] [output]

Builds dartc with dartc, as one program that needs no other files, at output
(build/dartc). Without --with, the compiler that builds it runs from its source
on the Dart VM.

With --release, it uses Python 3 to archive the compiler for every target and
builds its shared library:
build/standalone/<target>/dartc,
build/standalone/dartc-<target>.tar.xz, its .json manifest and $_nativeAssets/<target>/libdartc.''';

Future<void> main(List<String> arguments) async {
  final withOption = [
    for (final a in arguments)
      if (a.startsWith('--with=')) a.substring('--with='.length),
  ];
  final release = arguments.contains('--release');
  final rest = [
    for (final a in arguments)
      if (!a.startsWith('--')) a,
  ];
  if (withOption.length > 1 ||
      rest.length > 1 ||
      withOption.length + rest.length + (release ? 1 : 0) != arguments.length) {
    stderr.writeln(_usage);
    exit(64);
  }
  final output = rest.firstOrNull ?? 'build/dartc';
  File(output).parent.createSync(recursive: true);
  final command = await _writeCommandEntry();
  final source = withOption.isEmpty
      ? [Platform.resolvedExecutable, command.path]
      : [withOption.single];
  await _compile(source, [command.path, '-o', output]);
  if (!release) return;
  final library = await _writeLibraryEntry();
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
    await _compile(
      [output],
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
      [output],
      [command.path, '--target=$label', '--symbols', '-o', executable],
    );
    final bundle = 'build/standalone/dartc-$label';
    await _run('python3', [
      'tool/release_archive.py',
      executable,
      '$bundle.tar.xz',
      shared,
    ]);
    await File('$bundle.json').copy('$assets/dartc-$label.json');
  }
}

/// Runs the compiler [compiler] with [arguments] and tells how long it took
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

/// Writes an entry point that carries the libraries for every target.
Future<File> _writeEmbedded(String name, String imports, String body) async {
  final sdks = [for (final target in Target.values) await packagedSdk(target)];
  String literal(Object value) => jsonEncode(value).replaceAll(r'$', r'\$');
  final bytes = utf8.encode('''
import 'package:dartc/compiler_api.dart';
import 'package:dartc_compiler/source.dart';
$imports
final _sdk = SdkArchive(${literal(SdkArchive.pack(sdks))});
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
Future<File> _writeCommandEntry() => _writeEmbedded(
  'main',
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
Future<File> _writeLibraryEntry() => _writeEmbedded(
  'library',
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
