import 'dart:io';

import 'package:dartc/compiler_api.dart';

import 'build.dart' show buildCompiler;
import 'src/embedded.dart';
import 'src/package.dart';

/// Builds the offline pub package and the native compiler for every host.
Future<void> main(List<String> arguments) async {
  if (arguments.isNotEmpty) {
    stderr.writeln('Usage: dart run tool/release.dart');
    exitCode = 64;
    return;
  }
  final output = Directory('build')..createSync(recursive: true);
  final work = await output.createTemp('release-');
  try {
    final command = await writeCommandEntry(),
        library = await writeLibraryEntry();
    final assets = Directory.fromUri(work.uri.resolve('native/'));
    final downloads = Directory.fromUri(work.uri.resolve('standalone/'));
    final compiler = File.fromUri(work.uri.resolve('bootstrap'));
    await buildCompiler(command, compiler);
    for (final target in Target.values) {
      final mac = target.system == OperatingSystem.macos;
      final name = mac ? 'libdartc.dylib' : 'libdartc.so';
      final shared = File.fromUri(assets.uri.resolve('${target.label}/$name'));
      await shared.parent.create(recursive: true);
      await _run(compiler.path, [
        library.path,
        '--kind=shared',
        '--target=${target.label}',
        if (mac) '--install-name=@rpath/$name',
        '-o',
        shared.path,
      ]);
      final executable = File.fromUri(
        downloads.uri.resolve('${target.label}/dartc'),
      );
      await executable.parent.create(recursive: true);
      await _run(compiler.path, [
        command.path,
        '--target=${target.label}',
        '-o',
        executable.path,
      ]);
      await _run('tar', [
        '-cJf',
        File.fromUri(downloads.uri.resolve('dartc-${target.label}.tar.xz'))
            .path,
        '-C',
        executable.parent.path,
        'dartc',
      ]);
    }
    await packRelease(assets);
    await _install(assets, Directory('native'), work);
    await _install(downloads, Directory('build/standalone'), work);
    final executable = File('build/standalone/${hostTarget!.label}/dartc');
    await executable.copy('build/dartc');
  } finally {
    await work.delete(recursive: true);
  }
}

Future<void> _run(String executable, List<String> arguments) async {
  stdout.writeln('$executable ${arguments.join(' ')}');
  final process = await Process.start(
    executable,
    arguments,
    mode: ProcessStartMode.inheritStdio,
  );
  final status = await process.exitCode;
  if (status != 0) throw ProcessException(executable, arguments, '', status);
}

/// A failed build leaves the previous distribution available for development.
Future<void> _install(
  Directory staged,
  Directory output,
  Directory work,
) async {
  final old = await work.createTemp('previous-');
  final backup = Directory.fromUri(old.uri.resolve('distribution/'));
  if (await output.exists()) await output.rename(backup.path);
  try {
    await staged.rename(output.path);
  } catch (_) {
    if (await backup.exists()) await backup.rename(output.path);
    rethrow;
  }
}
